-- Behavioral tests for modules/world/wallbang.lua.
--
-- Regression suite for the melee bug: AR2 zombies have no Humanoid, so the
-- old Humanoid-only guard let Magic Bullet tagging "Bullets Penetrate" onto
-- zombie parts; the game's bulletCastLightFilter then ignores those parts and
-- melee hit detection (a client-side BulletCastLight raycast) can never hit a
-- zombie. The fix skips everything under the game's own entity folders
-- (Workspace.Characters / .Zombies / .Corpses / .Vehicles), which is the same
-- taxonomy the game's Raycasting library uses.

local H = require("./harness")
local S = require("./support")

local TAG = "Bullets Penetrate"

local function makeCtx(setup)
    local env = H.newEnv()
    if setup then setup(env) end
    local Ctx = S.newCtx(env, { network = false })
    S.load(Ctx, "modules/world/wallbang.lua")
    return Ctx, env
end

-- A model under an entity folder with no Humanoid at all -- the exact shape of
-- an AR2 zombie.
local function makeZombie(env, name, parent)
    local model = env:makeModel(name or "Zombie", parent or env.Workspace.Zombies)
    local head = env:makePart("Head", nil, model)
    local torso = env:makePart("Torso", nil, model)
    local leg = env:makePart("Leg", nil, model)
    return model, head, torso, leg
end

