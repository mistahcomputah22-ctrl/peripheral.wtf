--!optimize 2
--!nocheck

-- AR2 No Recoil controller.
--
-- Paths, in preference order. Only one is ever active at a time so the
-- slider percentage never compounds:
--
--   camera     The visible camera kick lives in CharacterCamera.Step, inside
--              a firearmRecoilProcess upvalue that mutates a shared Pitch/Yaw
--              table. The preferred path wraps that processor, measures its
--              angular delta, and queues the opposite rotation. The queue is
--              drained before the next camera step through mousemoverel; when
--              mouse input is unavailable the delta is rolled back on the
--              rotation table directly at shot time.
--   recoildata Scales the equipped weapon's RecoilData stats through a proxy.
--   fire       Scales the impulse values returned by the getFireImpulse
--              upvalue on Bullets.Fire.
--
-- Performance notes (per-shot / per-frame paths):
--   * the shot wrapper does no pcall, no closure allocation and no string
--     work. Pitch/Yaw keys are cached against the rotation table identity
--     and only re-resolved when the game swaps that table out.
--   * sensitivity / zoom / ADS speed used to be pcall'd with a fresh closure
--     on every shot and every flush. They are read through hoisted,
--     closure-free accessors and cached with a short TTL instead.
--   * the 1 s watchdog checks hook identity cheaply and only reruns the full
--     lookup (module requires + upvalue scans) when the hook is actually
--     gone, the camera was rebuilt, or a respawn marked the cache dirty.

