-- Behavioral tests for modules/world/wallbang.lua and the wallbang path of
-- silent_aim's Fire hook.
--
-- AR2 damage is server-authoritative, so the only real through-cover kill
-- mechanism is the ORIGIN shift: findWallbangOrigin searches for the
-- smallest muzzle offset that regains clear line of sight, and silent_aim
-- re-solves the intercept from there before handing Origin/Direction to
-- Bullets.Fire. The bulletCastLightFilter hook + "Bullets Penetrate"
-- tagging fallback are the local-sim (tracers/hit feedback/LOS) layer.
--
-- Geometry is modeled with an AABB wall set installed as env.raycastHook:
--   scene  camera (0,5,20) looks down -Z; enemy head at (0,6.5,-20);
--          Fire tests shoot from muzzle origin (0,5,10).
--   LOW_WALL  knee-high cover slab at z=0 (y 0..6).
--   ROOM      sealed 10x8x10 room around the enemy (front/back/left/right/
--             roof/floor slabs with 0.5-stud edge overhangs): no shift
--             within any budget regains line of sight.

local H = require("./harness")
local S = require("./support")

-- Wall geometry helpers -------------------------------------------------------

-- walls are { min = {X,Y,Z}, max = {X,Y,Z}, part = instance? }
local function wall(x0, y0, z0, x1, y1, z1, part)
    return {
        min = { X = math.min(x0, x1), Y = math.min(y0, y1), Z = math.min(z0, z1) },
        max = { X = math.max(x0, x1), Y = math.max(y0, y1), Z = math.max(z0, z1) },
        part = part,
    }
end

-- Slab-method segment/AABB intersection. t is in [0,1] over the full
-- direction vector (Roblox raycasts pass the origin->target delta).
local function segAABB(o, d, w)
    local tmin, tmax = 0, 1
    for _, axis in ipairs({ "X", "Y", "Z" }) do
        local ov, dv = o[axis], d[axis]
        local lo, hi = w.min[axis], w.max[axis]
        if dv == 0 then
            if ov < lo or ov > hi then return nil end
        else
            local t1, t2 = (lo - ov) / dv, (hi - ov) / dv
            if t1 > t2 then t1, t2 = t2, t1 end
            if t1 > tmin then tmin = t1 end
            if t2 < tmax then tmax = t2 end
            if tmin > tmax then return nil end
        end
    end
    return tmin
end

local function makeWallHook(walls)
    return function(origin, direction)
        for _, w in ipairs(walls) do
            local t = segAABB(origin, direction, w)
            if t then
                return {
                    Instance = w.part,
                    Position = origin + direction * t,
                    Distance = direction.Magnitude * t,
                }
            end
        end
        return nil
    end
end

local LOW_WALL = { wall(-10, 0, -0.25, 10, 6, 0.25) }
local ROOM = {
    wall(-5.5, -0.5, -15.25, 5.5, 8.5, -14.75),    -- front (faces shooter)
    wall(-5.5, -0.5, -25.25, 5.5, 8.5, -24.75),    -- back
    wall(-5.25, -0.5, -25.25, -4.75, 8.5, -14.75), -- left
    wall(4.75, -0.5, -25.25, 5.25, 8.5, -14.75),   -- right
    wall(-5.5, 7.75, -25.25, 5.5, 8.25, -14.75),   -- roof
    wall(-5.5, -0.25, -25.25, 5.5, 0.25, -14.75),  -- floor
}

-- Context builders -------------------------------------------------------------

local function makeWorldCtx(walls, opts)
    opts = opts or {}
    local env = H.newEnv()
    if walls then env.raycastHook = makeWallHook(walls) end
    local Ctx = S.newCtx(env, { network = false })
    if opts.raycasting ~= false then
        local libs = env.ReplicatedStorage.Client.Libraries
        local raycasting = {
            bulletCastLightFilter = function(part)
                if part and part.Name == "WaterPart" then return true end
                return false
            end,
        }
        env.addModule(libs, "Raycasting", raycasting)
        env.raycastingMock = raycasting
    end
    S.load(Ctx, "modules/world/wallbang.lua")
    return Ctx, env
end

local function makeCombatCtx(walls)
    local env = H.newEnv()
    if walls then env.raycastHook = makeWallHook(walls) end
    local Ctx = S.newCtx(env, { network = false })
    local libs = env.ReplicatedStorage.Client.Libraries
    env.addModule(libs, "Raycasting", {
        bulletCastLightFilter = function() return false end,
    })
    S.load(Ctx, "modules/world/wallbang.lua")
    S.load(Ctx, "modules/combat/silent_aim.lua")
    Ctx.globals.Tracer.Enabled = false

    local enemy = env:addPlayer("Enemy", { userId = 42 })
    local char, root, hum, head = env.spawnCharacter(enemy, {
        position = env.globals.Vector3.new(0, 5, -20),
        fire = false,
    })
    Ctx.State.ESPObjects[enemy] = {
        Character = char, Humanoid = hum, Head = head, Root = root,
    }
    return Ctx, env
