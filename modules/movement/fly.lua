--!optimize 2
--!nocheck

-- AR2 fly: Humanoid-driven movement bypass.
--
-- Instead of fighting the physics solver with CFrame/velocity writes (which
-- the server validates and rolls back = rubberband), this version works WITH
-- the Humanoid controller:
--   * PlatformStand = false (Humanoid stays in control of movement)
--   * WalkSpeed = Fly.Speed (overridden every frame so the game's
--     MoveSpeedSpring can't brake us back to ~16-24)
--   * Humanoid:Move(direction, true) every frame (uses Roblox's own
--     humanoid movement, which the server expects and accepts)
--   * Vertical: AssemblyLinearVelocity.Y set directly (small Y-only changes
--     don't trigger position rollback the way full velocity writes do)
--
-- This is the most "legitimate" movement method available client-side.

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

    local activeChar, activeHum, activeHrp, savedWalkSpeed, savedPlatformStand
    local heartbeatConn, anchorConn, renderConn
    local nextOwnerCheck = 0

    local function getCharacter()
        local char = LocalPlayer.Character
        if not char or not char.Parent then return nil end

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
                if savedWalkSpeed ~= nil then activeHum.WalkSpeed = savedWalkSpeed end
                if savedPlatformStand ~= nil then activeHum.PlatformStand = savedPlatformStand end
            end)
        end

        activeChar, activeHum, activeHrp, savedWalkSpeed, savedPlatformStand = nil, nil, nil, nil, nil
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

        anchorConn = hrp:GetPropertyChangedSignal("Anchored"):Connect(function()
            if not globals.Fly.Enabled or activeHrp ~= hrp or not hrp.Anchored then return end
            pcall(function() hrp.Anchored = false end)
        end)

        -- Fly movement: Humanoid-driven horizontal + Y-velocity vertical.
        renderConn = RunService.RenderStepped:Connect(function(dt)
            if not globals.Fly.Enabled or activeHrp ~= hrp or not hrp.Parent then return end

            -- Keep Humanoid in control (no PlatformStand), but override its
            -- WalkSpeed so the game's MoveSpeedSpring can't brake us.
            if activeHum.WalkSpeed ~= (globals.Fly.Speed or 100) then
                activeHum.WalkSpeed = globals.Fly.Speed or 100
            end
            if activeHum.PlatformStand then
                activeHum.PlatformStand = false
            end

            local cam = Services.Camera
            local move = ZERO
            if cam and not UserInputService:GetFocusedTextBox() then
                local look = cam.CFrame.LookVector
                local right = cam.CFrame.RightVector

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
                local vx, vz = 0, 0
                if hMag > 0 then vx = hx / hMag; vz = hz / hMag end

                local vy = 0
                if UserInputService:IsKeyDown(Enum.KeyCode.Space) then vy = 1 end
                if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then vy = -1 end

                -- Horizontal: Humanoid:Move() - the server expects this.
                if hMag > 0 then
                    activeHum:Move(V3(vx, 0, vz), true)
                end

                -- Vertical: direct Y velocity (small changes, less likely to
                -- trigger server position rollback than full velocity writes).
                if vy ~= 0 then
                    local curVel = hrp.AssemblyLinearVelocity
                    hrp.AssemblyLinearVelocity = V3(curVel.X, vy * (globals.Fly.Speed or 100), curVel.Z)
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

        if hum.SeatPart then
            if activeChar then stopMovement(); restore() end
            return
        end

        if activeChar ~= char or activeHrp ~= hrp then
            restore()
            activeChar, activeHum, activeHrp = char, hum, hrp
            savedWalkSpeed = hum.WalkSpeed
            savedPlatformStand = hum.PlatformStand
            startWatchers(hrp)
        end
    end
end
