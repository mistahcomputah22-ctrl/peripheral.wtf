--!optimize 2
--!nocheck

return function(Ctx)
    local Services          = Ctx.Services
    local ReplicatedStorage = Services.ReplicatedStorage
    local LocalPlayer       = Services.LocalPlayer
    local V2                = Ctx.Math.V2
    local Constants         = Ctx.Constants
    local State             = Ctx.State
    local getWeaponPhysics  = Ctx.Utils.getWeaponPhysics
    local getPlayerChar     = Ctx.Misc.getPlayerChar
    local network           = Ctx.Network
    local Combat            = Ctx.Combat
    local getUpvalue        = (debug and debug.getupvalue) or getupvalue
    local setUpvalue        = (debug and debug.setupvalue) or setupvalue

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

    -- Newer AR2 builds apply camera recoil inside CharacterCamera.Step via a
    -- firearmRecoilProcess upvalue that mutates a shared rotation table
    -- (Pitch/Yaw). Scaling getFireImpulse only changes the weapon animation,
    -- which is why the old hook looked like it did nothing. Find that
    -- processor and roll its rotation delta back by the requested percent.
    local function isRecoilField(key)
        if type(key) ~= "string" then return false end
        local lower = key:lower()
        return lower:find("pitch", 1, true) ~= nil or lower:find("yaw", 1, true) ~= nil
    end

    local function findRotationData(fn)
        if type(fn) ~= "function" then return nil end

        -- Prefer a non-array table that already has numeric Pitch/Yaw fields.
        -- Some builds initialise those lazily, so remember the first plain
        -- table upvalue as a fallback (ARS.RED reads upvalue 1 directly).
        local firstTable
        for i = 1, 24 do
            local value, name = readUpvalue(fn, i)
            if value == nil and name == nil then break end
            if type(value) == "table" and #value == 0 then
                local hasRecoilField = false
                for key, item in next, value do
                    if type(item) == "number" and isRecoilField(key) then
                        hasRecoilField = true
                        break
                    end
                end
                if hasRecoilField then return value end
                if not firstTable then firstTable = value end
            end
        end
        return firstTable
    end

    local function findCameraRecoil()
        local ok, Cameras = pcall(require, ReplicatedStorage.Client.Libraries.Cameras)
        if not ok or not Cameras then return nil end

        local ok2, camera = pcall(function() return Cameras:GetCamera("Character") end)
        if not ok2 or not camera or type(camera.Step) ~= "function" then return nil end
        local step = camera.Step

        for i = 1, 80 do
            local value, name = readUpvalue(step, i)
            if value == nil and name == nil then break end
            if type(value) == "function" and type(name) == "string"
                and name:lower():find("recoil", 1, true) then
                return step, i, value
            end
        end

        -- Executors that do not expose upvalue names: identify the processor
        -- by the constants it uses. Prefer the function that handles both the
        -- queued mouse delta and Pitch; keep a weaker candidate as fallback.
        if type(debug.getconstants) == "function" then
            local fallbackIndex, fallbackValue
            for i = 1, 80 do
                local value = readUpvalue(step, i)
                if value == nil then break end
                if type(value) == "function" then
                    local okc, consts = pcall(debug.getconstants, value)
                    if okc and type(consts) == "table" then
                        local hasQueued, hasPitch = false, false
                        for _, constant in ipairs(consts) do
                            if type(constant) == "string" then
                                if constant:find("QueuedMouseDelta", 1, true) then
                                    hasQueued = true
                                elseif constant:find("Pitch", 1, true) then
                                    hasPitch = true
                                end
                            end
                        end
                        if hasQueued and hasPitch then
                            return step, i, value
                        end
                        if not fallbackIndex and (hasQueued or hasPitch) then
                            fallbackIndex, fallbackValue = i, value
                        end
                    end
                end
            end
            if fallbackIndex then return step, fallbackIndex, fallbackValue end
        end

        return nil
    end

    local function buildCameraRecoilWrapper(original, rotationData)
        if type(original) ~= "function" or type(rotationData) ~= "table" then return nil end

        return function(...)
            local keep = 1 - (State.noRecoilStrength or 0)
            if keep >= 1 then return original(...) end

            local before = {}
            for key, value in next, rotationData do
                if type(value) == "number" and isRecoilField(key) then
                    before[key] = value
                end
            end

            local result = table.pack(original(...))

            for key, old in next, before do
                local new = rotationData[key]
                if type(new) == "number" then
                    rotationData[key] = old + (new - old) * keep
                end
            end

            return table.unpack(result, 1, result.n)
        end
    end

    local function applyCameraNoRecoil(percent)
        local step, index, original = State.cameraStep,
            State.cameraRecoilUpvalIndex, State.originalCameraRecoil

        if not (type(step) == "function" and type(index) == "number"
            and type(original) == "function") then
            step, index, original = findCameraRecoil()
            if not step then return false end
            State.cameraStep              = step
            State.cameraRecoilUpvalIndex  = index
            State.originalCameraRecoil    = original
            State.cameraRotationData      = findRotationData(original)
            State.cameraRecoilWrapper     = nil
        end

        if percent <= 0 then
            pcall(setUpvalue, step, index, original)
            return true
        end

        if not State.cameraRecoilWrapper then
            State.cameraRecoilWrapper = buildCameraRecoilWrapper(original, State.cameraRotationData)
        end
        if not State.cameraRecoilWrapper then return false end

        pcall(setUpvalue, step, index, State.cameraRecoilWrapper)
        return true
    end

    -- value: 0-100 (0 = stock recoil, 50 = half recoil, 95 = 5% left).
    local function applyNoRecoil(value)
        local percent = tonumber(value)
        if percent == nil then
            percent = value and 100 or 0
        end
        percent = math.clamp(percent, 0, 100)
        State.noRecoilStrength = percent / 100

        -- Camera recoil is the real one; it does not depend on Bullets.Fire
        -- being resolved, so hook it first and independently.
        local cameraHooked = applyCameraNoRecoil(percent)

        local fireHooked = false
        if State.originalFireFunction then
            local index, original = resolveRecoilUpvalue()
            if type(index) == "number" and type(original) == "function" then
                fireHooked = true
                if percent == 0 then
                    pcall(setUpvalue, State.originalFireFunction, index, original)
                else
                    noRecoilWrapper = buildNoRecoilWrapper(original)
                    if noRecoilWrapper then
                        pcall(setUpvalue, State.originalFireFunction, index, noRecoilWrapper)
                    end
                end
            end
        end

        if not cameraHooked and not fireHooked and not State.noRecoilWarned then
            State.noRecoilWarned = true
            warn("[peripheral.wtf] No Recoil: could not locate AR2 recoil processor")
        end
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
