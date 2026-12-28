-- Behavioral tests for modules/perks.lua:
--   * perk injection via ActivePerks
--   * PerkTuning hookfunction overrides
--   * fall-damage Health-stat block window

local H = require("./harness")
local S = require("./support")

-- opts: { stats = fake StatsClass|nil, tuning = fake getter|nil }
local function makeFixture(env, lp, opts)
    opts = opts or {}
    local chars = {}          -- model -> charObj
    local Characters = {
        find = function(model)
            return chars[model]
        end,
    }
    local fakeFramework = {
        require = function(folder, name)
            if folder == "Classes" and name == "Characters" then return Characters end
            if folder == "Classes" and name == "Stats" and opts.stats then return opts.stats end
            if folder == "Configs" and name == "PerkTuning" and opts.tuning then return opts.tuning end
            return nil
        end,
    }
    local rf = env.game:GetService("ReplicatedFirst")
    local fwInstance = env.newInstance("Folder", { Name = "Framework" }, rf)
    rawset(rf, "Framework", fwInstance)
    rawset(fwInstance, "__mockReturnSet", true)
    rawset(fwInstance, "__mockReturn", fakeFramework)

    local fx = {
        chars = chars,
        Characters = Characters,
        addChar = function(name, perks)
            local model = env.newInstance("Model", { Name = name .. "Char" }, env.workspace)
            local obj = {
                ActivePerks = perks or {},
                PerksChanged = { Fire = function() end },
                -- Fall-guard surface (mirrors the game-side object):
                MoveState = "Running",
                FallingStarted = 0,
                RootPart = { Position = { Y = 100 } },
                Health = opts.stats and { Value = 100 } or nil,
            }
            chars[model] = obj
            if lp and name == "local" then lp.Character = model end
            return model, obj
        end,
    }
    return fx
end

local function makeCtx(opts)
    local env = H.newEnv()
    local lp = env.LocalPlayer
    local fx = makeFixture(env, lp, opts)
    local Ctx = S.newCtx(env, { network = false })
    S.load(Ctx, "modules/perks.lua")
    return env, lp, fx, Ctx
end

local function has(list, name)
    for _, v in ipairs(list) do
        if v == name then return true end
    end
    return false
end

