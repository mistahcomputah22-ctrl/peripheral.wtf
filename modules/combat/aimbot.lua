--!optimize 2
--!nocheck

return function(Ctx)
    local Services         = Ctx.Services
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
    local Combat           = Ctx.Combat

    local _resolveTargetRP = RaycastParams.new()
    _resolveTargetRP.FilterType = Enum.RaycastFilterType.Exclude

    local _resolveFilter = { false, false }
    local ABS_GRAV = mabs(Constants.projectile_grav)
    local function ResolveTargetPart(data, origin)
        if not data.Character then return data.Head end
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
            if data and data.Character and data.Character.Parent
                and compareinstances(data.Character, data.Character) then
                if not State.CurrentTargetPart:IsDescendantOf(data.Character) then
                    State.CurrentTargetPart = ResolveTargetPart(data, camPos)
                end
                local part = State.CurrentTargetPart
                if part and data.Humanoid and data.Humanoid.Health > 0
                    and (not globals.Aimbot.TeamCheck or not IsTeammate(State.CurrentTarget)) then
                    local pos = part.Position
                    local screenPos, onScreen = WorldToScreen(pos)
                    if onScreen then
                        local aim = globals.Aimbot
                        local dx, dy = screenPos.X - mousePos.X, screenPos.Y - mousePos.Y
                        local inFOV = aim.Mode == "FOV" and (dx * dx + dy * dy) <= aim.FOV * aim.FOV
                        local ddx, ddy, ddz = pos.X - camPos.X, pos.Y - camPos.Y, pos.Z - camPos.Z
                        local inDist = aim.Mode ~= "FOV"
                            and (ddx * ddx + ddy * ddy + ddz * ddz) <= globals.ESP.MaxDistance * globals.ESP.MaxDistance
                        local visible = globals.Wallbang.Enabled or not aim.VisibleOnly
                            or IsVisible(part, data.Character, camPos)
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
        if not State.CurrentTargetScreenPos then return end

        if globals.Aimbot.Prediction and State.CurrentTarget then
            local vel = Combat.getSmoothedVelocity(State.CurrentTarget)
            if Combat.isStrafing(State.CurrentTarget) then vel = V3(0, vel.Y, 0) end

            local origin      = Services.Camera.CFrame.Position
            local ox, oy, oz  = origin.X, origin.Y, origin.Z
            local tx, ty, tz  = targetPosition.X, targetPosition.Y, targetPosition.Z
            local vx, vy, vz  = vel.X, vel.Y, vel.Z
            local speed       = State.bulletSpeed
            local halfG       = 0.5 * ABS_GRAV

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

            local finalPos = V3(
                tx + vx * t,
                ty + vy * t + halfG * t * t,
                tz + vz * t
            )
            local screenPos, onScreen = WorldToScreen(finalPos)
            if onScreen then State.CurrentTargetScreenPos = V2(screenPos.X, screenPos.Y) end
        end

        local delta = State.CurrentTargetScreenPos - mousePos
        if delta.Magnitude < 1 then return end

        local t          = clamp(globals.Aimbot.Sensitivity / 100, 0.01, 1.0)
        local ease       = 1 - math.pow(1 - t, 3)
        local maxStep    = t * 22
        local moveAmount = delta * ease
        if moveAmount.Magnitude > maxStep then moveAmount = moveAmount.Unit * maxStep end
    end

    local ReplicatedStorage = Services.ReplicatedStorage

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
