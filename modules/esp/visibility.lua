--!optimize 2
--!nocheck

return function(Ctx)
    local Services    = Ctx.Services
    local Workspace   = Services.Workspace
    local LocalPlayer = Services.LocalPlayer
    local clamp       = Ctx.Math.clamp
    local State       = Ctx.State
    local globals     = Ctx.globals
    local ESP         = Ctx.ESP

    local function IsTeammate(player)
        return LocalPlayer.Team ~= nil and player.Team == LocalPlayer.Team
    end

    local function getMaterialCost(material)
        return State.wallbangMaterials[material] or 1.5
    end

    local _wallbangExitRp = RaycastParams.new()
    _wallbangExitRp.FilterType = Enum.RaycastFilterType.Whitelist

    local _wallbangPenetrateRP = RaycastParams.new()
    _wallbangPenetrateRP.FilterType = Enum.RaycastFilterType.Blacklist

    local _wallbangFilterList = { false, false }

    local function resolveThroughWall(origin, targetPos, targetChar)
        local depth     = State.wallbangDepth
        local direction = targetPos - origin
        local remaining = direction.Magnitude
        local deflect   = direction.Unit
        local rayOrigin = origin
        local layers    = 0

        _wallbangFilterList[1] = LocalPlayer.Character
        _wallbangFilterList[2] = targetChar
        for i = 3, #_wallbangFilterList do _wallbangFilterList[i] = nil end

        local rp = _wallbangPenetrateRP
        rp.FilterDescendantsInstances = _wallbangFilterList

        while remaining > 0.5 and depth > 0 and layers < 16 do
            local result = workspace:Raycast(rayOrigin, deflect * math.min(remaining, 2000), rp)
            if not result then
                return true, rayOrigin + deflect * remaining, depth, deflect
            end

            local inst   = result.Instance
            local normal = result.Normal

            _wallbangExitRp.FilterDescendantsInstances = { inst }
            local backHit = workspace:Raycast(result.Position + deflect * 0.05, deflect * inst.Size.Magnitude, _wallbangExitRp)
            local thickness = backHit
                and (backHit.Position - result.Position).Magnitude
                or  inst.Size:Dot(normal:Abs())

            local cost = getMaterialCost(inst.Material) * thickness
            if cost > depth then
                return false, result.Position, 0, deflect
            end

            depth  -= cost
            layers += 1

            local drift = (1 - State.wallbangFalloff) * clamp(cost / State.wallbangDepth, 0, 0.15)
            deflect = (deflect + normal * drift).Unit

            local exitPoint = (backHit and backHit.Position or result.Position) + deflect * 0.15
            remaining = (targetPos - exitPoint).Magnitude
            rayOrigin = exitPoint

            _wallbangFilterList[#_wallbangFilterList + 1] = inst
        end

        table.clear(_wallbangFilterList)
        return depth > 0, rayOrigin, depth, deflect
    end

    local function IsVisible(targetPart, character, camPos, isAimbot)
        if not targetPart or not targetPart.Parent then
            if targetPart ~= nil then
                State.VisibilityCache[targetPart] = nil
            end
            return false
        end

        local pos = targetPart.Position

        if globals.Wallbang.Enabled then
            local canHit, _, remainingDepth, _ = resolveThroughWall(camPos, pos, character)
            return canHit and remainingDepth > 0
        end

        local cached = State.VisibilityCache[targetPart]
        if cached and type(cached.result) == "boolean" then
            local threshSq = State.VisPosThreshold * State.VisPosThreshold
            local cdx, cdy, cdz = camPos.X - cached.camPos.X, camPos.Y - cached.camPos.Y, camPos.Z - cached.camPos.Z
            local pdx, pdy, pdz = pos.X - cached.partPos.X, pos.Y - cached.partPos.Y, pos.Z - cached.partPos.Z
            if (cdx * cdx + cdy * cdy + cdz * cdz) < threshSq
            and (pdx * pdx + pdy * pdy + pdz * pdz) < threshSq
            and (tick() - cached.time) < State.VisCacheTTL then
                return cached.result
            end
        end

        if isAimbot then
            State.AimbotRaycastCount += 1
            if State.AimbotRaycastCount > State.MaxAimbotRaycasts then
                return cached and cached.result or false
            end
        else
            State.RaycastCount += 1
            if State.RaycastCount > State.MaxRaycastsPerFrame then
                return cached and cached.result or false
            end
        end

        State.IgnoreList[1] = LocalPlayer.Character
        State.IgnoreList[2] = character
        State.RayParams.FilterDescendantsInstances = State.IgnoreList

        local result  = Workspace:Raycast(camPos, pos - camPos, State.RayParams)
        local visible = result == nil
        local now     = tick()

        if cached then
            cached.result  = visible
            cached.camPos  = camPos
            cached.partPos = pos
            cached.time    = now
        else
            State.VisibilityCache[targetPart] = {
                result  = visible,
                camPos  = camPos,
                partPos = pos,
                time    = now,
            }
        end

        return visible
    end

    ESP.IsTeammate         = IsTeammate
    ESP.resolveThroughWall = resolveThroughWall
    ESP.IsVisible          = IsVisible
end
