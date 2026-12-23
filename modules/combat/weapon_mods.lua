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
    -- Luau does NOT provide debug.getinfo (only debug.info). ARS.RED
    -- identifies recoil helpers through the executor's global getinfo, and
    -- debug.info(fn, "n") for plain Luau.
    local executorGetInfo   = type(getinfo) == "function" and getinfo or nil
    local debugGetInfo      = debug and debug.getinfo
    local debugInfo         = debug and debug.info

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
    -- (debug.info(fn, "n") on Luau, getinfo(fn).name on executor builds).
    -- ARS.RED locates the recoil processor through that metadata, so use it
    -- before falling back to upvalue names or constants.
    local function functionName(fn)
        if type(fn) ~= "function" then return nil end

        if executorGetInfo then
            local ok, info = pcall(executorGetInfo, fn)
            if ok then
                if type(info) == "table" and type(info.name) == "string"
                    and info.name ~= "" then
                    return info.name
                elseif type(info) == "string" and info ~= "" then
                    return info
                end
            end
            local ok2, info2 = pcall(executorGetInfo, fn, "n")
            if ok2 then
                if type(info2) == "string" and info2 ~= "" then return info2 end
                if type(info2) == "table" and type(info2.name) == "string"
                    and info2.name ~= "" then
                    return info2.name
                end
            end
        end

        -- Native Luau: debug.info(fn, "n") returns the declared function name.
        if type(debugInfo) == "function" then
            local ok, name = pcall(debugInfo, fn, "n")
            if ok and type(name) == "string" and name ~= "" then
                return name
            end
        end

        if type(debugGetInfo) == "function" then
            local ok, info = pcall(debugGetInfo, fn)
            if ok then
                if type(info) == "table" and type(info.name) == "string"
                    and info.name ~= "" then
                    return info.name
                elseif type(info) == "string" and info ~= "" then
                    return info
                end
            end
            -- Some executors expose Lua 5.1-style getinfo(fn, "n").
            local ok2, info2 = pcall(debugGetInfo, fn, "n")
            if ok2 then
                if type(info2) == "string" and info2 ~= "" then return info2 end
                if type(info2) == "table" and type(info2.name) == "string"
                    and info2.name ~= "" then
                    return info2.name
                end
            end
        end
        return nil
    end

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
            local val, upName = readUpvalue(inner.OnReload, i)
            if val == nil and upName == nil then break end
            if type(val) == "function" then
                local meta = (functionName(val) or ""):lower()
                local upLow = type(upName) == "string" and upName:lower() or ""
                if meta:find("reloadammo", 1, true) or upLow:find("reloadammo", 1, true) then
                    findReloadAmmo = val
                    break
                end
            end
        end

        if not findReloadAmmo then return end

        local originalOnReload = inner.OnReload
        local okHook = pcall(function()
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
        end)
        if okHook then State.reloadHooked = true end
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

        if not pc.Character.EquipmentChanged then return end
        State.fireModeEquipConn = pc.Character.EquipmentChanged:Connect(function()
            task.wait(0.1)
            if State.allFireModes then applyAllFireModes(true) end
        end)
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
            if type(value) == "function" then
                local upName  = type(name) == "string" and name:lower() or ""
                local fnName  = (functionName(value) or ""):lower()
                if upName:find("fireimpulse", 1, true)
                    or upName:find("recoil", 1, true)
                    or fnName:find("fireimpulse", 1, true)
                    or fnName:find("recoil", 1, true) then
                    State.recoilUpvalIndex    = i
                    State.originalRecoilUpval = value
                    State.recoilUpvalName     = name or functionName(value)
                    return i, value, State.recoilUpvalName
                end
            end
        end
        return nil
    end

    local function resolveSpreadUpvalue()
        local fn = State.originalFireFunction or State.originalFire
        if type(fn) ~= "function" then return nil end

        local index = tonumber(State.spreadUpvalIndex)
        if index and type(State.originalSpreadUpval) == "function" then
            return index, State.originalSpreadUpval, State.spreadUpvalName
        end

        for i = 1, 64 do
            local value, name = readUpvalue(fn, i)
            if value == nil and name == nil then break end
            if type(value) == "function" then
                local upName = type(name) == "string" and name:lower() or ""
                local fnName = (functionName(value) or ""):lower()
                if upName:find("spreadvector", 1, true)
                    or upName:find("spread_vector", 1, true)
                    or fnName:find("spreadvector", 1, true)
                    or fnName:find("spread_vector", 1, true) then
                    State.spreadUpvalIndex    = i
                    State.originalSpreadUpval = value
                    State.spreadUpvalName     = name or functionName(value)
                    return i, value, State.spreadUpvalName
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
        if type(value) == "table" then
            for key, item in next, value do
                if type(item) == "number" and isRecoilField(key) then
                    return true
                end
            end
        end
        return false
    end

    -- ARS.RED reads rotationData.Pitch directly. Prefer that exact key; only
    -- scan other names if a build stores rotation under a different field.
    local function pickPitch(data)
        local value = data.Pitch
        if type(value) == "number" then
            State.cameraPitchKey = "Pitch"
            return "Pitch", value
        end

        local key = State.cameraPitchKey
        value = key and data[key]
        if type(value) == "number" then return key, value end

        for k, v in next, data do
            if type(v) == "number" and isRecoilField(k) then
                State.cameraPitchKey = k
                return k, v
            end
        end

        State.cameraPitchKey = "Pitch"
        return "Pitch", data.Pitch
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

        local hasConstants = type(debug.getconstants) == "function"

        local function functionScore(fn)
            if not hasConstants then return 0 end
            local score = 0
            local okc, consts = pcall(debug.getconstants, fn)
            if okc and type(consts) == "table" then
                for _, constant in ipairs(consts) do
                    if type(constant) == "string" then
                        local lower = constant:lower()
                        if lower:find("recoil", 1, true) then
                            score += 3
                        elseif lower:find("kickup", 1, true)
                            or lower:find("impulse", 1, true)
                            or lower:find("kick", 1, true)
                            or lower:find("shake", 1, true) then
                            score += 2
                        elseif lower:find("pitch", 1, true) then
                            score += 1
                        end
                    end
                end
            end
            return score
        end

        local candidates = {}
        for i = 1, 80 do
            local value, name = readUpvalue(step, i)
            if value == nil and name == nil then break end
            if type(value) == "function" then
                if value == State.cameraRecoilWrapper
                    and type(State.originalCameraRecoil) == "function" then
                    return step, i, State.originalCameraRecoil, camera
                end
                if value ~= State.cameraRecoilWrapper then
                    local real = unwrapCameraProcessor(value)
                    local metaName = functionName(real)
                    candidates[#candidates + 1] = {
                        index    = i,
                        real     = real,
                        upName   = type(name) == "string" and name:lower() or "",
                        fnName   = type(metaName) == "string" and metaName:lower() or "",
                        rotation = findRotationData(real),
                        score    = functionScore(real),
                    }
                end
            end
        end

        local function uniqueBest(list)
            local best, bestScore, ties
            for _, c in ipairs(list) do
                if not best or c.score > bestScore then
                    best, bestScore, ties = c, c.score, 1
                elseif c.score == bestScore then
                    ties += 1
                end
            end
            if best and ties == 1 then return best end
            return nil
        end

        -- 1. Exact AR2 function name. This is what ARS.RED relies on and it
        --    still exists in debug.info even when upvalue names are stripped.
        local chosen
        for _, c in ipairs(candidates) do
            if c.rotation and (c.fnName == "firearmrecoilprocess"
                or c.upName == "firearmrecoilprocess") then
                chosen = c
                break
            end
        end

        -- 2. Name-variant match (firearmRecoilProcessXYZ, etc).
        if not chosen then
            for _, c in ipairs(candidates) do
                if c.rotation and (c.fnName:find("firearmrecoil", 1, true)
                    or c.upName:find("firearmrecoil", 1, true)) then
                    chosen = c
                    break
                end
            end
        end

        -- 3. Recoil-named function holding the shared Pitch/Yaw table.
        if not chosen then
            local list = {}
            for _, c in ipairs(candidates) do
                if c.rotation and (c.fnName:find("recoil", 1, true)
                    or c.upName:find("recoil", 1, true)) then
                    list[#list + 1] = c
                end
            end
            chosen = #list == 1 and list[1] or uniqueBest(list)
        end

        -- 4. Executors that hide every name: use the constants of the
        --    processor (KickUp*, recoil, impulse) plus the Pitch field.
        if not chosen then
            local list = {}
            for _, c in ipairs(candidates) do
                if c.rotation and c.score > 0 then
                    list[#list + 1] = c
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
        -- ARS.RED only applies the FOV correction while aiming; applying it
        -- at hip fire would over-correct on builds whose FOV is not 70.
        local char = getPlayerChar()
        if not char or not char.Zooming then return 1 end
        local camera = State.cameraInstance
        if not camera then return 1 end
        local ok, fov = pcall(function() return camera.Instance.FieldOfView end)
        if not ok or type(fov) ~= "number" then return 1 end
        return math.clamp(math.tan(math.rad(fov)) / 2.7474774194546216, 0.2, 1)
    end

    -- AR2 reduces mouse rotation while aiming by the "First Person Aim
    -- Speed" keybind percentage. ARS.RED divides its compensation by the
    -- same value; without it recoil is only ~40% cancelled while ADS.
    local keybindsModule
    local function getAimSpeedFraction()
        local char = getPlayerChar()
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

    -- One pixel of mouse movement is 0.2 degrees; undo the requested
    -- rotation after accounting for sensitivity, aimed zoom and ADS speed.
    local function pushMouseRecoil(y)
        if type(mousemoverel) ~= "function" then return false end
        local sensitivity = getMouseSensitivity()
        if not sensitivity then return false end
        local pixels = (y / math.rad(0.2)) / getZoomMultiplier() / getAimSpeedFraction()
        pcall(mousemoverel, 0, -pixels / sensitivity)
        return true
    end

    local RECOIL_BIND_NAME = "peripheral_no_recoil"

    local function ensureRecoilRenderStep()
        if Ctx.Combat.recoilRenderBound then return true end
        if type(mousemoverel) ~= "function" then return false end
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

            local pitchKey, oldPitch = pickPitch(rotationData)

            local result = table.pack(original(...))

            -- firearmRecoilProcess moves the camera pitch upward; feed the
            -- percentage of that delta back down through the mouse before
            -- the camera steps on the next frame (same as ARS.RED).
            local newPitch = rotationData[pitchKey]
            if type(oldPitch) == "number" and type(newPitch) == "number" then
                local delta = oldPitch - newPitch
                if delta ~= 0 then
                    if useMouse and getMouseSensitivity() then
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

    -- If the camera processor cannot be found (stripped executor with no
    -- constants either), scale the weapon's real recoil stats. ARS.RED's
    -- "Weapon Recoil" feature does exactly this; it affects camera kick,
    -- unlike getFireImpulse which only drives the weapon animation.
    local RECOIL_STAT_KEYS = {
        kickupspeed          = true,
        kickupforce          = true,
        kickupbounce         = true,
        kickupguninfluence   = true,
        kickupcamerainfluence = true,
        shiftforce           = true,
        raiseforce           = true,
        slideforce           = true,
        rollbias             = true,
    }

    local function isRecoilStat(key)
        return type(key) == "string" and RECOIL_STAT_KEYS[key:lower()] == true
    end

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
            local ok, current = pcall(function() return inner.RecoilData end)
            if ok and current == info.proxy then
                pcall(function() inner.RecoilData = info.original end)
            end
            pcall(rawset, inner, "__peripheralRecoilProxy", nil)
        end
        table.clear(hooks)
    end

    local function applyRecoilData(percent)
        if percent <= 0 then
            restoreRecoilData()
            return false
        end

        local inner = getEquippedInner()
        if not inner then return false end

        local hooks = getRecoilDataHooks()
        if hooks[inner] then return true end

        local ok, data = pcall(function() return inner.RecoilData end)
        if not ok or type(data) ~= "table" then return false end

        -- AR2 marks some item tables readonly; clear that when the executor
        -- exposes setreadonly, then swap in an __index proxy (same as ARS.RED).
        pcall(function()
            if type(setreadonly) == "function" then
                setreadonly(data, false)
                setreadonly(inner, false)
            end
        end)

        local proxy = setmetatable({}, {
            __index = function(_, key)
                local value = data[key]
                if type(value) == "number" and isRecoilStat(key) then
                    local keep = 1 - (State.noRecoilStrength or 0)
                    if keep < 0 then keep = 0 end
                    return value * keep
                end
                return value
            end,
        })

        local assigned = pcall(function() inner.RecoilData = proxy end)
        if not assigned then return false end

        local readOk, check = pcall(function() return inner.RecoilData end)
        if not readOk or check ~= proxy then return false end

        hooks[inner] = { proxy = proxy, original = data }
        pcall(rawset, inner, "__peripheralRecoilProxy", proxy)
        return true
    end

    local function applyNoRecoilInternal(percent)
        if percent <= 0 then
            recoilQueue = 0
            restoreRecoilData()
            clearFireNoRecoil()
            applyCameraNoRecoil(0)
            State.noRecoilMode = "off"
            return true
        end

        -- Visible recoil lives in CharacterCamera.Step. Only one mechanism
        -- may be active at a time, otherwise the slider percentage stacks
        -- and 50% would actually remove much more than half.
        if applyCameraNoRecoil(percent) then
            restoreRecoilData()
            clearFireNoRecoil()
            State.noRecoilMode = "camera"
            return true
        end

        if applyRecoilData(percent) then
            clearFireNoRecoil()
            State.noRecoilMode = "recoildata"
            return true
        end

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
        State.noRecoilStrength = percent / 100

        local previousMode = State.noRecoilMode
        local ok = applyNoRecoilInternal(percent)

        if percent > 0 and State.noRecoilMode ~= previousMode then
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

        if not ok and percent > 0 and not State.noRecoilWarned then
            State.noRecoilWarned = true
            warn("[peripheral.wtf] No Recoil: could not locate an AR2 recoil path")
        end
    end

    -- The Character camera can be rebuilt on respawn, another script can
    -- overwrite the upvalue, and weapons change on equip. Re-assert once a
    -- second while enabled; also upgrades fallbacks if a better path appears.
    if not State.noRecoilWatchdog then
        State.noRecoilWatchdog = true
        task.spawn(function()
            while State.noRecoilWatchdog do
                task.wait(1)
                local strength = State.noRecoilStrength or 0
                if strength > 0 then
                    applyNoRecoilInternal(strength * 100)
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
        local index, original = resolveSpreadUpvalue()
        if type(index) ~= "number" or type(original) ~= "function" then return end

        if enabled then
            noSpreadWrapper = noSpreadWrapper or buildNoSpreadWrapper()
            if noSpreadWrapper then
                pcall(setUpvalue, State.originalFireFunction, index, noSpreadWrapper)
            end
        else
            pcall(setUpvalue, State.originalFireFunction, index, original)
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
    Combat.getNoRecoilStatus  = function()
        return {
            strength      = math.floor((State.noRecoilStrength or 0) * 100 + 0.5),
            mode          = State.noRecoilMode or "off",
            processor     = State.cameraRecoilName,
            processorSlot = State.cameraRecoilUpvalIndex,
            rotation      = State.cameraRotationData ~= nil,
            mouse         = type(mousemoverel) == "function",
        }
    end
end
