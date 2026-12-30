--!optimize 2
--!nocheck

-- AR2 ladder fly: invisible climbable part + climbing state bypass.
--
-- Strategy: exploit AR2's ladder climbing system to achieve flight.
--
--   * Create invisible part (Transparency=1, CanCollide=false) tagged "ClimbPart"
--   * Mount it using the game's own TryClimbing system
--   * Set humanoid.Climbing = true to trigger climbing state + animations
--   * Move the fake ladder to fly the character around
--
-- The character appears to be climbing a ladder but moves freely in 3D space
-- because we control the ladder's position every frame.

return function(Ctx)
    local Services         = Ctx.Services
    local RunService       = Services.RunService
    local LocalPlayer      = Services.LocalPlayer
    local UserInputService = Services.UserInputService
    local globals          = Ctx.globals
    local V3               = Ctx.Math.V3
    local CollectionService = game:GetService("CollectionService")

    local Fly = Ctx.Fly or {}
    Ctx.Fly = Fly

    local ZERO = V3(0, 0, 0)

    local msqrt = math.sqrt
    local mabs  = math.abs

    -- Enum.KeyCode values are immutable singletons
    local KC_W     = Enum.KeyCode.W
    local KC_S     = Enum.KeyCode.S
    local KC_D     = Enum.KeyCode.D
    local KC_A     = Enum.KeyCode.A
    local KC_SPACE = Enum.KeyCode.Space
    local KC_LCTRL = Enum.KeyCode.LeftControl

    local activeChar, activeHum, activeHrp
    local fakeLadder, fakeClimbPart
    local heartbeatConn, renderConn
    local charAddedConn, charRemovingConn
    local isMounted = false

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

    local function createFakeLadder()
        if fakeClimbPart and fakeClimbPart.Parent then return end

        -- Create invisible climbable part
        fakeClimbPart = Instance.new("Part")
        fakeClimbPart.Name = "FakeLadderClimbPart"
        fakeClimbPart.Size = V3(2, 10, 2)
        fakeClimbPart.Transparency = 1
        fakeClimbPart.CanCollide = false
        fakeClimbPart.Anchored = true
        fakeClimbPart.CanTouch = false
        fakeClimbPart.CanQuery = false

        -- Tag it so the game recognizes it as climbable
        CollectionService:AddTag(fakeClimbPart, "ClimbPart")

        -- Create fake ladder entity structure
        fakeLadder = {
            ClimbPart = fakeClimbPart,
            Instance = fakeClimbPart,
            Id = "FakeLadder_" .. tostring(math.random(10000, 99999))
        }

        fakeClimbPart.Parent = workspace
    end

    local function destroyFakeLadder()
        if fakeClimbPart and fakeClimbPart.Parent then
            CollectionService:RemoveTag(fakeClimbPart, "ClimbPart")
            fakeClimbPart:Destroy()
        end
        fakeLadder = nil
        fakeClimbPart = nil
        isMounted = false
    end

    local function mountLadder(hum, hrp)
        if isMounted then return end

        createFakeLadder()

        -- Position ladder in front of character
        local offset = hrp.CFrame * CFrame.new(0, 0, -3)
        fakeClimbPart.CFrame = offset

        -- Mount using the game's climbing system
        -- The TryClimbing function expects a ladder object with ClimbPart
        pcall(function()
            hum:TryClimbing(fakeLadder)
        end)

        -- Force climbing state if TryClimbing didn't work
        if not hum.Climbing then
            hum.Climbing = true
            hum.Ladder = fakeLadder
            hum.Mounting = false
        end

        isMounted = true
    end

    local function dismountLadder(hum)
        if not isMounted then return end

        pcall(function()
            if hum and hum.Parent then
                hum.Climbing = false
                hum.Ladder = nil
                hum.Mounting = false
                hum:Dismount()
            end
        end)

        destroyFakeLadder()
    end

    local function disconnectWatchers()
        if heartbeatConn then heartbeatConn:Disconnect() heartbeatConn = nil end
        if renderConn then renderConn:Disconnect() renderConn = nil end
    end

    local function restore()
        disconnectWatchers()

        local _, hum, _ = getCharacter()
        if hum and hum.Parent then
            dismountLadder(hum)
        end

        activeChar, activeHum, activeHrp = nil, nil, nil
    end

    local function startWatchers(hrp)
        -- Heartbeat: keep ladder position synced and maintain climbing state
        heartbeatConn = RunService.Heartbeat:Connect(function()
            if not globals.Fly.Enabled or not isMounted or not fakeClimbPart or not fakeClimbPart.Parent then return end

            local _, hum, hrp = getCharacter()
            if not hum or not hrp then return end

            -- Ensure climbing state is maintained
            if not hum.Climbing then
                hum.Climbing = true
                hum.Ladder = fakeLadder
            end

            -- Update ladder position to follow character (with offset for climbing pose)
            local targetCF = hrp.CFrame * CFrame.new(0, 0, -2)
            fakeClimbPart.CFrame = targetCF
        end)

        -- RenderStepped: handle movement input
        renderConn = RunService.RenderStepped:Connect(function(dt)
            if not globals.Fly.Enabled or not isMounted then return end

            local _, hum, hrp = getCharacter()
            if not hum or not hrp then return end

            local cam = Services.Camera
            if cam and not UserInputService:GetFocusedTextBox() then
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

                -- Move the ladder to move the character
                local speed = globals.Fly.Speed or 60
                local moveDir = V3(vx * speed * dt, vy * speed * dt, vz * speed * dt)

                if moveDir.Magnitude > 0 then
                    local newCF = fakeClimbPart.CFrame + moveDir
                    fakeClimbPart.CFrame = newCF

                    -- Also move the character directly to ensure smooth movement
                    local charOffset = newCF * CFrame.new(0, 0, 2)
                    pcall(function()
                        hrp.CFrame = charOffset
                    end)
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
        mountLadder(hum, hrp)
        startWatchers(hrp)
    end

    function Fly.disable()
        globals.Fly.Enabled = false
        disconnectWatchers()
        restore()
    end

    function Fly.update()
        if not globals.Fly.Enabled then
            if activeChar then disconnectWatchers(); restore() end
            return
        end

        local char, hum, hrp = getCharacter()
        if not char then
            if activeChar then disconnectWatchers(); restore() end
            return
        end

        if hum.SeatPart then
            if activeChar then disconnectWatchers(); restore() end
            return
        end

        if activeChar ~= char or activeHrp ~= hrp then
            restore()
            activeChar, activeHum, activeHrp = char, hum, hrp
            mountLadder(hum, hrp)
            startWatchers(hrp)
        elseif not isMounted then
            -- Re-mount if we lost the mount state
            mountLadder(hum, hrp)
        end
    end

    -- Wire up respawn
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
