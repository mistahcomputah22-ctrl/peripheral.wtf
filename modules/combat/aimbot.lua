--!optimize 2
--!nocheck

return function(Ctx)
    local Services         = Ctx.Services
    local ReplicatedStorage = Services.ReplicatedStorage
    local LocalPlayer      = Services.LocalPlayer
    local clamp            = Ctx.Math.clamp
    local huge             = Ctx.Math.huge
    local V2               = Ctx.Math.V2
    local V3               = Ctx.Math.V3
    local mabs             = Ctx.Math.mabs
    local msqrt            = Ctx.Math.msqrt
    local Constants        = Ctx.Constants
    local State            = Ctx.State
    local globals          = Ctx.globals
    local WorldToScreen    = Ctx.Utils.WorldToScreen
    local IsTeammate       = Ctx.ESP.IsTeammate
    local IsVisible        = Ctx.ESP.IsVisible
    local FetchPlayerClass = Ctx.Misc.FetchPlayerClass
    local getPlayerChar    = Ctx.Misc.getPlayerChar
    local Combat           = Ctx.Combat

    local _resolveTargetRP = RaycastParams.new()
    _resolveTargetRP.FilterType = Enum.RaycastFilterType.Exclude

    local _resolveFilter = { false, false }
    local ABS_GRAV = mabs(Constants.projectile_grav)

    local function getMouseSensitivity()
        local ok, value = pcall(function()
            return UserSettings().GameSettings.MouseSensitivity
        end)
        if ok and type(value) == "number" and value > 0 then return value end
        return nil
    end

    local function getCurrentChar()
        local pc = State.PlayerClass
        if pc and pc.Character then return pc.Character end
        if type(getPlayerChar) == "function" then
            local ok, char = pcall(getPlayerChar)
            if ok then return char end
        end
        return nil
    end

    local function getCameraInstance()
        local cam = State.cameraInstance
        if cam and cam.Instance then return cam.Instance end
        local ok, Cameras = pcall(require, ReplicatedStorage.Client.Libraries.Cameras)
        if ok and Cameras then
            local ok2, charCam = pcall(function() return Cameras:GetCamera("Character") end)
            if ok2 and charCam and charCam.Instance then
                State.cameraInstance = charCam
                return charCam.Instance
            end
        end
        return Services.Camera
    end

    local function getZoomMultiplier()
        local char = getCurrentChar()
        if not char or not char.Zooming then return 1 end
        local camera = getCameraInstance()
        if not camera then return 1 end
        local ok, fov = pcall(function() return camera.FieldOfView end)
        if not ok or type(fov) ~= "number" then return 1 end
        return math.clamp(math.tan(math.rad(fov)) / 2.7474774194546216, 0.2, 1)
    end

    local keybindsModule
    local function getAimSpeedFraction()
        local char = getCurrentChar()
        if not char or not char.Zooming then return 1 end

        if keybindsModule == nil then
            local ok, mod = pcall(require, ReplicatedStorage.Client.Configs.Keybinds)
            keybindsModule = (ok and mod) or false
        end
        if not keybindsModule then return 1 end

        local ok, bind = pcall(function()
            return keybindsModule:GetBind("Aim Down Sights")
        end)
        if not ok or type(bind) ~= "table" then return 1 end

        local setting = bind["First Person Aim Speed"]
        local value = type(setting) == "table" and setting.Value or setting
        if type(value) ~= "number" or value <= 0 then return 1 end
        return math.clamp(value / 100, 0.05, 1)
    end

    -- AR2 rotates the camera by 0.2 degrees per mouse pixel scaled by the
    -- user's sensitivity, aimed zoom and ADS aim speed. Convert an angular
    -- delta into the raw mousemoverel value that produces it (same formula
    -- ARS.RED's working aimbot uses).
    local function mouseMoveRad(x, y)
        if type(mousemoverel) ~= "function" then return false end
        local sensitivity = getMouseSensitivity()
        if not sensitivity then return false end
        local rad       = math.rad(0.2)
        local zoom      = getZoomMultiplier()
        local aimSpeed  = getAimSpeedFraction()
        local fracX     = (x / rad) / zoom / aimSpeed
        local fracY     = (y / rad) / zoom / aimSpeed
        pcall(mousemoverel, -fracX / sensitivity, -fracY / sensitivity)
        return true
    end

    local function ResolveTargetPart(data, origin)
        if not data.Character then return data.Head end

        local priority = globals.Aimbot.Priority
        local preferred = priority and priority[1]
        if preferred == "Head" and data.Head then return data.Head end
        if preferred == "HumanoidRootPart" and data.Root then return data.Root end
        if type(preferred) == "string" then
            local chosen = data.Character:FindFirstChild(preferred)
            if chosen and chosen:IsA("BasePart") then return chosen end
        end

        origin = origin or Services.Camera.CFrame.Position
        local rp = _resolveTargetRP
        _resolveFilter[1] = LocalPlayer.Character
        _resolveFilter[2] = data.Character
        rp.FilterDescendantsInstances = _resolveFilter

        local best, bestD = nil, -huge
        for _, name in ipairs(State.CharacterTargets) do
            local part = data.Character:FindFirstChild(name)
            if part and part:IsA("BasePart") then
                local hit = workspace:Raycast(origin, part.Position - origin, rp)
                if not hit then return part end
                if hit.Distance > bestD then bestD = hit.Distance; best = part end
            end
        end
        return best or data.Head or data.Root
    end

    local function IsValidESPTarget(player, data)
        if not player or player == LocalPlayer then return false end
        if not data or not data.Character or not data.Character.Parent then return false end
        if not data.Root or not data.Head then return false end
        if globals.Aimbot.TeamCheck and IsTeammate(player) then return false end

        local ar2Char = State.AR2CharacterCache[player.UserId]
        if ar2Char then
            local healthObj = rawget(ar2Char, "Health")
            if type(healthObj) == "table" then
                local realHealth = tonumber(rawget(healthObj, "Value")) or 0
                if realHealth <= 0 then return false end
            end
            if rawget(ar2Char, "IsDead") == true then return false end
        else
            local humanoid = data.Humanoid
            if not humanoid or humanoid.Health <= 0 then return false end
        end

        return true
    end

    local function FindNewTarget(mousePos, camPos)
        local bestTarget, bestPart, bestMetric, bestScreenPos = nil, nil, huge, nil
        local aim       = globals.Aimbot
        local modeFOV   = aim.Mode == "FOV"
        local fovSq     = aim.FOV * aim.FOV
        local maxDistSq = globals.ESP.MaxDistance * globals.ESP.MaxDistance
        local mx, my    = mousePos.X, mousePos.Y

        for player, data in pairs(State.ESPObjects) do
            if not IsValidESPTarget(player, data) then continue end
            local part = ResolveTargetPart(data, camPos)
            if not part then continue end

            local pos = part.Position
            local screenPos, onScreen = WorldToScreen(pos)
            if not onScreen then continue end

            if not globals.Wallbang.Enabled and aim.VisibleOnly
                and not IsVisible(part, data.Character, camPos, true) then
                continue
            end

            local metric
            if modeFOV then
                local dx, dy = screenPos.X - mx, screenPos.Y - my
                metric = dx * dx + dy * dy
                if metric > fovSq then continue end
            else
                local dx, dy, dz = pos.X - camPos.X, pos.Y - camPos.Y, pos.Z - camPos.Z
                metric = dx * dx + dy * dy + dz * dz
                if metric > maxDistSq then continue end
            end

            if metric < bestMetric then
                bestMetric    = metric
                bestTarget    = player
                bestPart      = part
                bestScreenPos = V2(screenPos.X, screenPos.Y)
            end
        end

        return bestTarget, bestPart, bestMetric, bestScreenPos
    end

    local function GetClosestPlayer(mousePos)
        local camPos = Services.Camera.CFrame.Position

        if State.CurrentTarget and State.CurrentTargetPart then
            local data = State.ESPObjects[State.CurrentTarget]
            if IsValidESPTarget(State.CurrentTarget, data) then
                local aim = globals.Aimbot
                local preferred = aim.Priority and aim.Priority[1]
                local needResolve = not State.CurrentTargetPart:IsDescendantOf(data.Character)
                if not needResolve and preferred == "Head" and data.Head
                    and State.CurrentTargetPart ~= data.Head then
                    needResolve = true
                elseif not needResolve and preferred == "HumanoidRootPart" and data.Root
                    and State.CurrentTargetPart ~= data.Root then
                    needResolve = true
                end
                if needResolve then
                    State.CurrentTargetPart = ResolveTargetPart(data, camPos)
                end
                local part = State.CurrentTargetPart
                if part and part.Parent then
                    local pos = part.Position
                    local screenPos, onScreen = WorldToScreen(pos)
                    if onScreen then
                        local dx, dy = screenPos.X - mousePos.X, screenPos.Y - mousePos.Y
                        local inFOV = aim.Mode == "FOV" and (dx * dx + dy * dy) <= aim.FOV * aim.FOV
                        local ddx, ddy, ddz = pos.X - camPos.X, pos.Y - camPos.Y, pos.Z - camPos.Z
                        local inDist = aim.Mode ~= "FOV"
                            and (ddx * ddx + ddy * ddy + ddz * ddz) <= globals.ESP.MaxDistance * globals.ESP.MaxDistance
                        local visible = globals.Wallbang.Enabled or not aim.VisibleOnly
                            or IsVisible(part, data.Character, camPos, true)
                        if (inFOV or inDist) and visible then
                            State.CurrentTargetScreenPos = V2(screenPos.X, screenPos.Y)
                            return State.CurrentTarget, part
                        end
                    end
                end
            end
        end

        State.CurrentTarget, State.CurrentTargetPart, _, State.CurrentTargetScreenPos = FindNewTarget(mousePos, camPos)
        return State.CurrentTarget, State.CurrentTargetPart
    end

    local function AimAt(targetPosition, mousePos)
        local target = State.CurrentTarget
        if not target or not targetPosition then return end

        local Camera = Services.Camera
        if not Camera then return end
        local camCFrame = Camera.CFrame
        local origin    = camCFrame.Position
        local aim       = globals.Aimbot

        local finalPos = targetPosition
        local usePred  = aim.Prediction
        local useDrop  = globals.BulletDropEnabled

        if usePred or useDrop then
            local vel = usePred and Combat.getSmoothedVelocity(target) or V3(0, 0, 0)
            if usePred and Combat.isStrafing(target) then vel = V3(0, vel.Y, 0) end

            local ox, oy, oz = origin.X, origin.Y, origin.Z
            local tx, ty, tz = finalPos.X, finalPos.Y, finalPos.Z
            local vx, vy, vz = vel.X, vel.Y, vel.Z
            local speed      = (State.bulletSpeed and State.bulletSpeed > 100) and State.bulletSpeed or 4700
            local halfG      = useDrop and (0.5 * ABS_GRAV) or 0

            local dx, dy, dz = tx - ox, ty - oy, tz - oz
            local t = msqrt(dx * dx + dy * dy + dz * dz) / speed
            for _ = 1, 12 do
                -- Scalar math avoids allocating a Vector3 on every iteration.
                local px = tx + vx * t
                local py = ty + vy * t + halfG * t * t
                local pz = tz + vz * t
                local ddx, ddy, ddz = px - ox, py - oy, pz - oz
                local newT = msqrt(ddx * ddx + ddy * ddy + ddz * ddz) / speed
                if mabs(newT - t) < 0.000015 then t = newT; break end
                t = newT
            end

            finalPos = V3(
                tx + vx * t,
                ty + vy * t + halfG * t * t,
                tz + vz * t
            )
        end

        -- Keep the snap-line endpoint in sync with the predicted aim point.
        local screenPos, onScreen = WorldToScreen(finalPos)
        State.CurrentTargetScreenPos = onScreen and V2(screenPos.X, screenPos.Y) or nil

        local dx, dy, dz = finalPos.X - origin.X, finalPos.Y - origin.Y, finalPos.Z - origin.Z
        local distSq = dx * dx + dy * dy + dz * dz
        if distSq < 0.01 then return end

        local goalCFrame = CFrame.lookAt(origin, finalPos)
        local goalPitch, goalYaw = goalCFrame:ToOrientation()
        local currPitch, currYaw = camCFrame:ToOrientation()

        local deltaYaw = goalYaw - currYaw
        deltaYaw = (deltaYaw + math.pi) % (math.pi * 2) - math.pi
        local deltaPitch = goalPitch - currPitch

        local sensitivity = clamp((tonumber(aim.Sensitivity) or 50) / 100, 0, 1)
        local ease        = 1 - math.pow(1 - clamp(sensitivity, 0.01, 1), 3)
        local stepYaw     = deltaYaw * ease
        local stepPitch   = deltaPitch * ease

        local stepMag = msqrt(stepYaw * stepYaw + stepPitch * stepPitch)
        if stepMag < 0.00005 then return end

        local maxStep = math.rad(3 + sensitivity * 15)
        if stepMag > maxStep then
            local scale = maxStep / stepMag
            stepYaw   *= scale
            stepPitch *= scale
        end

        mouseMoveRad(stepYaw, stepPitch)
    end

    local function getTriggerClass()
        local cls = FetchPlayerClass()
        if cls and cls.Character and cls.Character.Actions then return cls end

        local ok, pc = pcall(function()
            return require(ReplicatedStorage.Client.Classes.Players).get()
        end)
        if ok and pc and pc.Character and pc.Character.Actions then
            State.PlayerClass = pc
            State.playerClass = pc
            return pc
        end
        return nil
    end

    local function TriggerAction(state, cls)
        cls = cls or getTriggerClass()
        if not cls or not cls.Character or not cls.Character.Actions then return false end
        local ok = pcall(function()
            cls.Character.Actions.UseItem(cls.Character, state)
        end)
        return ok
    end

    local function getFireMode(cls)
        local item = cls and cls.Character and cls.Character.EquippedItem
        if not item then return nil end
        local inner = rawget(item, "__item") or item
        local mode = rawget(item, "FireMode")
        if mode == nil and type(inner) == "table" then mode = rawget(inner, "FireMode") end
        return type(mode) == "string" and mode or nil
    end

    local function isAutomatic(cls)
        local mode = getFireMode(cls)
        if not mode then return false end
        local lower = mode:lower()
        -- "Semiautomatic" also contains "auto", so exclude it explicitly.
        return lower:find("auto", 1, true) ~= nil and lower:find("semi", 1, true) == nil
    end

    local function RunTriggerbot(mousePos, camPos)
        local tb = globals.Triggerbot
        if not tb.Enabled then
            if State.triggerbotShooting then
                State.triggerbotShooting = false
                TriggerAction("End", State.triggerbotClass)
            end
            State.triggerbotClass      = nil
            State.triggerbotItem       = nil
            State.triggerbotPulseToken = nil
            return
        end

        local cls = getTriggerClass()
        if not cls then return end
        State.triggerbotClass = cls

        local item = cls.Character and cls.Character.EquippedItem
        if not item then
            State.triggerbotPulseToken = nil
            State.triggerbotItem = nil
            if State.triggerbotShooting then
                State.triggerbotShooting = false
                TriggerAction("End", cls)
            end
            return
        end

        local bestPart, bestDist = nil, huge
        local fovSq     = tb.FOV * tb.FOV
        local maxDistSq = tb.MaxDistance * tb.MaxDistance
        local mx, my    = mousePos.X, mousePos.Y

        for player, data in pairs(State.ESPObjects) do
            if player == LocalPlayer then continue end

            local hum = data.Humanoid
            if not (data.Character and data.Character.Parent and hum and hum.Health > 0) then continue end
            if tb.TeamCheck and IsTeammate(player) then continue end

            local part = data.Character:FindFirstChild(tb.TargetPart)
                or data.Character:FindFirstChild("HumanoidRootPart")
            if not part then continue end

            local pos = part.Position
            local screenPos, onScreen = WorldToScreen(pos)
            if not onScreen then continue end
            local sdx, sdy = screenPos.X - mx, screenPos.Y - my
            if sdx * sdx + sdy * sdy > fovSq then continue end

            local ddx, ddy, ddz = pos.X - camPos.X, pos.Y - camPos.Y, pos.Z - camPos.Z
            local distSq = ddx * ddx + ddy * ddy + ddz * ddz
            if tb.DistanceCheck and distSq > maxDistSq then continue end
            if tb.VisibleCheck and not IsVisible(part, data.Character, camPos, false) then continue end

            if distSq < bestDist then
                bestDist = distSq
                bestPart = part
            end
        end

        if not bestPart then
            State.triggerbotPulseToken = nil
            if State.triggerbotShooting then
                State.triggerbotShooting = false
                TriggerAction("End", cls)
            end
            State.triggerbotItem = nil
            return
        end

        local now = tick()

        -- New target/weapon: press the trigger and remember what we're using.
        if not State.triggerbotShooting or State.triggerbotItem ~= item then
            if State.triggerbotShooting then TriggerAction("End", cls) end
            State.triggerbotShooting   = true
            State.triggerbotItem       = item
            State.triggerbotLastShot   = now
            State.triggerbotPulseToken = nil
            TriggerAction("Begin", cls)
            return
        end

        -- Automatic weapons keep firing while Begin is held.
        if isAutomatic(cls) then return end

        -- Semi-auto / burst: release and press again at a fixed cadence.
        local interval = (tb.FireRate and tb.FireRate > 0) and (tb.FireRate / 1000) or 0.085
        if now - State.triggerbotLastShot < interval then return end

        State.triggerbotLastShot = now
        TriggerAction("End", cls)

        local token = {}
        State.triggerbotPulseToken = token
        task.delay(0.02, function()
            if not State.triggerbotShooting then return end
            if State.triggerbotPulseToken ~= token then return end
            State.triggerbotPulseToken = nil
            TriggerAction("Begin", State.triggerbotClass)
        end)
    end

    local function MatchesKey(input)
        return input.UserInputType == globals.Aimbot.Key or input.KeyCode == globals.Aimbot.Key
    end

    Combat.GetClosestPlayer = GetClosestPlayer
    Combat.AimAt            = AimAt
    Combat.RunTriggerbot    = RunTriggerbot
    Combat.MatchesKey       = MatchesKey
end
