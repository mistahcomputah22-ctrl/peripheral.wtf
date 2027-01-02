-- Behavioral tests for modules/combat/melee.lua.
--
-- 1. Backshot: the Network.Send wrapper must forward the REWRITTEN RayOrigin
--    (args[3] = Position - RayDirection.Unit * dist), not the original packet
--    arguments -- previously the wrapper rebuilt the packet from the raw
--    varargs, so the backshot origin never reached the server.
-- 2. Zombie farm: applyZombieFarm(true) must start the Begin/End pulse against
--    the nearest zombie; (false) must stop it (previously it only ever called
--    stopFarm, so "Auto-Swing" did nothing).

local H = require("./harness")
local S = require("./support")

local function loadMelee(env)
    local Ctx = S.newCtx(env, { reflection = false })
    Ctx.Misc = Ctx.Misc or {}
    Ctx.Misc.getPlayerChar = function()
        return env.LocalPlayer.Character
    end
    S.load(Ctx, "modules/combat/melee.lua")
    return Ctx, env
end

local function spawnZombie(env)
    local zombies = env.Workspace:FindFirstChild("Zombies")
    if not zombies then
        zombies = env.newInstance("Folder", { Name = "Zombies" }, env.Workspace)
    end
    local model = env.newInstance("Model", { Name = "Walker" }, zombies)
    local root = env.newInstance("Part", {
        Name = "HumanoidRootPart",
        Position = env.Vector3.new(6, 0, 0),
    }, model)
    return model, root
end

-- Mocks the player class wrapper used by useItemAction, logging each action.
-- melee.lua resolves it via ReplicatedStorage.Client.Classes.Players, so the
-- mock module path must exist on the fake ReplicatedStorage tree.
local function useItemMock(env, char)
    local calls = {}
    -- pc.Character.Actions indexes the mock Instance, so raw-set Actions on it.
    rawset(char, "Actions", {
        UseItem = function(_, state)
            calls[#calls + 1] = state
        end,
    })
    local pc = { Character = char }
    env.playerClass = pc
    local client = env.ReplicatedStorage:FindFirstChild("Client")
    if not client then
        client = env.newInstance("Folder", { Name = "Client" }, env.ReplicatedStorage)
    end
    local classes = client:FindFirstChild("Classes")
    if not classes then
        classes = env.newInstance("Folder", { Name = "Classes" }, client)
    end
    local playersMod = env.newInstance("ModuleScript", { Name = "Players" }, classes)
    rawset(playersMod, "__mockReturnSet", true)
    rawset(playersMod, "__mockReturn", { get = function() return env.playerClass end })
    return calls
end

local tests = {
    function()
        -- Backshot: modified RayOrigin reaches the server.
        local env = H.newEnv()
        local Ctx = loadMelee(env)
        local Melee = Ctx.Melee
        env.globals.MeleeBackshotDist = 8
        Ctx.Melee.applyBackshot(true)
        H.eq(Ctx.globals.MeleeBackshot, true, "backshot enabled flag set")

        local origin = env.Vector3.new(0, 0, 0)
        local dir = env.Vector3.new(0, 0, 1)
        local position = env.Vector3.new(10, 0, 10)
        Ctx.Network:Send("Melee Hit Register", "wpn1", "atk1", origin, dir, position)

        H.eq(#env.networkLog, 1, "exactly one send logged")
        local entry = env.networkLog[1]
        H.eq(entry.kind, "Send", "send log kind")
        -- args: WeaponId, AttackId, RayOrigin, RayDirection, Position (name logged separately)
        local args = entry.args
        H.eq(args[1], "wpn1", "weapon id forwarded")
        H.eq(args[2], "atk1", "attack id forwarded")
        H.eq(args[4], dir, "direction untouched")
        H.eq(args[5], position, "position untouched")
        local newOrigin = args[3]
        H.eq(newOrigin.X, 10, "rayorigin x rewritten behind target")
        H.eq(newOrigin.Y, 0, "rayorigin y untouched")
        H.eq(newOrigin.Z, 2, "rayorigin z rewritten behind target (10 - 8)")
    end,

    function()
        -- Backshot off: packet forwarded unchanged.
        local env = H.newEnv()
        local Ctx = loadMelee(env)
        Ctx.Melee.applyBackshot(false)

        local origin = env.Vector3.new(0, 0, 0)
        local dir = env.Vector3.new(0, 0, 1)
        local position = env.Vector3.new(10, 0, 10)
        Ctx.Network:Send("Melee Hit Register", "wpn1", "atk1", origin, dir, position)

        H.eq(#env.networkLog, 1, "exactly one send logged")
        local args = env.networkLog[1].args
        H.eq(args[3], origin, "rayorigin unchanged when backshot disabled")
    end,

    function()
        -- Non-melee packet: untouched, no rewrite attempted.
        local env = H.newEnv()
        local Ctx = loadMelee(env)
        Ctx.Melee.applyBackshot(true)

        Ctx.Network:Send("Character State Report", "Walking", 0)
        H.eq(#env.networkLog, 1, "non-melee send logged")
        local args = env.networkLog[1].args
        H.eq(args[1], "Walking", "state report forwarded unchanged")
    end,

    function()
        -- Zombie farm: enabling starts the Begin/End pulse; disabling stops it.
        local env = H.newEnv()
        local player, char, root, hum, head = S.newPlayer(env, "Tester")
        local calls = useItemMock(env, char)
        rawset(char, "EquippedItem", { FireConfig = nil })
        local Ctx = loadMelee(env)
        local Melee = Ctx.Melee
        spawnZombie(env)
        env.globals.ZombieFarm = { Enabled = true, Range = 12, Interval = 0.6 }

        Melee.applyZombieFarm(true, 12, 0.4)

        -- First heartbeat after enable swings immediately (nextSwingAt starts 0).
        env.advance(0.5)
        env.RunService.Heartbeat:Fire()
        env.advance(0.1)
        H.truthy(S.contains(calls, "Begin"), "farm begins swinging on enable")

        -- The 0.08s delayed End pulse fires.
        env.advance(0.2)
        H.truthy(S.contains(calls, "End"), "farm pulse ends the swing")

        -- Next swing is due at t = 0.5 + 0.4 = 0.9; at t = 1.0 it swings again.
        env.advance(0.3)
        env.RunService.Heartbeat:Fire()
        env.advance(0.1)
        H.eq(S.count(calls, "Begin"), 2, "farm swings again after interval")

        -- Disabling stops the farm: no more swings.
        local before = #calls
        Melee.applyZombieFarm(false)
        env.advance(0.5)
        env.RunService.Heartbeat:Fire()
        env.advance(0.1)
        H.eq(#calls, before, "no swings after farm disabled")
    end,
}

local passed = 0
for i, test in ipairs(tests) do
    local ok, err = pcall(test)
    if ok then
        passed += 1
        print("[melee_backshot] test " .. i .. " passed")
    else
        print("[melee_backshot] test " .. i .. " FAILED: " .. tostring(err))
    end
end
print("[melee_backshot] " .. passed .. "/" .. #tests .. " passed")
if passed ~= #tests then os.exit(1) end
