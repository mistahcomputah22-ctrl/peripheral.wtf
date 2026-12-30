--!optimize 2
--!nocheck

-- AR2 fly rewrite: Humanoid-driven movement bypass with proper respawn handling.
--
-- Strategy: work WITH the Humanoid controller instead of fighting the physics
-- solver (CFrame/velocity writes get validated and rolled back = rubberband).
--
--   * PlatformStand = false (Humanoid stays in control of movement)
--   * WalkSpeed = Fly.Speed (overridden every frame so MoveSpeedSpring can't
--     brake us back to ~16-24)
--   * Humanoid:Move(direction, true) every frame (Roblox's own humanoid
--     movement, which the server expects and accepts)
--   * Vertical: only touch AssemblyLinearVelocity.Y when Space/Ctrl is held,
--     and only when the value actually changes (avoids constant velocity writes
--     that trigger anti-cheat)
--   * CharacterAdded listener: fly transfers cleanly to the new character after
--     death/respawn instead of relying on frame-polling to notice
--
-- The goal is the most "legitimate" movement method available client-side.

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

    local msqrt = math.sqrt
    local mabs  = math.abs

    -- Enum.KeyCode values are immutable singletons; hoist them out of the
    -- per-frame input polls instead of re-resolving the enum each frame.
    local KC_W     = Enum.KeyCode.W
    local KC_S     = Enum.KeyCode.S
    local KC_D     = Enum.KeyCode.D
    local KC_A     = Enum.KeyCode.A
    local KC_SPACE = Enum.KeyCode.Space
    local KC_LCTRL = Enum.KeyCode.LeftControl

    local activeChar, activeHum, activeHrp, savedWalkSpeed, savedPlatformStand
    local heartbeatConn, anchorConn, renderConn
    local charAddedConn, charRemovingConn
    local nextOwnerCheck = 0
    -- Last direction we fed Humanoid:Move(). Move() is persistent - if we stop
    -- calling it, the Humanoid keeps walking in the old direction, so we must
    -- explicitly re-send zero when the keys are released.
    local lastMoveX, lastMoveZ = 0, 0

    local function getCharacter()
        local char = LocalPlayer.Character
        if not char or not char.Parent then return nil end

        -- Fast path: already tracking this character and it's alive.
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
    end

    local function stopMovement()
        local _, hum, hrp = getCharacter()
        if hrp and not (hum and hum.SeatPart) then
            -- Let physics carry momentum naturally; zeroing velocity causes a
            -- hard stop that the server rolls back (rubberband). Only cancel
            -- the persistent Humanoid move direction so we stop steering.
            pcall(function()
                hum:Move(ZERO, true)
                hrp.AssemblyAngularVelocity = ZERO
            end)
            lastMoveX, lastMoveZ = 0, 0
        end
    end

    local function startWatchers(hrp)
        lastMoveX, lastMoveZ = 0, 0
        -- Heartbeat: network ownership + anchored clearance only (cheap).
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
            local targetSpeed = globals.Fly.Speed or 60
            if activeHum.WalkSpeed ~= targetSpeed then
                activeHum.WalkSpeed = targetSpeed
            end
            if activeHum.PlatformStand then
                activeHum.PlatformStand = false
            end

            local cam = Services.Camera
            if cam and not UserInputService:GetFocusedTextBox() then
                -- Read CFrame once: LookVector/RightVector derive from the
                -- same snapshot (no yield can occur between reads).
                local camCF = cam.CFrame
                local look = camCF.LookVector
                local right = camCF.RightVector

                local fwd = V3(look.X, 0, look.Z)
                local rgt = V3(right.X, 0, right.Z)
                if fwd.Magnitude > 0 then fwd = fwd.Unit end
                if rgt.Magnitude > 0 then rgt = rgt.Unit end

                local hx, hz = 0, 0
                if UserInputService:IsKeyDown(KC_W) then hx += fwd.X; hz += fwd.Z end
                if UserInputService:IsKeyDown(KC_S) then hx -= fwd.X; hz -= fwd.Z end
                if UserInputService:IsKeyDown(KC_D) then hx += rgt.X; hz += rgt.Z end
                if UserInputService:IsKeyDown(KC_A) then hx -= rgt.X; hz -= rgt.Z end

                local hMag = msqrt(hx * hx + hz * hz)
                local vx, vz = 0, 0
                if hMag > 0 then vx = hx / hMag; vz = hz / hMag end

                local vy = 0
                if UserInputService:IsKeyDown(KC_SPACE) then vy = 1 end
                if UserInputService:IsKeyDown(KC_LCTRL) then vy = -1 end

                -- Horizontal: Humanoid:Move() - the server expects this.
                -- Send on every direction change INCLUDING back to zero;
                -- Move() is persistent, so skipping the zero write means we
                -- keep gliding in the last direction after releasing keys.
                if hMag > 0 then
                    if lastMoveX ~= vx or lastMoveZ ~= vz then
                        activeHum:Move(V3(vx, 0, vz), true)
                        lastMoveX, lastMoveZ = vx, vz
                    end
                elseif lastMoveX ~= 0 or lastMoveZ ~= 0 then
                    activeHum:Move(ZERO, true)
                    lastMoveX, lastMoveZ = 0, 0
                end

                -- Vertical: only write velocity when actively moving up/down,
                -- and only when the value changes (avoids constant writes).
                if vy ~= 0 then
                    local curVel = hrp.AssemblyLinearVelocity
                    local targetY = vy * targetSpeed
                    if mabs(curVel.Y - targetY) > 0.5 then
                        hrp.AssemblyLinearVelocity = V3(curVel.X, targetY, curVel.Z)
                    end
                end
            end
        end)
    end

    local function enableOnChar(char)
        task.wait(0.1)
        local c, hum, hrp = getCharacter()
        if not c then return end
        if activeChar == c and activeHrp == hrp then return end
        restore()
        activeChar, activeHum, activeHrp = c, hum, hrp
        savedWalkSpeed = hum.WalkSpeed
        savedPlatformStand = hum.PlatformStand
        startWatchers(hrp)
    end

    function Fly.disable()
        globals.Fly.Enabled = false
        stopMovement()
        disconnectWatchers()
        restore()
    end

    function Fly.update()
        if not globals.Fly.Enabled then
            if activeChar then stopMovement(); disconnectWatchers(); restore() end
            return
        end

        local char, hum, hrp = getCharacter()
        if not char then
            -- Character dead or missing: release watchers but stay enabled so
            -- we re-attach on respawn via CharacterAdded.
            if activeChar then disconnectWatchers(); restore() end
            return
        end

        if hum.SeatPart then
            if activeChar then stopMovement(); disconnectWatchers(); restore() end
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

    -- Wire up respawn: when the character dies and respawns, re-enable fly on
    -- the new character so it doesn't stop working after death.
    charAddedConn = LocalPlayer.CharacterAdded:Connect(function()
        if globals.Fly.Enabled then
            enableOnChar(LocalPlayer.Character)
        end
    end)

    charRemovingConn = LocalPlayer.CharacterRemoving:Connect(function()
        disconnectWatchers()
        restore()
    end)
end
