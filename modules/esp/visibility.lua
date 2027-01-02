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
    local V3          = Ctx.Math.V3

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
    -- Reused instead of allocating a fresh { inst } per penetration layer.
    -- Assigning the filter list snapshots the array, so the same table can be
    -- rewritten and reassigned on every use.
    local _wallbangExitList = {}

    -- RaycastParams.FilterDescendantsInstances was renamed ExcludeInstances on
    -- newer clients; try both names so the filter applies under either API.
    local function applyFilter(rp, list)
        local ok = pcall(function() rp.FilterDescendantsInstances = list end)
        if not ok then pcall(function() rp.ExcludeInstances = list end) end
    end

    -- A wallbang resolve typically spends two raycasts per penetrated layer.
    -- IsVisible charges this flat cost against the frame's raycast budget so
    -- the penetration loop cannot flood the raycaster.
    local WALLBANG_CAST_COST = 2

    local function resolveThroughWall(origin, targetPos, targetChar)
        local depth     = State.wallbangDepth
        local direction = targetPos - origin
        local remaining = direction.Magnitude
        -- origin == targetPos gives a zero vector; Unit on it would throw.
        local deflect   = remaining > 0.0001 and direction.Unit or V3(0, 0, 1)
        local rayOrigin = origin
        local layers    = 0

        _wallbangFilterList[1] = LocalPlayer.Character
        _wallbangFilterList[2] = targetChar
        for i = 3, #_wallbangFilterList do _wallbangFilterList[i] = nil end

        local rp = _wallbangPenetrateRP
        applyFilter(rp, _wallbangFilterList)

        while remaining > 0.5 and depth > 0 and layers < 16 do
            local result = Workspace:Raycast(rayOrigin, deflect * math.min(remaining, 2000), rp)
            if not result then
                return true, rayOrigin + deflect * remaining, depth, deflect
            end

            local inst   = result.Instance
            local normal = result.Normal

            _wallbangExitList[1] = inst
            _wallbangExitList[2] = nil
            applyFilter(_wallbangExitRp, _wallbangExitList)
            local backHit = Workspace:Raycast(result.Position + deflect * 0.05, deflect * inst.Size.Magnitude, _wallbangExitRp)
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

        -- Wallbang resolves go through the same cache and budget as normal
        -- visibility; they only cost more per resolve (multi-raycast
        -- penetration loop), which WALLBANG_CAST_COST accounts for.
        -- Read the toggle once; it can't change between the two uses below
        -- (no yield in between), so this is behavior-identical.
        local wallbangOn = globals.Wallbang.Enabled
        local cost = wallbangOn and WALLBANG_CAST_COST or 1

        if isAimbot then
            State.AimbotRaycastCount += cost
            if State.AimbotRaycastCount > State.MaxAimbotRaycasts then
                return cached and cached.result or false
            end
        else
            State.RaycastCount += cost
            if State.RaycastCount > State.MaxRaycastsPerFrame then
                return cached and cached.result or false
            end
        end

        local visible
        if wallbangOn then
            local canHit, _, remainingDepth, _ = resolveThroughWall(camPos, pos, character)
            visible = canHit and remainingDepth > 0
        else
            -- RaycastParams filter list (FilterDescendantsInstances / ExcludeInstances
            -- depending on client API version); blacklist-style entity filter.
            State.IgnoreList[1] = LocalPlayer.Character
            State.IgnoreList[2] = character
            applyFilter(State.RayParams, State.IgnoreList)

            local result = Workspace:Raycast(camPos, pos - camPos, State.RayParams)
            visible = result == nil
        end

        local now = tick()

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
