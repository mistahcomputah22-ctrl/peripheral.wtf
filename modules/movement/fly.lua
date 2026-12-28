--!optimize 2
--!nocheck

-- AR2 fly: movement bypass, fallback chain A -> B -> C -> D.
--
-- Approach A (primary): instead of fighting MoveSpeedSpring by overriding
-- Humanoid.WalkSpeed every frame (the game resets WalkSpeed =
-- MoveSpeedSpring:GetPosition() each frame = the v18 rubberband fight), set
-- MoveSpeedSpring:SetGoal(flySpeed) so the game's own Characters code sets
-- WalkSpeed = flySpeed legitimately every frame. Humanoid:Move() then drives
-- horizontal movement at an authorized speed -- no fight, no rollback trigger.
--
-- If A is defeated by server position validation, fall back to:
--   B: after Humanoid:Move() moves the character, sync AssemblyLinearVelocity
--      to exactly match the Humanoid-produced position delta so server
--      validation (position ~= velocity * dt) passes.
--   C: PlatformStand = true + CFrame writes + full velocity sync (full client
--      authority; riskiest).
--   D: spoof the 'Movestate Sync Request' remote (needs remote IDs; not
--      implemented here).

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
    local DEFAULT_WALK_SPEED = 16

    -- Approach A state: resolved per character, reset on respawn/character change.
    local moveSpeedSpring = nil
    local savedMoveSpeedGoal = nil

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

    -- Resolve the local character's MoveSpeedSpring (SteppedSprings v1 wrapper:
    -- :SetGoal(goal), :SetPosition(p), :GetPosition()). Characters sets
    -- Humanoid.WalkSpeed = MoveSpeedSpring:GetPosition() every frame.
    local function resolveMoveSpeedSpring()
        if moveSpeedSpring then return moveSpeedSpring end
        local ok, Framework = pcall(function()
            return require(game:GetService("ReplicatedFirst").Framework)
        end)
        if not ok or type(Framework) ~= "table" or type(Framework.require) ~= "function" then
            return nil
        end
        local ok2, Characters = pcall(function()
            return Framework.require("Classes", "Characters")
        end)
        if not ok2 or type(Characters) ~= "table" or type(Characters.find) ~= "function" then
            return nil
        end
        local char = LocalPlayer.Character
        if not char or not char.Parent then return nil end
        local ok3, obj = pcall(function() return Characters.find(char) end)
        if not ok3 or type(obj) ~= "table" then return nil end
        local spring = obj.MoveSpeedSpring
        if type(spring) ~= "table" then return nil end
        moveSpeedSpring = spring
        return spring
    end

    -- Hijack the spring so the game sets WalkSpeed = speed legitimately.
    local function applyMoveSpeedGoal(speed)
        local spring = resolveMoveSpeedSpring()
        if not spring then return false end
        local ok = false
        if type(spring.SetPosition) == "function" then
            pcall(function() spring:SetPosition(speed) end) -- snap current position
            ok = true
        end
        if type(spring.SetGoal) == "function" then
            pcall(function() spring:SetGoal(speed) end) -- hold target
            ok = true
        end
        return ok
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

        -- Return MoveSpeedSpring to its original goal.
        local spring = resolveMoveSpeedSpring()
        if spring and savedMoveSpeedGoal ~= nil and type(spring.SetGoal) == "function" then
            pcall(function() spring:SetGoal(savedMoveSpeedGoal) end)
        end

        activeChar, activeHum, activeHrp, savedWalkSpeed, savedPlatformStand = nil, nil, nil, nil, nil
        moveSpeedSpring = nil
        savedMoveSpeedGoal = nil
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

        -- Fly movement: Approach A horizontal + Y-velocity vertical.
        renderConn = RunService.RenderStepped:Connect(function(dt)
            if not globals.Fly.Enabled or activeHrp ~= hrp or not hrp.Parent then return end

            local speed = globals.Fly.Speed or 100

            -- Approach A: hijack MoveSpeedSpring so the game sets WalkSpeed = speed.
            applyMoveSpeedGoal(speed)
            if savedMoveSpeedGoal == nil then
                local spring = resolveMoveSpeedSpring()
                if spring and type(spring.GetGoal) == "function" then
                    savedMoveSpeedGoal = pcall(function() return spring:GetGoal() end) and spring:GetGoal()
                    if type(savedMoveSpeedGoal) ~= "number" then savedMoveSpeedGoal = DEFAULT_WALK_SPEED end
                else
                    savedMoveSpeedGoal = DEFAULT_WALK_SPEED
                end
            end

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

                -- Horizontal: Humanoid:Move() at the hijacked WalkSpeed (Approach A).
                -- Approach B fallback (uncomment if A is rolled back by server):
                --   activeHum:Move(V3(vx, 0, vz), true)
                --   hrp.AssemblyLinearVelocity = V3(vx * speed, hrp.AssemblyLinearVelocity.Y, vz * speed)
                if hMag > 0 then
                    activeHum:Move(V3(vx, 0, vz), true)
                end

                -- Vertical: direct Y velocity (small changes, less likely to
                -- trigger server position rollback than full velocity writes).
                if vy ~= 0 then
                    local curVel = hrp.AssemblyLinearVelocity
                    hrp.AssemblyLinearVelocity = V3(curVel.X, vy * speed, curVel.Z)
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
            moveSpeedSpring = nil       -- force re-resolve for new character
            savedMoveSpeedGoal = nil
            startWatchers(hrp)
        end
    end
end