local tests = {
    --[[ enable injects all perks into ActivePerks ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj = fx.addChar("local")
        local ok = Ctx.Perks.apply(true)
        H.truthy(ok, "apply returns true")
        H.truthy(has(obj.ActivePerks, "Athletic Gear"), "movement perk injected")
        H.truthy(has(obj.ActivePerks, "Electrolytes"), "survival perk injected")
        H.truthy(has(obj.ActivePerks, "Gun Cleaning Kit"), "combat perk injected")
        H.truthy(has(obj.ActivePerks, "EventNinja"), "event perk injected")
        H.eq(#obj.ActivePerks, 19, "exactly the perk list injected (19)")
    end,

    --[[ enable does not duplicate existing perks ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj = fx.addChar("local", { "Athletic Gear" })
        Ctx.Perks.apply(true)
        local count = 0
        for _, v in ipairs(obj.ActivePerks) do
            if v == "Athletic Gear" then count = count + 1 end
        end
        H.eq(count, 1, "no duplicate Athletic Gear")
    end,

    --[[ disable removes injected perks ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj = fx.addChar("local")
        Ctx.Perks.apply(true)
        H.truthy(has(obj.ActivePerks, "Trauma Kit"), "injected while on")
        Ctx.Perks.apply(false)
        H.truthy(not has(obj.ActivePerks, "Trauma Kit"), "removed after disable")
        H.truthy(not has(obj.ActivePerks, "Athletic Gear"), "all removed after disable")
    end,

    --[[ disable twice is safe ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        fx.addChar("local")
        Ctx.Perks.apply(true)
        Ctx.Perks.apply(false)
        local ok = Ctx.Perks.apply(false)
        H.truthy(ok, "second disable returns true")
    end,

    --[[ re-enable after disable re-injects ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj = fx.addChar("local")
        Ctx.Perks.apply(true)
        Ctx.Perks.apply(false)
        Ctx.Perks.apply(true)
        H.truthy(has(obj.ActivePerks, "Padded Soles"), "re-injected on second enable")
    end,

    --[[ respawn re-injects on new character object ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj1 = fx.addChar("local")
        Ctx.Perks.apply(true)
        -- Simulate respawn: new model + new game-side object
        local _, obj2 = fx.addChar("local")
        env.advance(1.5) -- heartbeat resolver tick
        H.truthy(has(obj2.ActivePerks, "Athletic Gear"), "new object got perks after resolve tick")
        H.truthy(has(obj1.ActivePerks, "Athletic Gear"), "old object untouched by re-inject")
    end,

    --[[ double enable does not stack threads ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj = fx.addChar("local")
        Ctx.Perks.apply(true)
        local lenBefore = #obj.ActivePerks
        Ctx.Perks.apply(true)
        env.advance(2.5)
        H.eq(#obj.ActivePerks, lenBefore, "no stacking growth over time")
    end,

    --[[ missing Characters class returns false, nothing injected ]]
    function()
        local env = H.newEnv()
        local lp = env.LocalPlayer
        -- No Framework mock installed -> require path fails
        local Ctx = S.newCtx(env, { network = false })
        S.load(Ctx, "modules/perks.lua")
        local model = env.newInstance("Model", { Name = "Char" }, env.workspace)
        lp.Character = model
        local ok = Ctx.Perks.apply(true)
        H.eq(ok, false, "apply returns false without Characters class")
    end,

    --[[ apply(true) still works without hookfunction/StatsClass available ]]
    function()
        -- makeCtx with no stats/tuning mocks and no hookfunction globals:
        local env, lp, fx, Ctx = makeCtx()
        local _, obj = fx.addChar("local")
        local ok = Ctx.Perks.apply(true)
        H.truthy(ok, "apply true without hookfunction")
        H.truthy(has(obj.ActivePerks, "Athletic Gear"), "injection still works")
        H.eq(obj.Health, nil, "no Health stat in fixture")
    end,

    --[[ PerkTuning hook overrides field reads and whole-table reads ]]
    function()
        local baseTuning = {
            ["Gun Cleaning Kit"] = { AccuracyModifier = 0.8 },
            ["Athletic Gear"] = { JumpPowerBoost = 3.5 },
        }
        local tuning = function(key, key_2)
            local v = baseTuning[key]
            if key_2 then
                return v and v[key_2]
            end
            return v
        end
        local env, lp, fx, Ctx = makeCtx({ tuning = tuning })
        -- The harness provides hookfunction/isfunctionhooked/restorefunction
        -- mocks (harness.lua:1059): hookfunction records the replacement and
        -- returns a copy that runs the original; tests drive the installed
        -- wrapper via env.hooks[fn].replacement.
        fx.addChar("local")
        Ctx.Perks.apply(true)
        local hook = env.hooks[tuning]
        H.truthy(hook, "PerkTuning getter was hooked")
        local wrapper = hook.replacement
        -- Field read: override wins
        H.eq(wrapper("Gun Cleaning Kit", "AccuracyModifier"), 0, "AccuracyModifier overridden to 0")
        -- Non-overridden field: original passes through
        H.eq(wrapper("Athletic Gear", "JumpPowerBoost"), 3.5, "non-overridden field passes through")
        -- Whole-table read: merged copy
        local tbl = wrapper("Gun Cleaning Kit")
        H.eq(tbl.AccuracyModifier, 0, "whole-table read merged")
        H.eq(tbl.AccuracyModifier ~= 0.8, true, "original table untouched by merge")
        -- Unknown perk: nil passes through
        H.eq(wrapper("Nope"), nil, "unknown perk passes through")
        -- Disable restores
        Ctx.Perks.apply(false)
        H.eq(env.hooks[tuning], nil, "hook removed after disable")
        H.eq(tuning("Gun Cleaning Kit", "AccuracyModifier"), 0.8, "restored after disable")
    end,

    --[[ fall guard blocks Health decrease in window, then expires ]]
    function()
        local StatsClass = {}
        local setLog = {}
        StatsClass.Set = function(self, value)
            setLog[#setLog + 1] = value
            self.Value = value
        end
        local env, lp, fx, Ctx = makeCtx({ stats = StatsClass })
        local _, obj = fx.addChar("local")
        Ctx.Perks.apply(true)

        -- Baseline: chip Health to 80 before any fall (window not open yet)
        StatsClass.Set(obj.Health, 80)
        H.eq(obj.Health.Value, 80, "baseline damage applies")

        -- Begin a 100-stud fall
        obj.MoveState = "Falling"
        obj.FallingStarted = 200
        env.advance(0.15) -- watcher observes Falling

        -- Land at Y=100
        obj.MoveState = "Running"
        obj.RootPart.Position.Y = 100
        env.advance(0.15) -- watcher observes landing, opens block window

        -- Damage during the window: blocked
        StatsClass.Set(obj.Health, 60)
        H.eq(obj.Health.Value, 80, "fall damage blocked in window")

        -- Healing during the window: passes (increase is never blocked)
        StatsClass.Set(obj.Health, 90)
        H.eq(obj.Health.Value, 90, "heal passes during window")

        -- Window expires
        env.advance(2)
        StatsClass.Set(obj.Health, 70)
        H.eq(obj.Health.Value, 70, "damage passes after window expires")
    end,

    --[[ short falls do not open the block window ]]
    function()
        local StatsClass = {}
        StatsClass.Set = function(self, value)
            self.Value = value
        end
        local env, lp, fx, Ctx = makeCtx({ stats = StatsClass })
        local _, obj = fx.addChar("local")
        Ctx.Perks.apply(true)

        -- 5-stud hop: below FallDamageStart threshold
        obj.MoveState = "Falling"
        obj.FallingStarted = 105
        env.advance(0.15)
        obj.MoveState = "Running"
        obj.RootPart.Position.Y = 100
        env.advance(0.15)

        StatsClass.Set(obj.Health, 95)
        H.eq(obj.Health.Value, 95, "short fall does not block damage")
    end,

    --[[ forcePerk adds a single perk by name ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj = fx.addChar("local")
        H.eq(Ctx.Perks.forcePerk("Athletic Gear", true), true, "forcePerk returns true")
        H.truthy(has(obj.ActivePerks, "Athletic Gear"), "single perk added by forcePerk")
    end,

    --[[ forcePerk removes a single perk by name ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj = fx.addChar("local", { "Athletic Gear" })
        H.eq(Ctx.Perks.forcePerk("Athletic Gear", false), true, "forcePerk remove returns true")
        H.truthy(not has(obj.ActivePerks, "Athletic Gear"), "single perk removed by forcePerk")
    end,

    --[[ forcePerk does not duplicate an already-present perk ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj = fx.addChar("local", { "Athletic Gear" })
        Ctx.Perks.forcePerk("Athletic Gear", true)
        local count = 0
        for _, v in ipairs(obj.ActivePerks) do
            if v == "Athletic Gear" then count = count + 1 end
        end
        H.eq(count, 1, "forcePerk does not duplicate existing perk")
    end,

    --[[ forcePerk works when master toggle is off ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj = fx.addChar("local")
        Ctx.Perks.apply(false) -- ensure master is off
        H.eq(Ctx.Perks.forcePerk("Climbing Gear", true), true, "forcePerk works with master off")
        H.truthy(has(obj.ActivePerks, "Climbing Gear"), "climbing gear added with master off")
        Ctx.Perks.forcePerk("Climbing Gear", false)
        H.truthy(not has(obj.ActivePerks, "Climbing Gear"), "climbing gear removed with master off")
    end,

    --[[ forceCategory forces all perks in a category ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj = fx.addChar("local")
        H.eq(Ctx.Perks.forceCategory("Movement", true), true, "forceCategory Movement returns true")
        H.truthy(has(obj.ActivePerks, "Athletic Gear"), "Athletic Gear added via Movement")
        H.truthy(has(obj.ActivePerks, "Climbing Gear"), "Climbing Gear added via Movement")
        H.truthy(has(obj.ActivePerks, "Padded Soles"), "Padded Soles added via Movement")
    end,

    --[[ forceCategory removes all perks in a category ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj = fx.addChar("local", { "Athletic Gear", "Climbing Gear", "Padded Soles" })
        H.eq(Ctx.Perks.forceCategory("Movement", false), true, "forceCategory Movement off returns true")
        H.truthy(not has(obj.ActivePerks, "Athletic Gear"), "Athletic Gear removed via Movement")
        H.truthy(not has(obj.ActivePerks, "Climbing Gear"), "Climbing Gear removed via Movement")
        H.truthy(not has(obj.ActivePerks, "Padded Soles"), "Padded Soles removed via Movement")
    end,

    --[[ forceCategory with invalid category returns false ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        H.eq(Ctx.Perks.forceCategory("Nope", true), false, "forceCategory invalid returns false")
    end,
}

H.runTests("perks", tests)