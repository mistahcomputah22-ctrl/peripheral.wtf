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

    local function ResolveTargetPart(data)
        if not data.Character then return data.Head end
        local origin = Services.Camera.CFrame.Position
        local rp     = _resolveTargetRP
        rp.FilterDescendantsInstances = { LocalPlayer.Character, data.Character }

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

        for player, data in pairs(State.ESPObjects) do
            if not IsValidESPTarget(player, data) then continue end
            local part = ResolveTargetPart(data)
            if not part then continue end

            local screenPos, onScreen = WorldToScreen(part.Position)
            if not onScreen then continue end

            if not globals.Wallbang.Enabled and globals.Aimbot.VisibleOnly
                and not IsVisible(part, data.Character, camPos, true) then
                continue
            end

            local screenV2 = V2(screenPos.X, screenPos.Y)
            local metric

            if globals.Aimbot.Mode == "FOV" then
                metric = (screenV2 - mousePos).Magnitude
                if metric > globals.Aimbot.FOV then continue end
            else
                metric = (camPos - part.Position):Dot(camPos - part.Position)
                if metric > globals.ESP.MaxDistance * globals.ESP.MaxDistance then continue end
            end

            if metric < bestMetric then
                bestMetric    = metric
                bestTarget    = player
                bestPart      = part
                bestScreenPos = screenV2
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
                    State.CurrentTargetPart = ResolveTargetPart(data)
                end
                local part = State.CurrentTargetPart
                if part and data.Humanoid and data.Humanoid.Health > 0
                    and (not globals.Aimbot.TeamCheck or not IsTeammate(State.CurrentTarget)) then
                    local screenPos, onScreen = WorldToScreen(part.Position)
                    if onScreen then
                        local screenV2  = V2(screenPos.X, screenPos.Y)
                        local distMouse = (screenV2 - mousePos).Magnitude
                        local inFOV     = globals.Aimbot.Mode == "FOV" and distMouse <= globals.Aimbot.FOV
                        local inDist    = globals.Aimbot.Mode ~= "FOV" and (camPos - part.Position).Magnitude <= globals.ESP.MaxDistance
                        local visible   = globals.Wallbang.Enabled or not globals.Aimbot.VisibleOnly or IsVisible(part, data.Character, camPos)
                        if (inFOV or inDist) and visible then
                            State.CurrentTargetScreenPos = screenV2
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

            local origin = Services.Camera.CFrame.Position
            local absG   = mabs(Constants.projectile_grav)
            local t      = (targetPosition - origin).Magnitude / State.bulletSpeed
            for _ = 1, 12 do
                local predicted = targetPosition + vel * t
                predicted       = V3(predicted.X, predicted.Y + 0.5 * absG * t * t, predicted.Z)
                local newT      = (predicted - origin).Magnitude / State.bulletSpeed
                if mabs(newT - t) < 0.000015 then t = newT; break end
                t = newT
            end

            local finalPos = targetPosition + vel * t
            finalPos       = V3(finalPos.X, finalPos.Y + 0.5 * absG * t * t, finalPos.Z)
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

    local function TriggerAction(state)
        local cls = State.playerClass or FetchPlayerClass()
        if not cls then return end
        pcall(function()
            cls.Character.Actions.UseItem(cls.Character, state)
        end)
    end

    local function RunTriggerbot(mousePos, camPos)
        if not globals.Triggerbot.Enabled then
            if State.triggerbotShooting then
                State.triggerbotShooting = false
                TriggerAction("End")
            end
            State.playerClass = nil
            return
        end

        if not State.playerClass then FetchPlayerClass() end

        local bestPart, bestDist = nil, huge

        for player, data in pairs(State.ESPObjects) do
            if player == LocalPlayer then continue end

            local hum = data.Humanoid
            if not (data.Character and data.Character.Parent and hum and hum.Health > 0) then continue end
            if globals.Triggerbot.TeamCheck and IsTeammate(player) then continue end

            local part = data.Character:FindFirstChild(globals.Triggerbot.TargetPart)
                or data.Character:FindFirstChild("HumanoidRootPart")
            if not part then continue end

            local screenPos, onScreen = WorldToScreen(part.Position)
            if not onScreen then continue end
            if (V2(screenPos.X, screenPos.Y) - mousePos).Magnitude > globals.Triggerbot.FOV then continue end

            local dist3D = (part.Position - camPos).Magnitude
            if globals.Triggerbot.DistanceCheck and dist3D > globals.Triggerbot.MaxDistance then continue end
            if globals.Triggerbot.VisibleCheck and not IsVisible(part, data.Character, camPos, false) then continue end

            if dist3D < bestDist then
                bestDist = dist3D
                bestPart = part
            end
        end

        if bestPart then
            if not State.triggerbotShooting then
                State.triggerbotShooting = true
                TriggerAction("Begin")
            end
        else
            if State.triggerbotShooting then
                State.triggerbotShooting = false
                TriggerAction("End")
            end
        end
    end

    local function MatchesKey(input)
        return input.UserInputType == globals.Aimbot.Key or input.KeyCode == globals.Aimbot.Key
    end

    Combat.GetClosestPlayer = GetClosestPlayer
    Combat.AimAt            = AimAt
    Combat.RunTriggerbot    = RunTriggerbot
    Combat.MatchesKey       = MatchesKey
end
