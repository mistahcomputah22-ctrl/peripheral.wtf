-- Shared fixture helpers for the standalone-Luau behavioral suite.

local H = require("./harness")
local BUNDLE = require("./bundle")

local MODULE_PATHS = {
    "core/services.lua",
    "core/constants.lua",
    "core/state.lua",
    "core/network.lua",
    "core/reflection.lua",
    "modules/world/environment.lua",
    "modules/world/wallbang.lua",
    "modules/visuals/drawings.lua",
    "modules/visuals/appearance.lua",
    "modules/visuals/hitmarker.lua",
    "modules/misc.lua",
    "modules/perks.lua",
    "modules/movement/fly.lua",
    "modules/esp/visibility.lua",
    "modules/esp/world_esp.lua",
    "modules/esp/player_esp.lua",
    "modules/combat/prediction.lua",
    "modules/combat/silent_aim.lua",
    "modules/combat/melee.lua",
    "modules/combat/weapon_mods.lua",
    "modules/combat/no_recoil.lua",
    "modules/combat/aimbot.lua",
    "ui/setup.lua",
}
local MODULE_SET = {}
for _, path in ipairs(MODULE_PATHS) do MODULE_SET[path] = true end

local S = {}
S.BUNDLE = BUNDLE
S.MODULE_PATHS = MODULE_PATHS

function S.compileSource(env, path, source)
    local chunk, err = loadstring(source, "@" .. path)
    if not chunk then
        error("compile failed for " .. path .. ": " .. tostring(err))
    end
    if env and env.globals then setfenv(chunk, env.globals) end
    return chunk
end

function S.loadSource(env, path)
    local source = BUNDLE[path]
    if not source then error("missing bundle source: " .. tostring(path)) end
    local chunk = S.compileSource(env, path, source)
    return chunk()
end

function S.load(Ctx, path)
    if not MODULE_SET[path] then
        error("unknown module: " .. tostring(path))
    end
    local env = Ctx._env
    if not env then error("Ctx._env missing; use S.newCtx") end
    local cache = Ctx._loaded
    if cache[path] ~= nil then return cache[path] end
    local mod = S.loadSource(env, path)
    local result = mod
    if type(mod) == "function" then
        result = mod(Ctx)
    end
    cache[path] = result or true
    return result
end

function S.newCtx(env, opts)
    opts = opts or {}
    env:installGlobals()
    local Ctx = {
        Library = opts.library,
        Options = opts.library and opts.library.flags or {},
        _env = env,
        _loaded = {},
    }
    S.load(Ctx, "core/services.lua")
    Ctx.globals = env.globals
    S.load(Ctx, "core/constants.lua")
    S.load(Ctx, "core/state.lua")
    if opts.network ~= false then
        S.load(Ctx, "core/network.lua")
    end
    if opts.reflection ~= false then
        S.load(Ctx, "core/reflection.lua")
    end
    return Ctx
end

local PRE_UI = {
    "modules/world/environment.lua",
    "modules/world/wallbang.lua",
    "modules/visuals/drawings.lua",
    "modules/visuals/appearance.lua",
    "modules/visuals/hitmarker.lua",
    "modules/misc.lua",
    "modules/perks.lua",
    "modules/movement/fly.lua",
    "modules/esp/visibility.lua",
    "modules/esp/world_esp.lua",
    "modules/esp/player_esp.lua",
    "modules/combat/prediction.lua",
    "modules/combat/silent_aim.lua",
    "modules/combat/weapon_mods.lua",
    "modules/combat/no_recoil.lua",
    "modules/combat/aimbot.lua",
}

function S.loadAll(Ctx, opts)
    opts = opts or {}
    for _, path in ipairs(PRE_UI) do
        S.load(Ctx, path)
    end
    if opts.ui then S.load(Ctx, "ui/setup.lua") end
end

function S.loadVisualsAndEsp(Ctx)
    S.load(Ctx, "modules/world/environment.lua")
    S.load(Ctx, "modules/visuals/drawings.lua")
    S.load(Ctx, "modules/visuals/appearance.lua")
    S.load(Ctx, "modules/visuals/hitmarker.lua")
    S.load(Ctx, "modules/misc.lua")
    S.load(Ctx, "modules/esp/visibility.lua")
    S.load(Ctx, "modules/esp/world_esp.lua")
    S.load(Ctx, "modules/esp/player_esp.lua")
end

function S.loadCombat(Ctx)
    S.load(Ctx, "modules/visuals/drawings.lua")
    S.load(Ctx, "modules/misc.lua")
    S.load(Ctx, "modules/esp/visibility.lua")
    S.load(Ctx, "modules/combat/prediction.lua")
    S.load(Ctx, "modules/combat/silent_aim.lua")
    S.load(Ctx, "modules/combat/weapon_mods.lua")
    S.load(Ctx, "modules/combat/no_recoil.lua")
    S.load(Ctx, "modules/combat/aimbot.lua")
end

function S.expectError(fn, needle, label)
    local ok, err = pcall(fn)
    H.check(not ok, (label or "expected error") .. " but call succeeded")
    if needle then
        H.check(tostring(err):find(needle, 1, true) ~= nil,
            (label or "error") .. " missing '" .. tostring(needle) .. "': " .. tostring(err))
    end
    return err
end

function S.contains(list, needle, label)
    for _, item in ipairs(list) do
        if type(item) == "string" and item:find(needle, 1, true) then return item end
    end
    H.check(false, (label or "list") .. " missing '" .. tostring(needle) .. "'")
end

function S.count(list, needle)
    local n = 0
    for _, item in ipairs(list) do
        if type(item) == "string" and item:find(needle, 1, true) then n += 1 end
    end
    return n
end

function S.advance(env, seconds)
    env.advance(seconds or 1)
end

function S.newPlayer(env, name, opts)
    opts = opts or {}
    local player = env:addPlayer(name, opts)
    local char, root, hum, head = env.spawnCharacter(player, {
        fire = false,
        position = opts.position,
        parent = opts.parent,
        name = opts.charName or name,
    })
    if opts.team ~= nil then rawset(player, "Team", opts.team) end
    return player, char, root, hum, head
end

function S.attachEquippedItem(env, char, item)
    local equipped = char:FindFirstChild("Equipped")
    if not equipped then
        equipped = env.newInstance("Folder", { Name = "Equipped" }, char)
        rawset(char, "Equipped", equipped)
    end
    rawset(char, "EquippedItem", item)
    if item and type(item) == "table" then item.Parent = equipped end
    local sig = rawget(char, "EquipmentChanged")
    if sig then sig:Fire() end
    return equipped
end

function S.newEquipSignal(env, char)
    local sig = env.newSignal("EquipmentChanged")
    rawset(char, "EquipmentChanged", sig)
    return sig
end

function S.findConnection(signal, index)
    return signal._conns and signal._conns[index or #signal._conns] or nil
end

return S
