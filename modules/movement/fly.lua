--!optimize 2
--!nocheck

-- AR2 fly: CFrame-based movement bypass.
--
-- Old approach wrote AssemblyLinearVelocity every frame. The server validates
-- position against reported velocity; any mismatch triggers position rollback
-- (rubberband). This version sets HumanoidRootPart.CFrame directly every
-- RenderStepped frame, incrementally by speed * dt. It completely bypasses
-- the physics solver and AssemblyLinearVelocity replication, so there is no
-- velocity/position mismatch for the server to roll back.
--
-- PlatformStand keeps the Humanoid controller from fighting us.
-- Heartbeat only maintains network ownership and clears Anchored (no velocity
-- writes, which were the root cause of rubberband).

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

    local activeChar, activeHum, activeHrp, savedPlatformStand
    local heartbeatConn, anchorConn, renderConn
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
        if heartbeatConn then heartbeatConn:Disconnect() heartbeatConn = nil end
        if anchorConn then anchorConn:Disconnect() anchorConn = nil end
        if renderConn then renderConn:Disconnect() renderConn = nil end
    end

    local function restore()
        disconnectWatchers()

        if activeHum and activeHum.Parent then
            pcall(function()
                if savedPlatformStand ~= nil then activeHum.PlatformStand = savedPlatformStand end
            end)
        end

        activeChar, activeHum, activeHrp, savedPlatformStand = nil, nil, nil, nil
        Fly.realVelocity = nil
    end

    local function stopMovement()
        local _, hum, hrp = getCharacter()
        if hrp and not (hum and hum.SeatPart) then
            pcall(function() hrp.AssemblyLinearVelocity = ZERO end)
            pcall(function() hrp.AssemblyAngularVelocity = ZERO end)
        end
    end

    local function startWatchers(hrp)
        -- Heartbeat: network ownership + anchored clearance only.
        -- NO velocity writes here -- those caused the rubberband.
        heartbeatConn = RunService.Heartbeat:Connect(function()
            if not globals.Fly.Enabled or activeHrp ~= hrp or not hrp.Parent then return end

            local now = os.clock()
            if now >= nextOwnerCheck then
                nextOwnerCheck = now + 1.0
                if hrp.Anchored then pcall(function() hrp.Anchored = false end) end
                local okOwner, owner = pcall(function() return hrp:GetNetworkOwner() end)
                if not okOwner or owner ~= LocalPlayer then
                    pcall(function() hrp:SetNetworkOwner(LocalPlayer) end)
                end
            end
        end)

        -- If the server anchors the part, un-anchor immediately so our CFrame
        -- writes keep taking effect.
        anchorConn = hrp:GetPropertyChangedSignal("Anchored"):Connect(function()
            if not globals.Fly.Enabled or activeHrp ~= hrp or not hrp.Anchored then return end
            pcall(function() hrp.Anchored = false end)
        end)

        -- CFrame movement bypass: runs every RenderStepped frame before render.
        -- Incremental position changes (speed * dt) avoid teleport detection
        -- and velocity mismatch that causes server rollback (rubberband).
        renderConn = RunService.RenderStepped:Connect(function(dt)
            if not globals.Fly.Enabled or activeHrp ~= hrp or not hrp.Parent then return end

            -- PlatformStand disables the Humanoid controller so it doesn't
            -- fight our CFrame writes (AR2 drives WalkSpeed from
            -- MoveSpeedSpring every frame, which brakes the root and causes
            -- snapback).
            if not activeHum.PlatformStand then activeHum.PlatformStand = true end
            if hrp.Anchored then hrp.Anchored = false end

            local cam = Services.Camera
            local move = ZERO
            if cam and not UserInputService:GetFocusedTextBox() then
                local look = cam.CFrame.LookVector
                local right = cam.CFrame.RightVector

                -- Flatten look/right to the XZ plane for consistent horizontal speed.
                local fwd = V3(look.X, 0, look.Z)
                local rgt = V3(right.X, 0, right.Z)
                if fwd.Magnitude > 0 then fwd = fwd.Unit end
                if rgt.Magnitude > 0 then rgt = rgt.Unit end

                local hx, hz = 0, 0
                if UserInputService:IsKeyDown(Enum.KeyCode.W) then hx += fwd.X; hz += fwd.Z end
                if UserInputService:IsKeyDown(Enum.KeyCode.S) then hx -= fwd.X; hz -= fwd.Z end
                if UserInputService:IsKeyDown(Enum.KeyCode.D) then hx += rgt.X; hz += rgt.Z end
                if UserInputService:IsKeyDown(Enum.KeyCode.A) then hx -= rgt.X; hz -= rgt.Z end

                local hMag = math.sqrt(hx * hx + hz * hz)
                local vx, vy, vz = 0, 0, 0
                if hMag > 0 then vx = hx / hMag; vz = hz / hMag end
                if UserInputService:IsKeyDown(Enum.KeyCode.Space) then vy = 1 end
                if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then vy = -1 end

                if hMag > 0 or vy ~= 0 then
                    local speed = globals.Fly.Speed or 100
                    hrp.CFrame = hrp.CFrame + V3(vx * speed * dt, vy * speed * dt, vz * speed * dt)
                else
                    -- No input: hold position against gravity by re-asserting CFrame.
                    hrp.CFrame = hrp.CFrame
                end
            end
        end)
    end

    function Fly.disable()
        globals.Fly.Enabled = false
        stopMovement()
        restore()
    end

    function Fly.update()
        if not globals.Fly.Enabled then
            if activeChar then stopMovement(); restore() end
            return
        end

        local char, hum, hrp = getCharacter()
        if not char then restore(); return end

        -- Seats/vehicles own the character's assembly; do not fight them.
        if hum.SeatPart then
            if activeChar then stopMovement(); restore() end
            return
        end

        if activeChar ~= char or activeHrp ~= hrp then
            restore()
            activeChar, activeHum, activeHrp = char, hum, hrp
            savedPlatformStand = hum.PlatformStand
            startWatchers(hrp)
        end
    end
end
