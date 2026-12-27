-- Behavioral tests for modules/combat/weapon_mods.lua.

local H = require("./harness")
local S = require("./support")

local function loadWeaponMods(env, configure)
    local Ctx = S.newCtx(env)
    Ctx.Misc.getPlayerChar = function()
        return env.LocalPlayer.Character
    end
    if configure then configure(Ctx, env) end
    S.load(Ctx, "modules/combat/weapon_mods.lua")
    return Ctx
end

local function makeReloadGun(env, opts)
    opts = opts or {}
    local ammo = { Id = opts.ammoId or "Ammo42" }
    local reloadAmmo = function(gun, charClass, itemData)
        return ammo
    end
    if opts.meta ~= false then
        env:setFunctionName(reloadAmmo, "findReloadAmmo")
    end
    local original = function(gun, charClass, itemData)
        return "orig:" .. tostring(gun and gun.Id)
    end
    local inner = {
        Name = opts.name or "M4A1",
        OnReload = original,
        FireModes = opts.fireModes or "Automatic",
    }
    local entryName = opts.upName
    if entryName == nil then entryName = "reloadAmmo" end
    if entryName == false then entryName = nil end
    local entries = {
        env:uv("someConfig", "config"),
        env:uv(reloadAmmo, entryName),
    }
    env:setUpvalues(inner.OnReload, entries)
    return inner, original, ammo
end

