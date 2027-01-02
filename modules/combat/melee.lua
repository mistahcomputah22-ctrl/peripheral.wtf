--!optimize 2
--!nocheck

-- AR2 Melee modifications: backshot, zombie health and zombie farm.
--
-- Backshot: intercepts the "Melee Hit Register" network packet and rewrites
-- RayOrigin so the hit always registers from behind the target, making every
-- melee swing count as a backstab.
--
-- Zombie health: pins zombie health to a configured value (default 100) by
-- scanning Workspace.Zombies and continuously re-applying it every second so
-- the game cannot reset it back down.
--
-- Zombie farm: auto-swings the equipped melee at the nearest zombie in
-- range, yaw-facing it first (melee hit detection is a client-side
-- BulletCastLight raycast, so facing matters).

return function(Ctx)
    local Services    = Ctx.Services
    local Workspace   = Services.Workspace
    local LocalPlayer = Services.LocalPlayer
    local ReplicatedStorage = Services.ReplicatedStorage
    local RunService  = Services.RunService
    local State       = Ctx.State
    local globals     = Ctx.globals
    local Network     = Ctx.Network
    local V3          = Ctx.Math.V3
    local CFrame      = Ctx.Math.CFrame

    local Melee = {}
    Ctx.Melee = Melee

    local meleeState = {
        sendOriginal   = nil,
        sendHooked     = false,
        zombieConn     = nil,
        zombiePinConn  = nil,
        zombieHealth   = 100,
    }

    -- Value-object names scanned per zombie; hoisted so the pin loop does
    -- not allocate a fresh list on every call.
    local ZOMBIE_HEALTH_FIELDS = { "Health", "MaxHealth", "HP", "ZombieHealth", "ZombieHP" }

    -- ------------------------------------------------------------------
    -- Zombie health pinning
    -- ------------------------------------------------------------------
    local function setZombieHealth(instance, value)
        if not instance or not instance.Parent then return end

        -- Humanoid (some zombies might carry one)
        local humanoid = instance:FindFirstChildOfClass("Humanoid")
        if humanoid then
            pcall(function() humanoid.MaxHealth = value end)
            pcall(function() humanoid.Health = value end)
        end

        -- Value objects (Health, MaxHealth, HP, etc.)
        for _, name in ipairs(ZOMBIE_HEALTH_FIELDS) do
            local v = instance:FindFirstChild(name, true)
            if v and v:IsA("ValueBase") then
                pcall(function() v.Value = value end)
            end
        end

        -- Attributes
        local ok, attrs = pcall(function() return instance:GetAttributes() end)
        if ok and type(attrs) == "table" then
            for k, _ in pairs(attrs) do
                local kl = k:lower()
                if kl:find("health") or kl:find("hp") then
                    pcall(function() instance:SetAttribute(k, value) end)
                end
            end
        end
    end

    local function pinAllZombies(value)
        -- Zombies always live in Workspace.Zombies (AR2's own resource lookup
        -- is "Workspace.Zombies"), so scanning that folder covers every case
        -- without walking the entire map's descendants every tick.
        local zombies = Workspace:FindFirstChild("Zombies")
        if not zombies then return end
        -- Zombies are direct children of Workspace.Zombies, so one pass over
        -- direct children pins every zombie model instead of walking every
        -- nested part/mesh of every zombie every second.
        for _, d in ipairs(zombies:GetChildren()) do
            if d:IsA("Model") then
                setZombieHealth(d, value)
            end
        end
    end

    local function pinZombieHealth(enabled)
        if not enabled then
            if meleeState.zombieConn then
                meleeState.zombieConn:Disconnect()
                meleeState.zombieConn = nil
            end
            if meleeState.zombiePinConn then
                meleeState.zombiePinConn:Disconnect()
                meleeState.zombiePinConn = nil
            end
            return
        end

        pinAllZombies(meleeState.zombieHealth)

        -- Watch for new zombies. Prefer a Zombies-folder listener (cheap,
        -- pre-filtered); the workspace-wide listener only runs while the
        -- folder does not exist yet, purely to bootstrap it.
        if meleeState.zombieConn then
            meleeState.zombieConn:Disconnect()
            meleeState.zombieConn = nil
        end
        local zombies = Workspace:FindFirstChild("Zombies")
        if zombies then
            meleeState.zombieConn = zombies.DescendantAdded:Connect(function(d)
                if d:IsA("Model") then
                    task.defer(function()
                        setZombieHealth(d, meleeState.zombieHealth)
                    end)
                end
            end)
        else
            meleeState.zombieConn = Workspace.ChildAdded:Connect(function(child)
                if child.Name == "Zombies" then
                    task.defer(function()
                        if meleeState.zombieConn then
                            meleeState.zombieConn:Disconnect()
                        end
                        pinZombieHealth(true)
                    end)
                end
            end)
        end

        -- Continuous re-pin: the game resets zombie health, so re-apply once
        -- per second to keep it pinned at the target value.
        if meleeState.zombiePinConn then
            meleeState.zombiePinConn:Disconnect()
            meleeState.zombiePinConn = nil
        end
        local lastPin = 0
        meleeState.zombiePinConn = RunService.Heartbeat:Connect(function()
            local now = tick()
            if now - lastPin >= 1 then
                lastPin = now
                pinAllZombies(meleeState.zombieHealth)
            end
        end)
    end

    -- ------------------------------------------------------------------
    -- Melee backshot: hook Network.Send to rewrite "Melee Hit Register"
    -- ------------------------------------------------------------------
    -- Melee backshot layer: rewrites RayOrigin on "Melee Hit Register" packets
    -- so the hit registers from behind the target. Registered with the central
    -- Network.Send hook manager in core/network.lua so it stacks with the
    -- NoFallDamage and library layers instead of overwriting them.
    local function meleeSendLayer(prevSend, name, ...)
        local lname = type(name) == "string" and name:lower() or ""
        if lname:find("melee", 1, true) and lname:find("hit", 1, true) then
            -- Packet shape: WeaponId, AttackId, RayOrigin, RayDirection, Position
            local sendArgs = { ... }
            if #sendArgs >= 5 then
                local position = sendArgs[5]
                local rayDirection = sendArgs[4]
                if typeof(position) == "Vector3" then
                    -- Rework: rewrite RayOrigin behind the hit position so
                    -- the server registers the hit as coming from the
                    -- target's back. Distance is configurable via
                    -- globals.MeleeBackshotDist (default 8 studs).
                    local dist = type(globals.MeleeBackshotDist) == "number"
                        and globals.MeleeBackshotDist or 8
                    if typeof(rayDirection) == "Vector3" and rayDirection.Magnitude > 0 then
                        sendArgs[3] = position - rayDirection.Unit * dist
                    end
                end
            end
            -- NOTE: sendArgs (not the raw varargs) is forwarded so the
            -- RayOrigin rewrite above actually reaches the server.
            return prevSend(name, table.unpack(sendArgs))
        end
        return prevSend(name, ...)
    end

    local function hookMeleeSend(enabled)
        if not enabled then
            if meleeState.sendHooked then
                local network = Ctx.Network
                if network and type(network.RemoveSendLayer) == "function" then
                    network.RemoveSendLayer("melee")
                end
                meleeState.sendHooked = false
            end
            return
        end

        if meleeState.sendHooked then return end

        local network = Ctx.Network
        if not network or type(network.AddSendLayer) ~= "function" then
            warn("[peripheral.wtf] Melee backshot: Network hook manager unavailable")
            return
        end

        network.AddSendLayer("melee", meleeSendLayer)
        meleeState.sendHooked = true
        print("[peripheral.wtf] Melee backshot: registered Network.Send layer")
    end

    -- ------------------------------------------------------------------
    -- Zombie farm: auto-swing the equipped melee at the nearest zombie.
    -- AR2's melee hit detection is a client-side BulletCastLight raycast
    -- (see modules/world/wallbang.lua), so each swing yaw-faces the target
    -- first so the cast actually connects. Only swings while a non-firearm
    -- is equipped (firearms carry FireConfig; melee items don't), so
    -- leaving a gun equipped just does nothing instead of spraying ammo.
    -- ------------------------------------------------------------------
    local farmConn = nil
    local nextSwingAt = 0

    local function getPlayerClass()
        local ok, pc = pcall(function()
            return Ctx.Require(ReplicatedStorage.Client.Classes.Players).get()
        end)
        if ok and pc then return pc end
        return nil
    end

    local function useItemAction(state)
        local pc = getPlayerClass()
        if not pc or not pc.Character then return end
        local actions = pc.Character.Actions
        if actions and type(actions.UseItem) == "function" then
            pcall(actions.UseItem, pc.Character, state)
        end
    end

    local function equippedIsMelee()
        local pc = getPlayerClass()
        if not pc or not pc.Character then return false end
        local ok, item = pcall(function() return pc.Character.EquippedItem end)
        if not ok or type(item) ~= "table" then return false end
        local ok2, inner = pcall(function() return item.__item or item end)
        if not ok2 or type(inner) ~= "table" then return false end
        return inner.FireConfig == nil
    end

    local function stopFarm()
        if farmConn then
            farmConn:Disconnect()
            farmConn = nil
        end
        -- Do NOT clear meleeState.farmSwinging or fire End here. The current
        -- swing's 0.08s-delayed closure owns the Begin/End pairing: it checks
        -- farmSwinging at run time and fires End exactly once. Clearing it first
        -- (or firing End synchronously) would either make the delayed closure
        -- skip End and leave the melee action stuck in Begin state, or double-End.
    end

    local function startFarm()
        if farmConn then return end
        farmConn = RunService.Heartbeat:Connect(function()
            if not globals.ZombieFarm.Enabled then return end

            local now = tick()
            if now < nextSwingAt then return end

            local char = LocalPlayer.Character
            local hrp  = char and char:FindFirstChild("HumanoidRootPart")
            local hum  = char and char:FindFirstChildOfClass("Humanoid")
            if not hrp or not hum or hum.Health <= 0 or hum.SeatPart then return end
            if not equippedIsMelee() then return end

            local zombies = Workspace:FindFirstChild("Zombies")
            if not zombies then return end

            local pos   = hrp.Position
            local range = globals.ZombieFarm.Range or 9
            local best, bestDist = nil, range
            for _, z in ipairs(zombies:GetChildren()) do
                local root = z and z:FindFirstChild("HumanoidRootPart")
                if root then
                    local d = (root.Position - pos).Magnitude
                    if d <= bestDist then
                        bestDist = d
                        best = root
                    end
                end
            end
            if not best then return end

            -- Begin/End pulse, same cadence pattern as the semi-auto
            -- triggerbot.
            meleeState.farmSwinging = true
            useItemAction("Begin")
            nextSwingAt = now + math.max(0.2, globals.ZombieFarm.Interval or 0.6)
            task.delay(0.08, function()
                if meleeState.farmSwinging then
                    meleeState.farmSwinging = false
                    useItemAction("End")
                end
            end)
        end)
    end

    -- ------------------------------------------------------------------
    -- Public API
    -- ------------------------------------------------------------------
    function Melee.applyBackshot(enabled)
        hookMeleeSend(enabled)
        globals.MeleeBackshot = enabled and true or false
    end

    function Melee.applyZombieHealth(enabled, value)
        meleeState.zombieHealth = value or 100
        pinZombieHealth(enabled)
        globals.ZombieHealth = enabled and true or false
    end

    function Melee.applyZombieFarm(enabled, range, interval)
        if range then globals.ZombieFarm.Range = range end
        if interval then globals.ZombieFarm.Interval = interval end
        globals.ZombieFarm.Enabled = enabled and true or false
        if enabled then
            startFarm()   -- drives the Begin/End pulse against the nearest zombie
        else
            stopFarm()
        end
    end

    function Melee.cleanup()
        hookMeleeSend(false)
        pinZombieHealth(false)
        stopFarm()
    end

    -- Auto-enable from saved state
    if globals.MeleeBackshot then
        task.defer(function() Melee.applyBackshot(true) end)
    end
    if globals.ZombieHealth then
        task.defer(function() Melee.applyZombieHealth(true, meleeState.zombieHealth) end)
    end

    return Melee
end