local tests = {
    -- 1: world parts get tagged and recorded; Humanoid character parts stay clean.
    function()
        local Ctx, env = makeCtx()
        local State = Ctx.State
        env:makePart("Wall", nil, env.Workspace)
        env:makePart("Rock", nil, env.Workspace)
        local char, root, hum, head = env.spawnCharacter(env:addPlayer("Alice"))

        Ctx.World.startWallbangTagging()

        local wall = env.Workspace:FindFirstChild("Wall")
        local rock = env.Workspace:FindFirstChild("Rock")
        H.truthy(env.services.CollectionService:HasTag(wall, TAG), "world wall tagged")
        H.truthy(env.services.CollectionService:HasTag(rock, TAG), "world rock tagged")
        H.eq(State.wallbangTagged[wall], true, "wall recorded in bookkeeping")
        H.eq(State.wallbangTagged[rock], true, "rock recorded in bookkeeping")
        H.truthy(not env.services.CollectionService:HasTag(root, TAG), "character root NOT tagged")
        H.truthy(not env.services.CollectionService:HasTag(head, TAG), "character head NOT tagged")
        H.eq(State.wallbangTagged[root], nil, "character root not recorded")
    end,

    -- 2: THE regression test -- a Humanoid-less zombie under "Zombies" is never
    -- tagged, so the game's melee BulletCastLight can still hit it.
    function()
        local Ctx, env = makeCtx()
        local State = Ctx.State
        local zfolder = env:makeModel("Zombies", env.Workspace)
        local model, head, torso, leg = makeZombie(env, "Walker", zfolder)

        Ctx.World.startWallbangTagging()

        H.truthy(not env.services.CollectionService:HasTag(head, TAG), "zombie head NOT tagged")
        H.truthy(not env.services.CollectionService:HasTag(torso, TAG), "zombie torso NOT tagged")
        H.truthy(not env.services.CollectionService:HasTag(leg, TAG), "zombie leg NOT tagged")
        H.eq(State.wallbangTagged[head], nil, "zombie head not recorded")
        H.eq(State.wallbangTagged[torso], nil, "zombie torso not recorded")
        H.eq(State.wallbangTagged[leg], nil, "zombie leg not recorded")
    end,

    -- 3: parts under Characters / Corpses / Vehicles folders are never tagged.
    function()
        local Ctx, env = makeCtx()
        local State = Ctx.State
        local corpses = env:makeModel("Corpses", env.Workspace)
        local vehicles = env:makeModel("Vehicles", env.Workspace)
        local corpse = env:makePart("CorpsePart", nil, corpses)
        local vehicle = env:makePart("VehiclePart", nil, vehicles)
        local char = env.CharactersFolder
        local charPart = env:makePart("StrayCharPart", nil, char)

        Ctx.World.startWallbangTagging()

        H.truthy(not env.services.CollectionService:HasTag(corpse, TAG), "corpse part NOT tagged")
        H.truthy(not env.services.CollectionService:HasTag(vehicle, TAG), "vehicle part NOT tagged")
        H.truthy(not env.services.CollectionService:HasTag(charPart, TAG), "Characters-folder part NOT tagged")
        H.eq(State.wallbangTagged[corpse], nil, "corpse not recorded")
        H.eq(State.wallbangTagged[vehicle], nil, "vehicle not recorded")
    end,

    -- 4: parts added after start -- world part tagged via DescendantAdded,
    -- zombie part skipped even though it arrives later.
    function()
        local Ctx, env = makeCtx()
        local State = Ctx.State
        Ctx.World.startWallbangTagging()

        local lateWall = env:makePart("LateWall", nil, env.Workspace)
        env.advance(0)

        local zfolder = env:makeModel("Zombies", env.Workspace)
        local model, head, _, _ = makeZombie(env, "LateWalker", zfolder)

        H.truthy(env.services.CollectionService:HasTag(lateWall, TAG), "late world part tagged")
        H.eq(State.wallbangTagged[lateWall], true, "late world part recorded")
        H.truthy(not env.services.CollectionService:HasTag(head, TAG), "late zombie part NOT tagged")
        H.eq(State.wallbangTagged[head], nil, "late zombie part not recorded")
    end,

    -- 5: a Humanoid arriving on a previously-tagged model un-tags only OUR tags
    -- (game-applied tags stay) and clears the bookkeeping entries.
    function()
        local Ctx, env = makeCtx()
        local State = Ctx.State
        -- A model directly under workspace with NO Humanoid: gets tagged.
        local rig = env:makeModel("Rig", env.Workspace)
        local p1 = env:makePart("P1", nil, rig)
        local p2 = env:makePart("P2", nil, rig)
        -- The game's own tag on a cosmetic part we never touched.
        local cosmetic = env:makePart("Hair", nil, rig)
        env.services.CollectionService:AddTag(cosmetic, TAG)

        Ctx.World.startWallbangTagging()

        H.truthy(env.services.CollectionService:HasTag(p1, TAG), "rig part tagged pre-humanoid")
        H.eq(State.wallbangTagged[p1], true, "rig part recorded pre-humanoid")
        H.truthy(env.services.CollectionService:HasTag(cosmetic, TAG), "game cosmetic tag present")

        -- A Humanoid lands on the rig (respawn / character spawn path).
        local humanoid = env.newInstance("Humanoid", { Name = "Humanoid" }, rig)

        H.truthy(not env.services.CollectionService:HasTag(p1, TAG), "rig part un-tagged after Humanoid")
        H.truthy(not env.services.CollectionService:HasTag(p2, TAG), "rig second part un-tagged after Humanoid")
        H.eq(State.wallbangTagged[p1], nil, "bookkeeping cleared for p1")
        H.eq(State.wallbangTagged[p2], nil, "bookkeeping cleared for p2")
        H.truthy(env.services.CollectionService:HasTag(cosmetic, TAG), "game cosmetic tag PRESERVED")
    end,

    -- 6: stopWallbangTagging un-tags only what we tagged, clears bookkeeping,
    -- disconnects, and later parts are no longer tagged.
    function()
        local Ctx, env = makeCtx()
        local State = Ctx.State
        local wall = env:makePart("Wall", nil, env.Workspace)
        local cosmetic = env:makePart("Cosmetic", nil, env.Workspace)
        env.services.CollectionService:AddTag(cosmetic, TAG) -- game's own

        Ctx.World.startWallbangTagging()
        H.truthy(env.services.CollectionService:HasTag(wall, TAG), "wall tagged while running")

        Ctx.World.stopWallbangTagging()

        H.truthy(not env.services.CollectionService:HasTag(wall, TAG), "wall un-tagged on stop")
        H.eq(State.wallbangTagged[wall], nil, "bookkeeping cleared on stop")
        H.eq(State.wallbangTagConn, nil, "connection dropped on stop")
        H.truthy(env.services.CollectionService:HasTag(cosmetic, TAG), "game cosmetic tag untouched on stop")

        -- After stop, new parts are not tagged.
        local late = env:makePart("Late", nil, env.Workspace)
        env.advance(0)
        H.truthy(not env.services.CollectionService:HasTag(late, TAG), "late part not tagged after stop")
        H.eq(State.wallbangTagged[late], nil, "late part not recorded after stop")
    end,

    -- 7: startWallbangTagging is idempotent -- a second start does not re-tag
    -- or double-connect.
    function()
        local Ctx, env = makeCtx()
        local State = Ctx.State
        local wall = env:makePart("Wall", nil, env.Workspace)
        Ctx.World.startWallbangTagging()
        local conn = State.wallbangTagConn
        Ctx.World.startWallbangTagging() -- second call: no-op
        H.eq(State.wallbangTagConn, conn, "connection unchanged on double start")
        H.eq(State.wallbangTagged[wall], true, "still recorded once")
    end,

    -- 8: a Humanoid-less model under "Characters" is still protected (folder
    -- guard, not Humanoid guard) -- the player's own corpse/ragdoll case.
    function()
        local Ctx, env = makeCtx()
        local State = Ctx.State
        local folder = env.CharactersFolder
        local ragdoll = env:makeModel("Ragdoll", folder)
        local part = env:makePart("Limb", nil, ragdoll)

        Ctx.World.startWallbangTagging()

        H.truthy(not env.services.CollectionService:HasTag(part, TAG), "Characters-folder ragdoll part NOT tagged")
        H.eq(State.wallbangTagged[part], nil, "ragdoll part not recorded")
    end,
}

H.runTests("wallbang_tagging", tests)