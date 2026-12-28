--!optimize 2
--!nocheck

return function(Ctx)
    local Services         = Ctx.Services
    local RunService       = Services.RunService
    local LocalPlayer      = Services.LocalPlayer
    local UserInputService = Services.UserInputService
    local globals          = Ctx.globals
    local V3               = Ctx.Math.V3

    local Fly = Ctx.Fly or {}
    Ctx.Fly = Fly

    local UP   = V3(0, 1, 0)
    local ZERO = V3(0, 0, 0)

    -- PlatformStand mode: Humanoid controller is disabled, so velocity writes
    -- are the sole mover. Roblox replicates the root's physics state from the
    -- Heartbeat-passing velocity, so we clamp only there and restore the real
    -- flight velocity before physics on the next frame (RenderStepped).
    -- Movement stays fast while the server sees a sane velocity.
    local NETWORK_VELOCITY_CAP = 14

    local activeChar
    local activeHum
    local activeHrp
    local savedPlatformStand
    local heartbeatConn
    local anchorConn
    local lastRealVelocity = ZERO
    local nextOwnerCheck = 0

    local function getCharacter()
        local char = LocalPlayer.Character
        if not char or not char.Parent then return nil end

        -- Fast path: the active character is still the live one; skip the
        -- per-frame child lookups and reuse the cached humanoid/root.
        if char == activeChar and activeHum and activeHum.Parent
            and activeHrp and activeHrp.Parent and activeHum.Health > 0 then
            return char, activeHum, activeHrp
        end

        local hum = char:FindFirstChildOfClass("Humanoid")
        local hrp = char:FindFirstChild("HumanoidRootPart")
        if not hum or not hrp or hum.Health <= 0 then return nil end

        return char, hum, hrp
    end

    local function disconnectWatchers()
        if heartbeatConn then
            heartbeatConn:Disconnect()
            heartbeatConn = nil
        end
        if anchorConn then
            anchorConn:Disconnect()
            anchorConn = nil
        end
    end

    local function restore()
        disconnectWatchers()

        if activeHum and activeHum.Parent then
            pcall(function()
                if savedPlatformStand ~= nil then
                    activeHum.PlatformStand = savedPlatformStand
                end
            end)
        end

        activeChar         = nil
        activeHum          = nil
        activeHrp          = nil
        savedPlatformStand = nil
        lastRealVelocity   = ZERO
        nextOwnerCheck     = 0
        Fly.realVelocity   = nil
    end

    local function stopVelocity()
        local _, hum, hrp = getCharacter()
        if hrp and not (hum and hum.SeatPart) then
            pcall(function() hrp.AssemblyLinearVelocity = ZERO end)
        end
    end

    local function startWatchers(hrp)
        -- Physics replication is sampled after the physics step. Clamp there
        -- so the server never sees fly-speed velocity, then RenderStepped
        -- restores the real speed before the next physics step.
        heartbeatConn = RunService.Heartbeat:Connect(function()
            if not globals.Fly.Enabled or activeHrp ~= hrp or not hrp.Parent then return end

            local velocity = hrp.AssemblyLinearVelocity
            lastRealVelocity = velocity

            local magnitude = velocity.Magnitude
            if magnitude > NETWORK_VELOCITY_CAP then
                hrp.AssemblyLinearVelocity = velocity * (NETWORK_VELOCITY_CAP / magnitude)
            end

            -- If the server revoked ownership the client's velocity stops
            -- replicating and the character snaps back. Reclaim it while
            -- flying; harmless if the executor cannot change ownership.
            local now = tick()
            if now >= nextOwnerCheck then
                nextOwnerCheck = now + 0.5
                if hrp.Anchored then
                    pcall(function() hrp.Anchored = false end)
                end
                local okOwner, owner = pcall(function() return hrp:GetNetworkOwner() end)
                if not okOwner or owner ~= LocalPlayer then
                    pcall(function() hrp:SetNetworkOwner(LocalPlayer) end)
                end
            end
        end)

        -- The server uses HumanoidRootPart.Anchored as its setback tool.
        -- Clearing it immediately (and re-asserting the last velocity) keeps
        -- the flight position instead of snapping back to the last validated
        -- location.
        anchorConn = hrp:GetPropertyChangedSignal("Anchored"):Connect(function()
            if not globals.Fly.Enabled or activeHrp ~= hrp then return end
            if not hrp.Anchored then return end

            pcall(function() hrp.Anchored = false end)
            pcall(function() hrp.AssemblyLinearVelocity = lastRealVelocity end)
        end)
    end

    function Fly.disable()
        globals.Fly.Enabled = false
        stopVelocity()
        restore()
    end

    function Fly.update()
        if not globals.Fly.Enabled then
            if activeChar then
                stopVelocity()
                restore()
            end
            return
        end

        local char, hum, hrp = getCharacter()
        if not char then
            restore()
            return
        end

        -- Seats/vehicles own the character's assembly; do not fight them.
        if hum.SeatPart then
            if activeChar then
                stopVelocity()
                restore()
            end
            return
        end

        if activeChar ~= char or activeHrp ~= hrp then
            restore()
            activeChar         = char
            activeHum          = hum
            activeHrp          = hrp
            savedPlatformStand = hum.PlatformStand
            startWatchers(hrp)
        end

        -- PlatformStand disables the Humanoid controller entirely, so the
        -- velocity write below is the sole mover — no more fighting the
        -- WalkSpeed spring (AR2 drives WalkSpeed from MoveSpeedSpring every
        -- frame, which brakes the root toward ~16-24 and causes snapback).
        if not hum.PlatformStand then hum.PlatformStand = true end
        if hrp.Anchored then hrp.Anchored = false end

        local cam = Services.Camera
        local move = ZERO
        if cam and not UserInputService:GetFocusedTextBox() then
            local look  = cam.CFrame.LookVector
            local right = cam.CFrame.RightVector

            if UserInputService:IsKeyDown(Enum.KeyCode.W) then move += look end
            if UserInputService:IsKeyDown(Enum.KeyCode.S) then move -= look end
            if UserInputService:IsKeyDown(Enum.KeyCode.D) then move += right end
            if UserInputService:IsKeyDown(Enum.KeyCode.A) then move -= right end
            if UserInputService:IsKeyDown(Enum.KeyCode.Space) then move += UP end
            if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then move -= UP end
        end

        if move.Magnitude > 0 then
            move = move.Unit * globals.Fly.Speed
        end

        lastRealVelocity    = move
        Fly.realVelocity    = move
        hrp.AssemblyLinearVelocity = move
    end
end
