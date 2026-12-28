-- Behavioral tests for the AR2 stat-drain block in modules/misc.lua
-- ("No Sprint Penalty" = no Hydration/Energy drain).
--
-- Contract (proven live in AR2 place v44): drain is client-side
-- Stat:Set calls on the local character's Energy/Hydration Stat objects.
-- The module wraps StatsClass.Set, blocks negative deltas on those two
-- stats, lets increases / Health / everything else through, re-resolves
-- the stat refs on a 1s heartbeat (respawn-safe), and restores the
-- original Set on disable.

local H = require("./harness")
local S = require("./support")

local function makeFixture(env)
    -- Fake Stats class mirroring ReplicatedStorage.Client.Classes.Stats:
    -- Set(self, value, force) stores the value; Increment(self, amount)
    -- = Set(Value + amount) when amount ~= 0; Class.__index = Class so
    -- replacing methods on the table affects every Stat object.
    local StatsClass = {}
    StatsClass.__index = StatsClass
    local setLog = {}
    local origSet = function(self, value, a3)
        setLog[#setLog + 1] = { self = self, value = value }
        self.Value = value
    end
    StatsClass.Set = origSet
    function StatsClass.Increment(self, amount)
        if amount ~= 0 then self:Set(self.Value + amount) end
    end

    local function makeStat(value)
        return setmetatable({ Value = value, Min = 0, Max = 100, Type = "Stat" }, StatsClass)
    end

    local lp = env.LocalPlayer
    local charObj = {
        UserId    = lp.UserId,
        Type      = "Character",
        Health    = makeStat(100),
        Energy    = makeStat(100),
        Hydration = makeStat(100),
    }
    local gcTables = { charObj }
    env:setGlobals({
        filtergc = function(kind, opts)
            if kind == "table" then
                local out = {}
                for i, v in ipairs(gcTables) do out[i] = v end
                return out
            end
            return {}
        end,
    })

    -- ReplicatedFirst.Framework mock: mockRequire returns __mockReturn
    -- for instances tagged __mockReturnSet.
    local rf = env.game:GetService("ReplicatedFirst")
    local fwInstance = env.newInstance("Folder", { Name = "Framework" }, rf)
    rawset(rf, "Framework", fwInstance)
    local fakeFramework = {
        require = function(folder, name)
            if name == "Stats" then return StatsClass end
            return nil
        end,
    }
    rawset(fwInstance, "__mockReturnSet", true)
    rawset(fwInstance, "__mockReturn", fakeFramework)

    return {
        StatsClass    = StatsClass,
        origSet       = origSet,
        setLog        = setLog,
        charObj       = charObj,
        gcTables      = gcTables,
        makeStat      = makeStat,
        fakeFramework = fakeFramework,
    }
end

local function makeCtx(setup)
    local env = H.newEnv()
    local fx = makeFixture(env)
    if setup then setup(env, fx) end
    local Ctx = S.newCtx(env, { network = false })
    S.load(Ctx, "modules/misc.lua")
    return Ctx, env, fx
end

local tests = {
    -- 1: enable wraps StatsClass.Set; Energy/Hydration decreases blocked,
    --    increases + Health + equal-value calls + positive Increments pass.
    function()
        local Ctx, env, fx = makeCtx()
        local ok = Ctx.Misc.applyNoSprintPenalty(true)
        H.eq(ok, true, "enable returns true")
        local Set = fx.StatsClass.Set
        H.truthy(Set ~= fx.origSet, "Set wrapped")

        local e = fx.charObj.Energy
        Set(e, 79.5)
        H.eq(e.Value, 100, "energy decrease blocked")
        Set(fx.charObj.Hydration, 54)
        H.eq(fx.charObj.Hydration.Value, 100, "hydration decrease blocked")
        -- simulate a pre-existing lower value (bypass the wrapper) so an
        -- increase has somewhere to go
        fx.origSet(e, 80)
        local logBefore = #fx.setLog
        Set(e, 90)
        H.eq(e.Value, 90, "energy increase passes")
        Set(fx.charObj.Health, 50)
        H.eq(fx.charObj.Health.Value, 50, "health decrease passes")
        Set(e, 90)
        H.eq(e.Value, 90, "equal-value set passes")
        fx.StatsClass.Increment(e, -5)
        H.eq(e.Value, 90, "negative Increment blocked")
        fx.StatsClass.Increment(e, 5)
        H.eq(e.Value, 95, "positive Increment passes")
        -- only the 4 passing calls reached the original Set
        H.eq(#fx.setLog - logBefore, 4, "blocked calls never reach original Set")
    end,

    -- 2: disable restores the original Set; drain resumes.
    function()
        local Ctx, env, fx = makeCtx()
        Ctx.Misc.applyNoSprintPenalty(true)
        H.eq(Ctx.Misc.applyNoSprintPenalty(false), true, "disable returns true")
        H.eq(fx.StatsClass.Set, fx.origSet, "original restored")
        fx.StatsClass.Set(fx.charObj.Energy, 10)
        H.eq(fx.charObj.Energy.Value, 10, "drain resumes after disable")
        H.eq(Ctx.Misc.applyNoSprintPenalty(false), true, "double disable safe")
    end,

    -- 3: re-enable after disable wraps fresh and blocks again.
    function()
        local Ctx, env, fx = makeCtx()
        Ctx.Misc.applyNoSprintPenalty(true)
        Ctx.Misc.applyNoSprintPenalty(false)
        Ctx.Misc.applyNoSprintPenalty(true)
        H.truthy(fx.StatsClass.Set ~= fx.origSet, "re-enabled wrap")
        fx.StatsClass.Set(fx.charObj.Hydration, 1)
        H.eq(fx.charObj.Hydration.Value, 100, "drain blocked after re-enable")
    end,

    -- 4: respawn -- the heartbeat re-resolves the new stat objects and
    --    the stale ones stop being blocked.
    function()
        local Ctx, env, fx = makeCtx()
        Ctx.Misc.applyNoSprintPenalty(true)
        local oldEnergy = fx.charObj.Energy
        fx.StatsClass.Set(oldEnergy, 80)
        H.eq(oldEnergy.Value, 100, "old stat blocked pre-respawn")

        -- respawn: game-side Character object replaced
        local char2 = {
            UserId    = env.LocalPlayer.UserId,
            Health    = fx.makeStat(75),
            Energy    = fx.makeStat(100),
            Hydration = fx.makeStat(54),
        }
        fx.gcTables[1] = char2
        env.advance(1.5)

        fx.StatsClass.Set(char2.Energy, 90)
        H.eq(char2.Energy.Value, 100, "new energy blocked after rebind")
        fx.StatsClass.Set(oldEnergy, 10)
        H.eq(oldEnergy.Value, 10, "stale stat no longer blocked")
    end,

    -- 5: enable with no character present -- installs the hook, blocks
    --    nothing until a character appears, then the heartbeat binds.
    function()
        local Ctx, env, fx = makeCtx()
        fx.gcTables[1] = nil
        local ok = Ctx.Misc.applyNoSprintPenalty(true)
        H.eq(ok, true, "enable without character succeeds")
        H.truthy(fx.StatsClass.Set ~= fx.origSet, "hook installed")
        fx.StatsClass.Set(fx.charObj.Energy, 10)
        H.eq(fx.charObj.Energy.Value, 10, "unbound stats drain normally")

        fx.gcTables[1] = fx.charObj
        env.advance(1.5)
        fx.StatsClass.Set(fx.charObj.Energy, 5)
        H.eq(fx.charObj.Energy.Value, 10, "drain blocked after bind")
    end,

    -- 6: double enable doesn't stack wrappers.
    function()
        local Ctx, env, fx = makeCtx()
        Ctx.Misc.applyNoSprintPenalty(true)
        local first = fx.StatsClass.Set
        Ctx.Misc.applyNoSprintPenalty(true)
        H.eq(fx.StatsClass.Set, first, "no double wrap")
        fx.StatsClass.Set(fx.charObj.Energy, 1)
        H.eq(fx.charObj.Energy.Value, 100, "still blocks")
    end,

    -- 7: Stats class missing (game update / different place) -- enable
    --    fails gracefully, Set untouched.
    function()
        local Ctx, env, fx = makeCtx()
        fx.fakeFramework.require = function() return nil end
        local ok = Ctx.Misc.applyNoSprintPenalty(true)
        H.eq(ok, false, "enable fails gracefully without Stats class")
        H.eq(fx.StatsClass.Set, fx.origSet, "Set untouched")
    end,
}

H.runTests("no_sprint_penalty", tests)