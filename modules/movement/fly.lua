--!optimize 2
--!nocheck

-- AR2 ladder fly: invisible climbable part + game's climbing system with auto-recovery.
-- Preserves equipped weapon (prevents auto-unequip on mount).
--
-- Key insight from game's characterPhysicsStep (ReplicatedStorage.Client.Classes.Characters):
--   local value = CFrame_3:toObjectSpace(rootPart.CFrame).Y + v3 * dt * position * 0.7
--   where v3 = MoveVector.Z * -1, position = MoveSpeedSpring:GetPosition() (~16)
--   target = CFrame_3 * CFrame.new(0, clamp(value, -v2.Y + 2, v2.Y + 1), ...)
--
-- How vertical movement works (both mechanisms together, perfectly synced on Stepped):
--   1. MoveVector.Z = ±MOVE_Z_FOR_25 drives character up/down at 25 studs/s via game formula.
--      Space (UP)    -> MoveVector.Z = -MOVE_Z_FOR_25  (v3 = +MOVE_Z_FOR_25, char moves up)
--      Ctrl (DOWN)   -> MoveVector.Z =  MOVE_Z_FOR_25  (v3 = -MOVE_Z_FOR_25, char moves down)
--   2. ClimbPart moves vertically with the character at the same speed, keeping relative_Y
--      constant so the bounds dismount (ladderDismountTop/ladderDismount) never triggers.
--      With both active: value stays constant (relative_Y change from ClimbPart movement
--      exactly cancels the v3*dt*pos*0.7 term), target = character + 25*dt, character follows.
--      No double movement: the two effects combine to exactly 25 studs/s, not 50.
--
-- Horizontal movement works by moving the ClimbPart -- the game's ParkourAlign target
-- follows the ClimbPart's X/Z position.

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

    local activeChar, activeHum, activeHrp
    local charWrapper
    local CharactersClass  -- Reference to Characters class for TryClimbing
    local fakeLadder, fakeClimbPart
    local steppedConn, mountCheckConn
    local charAddedConn, charRemovingConn
    local isMounted = false
    local mountCompleted = false
    local savedEquippedItem = nil

    local msqrt = math.sqrt

    -- Enum.KeyCode values are immutable singletons
    local KC_W     = Enum.KeyCode.W
    local KC_S     = Enum.KeyCode.S
    local KC_D     = Enum.KeyCode.D
    local KC_A     = Enum.KeyCode.A
    local KC_SPACE = Enum.KeyCode.Space
    local KC_LCTRL = Enum.KeyCode.LeftControl

    -- Climb speed: 25 studs/s.
    -- MoveVector.Z needed for 25 studs/s: 25 / (16 * 0.7) = 2.232...
    local CLIMB_SPEED = 25
    local MOVE_Z_FOR_25 = CLIMB_SPEED / (16 * 0.7)  -- ~2.232

    -- Get the game's character wrapper and Characters class
    local function getCharWrapper()
        local Framework = game:GetService("ReplicatedFirst").Framework
        if not Framework then return nil end
        local ok, req = pcall(function() return require(Framework) end)
        if not ok or not req then return nil end
        local Classes = req.Classes
        if not Classes then return nil end
        local Players = Classes.Players
        if not Players then return nil end

        local playerWrapper = Players.get()
        if not playerWrapper then return nil end

        -- Cache Characters class for TryClimbing
        CharactersClass = Classes.Characters

        return playerWrapper.Character
    end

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

        -- Match real ladder dimensions: width 3.1, depth 0.7 (from observed ClimbAnchors)
        -- Height 1000 so vertical dismount bounds are never hit.
        fakeClimbPart = Instance.new("Part")
        fakeClimbPart.Name = "FakeLadderClimbPart"
        fakeClimbPart.Size = V3(3.1, 1000, 0.7)
        fakeClimbPart.Transparency = 1
        fakeClimbPart.CanCollide = false
        fakeClimbPart.Anchored = true
        fakeClimbPart.CanTouch = true
        fakeClimbPart.CanQuery = true

        CollectionService:AddTag(fakeClimbPart, "ClimbPart")

        -- Prevent the game's JumpInput handler from dismounting us on Space
        fakeLadder = {
            ClimbPart = fakeClimbPart,
            Instance = fakeClimbPart,
            Id = "FakeLadder_" .. tostring(math.random(10000, 99999))
        }
        fakeClimbPart:SetAttribute("MidDismountBlocked", true)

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
        mountCompleted = false
    end

    -- Stepped: runs on the same phase as the game's characterPhysicsStep.
    -- Moving the ClimbPart here keeps it synced with the game's parkour alignment,
    -- eliminating the one-frame desync that caused rubberbanding.
    --
    -- Vertical: MoveVector.Z drives character up/down at 25 studs/s (game formula).
    --   ClimbPart moves vertically with character to keep relative_Y constant
    --   (prevents bounds dismount). vertMove = CLIMB_SPEED (studs/s), multiplied by dt
    --   once in totalMove -- NOT twice (that was the bug causing 25*dt² movement).
    -- Horizontal: move fake ClimbPart, game's ParkourAlign follows.
    local function startWatchers(hrp)
        steppedConn = RunService.Stepped:Connect(function(_, dt)
            if not globals.Fly.Enabled then
                if isMounted then restore() end
                return
            end

            if not isMounted then
                mountLadder(hrp)
                return
            end

            if not mountCompleted then return end

            local _, _, hrp = getCharacter()
            if not hrp then return end

            -- Refresh character wrapper if lost
            if not charWrapper or not charWrapper.Parent then
                charWrapper = getCharWrapper()
                if not charWrapper then
                    restore()
                    return
                end
            end

            -- Auto-recover if climbing state lost
            if not charWrapper.Climbing then
                isMounted = false
                mountCompleted = false
                mountLadder(hrp)
                return
            end

            -- Input
            local cam = Services.Camera
            local noTextBox = not UserInputService:GetFocusedTextBox()

            local moveX, moveZ = 0, 0
            if cam and noTextBox then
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
                if hMag > 0 then moveX = hx / hMag; moveZ = hz / hMag end
            end

            -- Vertical: MoveVector.Z drives movement via game formula (v3 * dt * pos * 0.7).
            -- Space (UP)    -> MoveVector.Z = -MOVE_Z_FOR_25  (char moves up)
            -- Ctrl (DOWN)   -> MoveVector.Z =  MOVE_Z_FOR_25  (char moves down)
            local moveZ_Ladder = 0
            if UserInputService:IsKeyDown(KC_SPACE) then moveZ_Ladder = -MOVE_Z_FOR_25 end
            if UserInputService:IsKeyDown(KC_LCTRL) then moveZ_Ladder = MOVE_Z_FOR_25 end

            charWrapper.MoveVector = V3(0, 0, moveZ_Ladder)

            -- Move fake ClimbPart to match character movement.
            -- Horizontal: moves the ParkourAlign target, game pulls character along.
            -- Vertical:   moves the ClimbPart up/down with the character so relative_Y
            --             stays constant -- prevents bounds dismount from ever triggering.
            --             Combined with MoveVector.Z above, net speed is exactly 25 studs/s
            --             (not 50): ClimbPart movement cancels relative_Y change, MoveVector.Z
            --             provides the actual vertical velocity.
            if fakeClimbPart and fakeClimbPart.Parent then
                local horizMag = msqrt(moveX * moveX + moveZ * moveZ)
                if horizMag > 0 then
                    moveX = moveX / horizMag
                    moveZ = moveZ / horizMag
                end

                local vertMove = 0
                if UserInputService:IsKeyDown(KC_SPACE) then vertMove = CLIMB_SPEED end   -- ClimbPart up (studs/s)
                if UserInputService:IsKeyDown(KC_LCTRL) then vertMove = -CLIMB_SPEED end  -- ClimbPart down (studs/s)

                local totalMove = V3(moveX * CLIMB_SPEED, vertMove, moveZ * CLIMB_SPEED) * dt
                if totalMove.Magnitude > 0 then
                    fakeClimbPart.CFrame = fakeClimbPart.CFrame + totalMove
                end
            end
        end)
    end

    local function waitForMountComplete()
        if mountCheckConn then mountCheckConn:Disconnect() mountCheckConn = nil end

        mountCheckConn = RunService.Heartbeat:Connect(function()
            if not charWrapper or not charWrapper.Parent then
                mountCheckConn:Disconnect()
                mountCheckConn = nil
                return
            end

            if charWrapper.Climbing and not charWrapper.Mounting then
                mountCompleted = true
                mountCheckConn:Disconnect()
                mountCheckConn = nil

                -- Re-equip saved weapon (game auto-unequips on TryClimbing)
                if savedEquippedItem and charWrapper.Equip then
                    pcall(function()
                        charWrapper:Equip(savedEquippedItem)
                    end)
                    savedEquippedItem = nil
                end

                local _, _, hrp = getCharacter()
                if hrp then startWatchers(hrp) end
            end
        end)
    end

    local function mountLadder(hrp)
        if isMounted then return end

        createFakeLadder()

        charWrapper = getCharWrapper()
        if not charWrapper then
            destroyFakeLadder()
            return
        end

        -- Save equipped item BEFORE TryClimbing (game will auto-unequip it)
        savedEquippedItem = charWrapper.EquippedItem

        -- Position for TryClimbing: reference point = climbPart.CFrame * CFrame.new(0, 0, -1)
        -- We want reference ~2 studs in front, within 3-stud LadderMountDistance
        fakeClimbPart.CFrame = hrp.CFrame * CFrame.new(0, 0, 3)

        -- Call TryClimbing via Characters class (static method style)
        local success = false
        pcall(function()
            if CharactersClass and CharactersClass.TryClimbing then
                success = CharactersClass.TryClimbing(charWrapper, fakeLadder)
            elseif charWrapper.TryClimbing then
                success = charWrapper:TryClimbing(fakeLadder)
            end
        end)

        if success then
            isMounted = true
            mountCompleted = false
            waitForMountComplete()
        else
            savedEquippedItem = nil
            destroyFakeLadder()
        end
    end

    local function dismountLadder()
        if not isMounted then return end

        if charWrapper and charWrapper.Parent then
            pcall(function()
                if charWrapper.Dismount then
                    charWrapper:Dismount()
                elseif CharactersClass and CharactersClass.Dismount then
                    CharactersClass.Dismount(charWrapper)
                end
            end)
        end

        if mountCheckConn then mountCheckConn:Disconnect() mountCheckConn = nil end
        destroyFakeLadder()
        savedEquippedItem = nil
    end

    local function disconnectWatchers()
        if steppedConn then steppedConn:Disconnect() steppedConn = nil end
        if mountCheckConn then mountCheckConn:Disconnect() mountCheckConn = nil end
    end

    local function restore()
        disconnectWatchers()
        dismountLadder()
        activeChar, activeHum, activeHrp = nil, nil, nil
        charWrapper = nil
        CharactersClass = nil
        savedEquippedItem = nil
    end

    local function enableOnChar(char)
        task.wait(0.1)
        local c, hum, hrp = getCharacter()
        if not c then return end
        if activeChar == c and activeHrp == hrp then return end
        restore()
        activeChar, activeHum, activeHrp = c, hum, hrp
        mountLadder(hrp)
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
            mountLadder(hrp)
        elseif not isMounted then
            mountLadder(hrp)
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