return function(Ctx)
    local Reflection = Ctx.Reflection
    if type(Reflection) ~= "table" then
        error("[peripheral.wtf] core/reflection.lua must load before no_recoil.lua")
    end

    local Services          = Ctx.Services
    local RunService        = Services.RunService
    local ReplicatedStorage = Services.ReplicatedStorage
    local State             = Ctx.State
    local Combat            = Ctx.Combat
    local getPlayerChar     = Ctx.Misc.getPlayerChar
    local readUpvalue       = Reflection.readUpvalue
    local setUpvalue        = Reflection.setUpvalue
    local functionName      = Reflection.functionName
    local getConstants      = Reflection.getConstants
    local constantText      = Reflection.constantText

    local RECOIL_BIND_NAME     = "peripheral_no_recoil"
    local RECOIL_BIND_PRIORITY = 9
    local RECOIL_QUEUE_TTL     = 0.35
    local MAX_QUEUE_RAD        = math.rad(35)
    local MAX_QUEUE_RAD_SQ     = MAX_QUEUE_RAD * MAX_QUEUE_RAD
    local MAX_UPVALUES         = 96
    local MOUSE_RAD_PER_PIXEL  = math.rad(0.2)
    local DEFAULT_FOV_TAN      = 2.7474774194546216
    local FIRE_FALLBACK_SLOT   = 9
    local INPUT_TTL            = 1

    -- Hoisted, closure-free accessors. pcall(fn, ...) with a pre-existing
    -- function allocates nothing, unlike pcall(function() ... end) which
    -- builds a closure on every call.
    local function readSensitivityRaw()
        return UserSettings().GameSettings.MouseSensitivity
    end

    local function getCamerasRaw()
        return require(ReplicatedStorage.Client.Libraries.Cameras)
    end

    local function getCharacterCameraRaw(cameras)
        return cameras:GetCamera("Character")
    end

    local function getFireModuleRaw()
        return require(ReplicatedStorage.Client.Libraries.Bullets)
    end

    local function readCameraFOVRaw(camera)
        return camera.Instance.FieldOfView
    end

    local function readCameraFOVDirectRaw(camera)
        return camera.FieldOfView
    end

    local function getRecoilDataRaw(inner)
        return inner.RecoilData
    end

    local function setRecoilDataRaw(inner, value)
        inner.RecoilData = value
    end

    -- Forward declaration: assigned in the apply section below; the watchdog
    -- above it in file order calls this when a hook needs reasserting.
    local applyNoRecoilInternal

    local RECOIL_STAT_KEYS = {
        kickupspeed           = true,
        kickupforce           = true,
        kickupbounce          = true,
        kickupguninfluence    = true,
        kickupcamerainfluence = true,
        shiftforce            = true,
        raiseforce            = true,
        slideforce            = true,
        rollbias              = true,
    }

    ------------------------------------------------------------------
    -- Character access
    ------------------------------------------------------------------

    local function getCharacter()
        if type(getPlayerChar) == "function" then
            local ok, char = pcall(getPlayerChar)
            if ok and char then return char end
        end
        return Services.LocalPlayer and Services.LocalPlayer.Character or nil
    end

    ------------------------------------------------------------------
    -- Cached input math: sensitivity / zoom / ADS speed
    ------------------------------------------------------------------

    local cachedSensitivity
    local sensitivityReadAt = 0

    local function getSensitivity()
        local now = tick()
        if cachedSensitivity and now - sensitivityReadAt < INPUT_TTL then
            return cachedSensitivity
        end
        local ok, value = pcall(readSensitivityRaw)
        if ok and type(value) == "number" and value > 0 then
            cachedSensitivity = value
        else
            cachedSensitivity = nil
        end
        sensitivityReadAt = now
        return cachedSensitivity
    end

    -- Zoom narrows the angular effect of one mouse pixel proportionally to
    -- the FOV. Falls back to 1 when the camera instance is unavailable, which
    -- also keeps the harness fixtures (plain tables) on the cheap path.
    local function getZoomMultiplier()
        local char = getCharacter()
        if not char or not char.Zooming then return 1 end
        local camera = State.cameraInstance
        if not camera then return 1 end

        local ok, fov = pcall(readCameraFOVRaw, camera)
        if not ok or type(fov) ~= "number" then
            local ok2, direct = pcall(readCameraFOVDirectRaw, camera)
            fov = (ok2 and type(direct) == "number") and direct or nil
        end
        if not fov then return 1 end
        return math.clamp(math.tan(math.rad(fov)) / DEFAULT_FOV_TAN, 0.2, 1)
    end

    local keybindsModule = false -- false = not loaded yet, nil = load failed
    local cachedAimSpeed = 1
    local aimSpeedReadAt = 0

    local function readAimBindRaw()
        return keybindsModule:GetBind("Aim Down Sights")
    end

    local function getAimSpeedFraction()
        local char = getCharacter()
        if not char or not char.Zooming then return 1 end

        local now = tick()
        if now - aimSpeedReadAt < INPUT_TTL then return cachedAimSpeed end
        aimSpeedReadAt = now

        if keybindsModule == false then
            local ok, mod = pcall(require, ReplicatedStorage.Client.Configs.Keybinds)
            keybindsModule = (ok and type(mod) == "table") and mod or nil
        end
        if not keybindsModule then
            cachedAimSpeed = 1
            return 1
        end

        local ok, bind = pcall(readAimBindRaw)
        local speed = 1
        if ok and type(bind) == "table" then
            local setting = bind["First Person Aim Speed"]
            local value = type(setting) == "table" and setting.Value or setting
            if type(value) == "number" and value > 0 then
                speed = math.clamp(value / 100, 0.05, 1)
            end
        end
        cachedAimSpeed = speed
        return speed
    end

    ------------------------------------------------------------------
    -- Rotation table key resolution (cached per table identity)
    ------------------------------------------------------------------

    local rotDataCached
    local pitchKeyCached
    local yawKeyCached

    local function invalidateRotationKeys()
        rotDataCached  = nil
        pitchKeyCached = nil
        yawKeyCached   = nil
    end

    local function scanRotationKey(data, needle)
        for key, value in next, data do
            if type(value) == "number" and type(key) == "string"
                and key:lower():find(needle, 1, true) then
                return key
            end
        end
        return nil
    end

    local function resolveRotationKey(data, canonical, stateHint, needle)
        if type(data[canonical]) == "number" then return canonical end
        if type(stateHint) == "string" and type(data[stateHint]) == "number" then
            return stateHint
        end
        return scanRotationKey(data, needle)
    end

    -- Returns the Pitch/Yaw keys for this rotation table. Fast path is two
    -- type checks; the table scan only runs once per table identity.
    local function ensureRotationKeys(data)
        if data == rotDataCached and pitchKeyCached
            and type(data[pitchKeyCached]) == "number" then
            return pitchKeyCached, yawKeyCached
        end

        rotDataCached = data
        if type(data) ~= "table" then
            pitchKeyCached, yawKeyCached = nil, nil
            return nil, nil
        end

        pitchKeyCached = resolveRotationKey(data, "Pitch", State.cameraPitchKey, "pitch")
        yawKeyCached   = resolveRotationKey(data, "Yaw",   State.cameraYawKey,   "yaw")

        State.cameraPitchKey = pitchKeyCached
        State.cameraYawKey   = yawKeyCached
        return pitchKeyCached, yawKeyCached
    end

    ------------------------------------------------------------------
    -- Recoil counter-queue (drained by the render-step flush)
    ------------------------------------------------------------------

    local recoilQueueX = 0
    local recoilQueueY = 0
    local lastRecoilAt = 0
    local renderConn = nil

    local function clearRecoilQueue()
        recoilQueueX = 0
        recoilQueueY = 0
    end

    local function queueRecoil(dx, dy)
        recoilQueueX += dx
        recoilQueueY += dy
        local magSq = recoilQueueX * recoilQueueX + recoilQueueY * recoilQueueY
        if magSq > MAX_QUEUE_RAD_SQ then
            local scale = MAX_QUEUE_RAD / math.sqrt(magSq)
            recoilQueueX *= scale
            recoilQueueY *= scale
        end
        lastRecoilAt = tick()
    end

    -- A queued delta is the desired camera rotation in radians. Convert it to
    -- raw mouse input using the same 0.2 deg/pixel, zoom, ADS and sensitivity
    -- formula as the aimbot. All input lookups here are cached; this runs at
    -- most once per frame and only while a queue is pending.
    local function flushRecoilQueue()
        if recoilQueueX == 0 and recoilQueueY == 0 then return end
        if tick() - lastRecoilAt > RECOIL_QUEUE_TTL then
            clearRecoilQueue()
            return
        end

        local dx, dy = recoilQueueX, recoilQueueY
        clearRecoilQueue()

        if type(mousemoverel) == "function" then
            local sensitivity = getSensitivity()
            if sensitivity then
                local zoom = getZoomMultiplier()
                local aimSpeed = getAimSpeedFraction()
                local ok = pcall(mousemoverel,
                    -(dx / MOUSE_RAD_PER_PIXEL) / zoom / aimSpeed / sensitivity,
                    -(dy / MOUSE_RAD_PER_PIXEL) / zoom / aimSpeed / sensitivity)
                if ok then return end
            end
        end

        -- Mouse input failed after the queue was built. Apply the desired
        -- rotation to the shared table instead so the shot still counters.
        local data = State.cameraRotationData
        if type(data) ~= "table" then return end
        local pitchKey, yawKey = ensureRotationKeys(data)
        if pitchKey and type(data[pitchKey]) == "number" then
            data[pitchKey] += dy
        end
        if yawKey and type(data[yawKey]) == "number" then
            data[yawKey] += dx
        end
    end

    ------------------------------------------------------------------
    -- Render-step binding for the flush
    ------------------------------------------------------------------

    local function ensureRecoilRenderStep()
        if type(mousemoverel) ~= "function" then return false end
        if Combat.recoilRenderBound then return true end

        if type(RunService.BindToRenderStep) == "function" then
            local ok = pcall(RunService.UnbindFromRenderStep, RunService, RECOIL_BIND_NAME)
            if ok then
                ok = pcall(RunService.BindToRenderStep, RunService,
                    RECOIL_BIND_NAME, RECOIL_BIND_PRIORITY, flushRecoilQueue)
            end
            if ok then
                Combat.recoilRenderBound = true
                Combat.recoilRenderConn  = nil
                return true
            end
        end

        if RunService.RenderStepped and type(RunService.RenderStepped.Connect) == "function" then
            local ok, conn = pcall(RunService.RenderStepped.Connect,
                RunService.RenderStepped, flushRecoilQueue)
            if ok and conn then
                renderConn = conn
                Combat.recoilRenderBound = true
                Combat.recoilRenderConn  = conn
                return true
            end
        end
        return false
    end

    local function releaseRecoilRenderStep()
        if renderConn then
            pcall(renderConn.Disconnect, renderConn)
            if Combat.recoilRenderConn == renderConn then
                Combat.recoilRenderConn = nil
            end
            renderConn = nil
        end
        pcall(RunService.UnbindFromRenderStep, RunService, RECOIL_BIND_NAME)
        Combat.recoilRenderBound = false
        Combat.recoilRenderConn  = nil
        clearRecoilQueue()
    end

    ------------------------------------------------------------------
    -- Camera processor discovery (cold path)
    ------------------------------------------------------------------

    local function isRecoilField(key)
        if type(key) ~= "string" then return false end
        local lower = key:lower()
        return lower:find("pitch", 1, true) ~= nil
            or lower:find("yaw", 1, true) ~= nil
    end

    local function hasRotationField(value)
        if type(value) ~= "table" then return false end
        for key, item in next, value do
            if type(item) == "number" and isRecoilField(key) then
                return true
            end
        end
        return false
    end

    local function findRotationData(fn)
        if type(fn) ~= "function" then return nil end

        local first = readUpvalue(fn, 1)
        if hasRotationField(first) then return first end

        for i = 2, 24 do
            local value, name = readUpvalue(fn, i)
            if value == nil and name == nil then break end
            if hasRotationField(value) then return value end
        end

        if type(first) == "table" then return first end
        return nil
    end

    local function unwrapCameraProcessor(fn)
        local current = fn
        for _ = 1, 8 do
            local first = readUpvalue(current, 1)
            if hasRotationField(first) then return current end
            if type(first) ~= "function" then return current end
            current = first
        end
        return current
    end

    local function processorScore(fn)
        local constants = getConstants(fn)
        if type(constants) ~= "table" then return 0 end
        local score = 0
        for _, constant in ipairs(constants) do
            if type(constant) == "string" then
                local lower = constant:lower()
                if lower:find("firearmrecoil", 1, true)
                    or lower:find("recoil", 1, true) then
                    score += 4
                elseif lower:find("kickup", 1, true)
                    or lower:find("impulse", 1, true)
                    or lower:find("kick", 1, true)
                    or lower:find("shake", 1, true) then
                    score += 2
                elseif lower:find("pitch", 1, true)
                    or lower:find("yaw", 1, true) then
                    score += 1
                end
            end
        end
        return score
    end

    local function uniqueBest(list)
        local best, bestScore, ties
        for _, candidate in ipairs(list) do
            if not best or candidate.score > bestScore then
                best, bestScore, ties = candidate, candidate.score, 1
            elseif candidate.score == bestScore then
                ties += 1
            end
        end
        if best and ties == 1 then return best end
        return nil
    end

    local function findCameraRecoil()
        local ok, Cameras = pcall(getCamerasRaw)
        if not ok or type(Cameras) ~= "table" then return nil end

        local ok2, camera = pcall(getCharacterCameraRaw, Cameras)
        if not ok2 or type(camera) ~= "table" or type(camera.Step) ~= "function" then
            return nil
        end
        local step = camera.Step

        local candidates = {}
        for i = 1, MAX_UPVALUES do
            local value, name = readUpvalue(step, i)
            if value == nil and name == nil then break end
            if type(value) == "function" then
                if value == State.cameraRecoilWrapper
                    and type(State.originalCameraRecoil) == "function" then
                    return step, i, State.originalCameraRecoil, camera
                end

                local real     = unwrapCameraProcessor(value)
                local metaName = functionName(real) or functionName(value)
                local upName   = type(name) == "string" and name:lower() or ""
                candidates[#candidates + 1] = {
                    index    = i,
                    real     = real,
                    upName   = upName,
                    fnName   = type(metaName) == "string" and metaName:lower() or "",
                    rotation = findRotationData(real),
                    score    = processorScore(real),
                }
            end
        end

        -- 1. Exact AR2 processor name.
        local chosen
        for _, candidate in ipairs(candidates) do
            if candidate.rotation
                and (candidate.fnName == "firearmrecoilprocess"
                    or candidate.upName == "firearmrecoilprocess") then
                chosen = candidate
                break
            end
        end

        -- 2. Name variants such as firearmRecoilProcessXYZ.
        if not chosen then
            for _, candidate in ipairs(candidates) do
                if candidate.rotation
                    and (candidate.fnName:find("firearmrecoil", 1, true)
                        or candidate.upName:find("firearmrecoil", 1, true)) then
                    chosen = candidate
                    break
                end
            end
        end

        -- 3. Any uniquely recoil-named function carrying Pitch/Yaw state.
        if not chosen then
            local list = {}
            for _, candidate in ipairs(candidates) do
                if candidate.rotation
                    and (candidate.fnName:find("recoil", 1, true)
                        or candidate.upName:find("recoil", 1, true)) then
                    list[#list + 1] = candidate
                end
            end
            if #list == 1 then
                chosen = list[1]
            else
                chosen = uniqueBest(list)
            end
        end

        -- 4. Stripped names: constants + Pitch/Yaw state, unique winner only.
        if not chosen then
            local list = {}
            for _, candidate in ipairs(candidates) do
                if candidate.rotation and candidate.score > 0 then
                    list[#list + 1] = candidate
                end
            end
            chosen = uniqueBest(list)
        end

        if chosen then
            State.cameraRecoilName = chosen.fnName ~= "" and chosen.fnName or chosen.upName
            return step, chosen.index, chosen.real, camera
        end
        return nil
    end

    local function resolveLiveCamera()
        local ok, Cameras = pcall(getCamerasRaw)
        if not ok or type(Cameras) ~= "table" then return nil, nil end
        local ok2, camera = pcall(getCharacterCameraRaw, Cameras)
        if not ok2 or type(camera) ~= "table" or type(camera.Step) ~= "function" then
            return nil, nil
        end
        return camera, camera.Step
    end

    ------------------------------------------------------------------
    -- Camera path
    ------------------------------------------------------------------

    local function buildCameraRecoilWrapper(original, rotationData)
        if type(original) ~= "function" or type(rotationData) ~= "table" then return nil end
        local useMouse = ensureRecoilRenderStep()

        return function(...)
            local strength = State.noRecoilStrength or 0
            if strength <= 0 then return original(...) end

            if (recoilQueueX ~= 0 or recoilQueueY ~= 0)
                and tick() - lastRecoilAt > RECOIL_QUEUE_TTL then
                clearRecoilQueue()
            end

            local pitchKey, yawKey = ensureRotationKeys(rotationData)
            local oldPitch = pitchKey and rotationData[pitchKey]
            local oldYaw   = yawKey and rotationData[yawKey]

            local result = table.pack(original(...))

            local deltaPitch = 0
            local deltaYaw = 0
            if pitchKey and type(oldPitch) == "number" then
                local newPitch = rotationData[pitchKey]
                if type(newPitch) == "number" then deltaPitch = newPitch - oldPitch end
            end
            if yawKey and type(oldYaw) == "number" then
                local newYaw = rotationData[yawKey]
                if type(newYaw) == "number" then deltaYaw = newYaw - oldYaw end
            end

            if deltaPitch ~= 0 or deltaYaw ~= 0 then
                if useMouse and type(mousemoverel) == "function" then
                    -- Feed the opposite rotation back through the mouse for the
                    -- next camera step. Negating the signed delta counters an
                    -- upward or downward kick on both axes.
                    queueRecoil(-deltaYaw * strength, -deltaPitch * strength)
                else
                    if deltaPitch ~= 0 then
                        rotationData[pitchKey] = oldPitch + deltaPitch * (1 - strength)
                    end
                    if deltaYaw ~= 0 then
                        rotationData[yawKey] = oldYaw + deltaYaw * (1 - strength)
                    end
                end
            end

            return table.unpack(result, 1, result.n)
        end
    end

    local function restoreCameraHook()
        local step     = State.cameraStep
        local index    = State.cameraRecoilUpvalIndex
        local original = State.originalCameraRecoil
        local wrapper  = State.cameraRecoilWrapper
        if type(step) ~= "function" or type(index) ~= "number"
            or type(original) ~= "function" then
            return false
        end

        local current = readUpvalue(step, index)
        if current == original then return true end
        if type(wrapper) == "function" and current == wrapper then
            if setUpvalue(step, index, original)
                and readUpvalue(step, index) == original then
                return true
            end
        end
        return false
    end

    local function cachedCameraValid()
        return type(State.cameraStep) == "function"
            and type(State.cameraRecoilUpvalIndex) == "number"
            and type(State.originalCameraRecoil) == "function"
    end

    local function applyCameraNoRecoil(percent)
        if percent <= 0 then
            clearRecoilQueue()
            restoreCameraHook()
            return true
        end

        local liveCamera, liveStep = resolveLiveCamera()
        local step     = State.cameraStep
        local index    = State.cameraRecoilUpvalIndex
        local original = State.originalCameraRecoil
        local valid    = cachedCameraValid()

        -- The Character camera is rebuilt on respawn in some AR2 builds, so a
        -- changed live Step forces a fresh lookup.
        if not valid or (liveStep and liveStep ~= step) then
            local foundStep, foundIndex, foundOriginal, foundCamera = findCameraRecoil()
            if foundStep then
                if valid and step ~= foundStep then
                    local oldWrapper = State.cameraRecoilWrapper
                    if type(oldWrapper) == "function"
                        and readUpvalue(step, index) == oldWrapper then
                        pcall(setUpvalue, step, index, original)
                    end
                end
                step, index, original = foundStep, foundIndex, foundOriginal
                liveCamera = foundCamera or liveCamera
                State.cameraStep             = step
                State.cameraRecoilUpvalIndex = index
                State.originalCameraRecoil   = original
                State.cameraRotationData     = findRotationData(original)
                State.cameraRecoilWrapper    = nil
                invalidateRotationKeys()
                valid = true
            elseif not valid then
                return false
            end
        end

        if liveCamera then State.cameraInstance = liveCamera end

        local rotationData = State.cameraRotationData
        if type(rotationData) ~= "table" then
            rotationData = findRotationData(original)
            State.cameraRotationData = rotationData
        end
        if type(rotationData) ~= "table" then return false end

        if type(State.cameraRecoilWrapper) ~= "function" then
            State.cameraRecoilWrapper = buildCameraRecoilWrapper(original, rotationData)
            if type(State.cameraRecoilWrapper) ~= "function" then return false end
        end

        local current = readUpvalue(step, index)
        if current == State.cameraRecoilWrapper then return true end

        if setUpvalue(step, index, State.cameraRecoilWrapper)
            and readUpvalue(step, index) == State.cameraRecoilWrapper then
            return true
        end
        return false
    end

    ------------------------------------------------------------------
    -- Fire impulse path
    ------------------------------------------------------------------

    local fireWrapper
    local fireWrapperStrength

    local function getFireFunction()
        local fn = State.originalFireFunction or State.originalFire
        if type(fn) == "function" then return fn end
        local ok, Bullets = pcall(getFireModuleRaw)
        if ok and type(Bullets) == "table" and type(Bullets.Fire) == "function" then
            State.originalFireFunction = Bullets.Fire
            return Bullets.Fire
        end
        return nil
    end

    local function resolveRecoilUpvalue(fn)
        if type(fn) ~= "function" then return nil end

        local cachedIndex = tonumber(State.recoilUpvalIndex)
        local cachedOriginal = State.originalRecoilUpval
        if cachedIndex and type(cachedOriginal) == "function" then
            local current = readUpvalue(fn, cachedIndex)
            if current == cachedOriginal or (fireWrapper and current == fireWrapper) then
                return cachedIndex, cachedOriginal, State.recoilUpvalName
            end
        end

        local best, bestScore, ties
        local fallbackValue, fallbackName
        for i = 1, MAX_UPVALUES do
            local value, name = readUpvalue(fn, i)
            if value == nil and name == nil then break end
            if i == FIRE_FALLBACK_SLOT then
                fallbackValue, fallbackName = value, name
            end

            if type(value) == "function" then
                local meta      = functionName(value)
                local metaLower = type(meta) == "string" and meta:lower() or ""
                local upLower   = type(name) == "string" and name:lower() or ""
                local combined  = metaLower .. " " .. upLower
                local constText = constantText(value)

                local score = 0
                if combined:find("fireimpulse", 1, true) then score += 10 end
                if combined:find("recoil", 1, true) then score += 8 end
                if combined:find("kick", 1, true) then score += 2 end
                if constText:find("fireimpulse", 1, true) then score += 4 end
                if constText:find("recoil", 1, true) then score += 3 end
                if constText:find("impulse", 1, true) then score += 2 end
                if constText:find("kick", 1, true) then score += 1 end

                if score > 0 then
                    if not best or score > bestScore then
                        best = { index = i, value = value, name = name or meta, score = score }
                        bestScore, ties = score, 1
                    elseif score == bestScore then
                        ties += 1
                    end
                end
            end
        end

        local chosen
        if best and (ties == 1 or best.score >= 10) then
            chosen = best
        elseif type(fallbackValue) == "function" then
            -- Matches the current AR2 Fire layout when names and constants are
            -- both stripped by the executor.
            chosen = {
                index = FIRE_FALLBACK_SLOT,
                value = fallbackValue,
                name  = fallbackName,
                score = 0,
            }
        end
        if not chosen then return nil end

        State.recoilUpvalIndex    = chosen.index
        State.originalRecoilUpval = chosen.value
        State.recoilUpvalName     = chosen.name
        return chosen.index, chosen.value, chosen.name
    end

    local function scaleImpulseValue(value, keep, depth, seen)
        local kind = typeof(value)
        if type(value) == "number" then return value * keep end
        if kind == "Vector2" or kind == "Vector3" then return value * keep end
        if kind == "table" and depth < 4 and not seen[value] then
            seen[value] = true
            local copy = {}
            for key, item in next, value do
                copy[key] = scaleImpulseValue(item, keep, depth + 1, seen)
            end
            local mt = getmetatable(value)
            if mt then setmetatable(copy, mt) end
            return copy
        end
        return value
    end

    local function buildFireWrapper(original)
        if type(original) ~= "function" then return nil end
        local keep = math.clamp(1 - (State.noRecoilStrength or 0), 0, 1)
        if keep >= 1 then return nil end

        return function(...)
            local result = table.pack(original(...))
            local seen = {}
            for i = 1, result.n do
                result[i] = scaleImpulseValue(result[i], keep, 0, seen)
            end
            return table.unpack(result, 1, result.n)
        end
    end

    local function applyFireNoRecoil(percent)
        local fn = getFireFunction()
        if not fn then return false end
        local index, original = resolveRecoilUpvalue(fn)
        if type(index) ~= "number" or type(original) ~= "function" then return false end

        if percent <= 0 then
            local restored = true
            if type(fireWrapper) == "function" and readUpvalue(fn, index) == fireWrapper then
                restored = setUpvalue(fn, index, original)
                    and readUpvalue(fn, index) == original
            end
            fireWrapper = nil
            fireWrapperStrength = nil
            return restored
        end

        local strength = State.noRecoilStrength or 0
        if type(fireWrapper) == "function" and fireWrapperStrength == strength
            and readUpvalue(fn, index) == fireWrapper then
            return true
        end

        local wrapper = buildFireWrapper(original)
        if not wrapper then return false end
        if setUpvalue(fn, index, wrapper) and readUpvalue(fn, index) == wrapper then
            fireWrapper = wrapper
            fireWrapperStrength = strength
            State.noRecoilFireSlot = index
            return true
        end
        return false
    end

    ------------------------------------------------------------------
    -- RecoilData path
    ------------------------------------------------------------------

    local function getRecoilDataHooks()
        local hooks = State.recoilDataHooks
        if type(hooks) ~= "table" then
            hooks = setmetatable({}, { __mode = "k" })
            State.recoilDataHooks = hooks
        end
        return hooks
    end

    local function restoreRecoilData()
        local hooks = State.recoilDataHooks
        if type(hooks) ~= "table" then return end
        for inner, info in pairs(hooks) do
            local ok, current = pcall(getRecoilDataRaw, inner)
            if ok and current == info.proxy then
                pcall(setRecoilDataRaw, inner, info.original)
            end
        end
        table.clear(hooks)
    end

    local function getEquippedItemRaw(char)
        return char.EquippedItem
    end

    local function getEquippedInner()
        local char = getCharacter()
        if not char then return nil end
        local ok, item = pcall(getEquippedItemRaw, char)
        if not ok or item == nil then return nil end

        if type(item) == "table" then
            local okInner, inner = pcall(rawget, item, "__item")
            if okInner and type(inner) == "table" then return inner end
            return item
        end
        return item
    end

    local function makeRecoilProxy(current, keep)
        return setmetatable({}, {
            __index = function(_, key)
                local value = current[key]
                if type(value) == "number"
                    and (RECOIL_STAT_KEYS[key] or RECOIL_STAT_KEYS[key:lower()]) then
                    return value * keep
                end
                return value
            end,
            __newindex = function(_, key, value)
                current[key] = value
            end,
        })
    end

    local function applyRecoilData(percent)
        if percent <= 0 then
            restoreRecoilData()
            return true
        end

        local inner = getEquippedInner()
        if not inner then return false end

        local ok, current = pcall(getRecoilDataRaw, inner)
        if not ok or type(current) ~= "table" then return false end

        local hooks = getRecoilDataHooks()
        local strength = State.noRecoilStrength or 0
        local existing = hooks[inner]
        if existing then
            if current == existing.proxy then
                if existing.strength == strength then
                    return true
                end
                pcall(setRecoilDataRaw, inner, existing.original)
                current = existing.original
            end
            -- If the game replaced RecoilData while the proxy was installed,
            -- leave the new table alone and wrap it below instead of reviving
            -- the stale table that used to live there.
            hooks[inner] = nil
        end
        if type(current) ~= "table" then return false end

        if type(setreadonly) == "function" then
            pcall(setreadonly, current, false)
            pcall(setreadonly, inner, false)
        end

        local keep = math.clamp(1 - strength, 0, 1)
        local proxy = makeRecoilProxy(current, keep)

        local assigned = pcall(setRecoilDataRaw, inner, proxy)
        if not assigned then return false end
        local readOk, check = pcall(getRecoilDataRaw, inner)
        if not readOk or check ~= proxy then return false end

        hooks[inner] = {
            proxy    = proxy,
            original = current,
            strength = strength,
        }
        return true
    end

    ------------------------------------------------------------------
    -- Watchdog (1 s, cheap when healthy)
    ------------------------------------------------------------------

    local watchdogToken = nil
    local respawnConn = nil

    local function markRespawnDirty()
        State.noRecoilRespawnDirty = true
    end

    local function ensureRespawnWatch()
        if respawnConn then return end
        local player = Services.LocalPlayer
        if type(player) ~= "table" then return end
        local sig = player.CharacterAdded
        if sig and type(sig.Connect) == "function" then
            local ok, conn = pcall(sig.Connect, sig, markRespawnDirty)
            if ok and conn then respawnConn = conn end
        end
    end

    local function releaseRespawnWatch()
        if respawnConn then
            pcall(respawnConn.Disconnect, respawnConn)
            respawnConn = nil
        end
        State.noRecoilRespawnDirty = false
    end

    -- Identity checks only: no requires, no scans.
    local function hookIntact()
        local mode = State.noRecoilMode
        if mode == "camera" then
            if not cachedCameraValid() then return false end
            local step  = State.cameraStep
            local index = State.cameraRecoilUpvalIndex
            local current = readUpvalue(step, index)
            return current == State.cameraRecoilWrapper
        elseif mode == "recoildata" then
            local hooks = State.recoilDataHooks
            if type(hooks) ~= "table" then return false end
            for inner, info in pairs(hooks) do
                local ok, current = pcall(getRecoilDataRaw, inner)
                if ok and current == info.proxy then return true end
            end
            return false
        elseif mode == "fire" then
            local fn = getFireFunction()
            if type(fn) ~= "function" or type(fireWrapper) ~= "function"
                or type(State.recoilUpvalIndex) ~= "number" then
                return false
            end
            return readUpvalue(fn, State.recoilUpvalIndex) == fireWrapper
        end
        return false
    end

    local function watchdogTick()
        local strength = State.noRecoilStrength or 0
        if strength <= 0 then return end

        local mode = State.noRecoilMode
        if mode == "none" or mode == "off" or mode == nil then
            -- No path resolved yet (game may still be loading): retry the
            -- full lookup.
            applyNoRecoilInternal(strength * 100)
            return
        end

        if not hookIntact() then
            applyNoRecoilInternal(strength * 100)
            return
        end

        if mode == "camera" then
            -- Respawn rebuilds the Character camera; the stale hook stays
            -- "intact" on the old step, so compare against the live one.
            local liveCamera, liveStep = resolveLiveCamera()
            if State.noRecoilRespawnDirty
                or (liveStep and liveStep ~= State.cameraStep) then
                State.noRecoilRespawnDirty = false
                applyNoRecoilInternal(strength * 100)
            end
        end
    end

    local function startWatchdog()
        if State.noRecoilWatchdog and watchdogToken ~= nil then return end
        local token = {}
        watchdogToken = token
        State.noRecoilWatchdog = true
        ensureRespawnWatch()

        task.spawn(function()
            while State.noRecoilWatchdog and watchdogToken == token do
                task.wait(1)
                if not State.noRecoilWatchdog or watchdogToken ~= token then break end
                local ok, err = pcall(watchdogTick)
                if not ok then
                    warn("[peripheral.wtf] No Recoil watchdog: " .. tostring(err))
                end
            end
            if watchdogToken == token then
                watchdogToken = nil
            end
        end)
    end

    local function stopWatchdog()
        State.noRecoilWatchdog = false
        watchdogToken = nil
    end

    ------------------------------------------------------------------
    -- Public apply / status / cleanup
    ------------------------------------------------------------------

    function applyNoRecoilInternal(percent)
        if percent <= 0 then
            clearRecoilQueue()
            restoreRecoilData()
            applyFireNoRecoil(0)
            applyCameraNoRecoil(0)
            State.noRecoilMode = "off"
            return true
        end

        if applyCameraNoRecoil(percent) then
            restoreRecoilData()
            applyFireNoRecoil(0)
            State.noRecoilMode = "camera"
            return true
        end

        restoreCameraHook()
        if applyRecoilData(percent) then
            applyFireNoRecoil(0)
            State.noRecoilMode = "recoildata"
            return true
        end

        restoreRecoilData()
        if applyFireNoRecoil(percent) then
            State.noRecoilMode = "fire"
            return true
        end

        State.noRecoilMode = "none"
        return false
    end

    -- value: 0-100 (0 = stock recoil, 50 = half recoil, 95 = 5% left).
    local function applyNoRecoil(value)
        local percent = tonumber(value)
        if percent == nil then
            percent = value and 100 or 0
        end
        percent = math.clamp(percent, 0, 100)

        local previousMode = State.noRecoilMode
        State.noRecoilStrength = percent / 100
        if percent > 0 then
            startWatchdog()
        else
            stopWatchdog()
        end

        local ok = applyNoRecoilInternal(percent)

        if percent <= 0 then
            State.noRecoilMode   = "off"
            State.noRecoilWarned = false
            return ok
        end

        if ok then
            State.noRecoilWarned = false
        elseif not State.noRecoilWarned then
            State.noRecoilWarned = true
            warn("[peripheral.wtf] No Recoil: could not locate an AR2 recoil path")
        end

        if State.noRecoilMode ~= previousMode then
            if State.noRecoilMode == "camera" then
                print(string.format(
                    "[peripheral.wtf] No Recoil: camera path (%s uv%s)",
                    tostring(State.cameraRecoilName or "firearmRecoilProcess"),
                    tostring(State.cameraRecoilUpvalIndex)
                ))
            elseif State.noRecoilMode == "recoildata" then
                print("[peripheral.wtf] No Recoil: RecoilData path")
            elseif State.noRecoilMode == "fire" then
                print("[peripheral.wtf] No Recoil: Fire impulse path")
            end
        end
        return ok
    end

    local function getNoRecoilStatus()
        local mode = State.noRecoilMode or "off"
        local applied = false

        if mode == "camera" then
            applied = cachedCameraValid()
                and type(State.cameraRecoilWrapper) == "function"
                and readUpvalue(State.cameraStep, State.cameraRecoilUpvalIndex)
                    == State.cameraRecoilWrapper
        elseif mode == "recoildata" then
            local hooks = State.recoilDataHooks
            if type(hooks) == "table" then
                for inner, info in pairs(hooks) do
                    local ok, current = pcall(getRecoilDataRaw, inner)
                    if ok and current == info.proxy then
                        applied = true
                        break
                    end
                end
            end
        elseif mode == "fire" then
            local fn = getFireFunction()
            applied = type(fn) == "function"
                and type(fireWrapper) == "function"
                and type(State.recoilUpvalIndex) == "number"
                and readUpvalue(fn, State.recoilUpvalIndex) == fireWrapper
        end

        return {
            strength      = math.floor((State.noRecoilStrength or 0) * 100 + 0.5),
            mode          = mode,
            processor     = State.cameraRecoilName,
            processorSlot = State.cameraRecoilUpvalIndex,
            rotation      = State.cameraRotationData ~= nil,
            mouse         = type(mousemoverel) == "function",
            applied       = applied,
            fireSlot      = State.recoilUpvalIndex,
            watchdog      = State.noRecoilWatchdog == true,
        }
    end

    local function cleanupNoRecoil()
        stopWatchdog()
        releaseRespawnWatch()
        State.noRecoilStrength = 0
        applyNoRecoilInternal(0)
        releaseRecoilRenderStep()
        State.noRecoilWarned = false
        State.noRecoilMode = "off"
    end

    Combat.applyNoRecoil     = applyNoRecoil
    Combat.getNoRecoilStatus = getNoRecoilStatus
    Combat.cleanupNoRecoil   = cleanupNoRecoil
end
