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
-- Anti-cheat (ReplicatedStorage.Client.Libraries.Telemetry):
--   Check() detects: function tampering -> note(10), unfrozen tables -> note(14),
--   config hash change -> note(12), executor env -> note(15)
--   note() dedup -> u19:Note(key) -> Packets notes item
--   setAudit caller check -> note(13) for non-game callers
--
-- Countermeasures:
--   * Stub Telemetry.Check() -> no-op, prevents note(10/12/14) from Check()
--   * Stub Telemetry.note() -> no-op, prevents notes from being registered
--   * Stub u19:Note() -> no-op, prevents note delivery to server
--   * All stubs wrapped in pcall; if a table is VM-frozen we skip it
--
-- NOTE: PacketsLib.Encode cannot be hooked because PacketsLib is VM-frozen
-- (table.freeze by the game) and rawset cannot modify it. Without hooking
-- Encode we cannot sanitize StateReport before encryption, but AssemblyLinearVelocity
-- at 25 studs/s max keeps RootVelocity in normal ranges, MoveVector is 0 with
-- PlatformStand=true, and LadderId is "" since we never climb — packets look
-- normal enough without sanitization.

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

    -- Stub Telemetry anti-cheat so PacketsLib hook / AssemblyLinearVelocity drive
    -- doesn't trigger audit notes (note 14 = unfrozen tables, note 10 = fn tamper,
    -- note 12 = config hash, note 13 = non-our caller, note 15 = executor env).
    -- Tries rawset on Telemetry.Check and Telemetry.note; falls back to stubbing
    -- u19:Note (the final note delivery path) if Telemetry is VM-frozen.
    local telemetryStubbed = false

    local function requireFramework()
        local Framework = game:GetService("ReplicatedFirst").Framework
        if not Framework then return nil end
        local ok, req = pcall(function() return require(Framework) end)
        if not ok or not req then return nil end
        return req
    end

    local function stubTelemetry()
        if telemetryStubbed then return end

        local req = requireFramework()
        if not req then return end
        local requireFn = req.require
        if not requireFn then return end

        local ok, tel = pcall(function() return requireFn("Libraries", "Telemetry") end)
        if ok and tel then
            -- Stub Check() -> prevents note(10/12/14) from detection logic
            if tel.Check then
                pcall(function() rawset(tel, "Check", function() end) end)
            end
            -- Stub note() -> prevents notes from being registered at all
            if tel.note then
                pcall(function() rawset(tel, "note", function() end) end)
            end
            telemetryStubbed = true
            return
        end

        -- Fallback: stub u19:Note (final note delivery). u19 is the Packets
        -- notes item that Telemetry.note() calls. Try to find it via the
        -- Packets module.
        local ok2, pkt = pcall(function() return requireFn("Libraries", "Packets") end)
        if ok2 and pkt then
            -- u19 might be accessible as pkt.Note or similar
            if pkt.Note then
                pcall(function() rawset(pkt, "Note", function() end) end)
            end
            telemetryStubbed = true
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
        stubTelemetry()
    end

    local function stopFlying(hum)
        if not isFlying then return end
        isFlying = false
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
