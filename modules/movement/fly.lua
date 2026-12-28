--!optimize 2
--!nocheck

-- AR2 fly: Approach B — velocity-matching bypass.
--
-- Approach A (MoveSpeedSpring hijack in v20) still rubberbands, so this version
-- works WITH the server instead of against it:
--   * Humanoid:Move(direction, true) every frame (movement input the server expects)
--   * WalkSpeed = fly speed every frame (overriding the spring brake to ~16–24)
--   * after the Humanoid moves the character, set
--     AssemblyLinearVelocity = (position_delta / dt) so the server's
--     position-vs-velocity validation sees consistent numbers and does not
--     roll us back (= no rubberband)
--   * Vertical: AssemblyLinearVelocity.Y = input * speed each frame
--
-- Fallback chain (if B also gets rolled back):
--   C: PlatformStand = true + CFrame writes + full velocity sync
--   D: spoof the 'Movestate Sync Request' remote (needs remote IDs)

return function(Ctx)
    local Services         = Ctx.Services
    local RunService       = Services.RunService
    local LocalPlayer      = Services.LocalPlayer
    local UserInputService = Services.UserInputService
    local globals          = Ctx.globals
    local V3               = Ctx.Math.V3

    local Fly = Ctx.Fly or {}
    Ctx.Fly = Fly

    local ZERO = V3(0, 0, 0)

    local activeChar, activeHum, activeHrp, savedWalkSpeed, savedPlatformStand
    local heartbeatConn, anchorConn, renderConn
    local nextOwnerCheck = 0
    local prevPos = nil -- reset every character / fly session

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
        prevPos = nil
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

        -- Fly movement: Humanoid input + velocity sync to kill rubberband.
        renderConn = RunService.RenderStepped:Connect(function(dt)
            if not globals.Fly.Enabled or activeHrp ~= hrp or not hrp.Parent then return end

            local speed = globals.Fly.Speed or 100

            -- Keep Humanoid in control, but push WalkSpeed to fly speed so it moves at speed.
            if activeHum.WalkSpeed ~= speed then
                activeHum.WalkSpeed = speed
            end
            if activeHum.PlatformStand then
                activeHum.PlatformStand = false
            end

            local cam = Services.Camera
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

                -- Horizontal: Humanoid:Move() at fly speed.
                if hMag > 0 then
                    activeHum:Move(V3(vx, 0, vz), true)
                end

                -- Approach B: match velocity to the actual position delta so the
                -- server validation (position ~= velocity * dt) passes.
                local curPos = hrp.Position
                if prevPos then
                    local dtS = math.max(dt, 0.001)
                    local vxNew = (curPos.X - prevPos.X) / dtS
                    local vzNew = (curPos.Z - prevPos.Z) / dtS
                    local vyNew = vy * speed
                    pcall(function()
                        hrp.AssemblyLinearVelocity = V3(vxNew, vyNew, vzNew)
                    end)
                end
                prevPos = curPos
            else
                -- No input this frame: still track position so velocity sync
                -- stays consistent next frame.
                prevPos = hrp.Position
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
            prevPos = nil
            startWatchers(hrp)
        end
    end
end
