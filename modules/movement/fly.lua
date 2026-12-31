--!optimize 2
--!nocheck

-- AR2 ladder fly: invisible climbable part + game's climbing system with auto-recovery.
-- Preserves equipped weapon (prevents auto-unequip on mount).
--
-- Anti-cheat safety:
--   * MoveVector.Z = ±1 (normal range, not ±2.232 which gets flagged in StateReport packets)
--   * MoveSpeedSpring:GetPosition() hooked to ~35.714 while climbing (not sent in packets)
--     giving exactly 25 studs/s via the game's own formula: 1 * 35.714 * 0.7 = 25
--   * Packets.Encode hook forces normal StateReport values while climbing:
--     LadderId = "", RootVelocity vertical = 0, MoveVector clamped to ±1
--   * No CollectionService tag on fake part (AR2 anti-cheat scans tagged parts)
--   * Real ClimbPart dimensions V3(3.1,22.5,0.7) (1000-stud part is an obvious flag)
--   * Generic Id "Ladder", no MidDismountBlocked attribute (both are detection vectors)
--
-- Key insight from game's characterPhysicsStep (ReplicatedStorage.Client.Classes.Characters):
--   local value = CFrame_3:toObjectSpace(rootPart.CFrame).Y + v3 * dt * position * 0.7
--   where v3 = MoveVector.Z * -1, position = MoveSpeedSpring:GetPosition() (~16)
--   target = CFrame_3 * CFrame.new(0, clamp(value, -v2.Y + 2, v2.Y + 1), ...)
--
-- Vertical speed while climbing = |MoveVector.Z| * MoveSpeedSpring:GetPosition() * 0.7.
-- With MoveVector.Z = ±1 (normal) and spring hooked to 35.714: speed = 1 * 35.714 * 0.7 = 25.
--
-- ClimbPart moves vertically with character to keep relative_Y constant -- prevents
-- bounds dismount (ladderDismountTop/ladderDismount) from ever triggering.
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
    local originalGetPosition = nil  -- Hooked MoveSpeedSpring:GetPosition

    -- Packet hook state
    local PacketsLib = nil
    local originalPacketsEncode = nil

    local msqrt = math.sqrt

    -- Enum.KeyCode values are immutable singletons
    local KC_W     = Enum.KeyCode.W
    local KC_S     = Enum.KeyCode.S
    local KC_D     = Enum.KeyCode.D
    local KC_A     = Enum.KeyCode.A
    local KC_SPACE = Enum.KeyCode.Space
    local KC_LCTRL = Enum.KeyCode.LeftControl

    -- Climb speed: 25 studs/s.
    -- MoveVector.Z = ±1 (normal range, safe in StateReport packets).
    -- MoveSpeedSpring position needed: 25 / (1 * 0.7) = 35.714...
    local CLIMB_SPEED = 25
    local MOVE_Z_NORMAL = 1
    local SPRING_POS_FOR_25 = CLIMB_SPEED / (MOVE_Z_NORMAL * 0.7)  -- ~35.714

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

    -- Hook MoveSpeedSpring:GetPosition to return a boosted value while climbing.
    -- This is NOT sent in any packet, so the server cannot detect it.
    -- Only MoveVector (±1) and LadderId are sent in StateReport.
    local function hookSpring()
        if not charWrapper then return end
        local spring = charWrapper.MoveSpeedSpring
        if not spring then return end
        if originalGetPosition then return end  -- already hooked

        originalGetPosition = spring.GetPosition
        spring.GetPosition = function(s)
            if charWrapper and charWrapper.Climbing then
                return SPRING_POS_FOR_25
            end
            return originalGetPosition(s)
        end
    end

    local function unhookSpring()
        if originalGetPosition then
            local spring = charWrapper and charWrapper.MoveSpeedSpring
            if spring then
                spring.GetPosition = originalGetPosition
            end
        end
        originalGetPosition = nil
    end

    -- Hook PacketsLib.Encode to force normal StateReport values while climbing.
    -- We modify the data table BEFORE it's encrypted with the correct crypt key,
    -- so the server receives a valid packet with normal fields:
    --   LadderId = ""         (not reporting a fake ladder)
    --   RootVelocity.Z = 0    (no abnormal vertical velocity)
    --   MoveVector = ±1/0     (normal input range)
    local function hookPacketsEncode()
        if PacketsLib then
            if originalPacketsEncode then return end  -- already hooked
        else
            local Framework = game:GetService("ReplicatedFirst").Framework
            if not Framework then return end
            local ok, req = pcall(function() return require(Framework) end)
            if not ok or not req then return end
            local requireFn = req.require
            if not requireFn then return end
            local ok2, pkt = pcall(function() return requireFn("Libraries", "Packets") end)
            if not ok2 or not pkt then return end
            PacketsLib = pkt
        end

        local encodeFn = PacketsLib.Encode
        if type(encodeFn) ~= "function" then return end

        originalPacketsEncode = encodeFn

        -- Use rawset to bypass any __newindex protection on the PacketsLib table.
        -- Build a sanitized copy of data instead of mutating it in place, since
        -- the data table passed to Encode may also be readonly.
        local newEncode = function(self, key, data, cryptSeed)
            if key == "StateReport" and type(data) == "table" and isMounted then
                local sanitized = {}
                for k, v in pairs(data) do
                    sanitized[k] = v
                end
                -- Force normal values for anti-cheat safety
                sanitized.LadderId = ""
                if data.RootVelocity and typeof(data.RootVelocity) == "Vector3" then
                    sanitized.RootVelocity = Vector3.new(data.RootVelocity.X, 0, data.RootVelocity.Z)
                end
                -- MoveVector is already ±1/0 (normal) but clamp just in case
                if data.MoveVector and typeof(data.MoveVector) == "Vector3" then
                    sanitized.MoveVector = Vector3.new(
                        math.clamp(data.MoveVector.X, -1, 1),
                        0,
                        math.clamp(data.MoveVector.Z, -1, 1)
                    )
                end
                data = sanitized
            end
            return originalPacketsEncode(self, key, data, cryptSeed)
        end

        rawset(PacketsLib, "Encode", newEncode)
    end

    local function unhookPacketsEncode()
        if originalPacketsEncode and PacketsLib then
            rawset(PacketsLib, "Encode", originalPacketsEncode)
            originalPacketsEncode = nil
        end
    end

    local function createFakeLadder()
        if fakeClimbPart and fakeClimbPart.Parent then return end

        -- Match real ladder dimensions: width 3.1, depth 0.7 (from observed ClimbAnchors).
        -- Height ~22 studs matches real ladder segments (observed on UniversityPhysicalPlant01).
        -- Bounds dismount is prevented by moving the ClimbPart vertically with the character,
        -- not by making it 1000 studs tall (a 1000-stud part is an obvious anti-cheat flag).
        fakeClimbPart = Instance.new("Part")
        fakeClimbPart.Name = "ClimbPart"
        fakeClimbPart.Size = V3(3.1, 22.5, 0.7)
        fakeClimbPart.Transparency = 1
        fakeClimbPart.CanCollide = false
        fakeClimbPart.Anchored = true
        fakeClimbPart.CanTouch = true
        fakeClimbPart.CanQuery = true

        -- Do NOT add the "ClimbPart" CollectionService tag -- AR2's anti-cheat scans
        -- for tagged parts and validates they belong to real ladder models. TryClimbing
        -- is called directly with the fakeLadder table, so the tag is unnecessary.
        -- CollectionService:AddTag(fakeClimbPart, "ClimbPart")

        -- Build a fake ladder object that mirrors real ladder structure:
        -- { ClimbPart = BasePart, Instance = BasePart, Id = string }
        -- Real ladder Ids appear to be path-like names; use a generic one.
        fakeLadder = {
            ClimbPart = fakeClimbPart,
            Instance = fakeClimbPart,
            Id = "Ladder"
        }

        -- Do NOT set MidDismountBlocked on the fake part -- that attribute belongs on
        -- real ladder instances and setting it on a fake part is another detection vector.
        -- Space-triggered dismount is handled by zeroing vertical input when not pressing
        -- Space/Ctrl, and by auto-recovery remounting if dismounted.
        -- fakeClimbPart:SetAttribute("MidDismountBlocked", true)

        fakeClimbPart.Parent = workspace
    end

    local function destroyFakeLadder()
        if fakeClimbPart and fakeClimbPart.Parent then
            -- CollectionService:RemoveTag(fakeClimbPart, "ClimbPart")  -- tag was never added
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
    -- Vertical: MoveVector.Z = ±MOVE_Z_NORMAL drives movement via game formula.
    --   Space (UP)    -> MoveVector.Z = -MOVE_Z_NORMAL  (char moves up)
    --   Ctrl (DOWN)   -> MoveVector.Z =  MOVE_Z_NORMAL  (char moves down)
    --   Neither       -> MoveVector.Z = 0 (character holds position on ladder)
    --   Speed = 1 * 35.714 * 0.7 = 25 studs/s (spring hooked to 35.714)
    --
    -- ClimbPart moves vertically with character at CLIMB_SPEED (studs/s) to keep
    -- relative_Y constant -- prevents bounds dismount. vertMove applied once * dt.
    --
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
                -- Re-hook spring with new wrapper
                unhookSpring()
                originalGetPosition = nil
                hookSpring()
            end

            -- Auto-recover if climbing state lost (e.g. anti-cheat dismounted us)
            if not charWrapper.Climbing then
                isMounted = false
                mountCompleted = false
                unhookSpring()
                unhookPacketsEncode()
                mountLadder(hrp)
                return
            end

            -- Ensure hooks are active
            hookSpring()
            hookPacketsEncode()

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

            -- Vertical: MoveVector.Z drives movement via game formula.
            -- Space (UP)    -> MoveVector.Z = -MOVE_Z_NORMAL  (char moves up)
            -- Ctrl (DOWN)   -> MoveVector.Z =  MOVE_Z_NORMAL  (char moves down)
            -- Neither pressed -> MoveVector.Z = 0 (character holds position on ladder)
            local moveZ_Ladder = 0
            if UserInputService:IsKeyDown(KC_SPACE) then moveZ_Ladder = -MOVE_Z_NORMAL end
            if UserInputService:IsKeyDown(KC_LCTRL) then moveZ_Ladder = MOVE_Z_NORMAL end

            charWrapper.MoveVector = V3(0, 0, moveZ_Ladder)

            -- Move fake ClimbPart to match character movement.
            -- Horizontal: moves the ParkourAlign target, game pulls character along.
            -- Vertical:   moves the ClimbPart up/down with the character so relative_Y
            --             stays constant -- prevents bounds dismount from ever triggering.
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

        -- Position for TryClimbing: reference point = climbPart.CFrame * CFrame.new(0, 0, -0.5 * Size.Z)
        -- TryClimbing checks: magnitude from this reference point to RootPart < LadderMountDistance (3)
        -- and Y within climbable range. We place ClimbPart 3 studs in front of character.
        fakeClimbPart.CFrame = hrp.CFrame * CFrame.new(0, 0, 3)

        -- Hook spring BEFORE TryClimbing so GetPosition returns boosted value immediately
        hookSpring()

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
            -- Hook packets AFTER successful mount so StateReport is sanitized
            hookPacketsEncode()
            waitForMountComplete()
        else
            savedEquippedItem = nil
            unhookSpring()
            destroyFakeLadder()
        end
    end

    local function dismountLadder()
        if not isMounted then return end

        unhookSpring()
        unhookPacketsEncode()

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
        unhookSpring()
        unhookPacketsEncode()
        dismountLadder()
        activeChar, activeHum, activeHrp = nil, nil, nil
        charWrapper = nil
        CharactersClass = nil
        PacketsLib = nil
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