end

local function fireOnce(env, Ctx, shotId)
    local V3 = env.globals.Vector3
    env.Modules.bullets.Fire(nil, nil, nil,
        { Name = "AK47", FireConfig = { MuzzleVelocity = 5200 } },
        V3(0, 5, 10), V3(0, 0, -1), shotId)
end

local tests = {
    -- 1: initial status is off.
    function()
        local Ctx, env = makeWorldCtx()
        local st = Ctx.World.getWallbangStatus()
        H.eq(st.enabled, false, "initial disabled")
        H.eq(st.mode, "off", "initial mode off")
        H.eq(st.hooked, false, "initial not hooked")
        H.eq(st.tagged, false, "initial not tagged")
        H.eq(Ctx.globals.Wallbang.Enabled, false, "globals flag off")
    end,

    -- 2: clear line of sight needs no shift.
    function()
        local Ctx, env = makeWorldCtx()
        local V3 = env.globals.Vector3
        local got = Ctx.World.findWallbangOrigin(V3(0, 5, 10), V3(0, 6.5, -20), nil, 16)
        H.eq(got, nil, "clear line returns nil")

        -- a wall that misses the ray entirely is also "clear"
        local Ctx2, env2 = makeWorldCtx({ wall(-10, 0, -0.25, 10, 6, 0.25) })
        local V3b = env2.globals.Vector3
        local got2 = Ctx2.World.findWallbangOrigin(V3b(0, 5, 30), V3b(0, 6.5, 10), nil, 16)
        H.eq(got2, nil, "wall off the ray returns nil")
    end,

    -- 3: blocked line shifts up over low cover (smallest candidate first).
    function()
        local Ctx, env = makeWorldCtx(LOW_WALL)
        local V3 = env.globals.Vector3
        local got = Ctx.World.findWallbangOrigin(V3(0, 5, 10), V3(0, 6.5, -20), nil, 16)
        H.truthy(got ~= nil, "shift found over low wall")
        H.near(got.X, 0, 1e-9, "no x drift")
        H.near(got.Y, 9, 1e-9, "r=4 up candidate (5 + 16/4)")
        H.near(got.Z, 10, 1e-9, "z unchanged")
    end,

    -- 4: sealed room exhausts the whole search and gives up.
    function()
        local Ctx, env = makeWorldCtx(ROOM)
        local V3 = env.globals.Vector3
        local got = Ctx.World.findWallbangOrigin(V3(0, 5, 10), V3(0, 6.5, -20), nil, 16)
        H.eq(got, nil, "sealed room: no shift within maxShift")
    end,

    -- 5: maxShift scales the search: the budget picks which radius step
    -- finds the first clear candidate; nil coerces to the 16 default, 0
    -- clamps to the 2-stud floor, and strings are tonumbered.
    -- (A thin wall can never be "unclearable" -- the ring search legally
    -- steps around/over it -- so the no-shift-within-budget case is the
    -- sealed ROOM above.)
    function()
        local Ctx, env = makeWorldCtx(LOW_WALL)
        local V3 = env.globals.Vector3
        local o, a = V3(0, 5, 10), V3(0, 6.5, -20)

        local got4 = Ctx.World.findWallbangOrigin(o, a, nil, 4)
        H.truthy(got4 ~= nil, "budget 4 finds a shift")
        H.near(got4.Y, 6, 1e-9, "budget 4 -> r=1 up candidate")

        local defaulted = Ctx.World.findWallbangOrigin(o, a, nil, nil)
        H.truthy(defaulted ~= nil, "nil budget falls back to 16")
        H.near(defaulted.Y, 9, 1e-9, "default 16 -> r=4 up candidate")

        local floored = Ctx.World.findWallbangOrigin(o, a, nil, 0)
        H.truthy(floored ~= nil, "0 clamps to the 2-stud floor")
        H.near(floored.Y, 6, 1e-9, "floor 2 -> r=1 up candidate (r=0.5 stays blocked)")

        local got8 = Ctx.World.findWallbangOrigin(o, a, nil, "8")
        H.truthy(got8 ~= nil, "string budget is coerced")
        H.near(got8.Y, 7, 1e-9, "budget 8 -> r=2 up candidate")
    end,

    -- 6: filter hook installs, wrapper ignores world geometry but protects
    -- characters, passes original ignores through, restores on off, and
    -- never stacks.
    function()
        local Ctx, env = makeWorldCtx()
        local filter = env.raycastingMock.bulletCastLightFilter
        Ctx.World.setWallbang(true)
        H.eq(Ctx.globals.Wallbang.Enabled, true, "enabled flag set")
        local st = Ctx.World.getWallbangStatus()
        H.eq(st.mode, "hook", "hook mode")
        H.eq(st.hooked, true, "hooked")
        H.truthy(env.hooks[filter] ~= nil, "hook recorded on filter")

        local wrapper = env.hooks[filter].replacement
        H.eq(wrapper(env.newInstance("Part", { Name = "Wall" }, env.Workspace), false),
            true, "world geometry ignored while on")
        H.eq(wrapper(env.LocalPlayer.Character.Head, false),
            false, "character parts stay hittable")
        H.eq(wrapper(env.newInstance("Part", { Name = "WaterPart" }, env.Workspace), true),
            true, "original ignores pass through")

        -- enabling again must not stack a second wrapper
        local first = env.hooks[filter].replacement
        Ctx.World.setWallbang(true)
        H.eq(env.hooks[filter].replacement, first, "no double hook")

        Ctx.World.setWallbang(false)
        H.eq(Ctx.globals.Wallbang.Enabled, false, "disabled flag")
        H.eq(env.hooks[filter], nil, "hook restored")
        local st2 = Ctx.World.getWallbangStatus()
        H.eq(st2.mode, "off", "mode off after restore")
        H.eq(st2.hooked, false, "not hooked after restore")
    end,

    -- 7: a foreign hook on the filter makes setWallbang fall back to tagging
    -- and leave the foreign hook alone.
    function()
        local Ctx, env = makeWorldCtx()
        local filter = env.raycastingMock.bulletCastLightFilter
        env.hookfunction(filter, function() return false end)
        env.newInstance("Part", { Name = "Prop" }, env.Workspace)

        Ctx.World.setWallbang(true)
        local st = Ctx.World.getWallbangStatus()
        H.eq(st.mode, "tags", "pre-hooked filter falls back to tagging")
        H.eq(st.hooked, false, "no new hook installed")
        H.truthy(env.hooks[filter] ~= nil, "foreign hook survives")

        Ctx.World.setWallbang(false)
        H.eq(Ctx.World.getWallbangStatus().mode, "off", "off after cleanup")
        H.truthy(env.hooks[filter] ~= nil, "foreign hook untouched after off")
    end,

    -- 8: tagging fallback without hookfunction: existing parts, new parts via
    -- DescendantAdded, character parts untouched, humanoid arrival strips its
    -- model's tags, off/cleanup untag everything.
    function()
        local Ctx, env = makeWorldCtx(nil, { raycasting = false })
        env.globals.hookfunction = nil
        local prop = env.newInstance("Part", { Name = "Prop" }, env.Workspace)
        local head = env.LocalPlayer.Character.Head

        Ctx.World.setWallbang(true)
        local st = Ctx.World.getWallbangStatus()
        H.eq(st.mode, "tags", "tagging fallback without hookfunction")
        H.eq(st.tagged, true, "parts tagged")
        H.eq(env.CollectionService:HasTag(prop, "Bullets Penetrate"), true, "prop tagged")
        H.eq(env.CollectionService:HasTag(head, "Bullets Penetrate"), false, "character parts untouched")

        local fresh = env.newInstance("Part", { Name = "Fresh" }, env.Workspace)
        H.eq(env.CollectionService:HasTag(fresh, "Bullets Penetrate"), true, "descendant part tagged")

        local npcModel = env.makeModel("NPC", env.Workspace)
        local npcPart = env.newInstance("Part", { Name = "NpcPart" }, npcModel)
        local humanoid = env.newInstance("Humanoid", { Name = "Humanoid" }, npcModel)
        H.eq(env.CollectionService:HasTag(npcPart, "Bullets Penetrate"), false,
            "humanoid arrival untagged its model")

        Ctx.World.setWallbang(false)
        H.eq(env.CollectionService:HasTag(prop, "Bullets Penetrate"), false, "prop untagged on off")
        H.eq(env.CollectionService:HasTag(fresh, "Bullets Penetrate"), false, "fresh untagged on off")
        H.eq(next(Ctx.State.wallbangTagged), nil, "tag bookkeeping cleared")

        -- cleanup works from tag mode too
        Ctx.World.setWallbang(true)
        H.eq(env.CollectionService:HasTag(prop, "Bullets Penetrate"), true, "re-tagged on re-enable")
        Ctx.World.cleanupWallbang()
        H.eq(env.CollectionService:HasTag(prop, "Bullets Penetrate"), false, "cleanup untags")
        H.eq(Ctx.World.getWallbangStatus().enabled, false, "cleanup disables")
    end,

    -- 9: both features off -> Fire is a passthrough.
    function()
        local Ctx, env = makeCombatCtx(nil)
        local V3 = env.globals.Vector3
        local origin, dir = V3(0, 5, 10), V3(0, 0, -1)
        env.Modules.bullets.Fire(nil, nil, nil,
            { Name = "AK47", FireConfig = { MuzzleVelocity = 5200 } },
            origin, dir, 7)
        H.eq(#env.fireLog, 1, "one shot logged")
        H.eq(env.fireLog[1].origin, origin, "origin passthrough")
        H.eq(env.fireLog[1].direction, dir, "direction passthrough")
        H.eq(env.fireLog[1].shotId, 7, "shotId passthrough")
    end,

    -- 10: wallbang on, target visible -> origin untouched, shot re-aimed at
    -- the head (drop-compensated).
    function()
        local Ctx, env = makeCombatCtx(nil)
        local V3 = env.globals.Vector3
        Ctx.World.setWallbang(true)
        local origin = V3(0, 5, 10)
        fireOnce(env, Ctx, 7)
        local shot = env.fireLog[1]
        H.near(shot.origin.X, 0, 1e-9, "origin x")
        H.near(shot.origin.Y, 5, 1e-9, "visible: origin height unchanged")
        H.near(shot.origin.Z, 10, 1e-9, "origin z")
        local want = (V3(0, 6.5, -20) - origin).Unit
        H.near(shot.direction.X, want.X, 1e-3, "dir x at target")
        H.near(shot.direction.Y, want.Y, 1e-3, "dir y at target (drop)")
        H.near(shot.direction.Z, want.Z, 1e-3, "dir z at target")
    end,

    -- 11: wallbang on, target behind low cover -> origin shifts over the
    -- wall, the fired ray clears the cover and still points at the head.
    -- Also proves State.wallbangShift feeds the search radius.
    function()
        local Ctx, env = makeCombatCtx(LOW_WALL)
        Ctx.World.setWallbang(true)
        fireOnce(env, Ctx, 7)
        local shot = env.fireLog[1]
        H.near(shot.origin.Y, 9, 1e-9, "origin lifted over the 6-stud wall")
        H.near(shot.origin.X, 0, 1e-9, "origin x")
        H.near(shot.origin.Z, 10, 1e-9, "origin z")

        -- the fired ray must actually pass above the wall at z=0
        local tWall = (0 - shot.origin.Z) / shot.direction.Z
        local yAtWall = shot.origin.Y + shot.direction.Y * tWall
        H.truthy(yAtWall > 6, "fired ray clears the wall (y=" .. tostring(yAtWall) .. ")")

        local V3 = env.globals.Vector3
        local want = (V3(0, 6.5, -20) - shot.origin).Unit
        H.near(shot.direction.X, want.X, 1e-3, "dir x at target")
        H.near(shot.direction.Z, want.Z, 1e-3, "dir z at target")

        -- smaller wallbangShift -> smaller first clear candidate
        Ctx.State.wallbangShift = 4
        env.fireLog = {}
        fireOnce(env, Ctx, 8)
        H.near(env.fireLog[1].origin.Y, 6, 1e-9, "shift=4 lifts origin only 1 stud")
    end,

    -- 12: wallbang on, target sealed in a room -> no shift exists, origin
    -- stays put but the shot is still re-aimed (through-wall shot).
    function()
        local Ctx, env = makeCombatCtx(ROOM)
        Ctx.World.setWallbang(true)
        fireOnce(env, Ctx, 7)
        local shot = env.fireLog[1]
        H.eq(shot.origin, env.globals.Vector3.new(0, 5, 10), "no shift: origin untouched")
        local want = (env.globals.Vector3.new(0, 6.5, -20)
            - env.globals.Vector3.new(0, 5, 10)).Unit
        H.near(shot.direction.Y, want.Y, 1e-3, "still aims at the target")
        H.near(shot.direction.Z, want.Z, 1e-3, "dir z at target")
    end,

    -- 13: VisibleCheck gate: hidden target is ignored while wallbang is off
    -- (silent aim on), and engaged once wallbang turns the gate off.
    function()
        local Ctx, env = makeCombatCtx(LOW_WALL)
        local V3 = env.globals.Vector3
        Ctx.globals.SilentAim.Enabled = true
        Ctx.globals.SilentAim.VisibleCheck = true

        fireOnce(env, Ctx, 7)
        H.eq(#env.fireLog, 1, "shot logged")
        H.eq(env.fireLog[1].direction, V3(0, 0, -1), "hidden target ignored while wallbang off")

        Ctx.World.setWallbang(true)
        fireOnce(env, Ctx, 8)
        H.eq(#env.fireLog, 2, "second shot logged")
        H.near(env.fireLog[2].origin.Y, 9, 1e-9, "hidden target engaged under wallbang")
    end,
}

H.runTests("wallbang", tests)