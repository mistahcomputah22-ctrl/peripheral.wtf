--!optimize 2
--!nocheck

-- Magic Bullet / Wallbang support layer.
--
-- AR2 damage is server-authoritative: Bullets.Fire sends a "Bullet Fired"
-- packet carrying the client's Origin/Direction (plus ShotSeed/MoveBloom),
-- the server re-simulates the shot itself, and damage comes back on a
-- "Bullet Damage" packet. Client-side raycast filtering therefore cannot
-- create damage — the ONLY real through-cover kill mechanism is shifting the
-- sent ORIGIN so the server's own raycast has clear line of sight. That is
-- findWallbangOrigin below, consumed by silent_aim's Fire hook.
--
-- This module also provides the local-sim "see through walls" layer: with
-- the feature on, the game's own bullet raycast filter
-- (Raycasting.bulletCastLightFilter) ignores world geometry, so tracers,
-- impact effects, hit feedback and the game's LOS systems (reticle, aim
-- assist) behave as if walls were not there. Primary mechanism:
-- hookfunction the filter. Fallback (no hookfunction available): tag world
-- parts with the game's own "Bullets Penetrate" CollectionService tag,
-- which the same filter honors.

return function(Ctx)
    local Services          = Ctx.Services
    local State             = Ctx.State
    local World             = Ctx.World
    local globals           = Ctx.globals
    local Workspace         = Services.Workspace
    local CollectionService = Services.CollectionService
    local ReplicatedStorage = Services.ReplicatedStorage
    local clamp             = Ctx.Math.clamp
    local V3                = Ctx.Math.V3

    ------------------------------------------------------------------------
    -- Character detection (shared by the filter wrapper and the tagger)
    ------------------------------------------------------------------------

    -- Parts never change species, so memoize; weak keys let destroyed
    -- parts (and their entries) collect.
    local charCache = setmetatable({}, { __mode = "k" })

    local function isCharacterPart(part)
        local cached = charCache[part]
        if cached ~= nil then return cached end
        -- Humanoids only ever live in Models; checking IsA("Model") first
        -- avoids a child-scan on every ancestor. Depth-capped: character
        -- models sit a few levels under workspace at most.
        local node  = part.Parent
        local depth = 0
        local result = false
        while node and depth < 8 do
            if node:IsA("Model") and node:FindFirstChildOfClass("Humanoid") then
                result = true
                break
            end
            node = node.Parent
            depth = depth + 1
        end
        charCache[part] = result
        return result
    end

    ------------------------------------------------------------------------
    -- Origin-shift search — the actual wallbang mechanism
    ------------------------------------------------------------------------
    --
    -- The server raycasts from whatever Origin we send. When the direct
    -- muzzle->aim line is blocked, search for the SMALLEST muzzle offset
    -- that restores clear line of sight. Candidates are generated in
    -- increasing |offset| order — vertical first (cover is usually a
    -- vertical wall; going over/under it is the cheapest fix), then
    -- horizontal rings — so the first clear candidate found is also the
    -- least suspicious shift. Worst case is 1 direct + 4 radii x 10
    -- candidates = 41 native raycasts, and only on shots that are blocked.

    local shiftRP = RaycastParams.new()
    shiftRP.FilterType = Enum.RaycastFilterType.Exclude
    local _shiftFilter = {}

    local YAW_STEPS = 8
    local RADIUS_STEPS = 4
    local TAU = math.pi * 2

    local function lineClear(fromPos, toPos, shooterChar, targetChar)
        _shiftFilter[1] = shooterChar
        _shiftFilter[2] = targetChar
        shiftRP.FilterDescendantsInstances = _shiftFilter
        return Workspace:Raycast(fromPos, toPos - fromPos, shiftRP) == nil
    end

    -- Returns a shifted origin with clear line to aimPoint, or nil when no
    -- shift is needed (direct line already clear) or none was found within
    -- maxShift studs.
    local function findWallbangOrigin(origin, aimPoint, targetChar, maxShift)
        maxShift = clamp(tonumber(maxShift) or 16, 2, 128)
        local shooterChar = Services.LocalPlayer.Character

        if lineClear(origin, aimPoint, shooterChar, targetChar) then
            return nil
        end

        for step = 1, RADIUS_STEPS do
            local r = maxShift * (step / RADIUS_STEPS)

            -- Over the cover.
            local up = origin + V3(0, r, 0)
            if lineClear(up, aimPoint, shooterChar, targetChar) then return up end
            -- Under the cover (enemy in a pit / lower floor).
            local down = origin + V3(0, -r, 0)
            if lineClear(down, aimPoint, shooterChar, targetChar) then return down end

            -- Around the cover: one horizontal ring per radius, tilted up
            -- slightly so the ray clears low props on the way out.
            for i = 0, YAW_STEPS - 1 do
                local yaw = (i / YAW_STEPS) * TAU
                local cand = origin + V3(
                    math.cos(yaw) * r,
                    r * 0.25,
                    math.sin(yaw) * r
                )
                if lineClear(cand, aimPoint, shooterChar, targetChar) then
                    return cand
                end
            end
        end

        return nil
    end

    World.findWallbangOrigin = findWallbangOrigin

    ------------------------------------------------------------------------
    -- Local-sim filter hook (primary mechanism)
    ------------------------------------------------------------------------
    --
    -- bulletCastLightFilter's contract: return true = ignore this part in
    -- the cast. The wrapper runs the original first; when the original
    -- already ignores the part (water/mesh/loot/transparent) the result is
    -- passed through untouched. Otherwise, with the feature on, every
    -- non-character part is ignored — characters (players AND zombies, both
    -- carry Humanoids) stay hittable so tracers/hit feedback still land on
    -- bodies. Vehicles are not Humanoid-bearing and will be ignored while
    -- the feature is on; that only affects local visuals/ricochets.

    local filterHookedFn -- the original function object we hooked

    local function restoreFilterHook()
        if filterHookedFn then
            if type(isfunctionhooked) == "function"
                and type(restorefunction) == "function"
                and isfunctionhooked(filterHookedFn) then
                pcall(restorefunction, filterHookedFn)
            end
            filterHookedFn = nil
        end
    end

    local function installFilterHook()
        if filterHookedFn then return true end
        if type(hookfunction) ~= "function"
            or type(isfunctionhooked) ~= "function"
            or type(restorefunction) ~= "function" then
            return false
        end

        local ok, mod = pcall(require, ReplicatedStorage.Client.Libraries.Raycasting)
        if not ok or type(mod) ~= "table" then return false end

        local filter = rawget(mod, "bulletCastLightFilter")
        if type(filter) ~= "function" then return false end
        -- Never stack: if something else already hooked it, bail to the
        -- tagging fallback rather than double-wrap.
        if isfunctionhooked(filter) then return false end

        local original
        local okHook = pcall(function()
            original = hookfunction(filter, function(part, includeWater)
                local result = original(part, includeWater)
                if result then return true end
                if globals.Wallbang.Enabled and not isCharacterPart(part) then
                    return true
                end
                return result
            end)
        end)
        if not okHook or type(original) ~= "function" then return false end
        if not isfunctionhooked(filter) then return false end

        filterHookedFn = filter
        return true
    end

    ------------------------------------------------------------------------
    -- Tagging fallback (no hookfunction available)
    ------------------------------------------------------------------------

    local function removeCharacterWallbangTags(model)
        for _, part in ipairs(model:GetDescendants()) do
            if part:IsA("BasePart") and CollectionService:HasTag(part, "Bullets Penetrate") then
                CollectionService:RemoveTag(part, "Bullets Penetrate")
            end
        end
    end

    local function tagWallbangPart(part)
        if not part:IsA("BasePart") then return end
        if isCharacterPart(part) then return end
        if CollectionService:HasTag(part, "Bullets Penetrate") then return end
        CollectionService:AddTag(part, "Bullets Penetrate")
        State.wallbangTagged[part] = true
    end

    local function startWallbangTagging()
        if State.wallbangTagConn then return end
        for _, part in ipairs(workspace:GetDescendants()) do
            tagWallbangPart(part)
        end
        State.wallbangTagConn = workspace.DescendantAdded:Connect(function(d)
            if d:IsA("BasePart") then
                tagWallbangPart(d)
            elseif d:IsA("Humanoid") then
                local model = d.Parent
                if model and model:IsA("Model") then
                    removeCharacterWallbangTags(model)
                end
            end
        end)
    end

    local function stopWallbangTagging()
        if State.wallbangTagConn then
            State.wallbangTagConn:Disconnect()
            State.wallbangTagConn = nil
        end
        for part in pairs(State.wallbangTagged) do
            pcall(function()
                if part and part.Parent then
                    CollectionService:RemoveTag(part, "Bullets Penetrate")
                end
            end)
        end
        table.clear(State.wallbangTagged)
    end

    ------------------------------------------------------------------------
    -- Public surface
    ------------------------------------------------------------------------

    local function setWallbang(on)
        on = on and true or false
        globals.Wallbang.Enabled = on
        if on then
            -- Clear any stale tags from a previous fallback session before
            -- deciding which mechanism to use.
            stopWallbangTagging()
            if not installFilterHook() then
                startWallbangTagging()
            end
        else
            restoreFilterHook()
            stopWallbangTagging()
        end
    end

    local function cleanupWallbang()
        restoreFilterHook()
        stopWallbangTagging()
        globals.Wallbang.Enabled = false
    end

    local function getWallbangStatus()
        local hooked = filterHookedFn ~= nil
            and type(isfunctionhooked) == "function"
            and isfunctionhooked(filterHookedFn)
        local tagged = next(State.wallbangTagged) ~= nil
        return {
            enabled = globals.Wallbang.Enabled == true,
            mode    = hooked and "hook" or (tagged and "tags" or "off"),
            hooked  = hooked,
            tagged  = tagged,
        }
    end

    World.setWallbang         = setWallbang
    World.cleanupWallbang     = cleanupWallbang
    World.getWallbangStatus   = getWallbangStatus
    World.startWallbangTagging = startWallbangTagging
    World.stopWallbangTagging  = stopWallbangTagging
end