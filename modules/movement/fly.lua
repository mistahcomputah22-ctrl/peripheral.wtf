--!optimize 2
--!nocheck

-- AR2 fly: drive HumanoidRootPart AssemblyLinearVelocity.
-- Replaces direct CFrame (teleports HRP, fights physics, gets detected)
-- and the ladder-climb approach (Stepped desync caused rubberbanding).
--
-- Driving hrp.AssemblyLinearVelocity lets the physics engine interpolate
-- smoothly without teleporting. PlatformStand stops the Humanoid from
-- applying its own movement/gravity forces so our velocity sticks.
--
-- Weapon preservation: never calls TryClimbing, so the game never
-- auto-unequips the equipped item. Gun, reload, shoot all work normally.
--
-- Encode pipeline (ReplicatedStorage.Client.Libraries.Packets):
--   items.Encode(key, dataTable, cryptSeed)
--     -> encodeWith(layout, dataTable, cryptSeed, noteItem)
--       -> serialize fields into buffer -> write checksum -> write nonce
--       -> encrypt with XOR cipher -> return buffer
--   Call site: v1:Encode("StateReport", v2, u267) then u31:Send("Character State Report", v3)
--
-- Anti-cheat (ReplicatedStorage.Client.Libraries.Telemetry):
--   SetAudit sets auditCaller -> isOurs(caller) check -> note(13) for non-game callers
--   Check() detects: function tampering -> note(10), unfrozen tables -> note(14),
--   config hash change -> note(12), executor env -> note(15)
--   All notes -> u19:Note(key) -> Packets notes item -> affects reports checksum
--
-- Countermeasures:
--   * table.freeze(PacketsLib) after hooking -> prevents note(14) from unfrozen table
--   * Stub Telemetry.Check -> prevents note(10/12/14) from Check()
--   * rawset() bypasses __newindex protection on read-only PacketsLib
--   * Sanitized copy of data table (not in-place mutation, data may be readonly)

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
    local steppedConn
    local charAddedConn, charRemovingConn
    local isFlying = false
    local wasPlatformStand = false

    -- 25 studs/s vertical + horizontal (matches requested ladder speed)
    local FLY_SPEED = 25

    local KC_W     = Enum.KeyCode.W
    local KC_S     = Enum.KeyCode.S
    local KC_D     = Enum.KeyCode.D
    local KC_A     = Enum.KeyCode.A
    local KC_SPACE = Enum.KeyCode.Space
    local KC_LCTRL = Enum.KeyCode.LeftControl

    local msqrt = math.sqrt

    -- Get the game's character wrapper (optional, for future use)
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

    -- Packet hook: sanitize StateReport data before encryption.
    -- Uses rawset to bypass __newindex protection on read-only PacketsLib.
    -- Builds a sanitized copy of data instead of mutating in place.
    -- After hooking, table.freeze() prevents Telemetry.Check from flagging
    -- the modified table (note 14). Telemetry.Check is stubbed separately.
    local PacketsLib = nil
    local originalPacketsEncode = nil
    local telemetryStubbed = false

    local function stubTelemetry()
        if telemetryStubbed then return end
        local ok, tel = pcall(function()
            local Framework = game:GetService("ReplicatedFirst").Framework
            if not Framework then return nil end
            local ok2, req = pcall(function() return require(Framework) end)
            if not ok2 or not req then return nil end
            local requireFn = req.require
            if not requireFn then return nil end
            local ok3, t = pcall(function() return requireFn("Libraries", "Telemetry") end)
            if not ok3 or not t then return nil end
            return t
        end)
        if ok and tel and tel.Check then
            rawset(tel, "Check", function() end)
            telemetryStubbed = true
        end
    end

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

        local newEncode = function(self, key, data, cryptSeed)
            if key == "StateReport" and type(data) == "table" then
                local sanitized = {}
                for k, v in pairs(data) do
                    sanitized[k] = v
                end
                -- We don't use ladders; don't report a fake ladder id
                sanitized.LadderId = ""
                -- Clamp RootVelocity so direct HRP drive doesn't look abnormal
                if data.RootVelocity and typeof(data.RootVelocity) == "Vector3" then
                    sanitized.RootVelocity = Vector3.new(
                        math.clamp(data.RootVelocity.X, -100, 100),
                        math.clamp(data.RootVelocity.Y, -100, 100),
                        math.clamp(data.RootVelocity.Z, -100, 100)
                    )
                end
                -- Clamp MoveVector to normal ±1/0 input range
                if data.MoveVector and typeof(data.MoveVector) == "Vector3" then
                    sanitized.MoveVector = Vector3.new(
                        math.clamp(data.MoveVector.X, -1, 1),
                        math.clamp(data.MoveVector.Y, -1, 1),
                        math.clamp(data.MoveVector.Z, -1, 1)
                    )
                end
                data = sanitized
            end
            return originalPacketsEncode(self, key, data, cryptSeed)
        end

        rawset(PacketsLib, "Encode", newEncode)
        -- Freeze the table so Telemetry.Check's table.isfrozen check passes
        -- (prevents note(14) from unfrozen-table detection)
        pcall(function() table.freeze(PacketsLib) end)
        stubTelemetry()
    end

    local function unhookPacketsEncode()
        if originalPacketsEncode and PacketsLib then
            rawset(PacketsLib, "Encode", originalPacketsEncode)
            originalPacketsEncode = nil
        end
    end

    local function startFlying(hum)
        if isFlying then return end
        isFlying = true
        -- PlatformStand stops the Humanoid from applying its own physics
        -- (gravity, friction, movement) so our AssemblyLinearVelocity sticks.
        pcall(function()
            wasPlatformStand = hum.PlatformStand
            hum.PlatformStand = true
        end)
        hookPacketsEncode()
    end

    local function stopFlying(hum)
        if not isFlying then return end
        isFlying = false
        unhookPacketsEncode()
        pcall(function()
            if hum then hum.PlatformStand = wasPlatformStand end
        end)
        wasPlatformStand = false
    end

    local function updateFly(dt)
        if not globals.Fly.Enabled then
            if isFlying and activeHum then
                stopFlying(activeHum)
            end
            return
        end

        local char, hum, hrp = getCharacter()
        if not char then
            if isFlying and activeHum then
                stopFlying(activeHum)
            end
            return
        end

        if hum.SeatPart then
            if isFlying and activeHum then
                stopFlying(activeHum)
            end
            return
        end

        if not isFlying then
            startFlying(hum)
        end

        -- Compute input direction (camera-relative horizontal, world vertical)
        local moveX, moveY, moveZ = 0, 0, 0
        local cam = Services.Camera
        local noTextBox = not UserInputService:GetFocusedTextBox()

        if cam and noTextBox then
            local camCF = cam.CFrame
            local look = camCF.LookVector
            local right = camCF.RightVector

            local fwd = V3(look.X, 0, look.Z)
            local rgt = V3(right.X, 0, right.Z)
            if fwd.Magnitude > 0 then fwd = fwd.Unit end
            if rgt.Magnitude > 0 then rgt = rgt.Unit end

            if UserInputService:IsKeyDown(KC_W) then moveX += fwd.X; moveZ += fwd.Z end
            if UserInputService:IsKeyDown(KC_S) then moveX -= fwd.X; moveZ -= fwd.Z end
            if UserInputService:IsKeyDown(KC_D) then moveX += rgt.X; moveZ += rgt.Z end
            if UserInputService:IsKeyDown(KC_A) then moveX -= rgt.X; moveZ -= rgt.Z end
        end

        if UserInputService:IsKeyDown(KC_SPACE) then moveY = 1 end
        if UserInputService:IsKeyDown(KC_LCTRL) then moveY = -1 end

        -- Normalize and scale to FLY_SPEED
        local velocity = V3(moveX, moveY, moveZ)
        local mag = msqrt(velocity.X * velocity.X + velocity.Y * velocity.Y + velocity.Z * velocity.Z)
        if mag > 0 then
            velocity = V3(velocity.X / mag, velocity.Y / mag, velocity.Z / mag) * FLY_SPEED
        end

        -- Drive HRP via AssemblyLinearVelocity -- physics interpolates, no teleport
        hrp.AssemblyLinearVelocity = V3(velocity.X, velocity.Y, velocity.Z)
    end

    local function connectWatchers()
        steppedConn = RunService.Stepped:Connect(function(_, dt)
            updateFly(dt)
        end)
    end

    local function disconnectWatchers()
        if steppedConn then steppedConn:Disconnect() steppedConn = nil end
    end

    local function restore()
        disconnectWatchers()
        if activeHum then stopFlying(activeHum) end
        activeChar, activeHum, activeHrp = nil, nil, nil
    end

    local function enableOnChar(char)
        task.wait(0.1)
        local c, hum, hrp = getCharacter()
        if not c then return end
        if activeChar == c and activeHrp == hrp then return end
        restore()
        activeChar, activeHum, activeHrp = c, hum, hrp
        connectWatchers()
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
            connectWatchers()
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
