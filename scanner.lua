-- peripheral.wtf game script scanner (standalone)
-- Run after joining the game:
--   loadstring(game:HttpGet("https://raw.githubusercontent.com/mistahcomputah22-ctrl/peripheral.wtf/refs/heads/main/scanner.lua"))()
--
-- Finds anti-cheat / movement scripts and remotes, prints the report, copies
-- it to the clipboard, and saves peripheral.wtf/scan.txt when possible.
-- Helpers after the scan:
--   peripheralScan.run()
--   peripheralScan.find("keyword")
--   peripheralScan.dump("script path")
--   peripheralScan.keywords

local BASE = "https://raw.githubusercontent.com/mistahcomputah22-ctrl/peripheral.wtf/refs/heads/main/"
local cacheBust = "?v=" .. tostring(math.floor(os.time())) .. "-" .. tostring(math.random(1000, 9999))
local url = BASE .. "modules/scanner.lua" .. cacheBust

local ok, src = pcall(function()
    return game:HttpGet(url)
end)
if not ok or type(src) ~= "string" or #src < 32 then
    return warn("[peripheral.wtf] Failed to download scanner: " .. tostring(src))
end

local chunk, compileErr = loadstring(src, "@modules/scanner.lua")
if not chunk then
    return warn("[peripheral.wtf] Scanner compile error: " .. tostring(compileErr))
end

local module = chunk()
if type(module) ~= "function" then
    return warn("[peripheral.wtf] Scanner module has an unexpected shape")
end

module({})

local scan = getgenv().peripheralScan
if not scan or type(scan.run) ~= "function" then
    return warn("[peripheral.wtf] Scanner did not register")
end

scan.run()