local function sends(env, name)
    local out = {}
    for _, entry in ipairs(env.networkLog) do
        if entry.kind == "Send" and entry.name == name then
            out[#out + 1] = entry
        end
    end
    return out
end

local tests = {
    function()
        local env = H.newEnv()
        local inner, original, ammo = makeReloadGun(env, { ammoId = "Ammo9" })
        rawset(env.defaultChar, "EquippedItem", inner)
        local Ctx = loadWeaponMods(env, function(ctx)
            ctx.State.instantReloadEnabled = true
        end)
        local State = Ctx.State
        H.eq(State.reloadHooked, true, "reload hooked at load")
        H.eq(inner.__reloadHooked, true, "item marked hooked")
        H.truthy(inner.OnReload ~= original, "OnReload wrapped")

        local gun = { Id = "Gun7", FireConfig = { InternalMag = true, InternalMagSize = 3 } }
        H.eq(inner.OnReload(gun, "class", "data"), true, "instant reload returns true")
        local initiated = sends(env, "Character Reload Firearm Initiated")
        local committed = sends(env, "Character Reload Firearm Committed")
        local cleared = sends(env, "Character Reload Firearm Clear")
        H.eq(#initiated, 1, "one initiated")
        H.eq(initiated[1].args[1], "Gun7", "gun id sent")
        H.eq(initiated[1].args[2], "Ammo9", "ammo id sent")
        H.eq(#committed, 3, "internal mag sends one commit per round")
        H.eq(committed[1].args[1], "Gun7", "commit gun id")
        H.eq(#cleared, 1, "one clear")
        H.eq(#env.networkLog, 5, "total send order count")
        H.eq(env.networkLog[1].name, "Character Reload Firearm Initiated", "first send initiated")
        H.eq(env.networkLog[5].name, "Character Reload Firearm Clear", "last send clear")

        local wrapped = inner.OnReload
        State.instantReloadEnabled = false
        H.eq(inner.OnReload(gun, "class", "data"), "orig:Gun7", "falls back to original when disabled")
        H.eq(#env.networkLog, 5, "disabled reload sends nothing")

        State.instantReloadEnabled = true
        H.eq(inner.OnReload(gun, "class", "data"), true, "re-enabled reload works")
        H.eq(#sends(env, "Character Reload Firearm Committed"), 6, "commits again")
        H.eq(inner.OnReload, wrapped, "wrapper stays installed")

        Ctx.Combat.hookReload()
        H.eq(inner.OnReload, wrapped, "double hook prevented")
        H.truthy(ammo.Id == "Ammo9", "fixture ammo")
    end,

    function()
        local env = H.newEnv()
        local inner = makeReloadGun(env, { ammoId = "SingleAmmo" })
        rawset(env.defaultChar, "EquippedItem", inner)
        local Ctx = loadWeaponMods(env, function(ctx)
            ctx.State.instantReloadEnabled = true
        end)
        local gun = { Id = "Gun1", FireConfig = { InternalMag = false } }
        H.eq(inner.OnReload(gun, "class", "data"), true, "non-internal reload")
        H.eq(#sends(env, "Character Reload Firearm Initiated"), 1, "initiated once")
        H.eq(#sends(env, "Character Reload Firearm Committed"), 1, "one commit for non-internal")
        H.eq(#sends(env, "Character Reload Firearm Clear"), 1, "cleared once")
        H.eq(#env.networkLog, 3, "three sends")
        H.truthy(Ctx.State.reloadHooked == true, "state reload hooked")
    end,

    function()
        local env = H.newEnv()
        env:installUpvalueOrder("value_name")
        local inner = makeReloadGun(env, { ammoId = "ValueNameAmmo" })
        rawset(env.defaultChar, "EquippedItem", inner)
        local Ctx = loadWeaponMods(env, function(ctx)
            ctx.State.instantReloadEnabled = true
        end)
        local gun = { Id = "Gun2", FireConfig = { InternalMag = true, InternalMagSize = 2 } }
        H.eq(inner.OnReload(gun, "class", "data"), true, "value_name order hooks reload")
        H.eq(#sends(env, "Character Reload Firearm Committed"), 2, "two commits in reverse order env")
        H.truthy(Ctx.State.reloadHooked, "reload hooked reverse order")
    end,

    function()
        local env = H.newEnv()
        local inner, original = makeReloadGun(env, { meta = false, upName = "reloadAmmo" })
        rawset(env.defaultChar, "EquippedItem", inner)
        local Ctx = loadWeaponMods(env, function(ctx)
            ctx.State.instantReloadEnabled = true
        end)
        H.truthy(inner.OnReload ~= original, "upvalue-name detection hooks reload")
        H.truthy(Ctx.State.reloadHooked, "reload hooked via upvalue name")
    end,

    function()
        local env = H.newEnv()
        local inner, original = makeReloadGun(env, { meta = false, upName = false })
        rawset(env.defaultChar, "EquippedItem", inner)
        local Ctx = loadWeaponMods(env, function(ctx)
            ctx.State.instantReloadEnabled = true
        end)
        H.eq(inner.OnReload, original, "missing reload upvalue leaves OnReload alone")
        H.eq(Ctx.State.reloadHooked, false, "not marked hooked")
        Ctx.Combat.hookReload()
        H.eq(inner.OnReload, original, "manual hook also no-op")
    end,

    function()
        local env = H.newEnv()
        local inner = makeReloadGun(env)
        rawset(env.defaultChar, "EquippedItem", inner)
        local Ctx = loadWeaponMods(env)
        H.eq(Ctx.State.reloadHooked, false, "disabled at load does not hook")
        local gun = { Id = "Gun3", FireConfig = { InternalMag = false } }
        local itemReload = inner.OnReload
        H.eq(itemReload(gun, "class", "data"), "orig:Gun3", "original while disabled")
        H.eq(#env.networkLog, 0, "no sends while disabled")
    end,

    function()
        local env = H.newEnv()
        local char = env.defaultChar
        local sig = S.newEquipSignal(env, char)
        local inner0 = { Name = "None" }
        rawset(char, "EquippedItem", inner0)
        local Ctx = loadWeaponMods(env, function(ctx)
            ctx.State.instantReloadEnabled = true
        end)
        H.truthy(Ctx.State.reloadEquipConn ~= nil, "reload equip connection installed")

        local inner, original = makeReloadGun(env, { name = "AK47" })
        rawset(char, "EquippedItem", inner)
        sig:Fire()
        env:advance(0.1)
        H.truthy(inner.OnReload ~= original, "equip callback hooks reload")
        H.eq(inner.__reloadHooked, true, "equipped gun marked hooked")
        H.eq(Ctx.State.reloadHooked, true, "state reload hooked after equip")
        H.eq(Ctx.State.bulletSpeed, 5200, "equip updates bullet speed")
        H.near(Ctx.Constants.projectile_grav, -31.392, 1e-9, "equip updates projectile gravity")

        local gun = { Id = "Gun5", FireConfig = { InternalMag = false } }
        H.eq(inner.OnReload(gun, "class", "data"), true, "equipped reload works")
        H.eq(#sends(env, "Character Reload Firearm Initiated"), 1, "equipped reload sends")
    end,

    function()
        local env = H.newEnv()
        local oldChar = env.defaultChar
        S.newEquipSignal(env, oldChar)
        rawset(oldChar, "EquippedItem", { Name = "None" })

        local Ctx = loadWeaponMods(env, function(ctx)
            ctx.State.instantReloadEnabled = true
        end)
        local oldConn = Ctx.State.reloadEquipConn
        H.truthy(oldConn ~= nil, "initial reload equip conn")

        local newChar = env.spawnCharacter(env.LocalPlayer, { fire = false, name = "LocalPlayer" })
        local newSig = S.newEquipSignal(env, newChar)
        local inner = makeReloadGun(env, { name = "M4A1" })
        rawset(newChar, "EquippedItem", inner)
        env.playerClass = { Character = newChar }
        Ctx.State.allFireModes = true

        env.fireInstanceSignal(env.LocalPlayer, "CharacterAdded", newChar)
        H.eq(#newSig._conns, 0, "no connections before delayed callback")
        env:advance(1)

        H.truthy(inner.OnReload ~= nil and inner.__reloadHooked == true, "CharacterAdded hooks reload")
        H.eq(Ctx.State.reloadHooked, true, "state reload hooked after respawn")
        H.truthy(Ctx.State.reloadEquipConn ~= nil and Ctx.State.reloadEquipConn ~= oldConn,
            "reload equip conn replaced")
        H.eq(oldConn.Connected, false, "old reload equip conn disconnected")
        H.eq(Ctx.State.fireModeEquipConn ~= nil, true, "fire mode equip conn refreshed")
        H.eq(inner.FireModes, Ctx.State.allFireModes_table, "CharacterAdded re-applies all fire modes")
        H.eq(Ctx.State.originalFireModes._fireModes, "Automatic", "original fire mode captured")
        H.eq(inner.Name, "M4A1", "fixture name")
    end,

    function()
        local env = H.newEnv()
        local char = env.defaultChar
        local sig = S.newEquipSignal(env, char)
        local innerA = { FireModes = "Burst" }
        local itemA = { __item = innerA }
        rawset(char, "EquippedItem", itemA)
        env.playerClass = { Character = char }
        local Ctx = loadWeaponMods(env)
        local State = Ctx.State
        local baseline = #sig._conns

        Ctx.Combat.applyAllFireModes(true)
        H.eq(State.allFireModes, true, "all fire modes state true")
        H.eq(innerA.FireModes, State.allFireModes_table, "weapon gets all modes")
        H.eq(State.originalFireModes._fireModes, "Burst", "original captured")
        H.truthy(State.allFireModesConn ~= nil, "equip refresh connected")
        H.eq(#sig._conns, baseline + 1, "one equipment connection added")

        -- Equip weapon B while enabled.
        local innerB = { FireModes = "Automatic" }
        local itemB = { __item = innerB }
        rawset(char, "EquippedItem", itemB)
        sig:Fire()
        env:advance(0.05)
        H.eq(innerB.FireModes, State.allFireModes_table, "weapon B gets all modes")
        H.eq(State.originalFireModes._fireModes, "Automatic", "weapon B original captured")
        H.eq(innerA.FireModes, "Burst", "weapon A original restored on switch")

        -- Equip weapon A again while enabled.
        rawset(char, "EquippedItem", itemA)
        sig:Fire()
        env:advance(0.05)
        H.eq(innerA.FireModes, State.allFireModes_table, "weapon A modded again")
        H.eq(State.originalFireModes._fireModes, "Burst", "weapon A original recalled")
        H.eq(innerB.FireModes, "Automatic", "weapon B restored")

        -- Switch back to B and disable.
        rawset(char, "EquippedItem", itemB)
        sig:Fire()
        env:advance(0.05)
        H.eq(innerB.FireModes, State.allFireModes_table, "weapon B modded")
        Ctx.Combat.applyAllFireModes(false)
        H.eq(State.allFireModes, false, "all fire modes state false")
        H.eq(innerB.FireModes, "Automatic", "current weapon restored on disable")
        H.eq(State.allFireModesConn, nil, "refresh conn cleared")
        H.eq(#sig._conns, baseline, "refresh disconnected")
        H.eq(next(State.originalFireModes), nil, "original map cleared")

        -- Enable on a fresh weapon after a prior cycle captures its own original.
        local innerC = { FireModes = "Semi" }
        rawset(char, "EquippedItem", { __item = innerC })
        Ctx.Combat.applyAllFireModes(true)
        H.eq(innerC.FireModes, State.allFireModes_table, "fresh weapon modded")
        H.eq(State.originalFireModes._fireModes, "Semi", "fresh original captured, not stale")
        Ctx.Combat.applyAllFireModes(false)
        H.eq(innerC.FireModes, "Semi", "fresh weapon restored to own original")
    end,

    function()
        local env = H.newEnv()
        local char = env.defaultChar
        local sig = S.newEquipSignal(env, char)
        local innerA = { FireModes = "Burst" }
        rawset(char, "EquippedItem", innerA)
        env.playerClass = { Character = char }
        local Ctx = loadWeaponMods(env)
        local State = Ctx.State

        Ctx.Combat.applyAllFireModes(true)
        local innerD = { FireModes = "Burst" }
        rawset(char, "EquippedItem", innerD)
        sig:Fire()
        -- Disable before queued equip callback resumes.
        Ctx.Combat.applyAllFireModes(false)
        env:advance(0.05)
        H.eq(innerD.FireModes, "Burst", "queued equip callback ignores after disable")
        H.eq(State.allFireModes, false, "state stays disabled")

        -- Repeated enable while already applied preserves original.
        local innerE = { FireModes = "Automatic" }
        rawset(char, "EquippedItem", innerE)
        Ctx.Combat.applyAllFireModes(true)
        local original = State.originalFireModes[innerE]
        Ctx.Combat.applyAllFireModes(true)
        H.eq(State.originalFireModes[innerE], original, "repeat enable keeps original")
        H.eq(innerE.FireModes, State.allFireModes_table, "repeat enable keeps mod table")
        Ctx.Combat.applyAllFireModes(false)

        -- Missing player class is handled gracefully.
        env.playerClass = nil
        Ctx.Combat.applyAllFireModes(true)
        H.eq(State.allFireModes, true, "no character still sets flag")
        Ctx.Combat.applyAllFireModes(false)
        H.eq(next(State.originalFireModes), nil, "no-character disable clears map")
    end,

    function()
        local env = H.newEnv()
        local char = env.defaultChar
        S.newEquipSignal(env, char)
        local inner = { FireModes = "Burst" }
        rawset(char, "EquippedItem", { __item = inner, extra = true })
        env.playerClass = { Character = char }
        local Ctx = loadWeaponMods(env)
        local State = Ctx.State
        -- Enable via hookFireModeOnEquip path: connection exists, equip fires, wait 0.1 then refresh.
        H.truthy(State.fireModeEquipConn ~= nil, "fire mode equip conn exists")
        State.allFireModes = true
        rawget(char, "EquipmentChanged"):Fire()
        env:advance(0.1)
        H.eq(inner.FireModes, State.allFireModes_table, "hookFireModeOnEquip re-applies")
        Ctx.Combat.applyAllFireModes(false)
        H.eq(inner.FireModes, "Burst", "restored after hook path")
    end,

    function()
        local env = H.newEnv()
        local spreadFn = function(random, direction, spreadAngle)
            return "origspread"
        end
        env:setFunctionName(spreadFn, "getSpreadVector")
        local fire = function(...) return "fired" end
        env:setUpvalues(fire, {
            env:uv("cfg", "config"),
            env:uv(17, "count"),
            env:uv(spreadFn, "getSpreadVector"),
        })
        rawset(env.defaultChar, "EquippedItem", {})
        local Ctx = loadWeaponMods(env, function(ctx)
            ctx.State.originalFireFunction = fire
            ctx.State.originalFire = fire
        end)
        local State = Ctx.State
        Ctx.Combat.applyNoSpread(true)
        H.eq(State.spreadUpvalIndex, 3, "spread slot resolved")
        H.eq(State.originalSpreadUpval, spreadFn, "original spread stored")
        local wrapper = env:getUpvalueValue(fire, 3)
        H.truthy(wrapper ~= spreadFn, "spread wrapper installed")
        H.truthy(type(wrapper) == "function", "wrapper is function")

        local dir = env.Vector3.new(3, 4, 0)
        local result = wrapper(0.5, dir, 10)
        H.eq(env.typeof(result), "Vector3", "wrapper returns Vector3")
        H.near(result.X, 0.6, 1e-9, "unit x")
        H.near(result.Y, 0.8, 1e-9, "unit y")
        H.near(result.Z, 0, 1e-9, "unit z")
        H.eq(wrapper(0.5, env.Vector3.new(0, 0, 0), 10), "origspread",
            "zero direction delegates to original")
        H.eq(wrapper(0.5, "bad", 10), "origspread", "non-vector direction delegates")

        Ctx.Combat.applyNoSpread(true)
        H.eq(env:getUpvalueValue(fire, 3), wrapper, "idempotent no spread")
        Ctx.Combat.applyNoSpread(false)
        H.eq(env:getUpvalueValue(fire, 3), spreadFn, "no spread restores original")
    end,

    function()
        local env = H.newEnv()
        rawset(env.defaultChar, "EquippedItem", {})
        local Ctx = loadWeaponMods(env)
        H.eq(Ctx.State.originalFireFunction, nil, "no fire function initially")
        Ctx.Combat.applyNoSpread(true)
        H.eq(Ctx.State.originalFireFunction, nil, "no fire function untouched")

        local fire = function() return "x" end
        env:setUpvalues(fire, { env:uv(1, "one"), env:uv("two", "label") })
        Ctx.State.originalFireFunction = fire
        Ctx.Combat.applyNoSpread(true)
        H.eq(env:getUpvalueValue(fire, 1), 1, "no spread with no matching slot leaves values")
        H.eq(env:getUpvalueValue(fire, 2), "two", "second slot untouched")
    end,

    function()
        local env = H.newEnv()
        local char = env.defaultChar
        local match1 = env.newInstance("ParticleEmitter", { Name = "MuzzleFlash", Enabled = true }, char)
        local match2 = env.newInstance("ParticleEmitter", { Name = "SmokeTrail", Enabled = true }, char)
        local beam = env.newInstance("Beam", { Name = "MuzzleBeam", Enabled = true }, char)
        local off = env.newInstance("ParticleEmitter", { Name = "MuzzleOff", Enabled = false }, char)
        local other = env.newInstance("ParticleEmitter", { Name = "Sparkle", Enabled = true }, char)
        env.newInstance("Part", { Name = "MuzzlePart" }, char)
        rawset(char, "EquippedItem", {})
        local Ctx = loadWeaponMods(env)
        local State = Ctx.State

        Ctx.Combat.applyNoMuzzleFlash(true)
        H.eq(State.NoMuzzleFlash, true, "state flash off")
        H.eq(match1.Enabled, false, "muzzle flash muted")
        H.eq(match2.Enabled, false, "smoke muted")
        H.eq(beam.Enabled, false, "beam muted")
        H.eq(off.Enabled, false, "already-off emitter stays off")
        H.eq(other.Enabled, true, "unrelated emitter untouched")
        H.truthy(State._muzzleDescConn ~= nil, "descendant listener connected")
        H.truthy(State._muzzleCharConn ~= nil, "character listener connected")

        local added = env.newInstance("ParticleEmitter", { Name = "MuzzleFlash2", Enabled = true }, char)
        H.eq(added.Enabled, false, "new matching emitter muted on add")
        local addedOther = env.newInstance("ParticleEmitter", { Name = "Dust", Enabled = true }, char)
        H.eq(addedOther.Enabled, true, "new unrelated emitter untouched")

        Ctx.Combat.applyNoMuzzleFlash(false)
        H.eq(State.NoMuzzleFlash, false, "state flash restored")
        H.eq(match1.Enabled, true, "muzzle flash restored")
        H.eq(match2.Enabled, true, "smoke restored")
        H.eq(beam.Enabled, true, "beam restored")
        H.eq(off.Enabled, false, "originally-off restored off")
        H.eq(other.Enabled, true, "unrelated still on")
        H.eq(State._muzzleDescConn, nil, "desc conn cleared")
        H.eq(State._muzzleCharConn, nil, "char conn cleared")
        local afterDisable = env.newInstance("ParticleEmitter", { Name = "MuzzleLate", Enabled = true }, char)
        H.eq(afterDisable.Enabled, true, "disabled ignores added emitters")
    end,

    function()
        local env = H.newEnv()
        local char = env.defaultChar
        local first = env.newInstance("ParticleEmitter", { Name = "MuzzleFlash", Enabled = true }, char)
        rawset(char, "EquippedItem", {})
        local Ctx = loadWeaponMods(env)
        Ctx.Combat.applyNoMuzzleFlash(true)
        H.eq(first.Enabled, false, "first char emitter muted")

        -- Respawn: new character emitter muted after delay.
        local newChar = env.spawnCharacter(env.LocalPlayer, { fire = false, name = "LocalPlayer" })
        local newEmitter = env.newInstance("ParticleEmitter", { Name = "MuzzleSmoke", Enabled = true }, newChar)
        env.fireInstanceSignal(env.LocalPlayer, "CharacterAdded", newChar)
        env:advance(0.5)
        H.eq(newEmitter.Enabled, false, "new character emitter muted after respawn delay")
        H.eq(Ctx.State._muzzleDescConn ~= nil, true, "listener rebound to new char")

        -- Disable while a respawn delay is still pending.
        local thirdChar = env.spawnCharacter(env.LocalPlayer, { fire = false, name = "LocalPlayer" })
        local thirdEmitter = env.newInstance("ParticleEmitter", { Name = "MuzzleFlash", Enabled = true }, thirdChar)
        env.fireInstanceSignal(env.LocalPlayer, "CharacterAdded", thirdChar)
        Ctx.Combat.applyNoMuzzleFlash(false)
        env:advance(0.5)
        H.eq(thirdEmitter.Enabled, true, "disabled respawn callback does not mute")
        H.eq(first.Enabled, true, "old char emitter restored")
        H.eq(newEmitter.Enabled, true, "respawned char emitter restored")
    end,
}

H.runTests("weapon_mods", tests)
