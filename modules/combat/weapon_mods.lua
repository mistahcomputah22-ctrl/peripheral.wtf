--!optimize 2
--!nocheck

return function(Ctx)
    local Services          = Ctx.Services
    local ReplicatedStorage = Services.ReplicatedStorage
    local LocalPlayer       = Services.LocalPlayer
    local RunService        = Services.RunService
    local V2                = Ctx.Math.V2
    local Constants         = Ctx.Constants
    local State             = Ctx.State
    local getWeaponPhysics  = Ctx.Utils.getWeaponPhysics
    local getPlayerChar     = Ctx.Misc.getPlayerChar
    local network           = Ctx.Network
    local Combat            = Ctx.Combat
    local getUpvalue        = (debug and debug.getupvalue) or getupvalue
    local setUpvalue        = (debug and debug.setupvalue) or setupvalue
    local getinfo           = debug and debug.getinfo

    local function sendReload(id, ammoId, isInternal, magSize)
        network:Send("Character Reload Firearm Initiated", id, ammoId)
        if isInternal then
            for _ = 1, magSize or 30 do
                network:Send("Character Reload Firearm Committed", id, ammoId)
            end
        else
            network:Send("Character Reload Firearm Committed", id, ammoId)
        end
        network:Send("Character Reload Firearm Clear", id, ammoId)
    end

    local function getEquippedInner()
        local char = getPlayerChar()
        if not char then return nil end
        local item = char.EquippedItem
        if not item then return nil end
        return rawget(item, "__item") or item
    end

    local function hookReload()
        if not State.instantReloadEnabled then return end
        local inner = getEquippedInner()
        if not inner or type(inner.OnReload) ~= "function" then return end
        if inner.__reloadHooked then return end

        local findReloadAmmo
        for i = 1, 20 do
            local ok, val = pcall(debug.getupvalue, inner.OnReload, i)
            if not ok then break end
            if type(val) == "function" then
                local ok2, info = pcall(debug.getinfo, val)
                if ok2 and info and info.name == "findReloadAmmo" then
                    findReloadAmmo = val
                    break
                end
            end
        end

        if not findReloadAmmo then return end

        local originalOnReload = inner.OnReload
        inner.OnReload = function(gun, charClass, itemData, ...)
            if State.instantReloadEnabled then
                local ammo = findReloadAmmo(gun, charClass, itemData)
                if ammo then
                    sendReload(
                        gun.Id,
                        ammo.Id,
                        gun.FireConfig and gun.FireConfig.InternalMag,
                        gun.FireConfig and gun.FireConfig.InternalMagSize
                    )
                end
                return true
            end
            return originalOnReload(gun, charClass, itemData, ...)
        end

        inner.__reloadHooked = true
    end

    local function hookReloadOnEquip()
        if State.reloadEquipConn then
            State.reloadEquipConn:Disconnect()
            State.reloadEquipConn = nil
        end
        local char = getPlayerChar()
        if not char or not char.EquipmentChanged then return end

        State.reloadEquipConn = char.EquipmentChanged:Connect(function()
            task.wait(0.1)
            hookReload()
            local inner = getEquippedInner()
            if inner and inner.Name then
                State.bulletSpeed, Constants.projectile_grav = getWeaponPhysics(inner.Name)
            end
        end)
    end

    local function applyAllFireModes(enabled)
        State.allFireModes = enabled

        if State.allFireModesConn then
            State.allFireModesConn:Disconnect()
            State.allFireModesConn = nil
        end

        local ok, pc = pcall(function()
            return require(ReplicatedStorage.Client.Classes.Players).get()
        end)
        if not ok or not pc or not pc.Character then return end

        local item = pc.Character.EquippedItem
        if not item then return end
        local inner = rawget(item, "__item") or item
        if not inner then return end

        if not State.originalFireModes._fireModes then
            State.originalFireModes._fireModes = inner.FireModes
        end

        inner.FireModes = enabled and State.allFireModes_table or State.originalFireModes._fireModes

        if enabled and pc.Character.EquipmentChanged then
            State.allFireModesConn = pc.Character.EquipmentChanged:Connect(function()
                task.wait(0.05)
                local ok2, pc2 = pcall(function()
                    return require(ReplicatedStorage.Client.Classes.Players).get()
                end)
                if not ok2 or not pc2 or not pc2.Character then return end
                local item2 = pc2.Character.EquippedItem
                if not item2 then return end
                local inner2 = rawget(item2, "__item") or item2
                if not inner2 then return end
                State.originalFireModes._fireModes = inner2.FireModes
                inner2.FireModes = State.allFireModes_table
            end)
        end
    end

    local function hookFireModeOnEquip()
        if State.fireModeEquipConn then State.fireModeEquipConn:Disconnect() end
        local ok, pc = pcall(function()
            return require(ReplicatedStorage.Client.Classes.Players).get()
        end)
        if not ok or not pc or not pc.Character then return end

        State.fireModeEquipConn = pc.Character.EquipmentChanged:Connect(function()
            task.wait(0.1)
            if State.allFireModes then applyAllFireModes(true) end
        end)
    end

    local function readUpvalue(fn, index)
        if type(getUpvalue) ~= "function" then return nil, nil end
        local ok, a, b = pcall(getUpvalue, fn, index)
        if not ok then return nil, nil end
        if type(a) == "string" and b ~= nil then return b, a end
        if type(b) == "string" and a ~= nil then return a, b end
        if type(a) == "string" then return nil, a end
        return a, nil
    end

    -- Executors often strip upvalue names while keeping the function name
    -- (debug.getinfo(fn).name). ARS.RED locates the recoil processor through
    -- that metadata, so use it before falling back to constants.
    local function functionName(fn)
        if type(fn) ~= "function" or type(getinfo) ~= "function" then return nil end
        local ok, info = pcall(getinfo, fn)
        if ok then
            if type(info) == "table" and type(info.name) == "string" and info.name ~= "" then
                return info.name
            elseif type(info) == "string" and info ~= "" then
                return info
            end
        end
        -- Some executors expose Lua 5.1-style getinfo(fn, "n").
        local ok2, info2 = pcall(getinfo, fn, "n")
        if ok2 then
            if type(info2) == "string" and info2 ~= "" then return info2 end
            if type(info2) == "table" and type(info2.name) == "string"
                and info2.name ~= "" then
                return info2.name
            end
        end
        return nil
    end

    local function resolveRecoilUpvalue()
        local fn = State.originalFireFunction or State.originalFire
        if type(fn) ~= "function" then return nil end

        local index = tonumber(State.recoilUpvalIndex)
        if index and type(State.originalRecoilUpval) == "function" then
            return index, State.originalRecoilUpval, State.recoilUpvalName
        end

        if index then
            local value, name = readUpvalue(fn, index)
            if type(value) == "function" then
                State.recoilUpvalIndex    = index
                State.originalRecoilUpval = value
                State.recoilUpvalName     = name
                return index, value, name
            end
        end

        for i = 1, 64 do
            local value, name = readUpvalue(fn, i)
            if value == nil and name == nil then break end
            if type(value) == "function" and type(name) == "string" then
                local lower = name:lower()
                if lower:find("fireimpulse", 1, true) or lower:find("recoil", 1, true) then
                    State.recoilUpvalIndex    = i
                    State.originalRecoilUpval = value
                    State.recoilUpvalName     = name
                    return i, value, name
                end
            end
        end
        return nil
    end

    local noRecoilWrapper
    local function buildNoRecoilWrapper(original)
        original = original or State.originalRecoilUpval
        if type(original) ~= "function" then return nil end

        -- getFireImpulse may return loose numbers/vectors or a table of them
        -- (depending on the AR2 build), so scale both shapes.
        local function scaleValue(value, keep, depth)
            depth = depth or 0
            local kind = typeof(value)
            if type(value) == "number" then
                return value * keep
            elseif kind == "Vector2" or kind == "Vector3" then
                return value * keep
            elseif type(value) == "table" and depth < 4 then
                local copy = {}
                for key, item in pairs(value) do
                    copy[key] = scaleValue(item, keep, depth + 1)
                end
                return copy
            end
            return value
        end

        return function(...)
            local r = table.pack(original(...))
            local keep = 1 - (State.noRecoilStrength or 0)
            if keep < 0 then keep = 0 end
            for i = 1, r.n do
                r[i] = scaleValue(r[i], keep)
            end
            return table.unpack(r, 1, r.n)
        end
    end

    -- Newer AR2 builds apply visible recoil inside CharacterCamera.Step via a
    -- firearmRecoilProcess upvalue that mutates a shared rotation table
    -- (Pitch/Yaw). Scaling getFireImpulse only changes the weapon animation,
    -- which is why the old hook looked like it did nothing. ARS.RED's proven
    -- fix is to measure the Pitch delta this processor writes and queue the
    -- opposite mouse movement for the next frame; fall back to scaling the
    -- table when mousemoverel is unavailable.
    local function isRecoilField(key)
        if type(key) ~= "string" then return false end
        local lower = key:lower()
        return lower:find("pitch", 1, true) ~= nil or lower:find("yaw", 1, true) ~= nil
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

        -- ARS.RED reads upvalue 1 of firearmRecoilProcess directly and its
        -- recoil control depends on it, so trust the same slot first. If uv1
        -- is some other table, look for the one that already carries
        -- Pitch/Yaw numbers before accepting it.
        local first = readUpvalue(fn, 1)
        if hasRotationField(first) then return first end

        for i = 2, 24 do
            local value, name = readUpvalue(fn, i)
            if value == nil and name == nil then break end
            if hasRotationField(value) then
                return value
            end
        end

        if type(first) == "table" then return first end
        return nil
    end

    local function unwrapCameraProcessor(fn)
        -- A previous execution (or the menu version) may already have wrapped
        -- the processor. Its first upvalue is the real function; walk down
        -- until a function whose upvalue 1 is the Pitch/Yaw table shows up.
        local current = fn
        for _ = 1, 4 do
            if hasRotationField(readUpvalue(current, 1)) then return current end
            local inner = readUpvalue(current, 1)
            if type(inner) ~= "function" then return current end
            current = inner
        end
        return current
    end

    local function findCameraRecoil()
        local ok, Cameras = pcall(require, ReplicatedStorage.Client.Libraries.Cameras)
        if not ok or not Cameras then return nil end

        local ok2, camera = pcall(function() return Cameras:GetCamera("Character") end)
        if not ok2 or not camera or type(camera.Step) ~= "function" then return nil end
        local step = camera.Step

        local candidateIndex, candidateValue
        for i = 1, 80 do
            local value, name = readUpvalue(step, i)
            if value == nil and name == nil then break end
            if value == State.cameraRecoilWrapper
                and type(State.originalCameraRecoil) == "function" then
                return step, i, State.originalCameraRecoil, camera
            end
            if type(value) == "function" and value ~= State.cameraRecoilWrapper then
                -- Upvalue names are stripped on most mobile executors, but
                -- debug.getinfo(fn).name still carries the declared function
                -- name. ARS.RED finds firearmRecoilProcess exactly this way.
                local real = unwrapCameraProcessor(value)
                local upName = type(name) == "string" and name:lower() or ""
                local fnName = (functionName(real) or ""):lower()
                if upName:find("firearmrecoil", 1, true)
                    or fnName:find("firearmrecoil", 1, true) then
                    return step, i, real, camera
                end
                if not candidateIndex
                    and (upName:find("recoil", 1, true)
                        or fnName:find("recoil", 1, true)) then
                    candidateIndex, candidateValue = i, real
                end
            end
        end
        if candidateIndex then
            return step, candidateIndex, candidateValue, camera
        end

        -- Executors that hide both upvalue and function names: identify the
        -- processor by the constants it uses. Recoil processors reference a
        -- recoil/impulse constant and the Pitch field.
        if type(debug.getconstants) == "function" then
            for i = 1, 80 do
                local value = readUpvalue(step, i)
                if value == nil then break end
                if type(value) == "function" and value ~= State.cameraRecoilWrapper then
                    local real = unwrapCameraProcessor(value)
                    local okc, consts = pcall(debug.getconstants, real)
                    if okc and type(consts) == "table" then
                        local hasRecoil, hasPitch = false, false
                        for _, constant in ipairs(consts) do
                            if type(constant) == "string" then
                                local lower = constant:lower()
                                if lower:find("recoil", 1, true)
                                    or lower:find("impulse", 1, true) then
                                    hasRecoil = true
                                elseif lower:find("pitch", 1, true) then
                                    hasPitch = true
                                end
                            end
                        end
                        if hasRecoil and hasPitch then
                            return step, i, real, camera
                        end
                    end
                end
            end
        end

        -- Last resort: direct upvalues whose upvalue 1 is the shared
        -- Pitch/Yaw rotation table. Several camera functions may hold that
        -- table, so score them by recoil-related constants and only hook a
        -- clear winner; guessing here would cancel normal mouse aim.
        local bestIndex, bestValue, bestScore, ties
        local hasConstants = type(debug.getconstants) == "function"
        for i = 1, 80 do
            local value = readUpvalue(step, i)
            if value == nil then break end
            if type(value) == "function" and value ~= State.cameraRecoilWrapper then
                local real = unwrapCameraProcessor(value)
                if hasRotationField(readUpvalue(real, 1)) then
                    local score = 0
                    if hasConstants then
                        local okc, consts = pcall(debug.getconstants, real)
                        if okc and type(consts) == "table" then
                            for _, constant in ipairs(consts) do
                                if type(constant) == "string" then
                                    local lower = constant:lower()
                                    if lower:find("recoil", 1, true) then
                                        score += 3
                                    elseif lower:find("impulse", 1, true)
                                        or lower:find("kick", 1, true)
                                        or lower:find("shake", 1, true) then
                                        score += 2
                                    elseif lower:find("pitch", 1, true) then
                                        score += 1
                                    end
                                end
                            end
                        end
                    end
                    if not bestScore or score > bestScore then
                        bestIndex, bestValue, bestScore, ties = i, real, score, 1
                    elseif score == bestScore then
                        ties += 1
                    end
                end
            end
        end
        if bestValue and ties == 1 then
            return step, bestIndex, bestValue, camera
        end

        return nil
    end

    local function resolveLiveCamera()
        local ok, Cameras = pcall(require, ReplicatedStorage.Client.Libraries.Cameras)
        if not ok or not Cameras then return nil, nil end
        local ok2, camera = pcall(function() return Cameras:GetCamera("Character") end)
        if not ok2 or not camera or type(camera.Step) ~= "function" then return nil, nil end
        return camera, camera.Step
    end

    local recoilQueue = 0
    local lastRecoilAt = 0

    local function getMouseSensitivity()
        local ok, value = pcall(function()
            return UserSettings().GameSettings.MouseSensitivity
        end)
        if ok and type(value) == "number" and value > 0 then return value end
        return nil
    end

    local function getZoomMultiplier()
        local camera = State.cameraInstance
        if not camera then return 1 end
        local ok, fov = pcall(function() return camera.Instance.FieldOfView end)
        if not ok or type(fov) ~= "number" then return 1 end
        return math.clamp(math.tan(math.rad(fov)) / 2.7474774194546216, 0.2, 1)
    end

    -- One pixel of Roblox mouse movement is 0.2 degrees; undo the requested
    -- rotation after accounting for sensitivity and aimed zoom.
    local function pushMouseRecoil(y)
        if type(mousemoverel) ~= "function" then return false end
        local sensitivity = getMouseSensitivity()
        if not sensitivity then return false end
        local pixels = (y / math.rad(0.2)) / getZoomMultiplier()
        pcall(mousemoverel, 0, -pixels / sensitivity)
        return true
    end

    local RECOIL_BIND_NAME = "peripheral_no_recoil"

    local function ensureRecoilRenderStep()
        if Ctx.Combat.recoilRenderBound then return true end
        if type(mousemoverel) ~= "function" or not getMouseSensitivity() then
            return false
        end
        local ok = pcall(function()
            RunService:UnbindFromRenderStep(RECOIL_BIND_NAME)
            RunService:BindToRenderStep(RECOIL_BIND_NAME, 9, function()
                if recoilQueue == 0 then return end
                if tick() - lastRecoilAt > 0.35 then
                    recoilQueue = 0
                    return
                end
                local step = recoilQueue
                recoilQueue = 0
                pushMouseRecoil(step)
            end)
        end)
        if not ok then return false end
        Ctx.Combat.recoilRenderBound = true
        return true
    end

    local function buildCameraRecoilWrapper(original, rotationData)
        if type(original) ~= "function" or type(rotationData) ~= "table" then return nil end
        local useMouse = ensureRecoilRenderStep()

        return function(...)
            local strength = State.noRecoilStrength or 0
            if strength <= 0 then return original(...) end

            local pitchKey = State.cameraPitchKey
            local oldPitch = pitchKey and rotationData[pitchKey]
            if type(oldPitch) ~= "number" then
                pitchKey = nil
                for key, value in next, rotationData do
                    if type(value) == "number" and isRecoilField(key) then
                        pitchKey = key
                        break
                    end
                end
                if not pitchKey then pitchKey = "Pitch" end
                State.cameraPitchKey = pitchKey
                oldPitch = rotationData[pitchKey]
            end

            local result = table.pack(original(...))

            -- firearmRecoilProcess moves the camera pitch upward; feed the
            -- percentage of that delta back down through the mouse before
            -- the camera steps on the next frame (same as ARS.RED).
            local newPitch = rotationData[pitchKey]
            if type(oldPitch) == "number" and type(newPitch) == "number" then
                local delta = oldPitch - newPitch
                if delta ~= 0 then
                    if useMouse then
                        recoilQueue += -math.abs(delta * strength)
                        lastRecoilAt = tick()
                    else
                        rotationData[pitchKey] = oldPitch + (newPitch - oldPitch) * (1 - strength)
                    end
                end
            end

            return table.unpack(result, 1, result.n)
        end
    end

    local function applyCameraNoRecoil(percent)
        local camera, liveStep = resolveLiveCamera()
        local step = State.cameraStep
        local index = State.cameraRecoilUpvalIndex
        local original = State.originalCameraRecoil

        local valid = type(step) == "function" and type(index) == "number"
            and type(original) == "function"

        -- The Character camera is rebuilt on respawn in some AR2 builds, so
        -- re-resolve when the live Step no longer matches the cached one.
        if not valid or (liveStep and liveStep ~= step) then
            local foundStep, foundIndex, foundOriginal, foundCamera = findCameraRecoil()
            if not foundStep then return false end
            step, index, original = foundStep, foundIndex, foundOriginal
            camera = foundCamera
            State.cameraStep              = step
            State.cameraRecoilUpvalIndex  = index
            State.originalCameraRecoil    = original
            State.cameraRotationData      = findRotationData(original)
            State.cameraRecoilWrapper     = nil
            State.cameraPitchKey          = nil
        end
        State.cameraInstance = camera or State.cameraInstance

        if percent <= 0 then
            recoilQueue = 0
            pcall(setUpvalue, step, index, original)
            return true
        end

        if not State.cameraRotationData then
            State.cameraRotationData = findRotationData(original)
        end
        if not State.cameraRecoilWrapper then
            State.cameraRecoilWrapper = buildCameraRecoilWrapper(original, State.cameraRotationData)
        end
        if not State.cameraRecoilWrapper then return false end

        pcall(setUpvalue, step, index, State.cameraRecoilWrapper)
        return true
    end

    local function applyFireNoRecoil(percent)
        if not State.originalFireFunction then return false end
        local index, original = resolveRecoilUpvalue()
        if type(index) ~= "number" or type(original) ~= "function" then return false end

        if percent == 0 then
            pcall(setUpvalue, State.originalFireFunction, index, original)
            return true
        end

        if noRecoilWrapper
            and readUpvalue(State.originalFireFunction, index) == noRecoilWrapper then
            return true
        end

        noRecoilWrapper = buildNoRecoilWrapper(original)
        if not noRecoilWrapper then return false end
        pcall(setUpvalue, State.originalFireFunction, index, noRecoilWrapper)
        return true
    end

    local function clearFireNoRecoil()
        if not State.originalFireFunction then return end
        local index = State.recoilUpvalIndex
        if type(index) ~= "number" or type(State.originalRecoilUpval) ~= "function" then return end
        if readUpvalue(State.originalFireFunction, index) == noRecoilWrapper then
            pcall(setUpvalue, State.originalFireFunction, index, State.originalRecoilUpval)
        end
    end

    -- value: 0-100 (0 = stock recoil, 50 = half recoil, 95 = 5% left).
    local retryToken = 0
    local function applyNoRecoil(value)
        local percent = tonumber(value)
        if percent == nil then
            percent = value and 100 or 0
        end
        percent = math.clamp(percent, 0, 100)
        State.noRecoilStrength = percent / 100

        -- Supersede any older retry loop.
        retryToken += 1

        -- Camera recoil is the visible one. Only fall back to scaling the
        -- Bullets.Fire impulse upvalue when the camera processor cannot be
        -- found, otherwise both corrections stack and over-compensate.
        local cameraHooked = applyCameraNoRecoil(percent)
        local fireHooked = false
        if cameraHooked then
            clearFireNoRecoil()
        else
            fireHooked = applyFireNoRecoil(percent)
        end

        if not cameraHooked and not fireHooked and not State.noRecoilWarned then
            State.noRecoilWarned = true
            warn("[peripheral.wtf] No Recoil: could not locate AR2 recoil processor")
        end

        -- Config load applies the slider before the Character camera exists,
        -- and Bullets.Fire may not be resolved yet on first join. Keep trying
        -- for a minute instead of silently staying off.
        if percent > 0 and not cameraHooked then
            local token = retryToken
            task.spawn(function()
                for _ = 1, 120 do
                    task.wait(0.5)
                    if token ~= retryToken then return end
                    if (State.noRecoilStrength or 0) <= 0 then return end
                    local percentNow = State.noRecoilStrength * 100
                    if applyCameraNoRecoil(percentNow) then
                        clearFireNoRecoil()
                        return
                    end
                    applyFireNoRecoil(percentNow)
                end
            end)
        end
    end

    -- The Character camera can be rebuilt on respawn and another script can
    -- overwrite the upvalue. Re-assert the hook once a second while enabled.
    if not State.noRecoilWatchdog then
        State.noRecoilWatchdog = true
        task.spawn(function()
            while State.noRecoilWatchdog do
                task.wait(1)
                local strength = State.noRecoilStrength or 0
                if strength > 0 then
                    if applyCameraNoRecoil(strength * 100) then
                        clearFireNoRecoil()
                    end
                end
            end
        end)
    end

    local noSpreadWrapper
    local function buildNoSpreadWrapper()
        local original = State.originalSpreadUpval
        if type(original) ~= "function" then return nil end
        -- AR2 calls getSpreadVector(random, direction, spreadAngle) and uses
        -- the returned Vector3 as the bullet's direction. Returning the
        -- unspread direction is the whole cheat; never call the original
        -- here, so a missing/nil spread angle can never crash the shot.
        return function(random, direction, ...)
            if typeof(direction) == "Vector3" and direction.Magnitude > 0.0001 then
                return direction.Unit
            end
            -- Unexpected signature: leave the weapon completely untouched.
            return original(random, direction, ...)
        end
    end

    local function applyNoSpread(enabled)
        if not State.originalFireFunction then return end
        local original = State.originalSpreadUpval
        if type(original) ~= "function" then return end

        local index = State.spreadUpvalIndex
        if type(index) ~= "number" then return end

        if enabled then
            noSpreadWrapper = noSpreadWrapper or buildNoSpreadWrapper()
            if noSpreadWrapper then
                pcall(debug.setupvalue, State.originalFireFunction, index, noSpreadWrapper)
            end
        else
            pcall(debug.setupvalue, State.originalFireFunction, index, original)
        end
    end

    local function applyNoMuzzleFlash(enabled)
        State.NoMuzzleFlash = enabled

        if State._muzzleDescConn then
            State._muzzleDescConn:Disconnect()
            State._muzzleDescConn = nil
        end
        if State._muzzleCharConn then
            State._muzzleCharConn:Disconnect()
            State._muzzleCharConn = nil
        end

        local function muteDesc(desc)
            if not desc:IsA("ParticleEmitter") and not desc:IsA("Beam") then
                return
            end
            local name = desc.Name:lower()
            if name:find("muzzle") or name:find("flash") or name:find("fire") or name:find("smoke") then
                desc.Enabled = not enabled
            end
        end

        local function muteFlash(char)
            if not char then return end
            if State._muzzleDescConn then
                State._muzzleDescConn:Disconnect()
                State._muzzleDescConn = nil
            end
            for _, desc in ipairs(char:GetDescendants()) do muteDesc(desc) end
            if enabled then
                State._muzzleDescConn = char.DescendantAdded:Connect(function(desc)
                    if not State.NoMuzzleFlash then return end
                    muteDesc(desc)
                end)
            end
        end

        if LocalPlayer.Character then muteFlash(LocalPlayer.Character) end
        if enabled then
            State._muzzleCharConn = LocalPlayer.CharacterAdded:Connect(function(char)
                task.wait(0.5)
                if not State.NoMuzzleFlash then return end
                muteFlash(char)
            end)
        end
    end

    hookReload()
    hookReloadOnEquip()
    hookFireModeOnEquip()

    State.Connections.weaponCharConn = LocalPlayer.CharacterAdded:Connect(function()
        task.wait(1)
        hookReload()
        hookReloadOnEquip()
        hookFireModeOnEquip()
        if State.allFireModes then applyAllFireModes(true) end
    end)

    Combat.hookReload         = hookReload
    Combat.applyAllFireModes  = applyAllFireModes
    Combat.applyNoRecoil      = applyNoRecoil
    Combat.applyNoSpread      = applyNoSpread
    Combat.applyNoMuzzleFlash = applyNoMuzzleFlash
end
