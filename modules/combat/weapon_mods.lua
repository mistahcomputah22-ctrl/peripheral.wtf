--!optimize 2
--!nocheck

return function(Ctx)
    local Services          = Ctx.Services
    local ReplicatedStorage = Services.ReplicatedStorage
    local LocalPlayer       = Services.LocalPlayer
    local Constants         = Ctx.Constants
    local State             = Ctx.State
    local getWeaponPhysics  = Ctx.Utils.getWeaponPhysics
    local getPlayerChar     = Ctx.Misc.getPlayerChar
    local network           = Ctx.Network
    local Combat            = Ctx.Combat
    local Reflection        = Ctx.Reflection
    if type(Reflection) ~= "table" then
        error("[peripheral.wtf] core/reflection.lua must load before weapon_mods.lua")
    end
    local readUpvalue       = Reflection.readUpvalue
    local setUpvalue        = Reflection.setUpvalue
    local findUpvalue       = Reflection.findUpvalue

    local function unwrapItem(item)
        if type(item) ~= "table" then return item end
        local ok, inner = pcall(rawget, item, "__item")
        if ok and type(inner) == "table" then return inner end
        local ok2, indexed = pcall(function() return item.__item end)
        if ok2 and type(indexed) == "table" then return indexed end
        return item
    end

    local function getEquippedInner()
        local char = getPlayerChar()
        if not char then return nil end
        local ok, item = pcall(function() return char.EquippedItem end)
        if not ok or not item then return nil end
        return unwrapItem(item)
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

    -- Remove OnReload's `if player.Sitting then return false` gate: wrap the
    -- equipped item's OnReload so it never sees Sitting. The flip is scoped
    -- to the synchronous call (the async reload callbacks never re-check).
    -- Installed on every equip, so the game's own R keybind reloads while
    -- seated too — not just our R handler below.
    local function stripReloadSitting(item)
        -- Guard against cyclic __item chains (A -> B -> A or self-references)
        -- which would otherwise loop forever and hang the executor.
        local seen, steps = {}, 0
        while type(item) == "table" and steps < 32 do
            if seen[item] then break end
            seen[item] = true
            steps += 1
            if not item.__psReloadStripped then
                local orig = item.OnReload
                if type(orig) == "function" then
                    item.__psReloadStripped = true
                    item.OnReload = function(gun, charClass, itemData, ...)
                        if not (charClass and charClass.Sitting) then
                            return orig(gun, charClass, itemData, ...)
                        end
                        charClass.Sitting = false
                        local r = table.pack(pcall(orig, gun, charClass, itemData, ...))
                        charClass.Sitting = true
                        return table.unpack(r, 1, r.n)
                    end
                end
            end
            item = item.__item -- wrapper tables delegate to the inner item
        end
    end

    local function hookReload()
        if not State.instantReloadEnabled then return end
        local inner = getEquippedInner()
        if not inner or type(inner.OnReload) ~= "function" then return end
        if inner.__reloadHooked then return end

        local _, findReloadAmmo = findUpvalue(inner.OnReload, { "reloadammo" }, nil, 20)
        if type(findReloadAmmo) ~= "function" then return end

        local originalOnReload = inner.OnReload
        local okHook = pcall(function()
            inner.OnReload = function(gun, charClass, itemData, ...)
                if State.instantReloadEnabled then
                    local ammo = findReloadAmmo(gun, charClass, itemData)
                    if ammo then
                        local cfg = gun and gun.FireConfig
                        sendReload(
                            gun and gun.Id,
                            ammo.Id,
                            cfg and cfg.InternalMag,
                            cfg and cfg.InternalMagSize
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
        if not char then return end

        local function onEquip()
            task.wait(0.1)
            pcall(function()
                hookReload()
                local okRaw, rawItem = pcall(function()
                    local c = getPlayerChar()
                    return c and c.EquippedItem or nil
                end)
                if okRaw and rawItem then stripReloadSitting(rawItem) end
                local inner = getEquippedInner()
                if inner and inner.Name and type(getWeaponPhysics) == "function" then
                    -- NOTE: only bulletSpeed is stored on State. The gravity
                    -- constant (Constants.projectile_grav) is read-only and
                    -- consumed by aimbot/silent_aim, so per-weapon gravity
                    -- must never overwrite it.
                    State.bulletSpeed = getWeaponPhysics(inner.Name)
                end
                if State.allFireModesPending then
                    if type(applyAllFireModes) == "function" then
                        applyAllFireModes(true)
                    end
                end
            end)
        end

        if char.EquipmentChanged and type(char.EquipmentChanged.Connect) == "function" then
            State.reloadEquipConn = char.EquipmentChanged:Connect(onEquip)
        end

        -- FindFirstChild only works on Roblox Instances; char may be a table
        -- wrapper from filtergc when the character class hasn't loaded yet.
        if typeof(char) == "Instance" then
            local equippedFolder = char:FindFirstChild("Equipped")
            if equippedFolder then
                if State.reloadChildConn then
                    State.reloadChildConn:Disconnect()
                    State.reloadChildConn = nil
                end
                State.reloadChildConn = equippedFolder.ChildAdded:Connect(function()
                    task.defer(onEquip)
                end)
            end
        end
    end

    local function applyAllFireModes(enabled)
        State.allFireModes = enabled

        if State.allFireModesConn then
            State.allFireModesConn:Disconnect()
            State.allFireModesConn = nil
        end

        local originals = State.originalFireModes

        local function restoreTracked(exceptInner)
            for inner, original in pairs(originals) do
                if type(inner) == "table" and inner ~= exceptInner
                    and inner.FireModes == State.allFireModes_table and original ~= nil then
                    inner.FireModes = original
                end
            end
        end

        local ok, pc = pcall(function()
            return Ctx.Require(ReplicatedStorage.Client.Classes.Players).get()
        end)
        if not ok or not pc or not pc.Character then
            if not enabled then
                restoreTracked(nil)
                table.clear(originals)
            end
            if enabled then State.allFireModesPending = true else State.allFireModesPending = nil end
            return
        end

        local inner = unwrapItem(pc.Character.EquippedItem)
        if type(inner) ~= "table" then
            if not enabled then
                restoreTracked(nil)
                table.clear(originals)
            end
            if enabled then State.allFireModesPending = true else State.allFireModesPending = nil end
            return
        end

        State.allFireModesPending = nil

        if enabled then
            if inner.FireModes ~= State.allFireModes_table then
                originals[inner] = inner.FireModes
            end
            originals._item = inner
            originals._fireModes = originals[inner]
            inner.FireModes = State.allFireModes_table

            if pc.Character.EquipmentChanged then
                State.allFireModesConn = pc.Character.EquipmentChanged:Connect(function()
                    task.wait(0.05)
                    if not State.allFireModes then return end
                    local ok2, pc2 = pcall(function()
                        return Ctx.Require(ReplicatedStorage.Client.Classes.Players).get()
                    end)
                    if not ok2 or not pc2 or not pc2.Character then return end
                    local inner2 = unwrapItem(pc2.Character.EquippedItem)
                    if type(inner2) ~= "table" then return end

                    local previous = originals._item
                    if type(previous) == "table" and previous ~= inner2
                        and previous.FireModes == State.allFireModes_table then
                        local originalPrevious = originals[previous]
                        if originalPrevious ~= nil then
                            previous.FireModes = originalPrevious
                        end
                    end

                    if inner2.FireModes ~= State.allFireModes_table then
                        originals[inner2] = inner2.FireModes
                    end
                    originals._item = inner2
                    originals._fireModes = originals[inner2]
                    inner2.FireModes = State.allFireModes_table
                end)
            end
        else
            local original = originals[inner] or originals._fireModes
            if original ~= nil then
                inner.FireModes = original
            end
            restoreTracked(inner)
            table.clear(originals)
            State.allFireModesPending = nil
        end
    end

    local function hookFireModeOnEquip()
        if State.fireModeEquipConn then
            State.fireModeEquipConn:Disconnect()
            State.fireModeEquipConn = nil
        end
        local ok, pc = pcall(function()
            return Ctx.Require(ReplicatedStorage.Client.Classes.Players).get()
        end)
        if not ok or not pc or not pc.Character then return end

        local char = pc.Character
        local function onEquip()
            task.wait(0.1)
            if State.allFireModes then
                if type(applyAllFireModes) == "function" then
                    applyAllFireModes(true)
                end
            end
        end

        if char.EquipmentChanged and type(char.EquipmentChanged.Connect) == "function" then
            State.fireModeEquipConn = char.EquipmentChanged:Connect(onEquip)
        end

        if typeof(char) == "Instance" then
            local equippedFolder = char:FindFirstChild("Equipped")
            if equippedFolder then
                if State.fireModeChildConn then
                    State.fireModeChildConn:Disconnect()
                    State.fireModeChildConn = nil
                end
                State.fireModeChildConn = equippedFolder.ChildAdded:Connect(function()
                    task.defer(onEquip)
                end)
            end
        end
    end

    -- ------------------------------------------------------------------
    -- Equip anywhere: bypass the "can't be used while seated" vehicle gate
    -- in Classes.Characters:Equip. The only seated check in the whole game
    -- is `if self.Sitting and not equippedItem.CanEquipInVehicles` inside
    -- Class:Equip, and every equip path (hotbar keys, inventory UI, item
    -- initializers) funnels through it. We wrap the class method and briefly
    -- clear self.Sitting around the original call so the check passes, then
    -- restore it. The class module is a singleton, so the hook survives
    -- respawns; only the flag toggles at runtime.
    -- ------------------------------------------------------------------
    -- Luau functions can't carry fields; mark our wrapper here (weak keys) so
    -- a re-install after a respawn flag reset - or a loader re-run without a
    -- game restart - adopts the existing wrapper instead of stacking a second
    -- one around it (which would also corrupt State.originalEquip).
    local equipWrapperMarks = setmetatable({}, { __mode = "k" })

    local function installEquipAnywhereHook()
        if State.equipAnywhereHooked then return true end

        local ok, charClass = pcall(function()
            return require(ReplicatedStorage.Client.Classes.Characters)
        end)
        if not ok or type(charClass) ~= "table" then return false end

        local existing = charClass.Equip
        if type(existing) == "function" and equipWrapperMarks[existing] then
            -- Already wrapped; keep the true original captured on first
            -- install so restore still works.
            State.equipAnywhereHooked = true
            return true
        end

        local originalEquip = existing
        if type(originalEquip) ~= "function" then return false end

        State.originalEquip = originalEquip

        local wrapper
        local okSet = pcall(function()
            wrapper = function(self, item, ...)
                if State.equipAnywhere and self and self.Sitting then
                    local wasSitting = self.Sitting
                    self.Sitting = false
                    local okCall, result = pcall(originalEquip, self, item, ...)
                    self.Sitting = wasSitting
                    if okCall then
                        return result
                    end
                    error(result, 2)
                end
                return originalEquip(self, item, ...)
            end
            charClass.Equip = wrapper
        end)

        if okSet then
            equipWrapperMarks[wrapper] = true
            State.equipAnywhereHooked = true
            print("[peripheral.wtf] Equip anywhere: hooked Characters.Equip")
        else
            warn("[peripheral.wtf] Equip anywhere: failed to hook Characters.Equip")
        end
        return okSet
    end

    local function applyEquipAnywhere(enabled)
        State.equipAnywhere = enabled and true or false
        if enabled and not State.equipAnywhereHooked then
            installEquipAnywhereHook()
        end
    end

    local function restoreEquipAnywhere()
        State.equipAnywhere = false
        if State.equipAnywhereHooked and type(State.originalEquip) == "function" then
            local ok = pcall(function()
                require(ReplicatedStorage.Client.Classes.Characters).Equip = State.originalEquip
            end)
            if ok then
                State.equipAnywhereHooked = false
                State.originalEquip = nil
            end
        end
    end

    local noSpreadWrapper
    local noSpreadOriginal

    local function resolveSpreadUpvalue()
        local fn = State.originalFireFunction or State.originalFire
        if type(fn) ~= "function" then return nil end

        local index = tonumber(State.spreadUpvalIndex)
        if index and type(State.originalSpreadUpval) == "function" then
            local current = readUpvalue(fn, index)
            if current == State.originalSpreadUpval or current == noSpreadWrapper then
                return index, State.originalSpreadUpval, State.spreadUpvalName
            end
        end

        local foundIndex, foundFn, foundName =
            findUpvalue(fn, { "spreadvector", "spread_vector" }, nil, 64)
        if type(foundIndex) ~= "number" or type(foundFn) ~= "function" then
            return nil
        end
        State.spreadUpvalIndex    = foundIndex
        State.originalSpreadUpval = foundFn
        State.spreadUpvalName     = foundName
        return foundIndex, foundFn, foundName
    end

    local function buildNoSpreadWrapper(original)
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
            if noSpreadWrapper == nil or noSpreadOriginal ~= original then
                noSpreadOriginal = original
                noSpreadWrapper = buildNoSpreadWrapper(original)
            end
            if noSpreadWrapper then
                pcall(setUpvalue, State.originalFireFunction, index, noSpreadWrapper)
            end
        else
            pcall(setUpvalue, State.originalFireFunction, index, original)
        end
    end

    local muzzleOriginal = {}

    local function restoreMuzzleDesc(desc)
        local original = muzzleOriginal[desc]
        if original ~= nil then
            muzzleOriginal[desc] = nil
            pcall(function() desc.Enabled = original end)
        end
    end

    local function restoreAllMuzzle()
        for desc in pairs(muzzleOriginal) do
            restoreMuzzleDesc(desc)
        end
        table.clear(muzzleOriginal)
    end

    local function isMuzzleEmitter(desc)
        if not desc:IsA("ParticleEmitter") and not desc:IsA("Beam") then
            return false
        end
        local name = desc.Name:lower()
        return name:find("muzzle") ~= nil
            or name:find("flash") ~= nil
            or name:find("fire") ~= nil
            or name:find("smoke") ~= nil
    end

    local function muteMuzzleDesc(desc)
        if not isMuzzleEmitter(desc) then return end
        if muzzleOriginal[desc] == nil then
            local ok, current = pcall(function() return desc.Enabled end)
            muzzleOriginal[desc] = ok and current or (not ok)
        end
        pcall(function() desc.Enabled = false end)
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

        restoreAllMuzzle()
        if not enabled then return end

        local function muteFlash(char)
            if not char or not State.NoMuzzleFlash then return end
            if State._muzzleDescConn then
                State._muzzleDescConn:Disconnect()
                State._muzzleDescConn = nil
            end
            for _, desc in ipairs(char:GetDescendants()) do muteMuzzleDesc(desc) end
            State._muzzleDescConn = char.DescendantAdded:Connect(function(desc)
                if not State.NoMuzzleFlash then return end
                muteMuzzleDesc(desc)
            end)
        end

        if LocalPlayer.Character then muteFlash(LocalPlayer.Character) end
        State._muzzleCharConn = LocalPlayer.CharacterAdded:Connect(function(char)
            task.wait(0.5)
            if not State.NoMuzzleFlash then return end
            muteFlash(char)
        end)
    end

    hookReload()
    hookReloadOnEquip()
    hookFireModeOnEquip()
    installEquipAnywhereHook()

    State.Connections.weaponCharConn = LocalPlayer.CharacterAdded:Connect(function()
        task.wait(1)
        hookReload()
        hookReloadOnEquip()
        hookFireModeOnEquip()
        if not State.equipAnywhereHooked then installEquipAnywhereHook() end
        if State.allFireModes and type(applyAllFireModes) == "function" then applyAllFireModes(true) end
    end)

    -- ------------------------------------------------------------------
    -- Vehicle combat. The game's render step gates UseItem dispatch on
    -- `not humanoid.Sitting` (Client.Classes.Characters), so while seated
    -- EquippedItem.OnUse never runs no matter what the input flags say.
    -- While seated with a firearm equipped (Equip in Vehicle toggle) we
    -- run the game's own paths ourselves:
    --   MouseButton1 -> mirror networkedItemUsage: UsingItem = true then
    --                   item:OnUse(char) — automatic guns keep firing while
    --                   UseItemInput stays true, semis fire once per press
    --   R            -> OnReload directly (the Sitting gate is already
    --                   stripped by stripReloadSitting on equip; the flip
    --                   here is a belt-and-suspenders fallback)
    -- ------------------------------------------------------------------
    local function applyVehicleCombat(enabled)
        if State.Connections.vehicleCombat then
            for _, conn in ipairs(State.Connections.vehicleCombat) do
                pcall(function() conn:Disconnect() end)
            end
            State.Connections.vehicleCombat = nil
        end
        if not enabled then return end

        local UIS = Services.UserInputService
        local conns = {}
        State.Connections.vehicleCombat = conns

        local function getVehicleFirearm()
            if not State.equipAnywhere then return nil, nil end
            local char = getPlayerChar()
            if not char or not char.Sitting or not char.EquippedItem then return nil, nil end
            -- EquippedItem can be a wrapper whose Type only exists on the
            -- inner item table; check both levels. FireConfig is a firearm-
            -- only field, so it's a valid fallback identifier.
            local item = char.EquippedItem
            local inner = unwrapItem(item)
            local it  = type(item)  == "table" and item  or nil
            local inr = type(inner) == "table" and inner or nil
            local t = (inr and inr.Type) or (it and it.Type)
            if t ~= "Firearm"
                and not ((inr and inr.FireConfig) or (it and it.FireConfig)) then
                return nil, nil
            end
            -- Return the wrapper, not the inner: stripReloadSitting installs
            -- its Sitting-flip on the wrapper chain, so dispatch must go
            -- through it.
            return char, item
        end

        -- Fire
        table.insert(conns, UIS.InputBegan:Connect(function(input, processed)
            if processed then return end
            if input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
            local char, item = getVehicleFirearm()
            if not char then return end

            char.UseItemInput = true
            if char.UsingItem then return end -- an OnUse loop is already running
            char.UsingItem = true
            task.spawn(function()
                pcall(function() item:OnUse(char) end)
                char.UsingItem = false
            end)
        end))
        table.insert(conns, UIS.InputEnded:Connect(function(input)
            if input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
            local char = getPlayerChar()
            if char then char.UseItemInput = false end
        end))

        -- Reload
        table.insert(conns, UIS.InputBegan:Connect(function(input, processed)
            if processed then return end
            if input.KeyCode ~= Enum.KeyCode.R then return end
            local char, item = getVehicleFirearm()
            if not char or type(item.OnReload) ~= "function" then return end
            stripReloadSitting(item)
            -- OnReload's third arg is the item data the game's caller passes
            -- in; source it from the item table when it exposes one.
            local itemData
            local inner = unwrapItem(item)
            for _, src in ipairs({ item, inner }) do
                if type(src) == "table" then
                    itemData = src.Data or src.ItemData or src.itemData
                    if itemData ~= nil then break end
                end
            end
            local wasSitting = char.Sitting
            char.Sitting = false
            pcall(item.OnReload, item, char, itemData)
            char.Sitting = wasSitting
        end))
    end

    Combat.hookReload         = hookReload
    Combat.applyAllFireModes  = applyAllFireModes
    Combat.applyNoSpread      = applyNoSpread
    Combat.applyNoMuzzleFlash = applyNoMuzzleFlash
    Combat.applyEquipAnywhere = applyEquipAnywhere
    Combat.restoreEquipAnywhere = restoreEquipAnywhere
    Combat.applyVehicleCombat = applyVehicleCombat
end
