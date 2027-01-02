--!optimize 2
--!nocheck

-- AR2 No Recoil controller.
--
-- Grounded in the decompiled AR2 client:
--   * ReplicatedStorage.Client.Abstracts.Cameras.Character
--       local function firearmRecoilProcess(player)
--     mutates a shared Pitch/Yaw offset table and returns a CFrame offset
--     that step() applies to the camera every frame.
--   * ReplicatedStorage.Client.Libraries.Bullets
--       local function getFireImpulse(...)
--     builds the random impulse object fed to Animator:RunAction("FireImpulse").
--
-- The camera path hooks the recoil processor itself with Real's
-- hookfunction: the wrapper replaces the processor's behavior for every
-- caller (including the Step closure's own upvalue reference), so there is
-- no mouse-counter-queue and nothing to race the render step. Full strength
-- never runs the recoil math at all; partial strength runs it and scales the
-- Pitch/Yaw delta by the remaining fraction.
--
-- Fallbacks when the processor cannot be located: RecoilData proxy on the
-- equipped item, then scaling the getFireImpulse values on Bullets.Fire.
--
-- The 1 s watchdog reasserts the hook if the game rewrites it, handles
-- respawns (the Character camera -- and with it the processor -- is
-- rebuilt), and retries while the game is still loading.

return function(Ctx)
    local Reflection = Ctx.Reflection
    if type(Reflection) ~= "table" then
        error("[peripheral.wtf] core/reflection.lua must load before no_recoil.lua")
    end

    local Services          = Ctx.Services
    local ReplicatedStorage = Services.ReplicatedStorage
    local State             = Ctx.State
    local Combat            = Ctx.Combat
    local getPlayerChar     = Ctx.Misc.getPlayerChar
    local readUpvalue       = Reflection.readUpvalue
    local functionName      = Reflection.functionName
    local getConstants      = Reflection.getConstants
    local constantText      = Reflection.constantText

    if type(hookfunction) ~= "function" or type(isfunctionhooked) ~= "function"
        or type(restorefunction) ~= "function" then
        error("[peripheral.wtf] no_recoil requires hookfunction/isfunctionhooked/restorefunction")
    end

    ------------------------------------------------------------------
    -- Constants
    ------------------------------------------------------------------

    local MAX_UPVALUES       = 96
    local FIRE_FALLBACK_SLOT = 9

    -- Recoil stats actually read by the game. The camera path consumes
    -- RaiseInfluence / ShiftCameraInfluence / KickUpCameraInfluence; the
    -- springs consume the Kick* forces. Keys are matched case-insensitively
    -- after an exact-case fast path.
    local RECOIL_STAT_KEYS = {
        raiseinfluence        = true,
        shiftcamerainfluence  = true,
        kickupcamerainfluence = true,
        kickupspeed           = true,
        kickupforce           = true,
        kickupbounce          = true,
        kickupguninfluence    = true,
        shiftforce            = true,
        raiseforce            = true,
        slideforce            = true,
        rollbias              = true,
    }

    -- The full-strength camera hook returns a shared identity CFrame instead
    -- of allocating a fresh one on every camera step (CFrame is immutable).
    local IDENTITY_CFRAME = CFrame.new()

    ------------------------------------------------------------------
    -- Closure-free raw accessors (pcall(fn, ...) allocates nothing)
    ------------------------------------------------------------------

    local function getCamerasRaw()
        return require(ReplicatedStorage.Client.Libraries.Cameras)
    end

    local function getCharacterCameraRaw(cameras)
        return cameras:GetCamera("Character")
    end

    local function getFireModuleRaw()
        return require(ReplicatedStorage.Client.Libraries.Bullets)
    end

    local function getRecoilDataRaw(inner)
        return inner.RecoilData
    end

    local function setRecoilDataRaw(inner, value)
        inner.RecoilData = value
    end

    local function getEquippedItemRaw(char)
        return char.EquippedItem
    end

    -- Forward declaration: the watchdog below calls this to reassert hooks.
    local applyNoRecoilInternal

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
    -- Rotation table keys. The firearmRecoilProcess upvalue is a shared
    -- Pitch/Yaw table; its key names may be renamed by the obfuscator, so
    -- resolve them once per table identity and re-resolve only when the
    -- game swaps the table out.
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
    -- Camera processor discovery (cold path)
    ------------------------------------------------------------------

    local function isRotationField(key)
        if type(key) ~= "string" then return false end
        local lower = key:lower()
        return lower:find("pitch", 1, true) ~= nil
            or lower:find("yaw", 1, true) ~= nil
    end

    local function hasRotationFields(value)
        if type(value) ~= "table" then return false end
        for key, item in next, value do
            if type(item) == "number" and isRotationField(key) then
                return true
            end
        end
        return false
    end

    local function findRotationData(fn)
        if type(fn) ~= "function" then return nil end
        for i = 1, 24 do
            local value, name = readUpvalue(fn, i)
            if value == nil and name == nil then break end
            if hasRotationFields(value) then return value end
        end
        return nil
    end

    -- The live upvalue may be the processor itself or a thin forwarder
    -- holding it in its first slot; follow function chains a few levels.
    local function unwrapProcessor(fn)
        local current = fn
        for _ = 1, 8 do
            if hasRotationFields(findRotationData(current)) then return current end
            local first = readUpvalue(current, 1)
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

    local function resolveLiveCamera()
        local ok, Cameras = pcall(getCamerasRaw)
        if not ok or type(Cameras) ~= "table" then return nil, nil end
        local ok2, camera = pcall(getCharacterCameraRaw, Cameras)
        if not ok2 or type(camera) ~= "table" or type(camera.Step) ~= "function" then
            return nil, nil
        end
        return camera, camera.Step
    end

    local function findCameraRecoil()
        local camera, step = resolveLiveCamera()
        if not step then return nil end

        local candidates = {}
        for i = 1, MAX_UPVALUES do
            local value, name = readUpvalue(step, i)
            if value == nil and name == nil then break end
            if type(value) == "function" then
                -- Already hooked: reuse the cached original instead of
                -- re-discovering the same processor.
                if value == State.cameraProcessorHooked then
                    return step, i, value, camera
                end

                local real     = unwrapProcessor(value)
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

        local chosen
        -- 1. Exact AR2 processor name.
        for _, candidate in ipairs(candidates) do
            if candidate.rotation
                and (candidate.fnName == "firearmrecoilprocess"
                    or candidate.upName == "firearmrecoilprocess") then
                chosen = candidate
                break
            end
        end
        -- 2. Renamed variants (firearmRecoilProcess2 etc.).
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
        -- 3. Any uniquely recoil-named function holding Pitch/Yaw state.
        if not chosen then
            local list = {}
            for _, candidate in ipairs(candidates) do
                if candidate.rotation
                    and (candidate.fnName:find("recoil", 1, true)
                        or candidate.upName:find("recoil", 1, true)) then
                    list[#list + 1] = candidate
                end
            end
            chosen = (#list == 1) and list[1] or uniqueBest(list)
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

    ------------------------------------------------------------------
    -- Camera path: hookfunction the recoil processor itself
    ------------------------------------------------------------------

    local function clearCameraCache()
        State.cameraStep             = nil
        State.cameraRecoilUpvalIndex = nil
        State.originalCameraRecoil   = nil
        State.cameraRotationData     = nil
        State.cameraPitchKey         = nil
        State.cameraYawKey           = nil
        State.cameraProcessorHooked  = nil
        State.cameraRecoilOriginal   = nil
        invalidateRotationKeys()
    end

    local function cachedCameraValid()
        return type(State.cameraStep) == "function"
            and type(State.cameraRecoilUpvalIndex) == "number"
            and type(State.cameraProcessorHooked) == "function"
    end

    local function restoreCameraHook()
        local processor = State.cameraProcessorHooked
        State.cameraProcessorHooked = nil
        State.cameraRecoilOriginal  = nil
        if type(processor) ~= "function" then return true end
        if not isfunctionhooked(processor) then return true end
        return pcall(restorefunction, processor)
    end

    local function applyCameraNoRecoil(percent)
        if percent <= 0 then
            restoreCameraHook()
            return true
        end

        local liveCamera, liveStep = resolveLiveCamera()
        if liveCamera then State.cameraInstance = liveCamera end

        local step  = State.cameraStep
        local index = State.cameraRecoilUpvalIndex
        -- hookfunction patches the function object, not the upvalue slot,
        -- so the slot still names the processor -- re-reading it picks up a
        -- swap the game made under the same Step.
        local processor = (type(step) == "function" and type(index) == "number")
            and readUpvalue(step, index) or nil

        -- Camera rebuilt, or the slot no longer holds a function: rediscover.
        if type(processor) ~= "function" or (liveStep and step ~= liveStep) then
            restoreCameraHook()
            local foundStep, foundIndex, foundOriginal, foundCamera = findCameraRecoil()
            if not foundStep then
                clearCameraCache()
                return false
            end
            step, index, processor = foundStep, foundIndex, foundOriginal
            if foundCamera then State.cameraInstance = foundCamera end
            State.cameraStep             = step
            State.cameraRecoilUpvalIndex = index
            State.originalCameraRecoil   = processor
        end

        if type(processor) ~= "function" then return false end

        -- Already hooked this exact processor object.
        if State.cameraProcessorHooked == processor and isfunctionhooked(processor) then
            return true
        end

        local rot = findRotationData(processor)
        if type(rot) ~= "table" then return false end
        local pitchKey, yawKey = ensureRotationKeys(rot)
        if not pitchKey or not yawKey then return false end

        -- Install the hook on the processor object. The wrapper closes over
        -- `original` (the callable copy hookfunction returns) so it can run
        -- the real recoil math and scale its delta for partial strength;
        -- at full strength the math never runs at all.
        restoreCameraHook()
        local original
        local ok = pcall(function()
            original = hookfunction(processor, function(...)
                local keep = 1 - (State.noRecoilStrength or 0)
                if keep <= 0 then
                    return IDENTITY_CFRAME
                end
                local basePitch = rot[pitchKey]
                local baseYaw   = rot[yawKey]
                local result = original(...)
                if type(basePitch) == "number" and type(baseYaw) == "number" then
                    local newPitch = rot[pitchKey]
                    local newYaw   = rot[yawKey]
                    if type(newPitch) == "number" then
                        rot[pitchKey] = basePitch + (newPitch - basePitch) * keep
                    end
                    if type(newYaw) == "number" then
                        rot[yawKey] = baseYaw + (newYaw - baseYaw) * keep
                    end
                end
                return result
            end)
        end)
        if not ok or type(original) ~= "function" then return false end
        if not isfunctionhooked(processor) then return false end

        State.cameraProcessorHooked = processor
        State.cameraRecoilOriginal  = original
        State.cameraRotationData    = rot
        State.cameraPitchKey        = pitchKey
        State.cameraYawKey          = yawKey
        return true
    end

    ------------------------------------------------------------------
    -- Fire impulse path: scale the values returned by the getFireImpulse
    -- upvalue on Bullets.Fire (numbers, Vector2/3, nested tables).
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

        local cachedIndex    = tonumber(State.recoilUpvalIndex)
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
                if combined:find("recoil", 1, true)      then score += 8 end
                if combined:find("kick", 1, true)        then score += 2 end
                if constText:find("fireimpulse", 1, true) then score += 4 end
                if constText:find("recoil", 1, true)      then score += 3 end
                if constText:find("impulse", 1, true)     then score += 2 end
                if constText:find("kick", 1, true)        then score += 1 end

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
            -- Current AR2 Fire layout when the executor strips names and
            -- constants: getFireImpulse lives in slot 9.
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
        if type(value) == "number" then return value * keep end
        local kind = typeof(value)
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
            -- Always scale from the ORIGINAL impulse function, so strength
            -- changes rebuild instead of compounding.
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
                restored = Reflection.setUpvalue(fn, index, original)
                    and readUpvalue(fn, index) == original
            end
            fireWrapper         = nil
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
        if Reflection.setUpvalue(fn, index, wrapper) and readUpvalue(fn, index) == wrapper then
            fireWrapper         = wrapper
            fireWrapperStrength = strength
            State.noRecoilFireSlot = index
            return true
        end
        return false
    end

    ------------------------------------------------------------------
    -- RecoilData path: proxy the equipped item's RecoilData table so
    -- reads of recoil stats come out scaled while everything else passes
    -- through untouched.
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
                if type(value) == "number" and type(key) == "string"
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

        local hooks    = getRecoilDataHooks()
        local strength = State.noRecoilStrength or 0
        local existing = hooks[inner]
        if existing then
            if current == existing.proxy then
                if existing.strength == strength then return true end
                pcall(setRecoilDataRaw, inner, existing.original)
                current = existing.original
            end
            -- If the game replaced RecoilData while the proxy was live,
            -- wrap the new table instead of reviving the stale one.
            hooks[inner] = nil
        end
        if type(current) ~= "table" then return false end

        if type(setreadonly) == "function" then
            pcall(setreadonly, current, false)
            pcall(setreadonly, inner, false)
        end

        local keep  = math.clamp(1 - strength, 0, 1)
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
    -- Watchdog: 1 s loop, cheap identity checks when healthy, full
    -- relookup only when a hook is gone, the camera was rebuilt, or a
    -- respawn marked the cache dirty.
    ------------------------------------------------------------------

    local watchdogToken = nil
    local respawnConn   = nil

    local function hookIntact()
        local mode = State.noRecoilMode
        if mode == "camera" then
            if not cachedCameraValid() then return false end
            if not isfunctionhooked(State.cameraProcessorHooked) then return false end
            -- The game can swap the processor under the same Step; the slot
            -- still names it, so compare against the hooked object.
            local current = readUpvalue(State.cameraStep, State.cameraRecoilUpvalIndex)
            return current == State.cameraProcessorHooked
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
            -- No path resolved yet (game still loading): retry the lookup.
            applyNoRecoilInternal(strength * 100)
            return
        end

        if not hookIntact() then
            applyNoRecoilInternal(strength * 100)
            return
        end

        if mode == "camera" then
            -- Respawn rebuilds the Character camera; the stale hook stays
            -- "intact" on the old processor, so compare against the live one.
            local _, liveStep = resolveLiveCamera()
            if State.noRecoilRespawnDirty
                or (liveStep and liveStep ~= State.cameraStep) then
                State.noRecoilRespawnDirty = false
                applyNoRecoilInternal(strength * 100)
            end
        end
    end

    local function ensureRespawnWatch()
        if respawnConn then return end
        local player = Services.LocalPlayer
        if type(player) ~= "table" then return end
        local sig = player.CharacterAdded
        if sig and type(sig.Connect) == "function" then
            local ok, conn = pcall(sig.Connect, sig, function()
                State.noRecoilRespawnDirty = true
            end)
            if ok and conn then respawnConn = conn end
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
    -- Public API
    ------------------------------------------------------------------

    function applyNoRecoilInternal(percent)
        if percent <= 0 then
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

    -- value: 0-100 (0 = stock recoil, 50 = half recoil, 100 = none).
    local function applyNoRecoil(value)
        local percent = tonumber(value)
        if percent == nil then
            percent = value and 100 or 0
        end
        percent = math.clamp(percent, 0, 100)

        local previousMode     = State.noRecoilMode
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
        local mode    = State.noRecoilMode or "off"
        local applied = false

        if mode == "camera" then
            applied = cachedCameraValid()
                and isfunctionhooked(State.cameraProcessorHooked)
                and readUpvalue(State.cameraStep, State.cameraRecoilUpvalIndex)
                    == State.cameraProcessorHooked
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
            hooked        = type(State.cameraProcessorHooked) == "function"
                and isfunctionhooked(State.cameraProcessorHooked),
            applied       = applied,
            fireSlot      = State.recoilUpvalIndex,
            watchdog      = State.noRecoilWatchdog == true,
        }
    end

    local function cleanupNoRecoil()
        stopWatchdog()
        if respawnConn then
            pcall(respawnConn.Disconnect, respawnConn)
            respawnConn = nil
        end
        State.noRecoilRespawnDirty = false
        State.noRecoilStrength = 0
        applyNoRecoilInternal(0)
        State.noRecoilWarned = false
        State.noRecoilMode   = "off"
    end

    Combat.applyNoRecoil     = applyNoRecoil
    Combat.getNoRecoilStatus = getNoRecoilStatus
    Combat.cleanupNoRecoil   = cleanupNoRecoil
end
