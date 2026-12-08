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

    local noRecoilWrapper
    local function buildNoRecoilWrapper()
        local original = State.originalRecoilUpval
        if type(original) ~= "function" then return nil end
        return function(...)
            local r = table.pack(original(...))
            local keep = 1 - (State.noRecoilStrength or 0)
            if keep < 0 then keep = 0 end
            for i = 1, r.n do
                local v = r[i]
                if type(v) == "number" then
                    r[i] = v * keep
                elseif typeof(v) == "Vector2" or typeof(v) == "Vector3" then
                    r[i] = v * keep
                end
            end
            return table.unpack(r, 1, r.n)
        end
    end

    -- value: 0-100 (0 = stock recoil, 50 = half recoil, 100 = none).
    local function applyNoRecoil(value)
        if not State.originalFireFunction then return end
        local original = State.originalRecoilUpval
        if type(original) ~= "function" then return end

        local percent = tonumber(value)
        if percent == nil then
            percent = value and 100 or 0
        end
        percent = math.clamp(percent, 0, 100)
        State.noRecoilStrength = percent / 100

        local index = State.recoilUpvalIndex or 6
        if percent == 0 then
            pcall(debug.setupvalue, State.originalFireFunction, index, original)
        else
            noRecoilWrapper = noRecoilWrapper or buildNoRecoilWrapper()
            if noRecoilWrapper then
                pcall(debug.setupvalue, State.originalFireFunction, index, noRecoilWrapper)
            end
        end
    end

    local noSpreadWrapper
    local function buildNoSpreadWrapper()
        local original = State.originalSpreadUpval
        if type(original) ~= "function" then return nil end
        return function(...)
            local args = table.pack(...)
            local res  = table.pack(original(...))

            -- The spread helper is normally called as (origin, direction),
            -- but some weapons pass (direction, spread). Prefer the second
            -- Vector3 argument, then fall back to the first.
            local inDir
            local second = args[2]
            if typeof(second) == "Vector3" and second.Magnitude > 0.0001 then
                inDir = second.Unit
            else
                local first = args[1]
                if typeof(first) == "Vector3" and first.Magnitude > 0.0001 then
                    inDir = first.Unit
                end
            end

            -- Only rewrite a unit-length Vector3 return that is already
            -- pointing near the input direction. This preserves every other
            -- return value (and never throws), so the weapon keeps working.
            if inDir then
                local first = res[1]
                if typeof(first) == "Vector3" then
                    local mag = first.Magnitude
                    if mag > 0.5 and mag < 1.5 then
                        local outDir = first.Unit
                        if outDir:Dot(inDir) > 0.5 then
                            res[1] = inDir
                        end
                    end
                end
            end

            return table.unpack(res, 1, res.n)
        end
    end

    local function applyNoSpread(enabled)
        if not State.originalFireFunction then return end
        local original = State.originalSpreadUpval
        if type(original) ~= "function" then return end

        local index = State.spreadUpvalIndex or 3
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
        local function muteFlash(char)
            if not char then return end
            for _, desc in ipairs(char:GetDescendants()) do
                if desc:IsA("ParticleEmitter") or desc:IsA("Beam") or desc:IsA("SpecialMesh") then
                    local name = desc.Name:lower()
                    if name:find("muzzle") or name:find("flash") or name:find("fire") or name:find("smoke") then
                        desc.Enabled = not enabled
                    end
                end
            end
            char.DescendantAdded:Connect(function(desc)
                if not State.NoMuzzleFlash then return end
                if desc:IsA("ParticleEmitter") or desc:IsA("Beam") then
                    local name = desc.Name:lower()
                    if name:find("muzzle") or name:find("flash") or name:find("fire") or name:find("smoke") then
                        desc.Enabled = false
                    end
                end
            end)
        end

        State.NoMuzzleFlash = enabled
        if LocalPlayer.Character then muteFlash(LocalPlayer.Character) end
        if State._muzzleCharConn then State._muzzleCharConn:Disconnect() end
        State._muzzleCharConn = LocalPlayer.CharacterAdded:Connect(function(char)
            task.wait(0.5)
            muteFlash(char)
        end)
    end

    hookReload()
    hookReloadOnEquip()
    hookFireModeOnEquip()

    LocalPlayer.CharacterAdded:Connect(function()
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
