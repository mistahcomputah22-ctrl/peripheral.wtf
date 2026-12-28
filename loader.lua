-- peripheral.wtf loader
-- Usage (in your executor):
--   loadstring(game:HttpGet("https://raw.githubusercontent.com/mistahcomputah22-ctrl/peripheral.wtf/refs/heads/main/loader.lua"))()

local BASE_URL = "https://raw.githubusercontent.com/mistahcomputah22-ctrl/peripheral.wtf/refs/heads/main/"
local DIR = "peripheral.wtf/"

-- raw.githubusercontent.com caches main for a few minutes. A per-session
-- query string makes sure a freshly pushed fix is actually downloaded.
local CACHE_BUST = "?v=" .. tostring(math.floor(os.time())) .. "-" .. tostring(math.random(1000, 9999))

local FILES = {
    "init.lua",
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
    "modules/combat/weapon_mods.lua",
    "modules/combat/no_recoil.lua",
    "modules/combat/aimbot.lua",
    "ui/library.lua",
    "ui/setup.lua",
}

local function ensureFolder(folder)
    local current = ""
    for part in folder:gmatch("[^/]+") do
        current = current .. part .. "/"
        if type(isfolder) == "function" and not isfolder(current) then
            if type(makefolder) == "function" then
                makefolder(current)
            end
        end
    end
end

getgenv().PERIPHERAL_DIR = DIR

local okCount, failCount = 0, 0
for _, path in ipairs(FILES) do
    local folder = path:match("^(.*)/")
    if folder then
        ensureFolder(DIR .. folder)
    else
        ensureFolder(DIR:gsub("/$", ""))
    end

    local ok, src = pcall(function()
        return game:HttpGet(BASE_URL .. path .. CACHE_BUST)
    end)
    if ok and type(src) == "string" and #src > 12 and src:sub(1, 9) ~= "404: Not" then
        writefile(DIR .. path, src)
        okCount += 1
    else
        failCount += 1
        warn("[peripheral.wtf] Failed to download: " .. path)
    end
end

print(string.format("[peripheral.wtf] Downloaded %d/%d files", okCount, #FILES))
if failCount > 0 then
    warn("[peripheral.wtf] " .. failCount .. " file(s) failed to download; aborting load.")
    return
end

local initSrc = readfile(DIR .. "init.lua")
local chunk, err = loadstring(initSrc, "@init.lua")
if not chunk then
    error("[peripheral.wtf] init.lua failed to compile: " .. tostring(err))
end
chunk()
