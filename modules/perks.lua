--!optimize 2
--!nocheck

-- AR2 perk forcing + perk tuning.
--
-- Mechanics (proven against the live game, 2026-12-28):
--  * Game-side Character objects carry ActivePerks (plain string array, set
--    at spawn). Class:HasPerk(name) scans it; every effect fetches tuning BY
--    NAME from Client.Configs.PerkTuning - a getter function closed over the
--    config table. Injecting names into ActivePerks grants the perks.
--  * PerkTuning is a single function object shared by every consumer (module
--    cache), so hookfunction on it intercepts ALL tuning reads. Overrides
--    below retune: ladders 2x, silent footsteps, 0.1x supplement drain,
--    Blood Vial 20hp, Transfusion Bag 20hp/s, Multivitamin 3x duration,
--    Gun Cleaning Kit 0 spread, melee damage 2x.
--  * Fall damage is computed SERVER-side (FallDamagePower has no client
--    consumer), so the client-side mitigation is the proven Stat:Set block:
--    after landing from a fall longer than the game's own FallDamageStart
--    (20 studs), Health-stat decreases are blocked for a short window.
--    Chains safely with the No Sprint Penalty Stat hook in either order.

return function(Ctx)
    local Services    = Ctx.Services
    local LocalPlayer = Services.LocalPlayer

    local Perks = Ctx.Perks or {}
    Ctx.Perks = Perks

    local function nowS()
        local f = tick or (os and os.clock)
        return f and f() or 0
    end

    local PERK_LIST = {
        -- Movement
        "Athletic Gear",
        "Climbing Gear",
        "Padded Soles",
        "EventNinja",
        -- Survival
        "Electrolytes",
        "Energy Supplement",
        "Trauma Kit",
        "Mess Kit",
        "Seasoning Kit",
        "Multivitamin Booster",
        "Transfusion Bag",
        "Blood Vial",
        "Water Purification",
        -- Combat / utility
        "Gun Cleaning Kit",
        "Sharpening Stone",
        "Blunt Griptape",
        "Scent Cover",
        "Mechanics Toolset",
        "Fuel Syphon",
    }

    -- Perk categories for the 5 category pickers in the UI.
    local PERK_CATEGORIES = {
        Movement = { "Athletic Gear", "Climbing Gear", "Padded Soles" },
        Survival = { "Electrolytes", "Energy Supplement", "Trauma Kit", "Mess Kit",
                     "Seasoning Kit", "Multivitamin Booster", "Transfusion Bag",
                     "Blood Vial", "Water Purification" },
        Combat   = { "Gun Cleaning Kit", "Sharpening Stone", "Blunt Griptape" },
        Event    = { "EventNinja" },
        Utility  = { "Scent Cover", "Mechanics Toolset", "Fuel Syphon" },
    }

    -- Tuning overrides applied through the hooked PerkTuning getter.
    local TUNING_OVERRIDES = {
        ["Climbing Gear"]        = { LadderSpeedBoost = 2.4 },  -- 2x the base 1.2
        ["Padded Soles"]         = { TotalVolumeMod = 0 },      -- no footstep volume
        ["EventNinja"]           = { TotalVolumeMod = 0 },
        ["Electrolytes"]         = { DrainRateMod = 0.1 },
        ["Energy Supplement"]    = { DrainRateMod = 0.1 },
        ["Blood Vial"]           = { HealAmount = 20 },
        ["Transfusion Bag"]      = { HealAmount = 20 },         -- HealInterval 1 -> 20hp/s
        ["Multivitamin Booster"] = { BoosterTimeMod = 3 },
        ["Gun Cleaning Kit"]     = { AccuracyModifier = 0 },    -- 0 spread
        ["Sharpening Stone"]     = { DamageModifier = 2 },      -- 2x melee
        ["Blunt Griptape"]       = { DamageModifier = 2 },
    }

    local FALL_DAMAGE_START_STUDS = 20 -- mirrors the game's FallDamageStart default
    local FALL_BLOCK_WINDOW       = 1.5
    local fallBlockUntil          = 0

    local perkState       = nil -- { charObj, injected = {}, thread }
    local tuningState     = nil -- { getter, original }
    local healthGuardState = nil -- { StatsClass, origSet, wrapper, thread }

    -- Luau functions cannot carry fields: weak-key registry for anti-stacking.
    local healthGuardMarks = setmetatable({}, { __mode = "k" })

    local function getFramework()
        local ok, Framework = pcall(function()
            return require(game:GetService("ReplicatedFirst").Framework)
        end)
        if not ok or type(Framework) ~= "table" or type(Framework.require) ~= "function" then
            return nil
        end
        return Framework
    end

    local function getCharactersClass()
        local Framework = getFramework()
        if not Framework then return nil end
        local ok2, Characters = pcall(function()
            return Framework.require("Classes", "Characters")
        end)
        if not ok2 or type(Characters) ~= "table" or type(Characters.find) ~= "function" then
            return nil
        end
        return Characters
    end

    local function getStatsClass()
        local Framework = getFramework()
        if not Framework then return nil end
        local ok, StatsClass = pcall(function()
            return Framework.require("Classes", "Stats")
        end)
        if not ok or type(StatsClass) ~= "table" or type(StatsClass.Set) ~= "function" then
            return nil
        end
        return StatsClass
    end

    local function resolveCharObj(Characters)
        local char = LocalPlayer.Character
        if not char or not char.Parent then return nil end
        local ok, obj = pcall(function() return Characters.find(char) end)
        if not ok or type(obj) ~= "table" then return nil end
        if type(obj.ActivePerks) ~= "table" then return nil end
        return obj
    end

    local function removeInjected(charObj, injected)
        if not charObj or type(charObj.ActivePerks) ~= "table" then return end
        local list = charObj.ActivePerks
        for _, name in ipairs(injected) do
            for i = #list, 1, -1 do
                if list[i] == name then
                    table.remove(list, i)
                end
            end
        end
    end

    local function inject(Characters, state)
        local obj = resolveCharObj(Characters)
        if not obj then return end

        -- New character (respawn): the old object's injections are gone with it.
        if state.charObj ~= obj then
            state.charObj = obj
            table.clear(state.injected)
        end

        local list = obj.ActivePerks
        for _, name in ipairs(PERK_LIST) do
            local found = false
            for _, existing in ipairs(list) do
                if existing == name then
                    found = true
                    break
                end
            end
            if not found then
                list[#list + 1] = name
                state.injected[#state.injected + 1] = name
            end
        end

        -- Best effort: tell the game perks changed so animator-gated effects
        -- (Padded Soles "Ninja" state) refresh without waiting for a respawn.
        pcall(function()
            if obj.PerksChanged and obj.PerksChanged.Fire then
                obj.PerksChanged:Fire()
            end
        end)
    end

    ------------------------------------------------------------------
    -- PerkTuning hookfunction: override tuning reads by perk name
    ------------------------------------------------------------------

    local function installTuningHook()
        if tuningState then return true end
        if type(hookfunction) ~= "function" or type(restorefunction) ~= "function" then
            return false
        end
        local Framework = getFramework()
        if not Framework then return false end
        local ok, getter = pcall(function()
            return Framework.require("Configs", "PerkTuning")
        end)
        if not ok or type(getter) ~= "function" then return false end

        if type(isfunctionhooked) == "function" and isfunctionhooked(getter) then
            -- Already hooked (e.g. leftover from an earlier run): don't stack.
            tuningState = { getter = getter }
            return true
        end

        -- Forward-declare so the wrapper closure captures the local by
        -- reference (a closure in the hookfunction() argument would resolve
        -- `original` to a nil global).
        local original
        original = hookfunction(getter, function(key, key_2)
            local overrides = TUNING_OVERRIDES[key]
            if overrides then
                if key_2 == nil then
                    local base = original(key, key_2)
                    if type(base) == "table" then
                        local out = {}
                        for k, v in pairs(base) do out[k] = v end
                        for k, v in pairs(overrides) do out[k] = v end
                        return out
                    end
                    return base
                else
                    local ov = overrides[key_2]
                    if ov ~= nil then return ov end
                end
            end
            return original(key, key_2)
        end)
        if type(original) ~= "function" then return false end

        tuningState = { getter = getter, original = original }
        return true
    end

    local function restoreTuningHook()
        if not tuningState then return end
        local st = tuningState
        tuningState = nil
        if st.original and type(restorefunction) == "function" then
            pcall(function()
                if type(isfunctionhooked) ~= "function" or isfunctionhooked(st.getter) then
                    restorefunction(st.getter)
                end
            end)
        end
    end

    ------------------------------------------------------------------
    -- Fall-damage guard: block Health-stat decreases after long falls
    ------------------------------------------------------------------

    local function installHealthGuard(state)
        if healthGuardState then return end
        local StatsClass = getStatsClass()
        if not StatsClass then return end
        local current = StatsClass.Set
        if healthGuardMarks[current] then return end -- already ours

        local hook = { StatsClass = StatsClass, origSet = current }
        healthGuardState = hook

        local wrapper = function(self, value, a3)
            if healthGuardState == hook then
                local obj = state and state.charObj
                if obj and self == obj.Health and type(value) == "number"
                    and type(self.Value) == "number"
                    and value < self.Value
                    and nowS() < fallBlockUntil then
                    return
                end
            end
            return current(self, value, a3)
        end
        healthGuardMarks[wrapper] = true
        hook.wrapper = wrapper
        StatsClass.Set = wrapper

        -- Fall watcher: mirror the game's own landing math (FallingStarted is
        -- recorded when the fall begins; on landing, distance > threshold
        -- opens a short window in which Health decreases are blocked).
        hook.thread = task.spawn(function()
            local lastMoveState = nil
            while healthGuardState == hook do
                local obj = state and state.charObj
                if obj and obj.MoveState then
                    if lastMoveState == "Falling" and obj.MoveState ~= "Falling" then
                        local rp = obj.RootPart
                        if rp and obj.FallingStarted then
                            local fell = obj.FallingStarted - rp.Position.Y
                            if fell > FALL_DAMAGE_START_STUDS then
                                fallBlockUntil = nowS() + FALL_BLOCK_WINDOW
                            end
                        end
                    end
                    lastMoveState = obj.MoveState
                else
                    lastMoveState = nil
                end
                task.wait(0.1)
            end
        end)
    end

    local function restoreHealthGuard()
        if not healthGuardState then return end
        local hook = healthGuardState
        healthGuardState = nil
        fallBlockUntil = 0
        pcall(task.cancel, hook.thread)
        if hook.StatsClass.Set == hook.wrapper then
            hook.StatsClass.Set = hook.origSet
        end
    end

    ------------------------------------------------------------------
    -- Public API
    ------------------------------------------------------------------

    function Perks.apply(enabled)
        if not enabled then
            if perkState then
                local state = perkState
                perkState = nil
                pcall(task.cancel, state.thread)
                removeInjected(state.charObj, state.injected)
                state.charObj = nil
            end
            restoreTuningHook()
            restoreHealthGuard()
            return true
        end

        local Characters = getCharactersClass()
        if not Characters then return false end

        if not perkState then
            local state = { injected = {} }
            perkState = state
            inject(Characters, state)
            state.thread = task.spawn(function()
                while perkState == state do
                    inject(Characters, state)
                    task.wait(1)
                end
            end)
        end

        -- Tuning overrides + fall guard are best-effort add-ons; perk
        -- injection alone is already useful, so a failure here never
        -- flips the toggle off.
        pcall(installTuningHook)
        if perkState then pcall(installHealthGuard, perkState) end
        return true
    end

    function Perks.cleanup()
        Perks.apply(false)
    end

    -- Force or unforce a single perk by name, independent of the master
    -- "Force All Perks" toggle. Resolves the live character object each call
    -- so it works whether or not the master toggle is on.
    function Perks.forcePerk(name, enabled)
        if type(name) ~= "string" or name == "" then return false end
        local Characters = getCharactersClass()
        if not Characters then return false end
        local obj = resolveCharObj(Characters)
        if not obj or type(obj.ActivePerks) ~= "table" then return false end
        local list = obj.ActivePerks
        if enabled then
            local found = false
            for _, v in ipairs(list) do
                if v == name then found = true break end
            end
            if not found then list[#list + 1] = name end
        else
            for i = #list, 1, -1 do
                if list[i] == name then table.remove(list, i) end
            end
        end
        pcall(function()
            if obj.PerksChanged and obj.PerksChanged.Fire then
                obj.PerksChanged:Fire()
            end
        end)
        return true
    end

    -- Force or unforce every perk in a category (Movement, Survival, Combat,
    -- Event, Utility). Independent of the master "Force All Perks" toggle.
    function Perks.forceCategory(category, enabled)
        local names = PERK_CATEGORIES[category]
        if not names then return false end
        for _, name in ipairs(names) do
            Perks.forcePerk(name, enabled)
        end
        return true
    end
end