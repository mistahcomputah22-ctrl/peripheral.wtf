--!optimize 2
--!nocheck

-- AR2 perk forcing.
-- Proven mechanics (researched 2026-12-28 against the live game):
--  * The game-side Character object (Classes.Characters) carries ActivePerks,
--    a plain string array set at spawn (object.ActivePerks = a1.Perks).
--  * Class:HasPerk(name) just scans ActivePerks for the name. Every perk
--    effect fetches its tuning BY NAME from Client.Configs.PerkTuning — no
--    item instance is required:
--      Athletic Gear   {JumpPowerBoost = 3.5, FallDamagePower = 2}
--      Climbing Gear   {LadderSpeedBoost, vault boosts}
--      Padded Soles    {TotalVolumeMod = 0.5} (silent-footstep "Ninja" state)
--      Electrolytes    {DrainRateMod = 0.666} (hydration/energy drain)
--      Energy Supplement {DrainRateMod = 0.75}
--      Sharpening Stone / Blunt Griptape {DamageModifier = 1.2} (melee)
--      Gun Cleaning Kit {AccuracyModifier = 0.8} (bullet spread)
--      Trauma Kit, Mess Kit, Seasoning Kit (heal/medical bonuses)
--      Transfusion Bag, Blood Vial, Water Purification, Multivitamin Booster
--      Scent Cover, Mechanics Toolset, Fuel Syphon, EventNinja
--  * So injecting perk names into ActivePerks grants them. Event-time readers
--    (jump handler, spread calc, heal path, animator state) pick them up live.
--    A 1Hz resolver re-injects after respawn, same pattern as the stat hook.
-- Limitation: HasPerk(name, true) also returns the granting item, and a few
--    consumers gate on the item itself (Flashlight LightingMods, Binoculars
--    camera). Those need the real item in inventory; everything name-driven
--    works from the array alone.

return function(Ctx)
    local Services    = Ctx.Services
    local LocalPlayer = Services.LocalPlayer

    local Perks = Ctx.Perks or {}
    Ctx.Perks = Perks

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

    local perkState = nil -- { charObj, injected = {}, thread }

    local function getCharactersClass()
        local ok, Framework = pcall(function()
            return require(game:GetService("ReplicatedFirst").Framework)
        end)
        if not ok or type(Framework) ~= "table" or type(Framework.require) ~= "function" then
            return nil
        end
        local ok2, Characters = pcall(function()
            return Framework.require("Classes", "Characters")
        end)
        if not ok2 or type(Characters) ~= "table" or type(Characters.find) ~= "function" then
            return nil
        end
        return Characters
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

    function Perks.apply(enabled)
        if not enabled then
            if perkState then
                local state = perkState
                perkState = nil
                pcall(task.cancel, state.thread)
                removeInjected(state.charObj, state.injected)
                state.charObj = nil
            end
            return true
        end

        local Characters = getCharactersClass()
        if not Characters then return false end

        if perkState then return true end -- already running, no stacking

        local state = { injected = {} }
        perkState = state
        inject(Characters, state)
        state.thread = task.spawn(function()
            while perkState == state do
                inject(Characters, state)
                task.wait(1)
            end
        end)
        return true
    end

    function Perks.cleanup()
        Perks.apply(false)
    end
end