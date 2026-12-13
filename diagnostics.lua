-- peripheral.wtf standalone diagnostics
-- Run after joining AR2. Works with or without the cheat loaded.
--   loadstring(game:HttpGet("https://raw.githubusercontent.com/mistahcomputah22-ctrl/peripheral.wtf/refs/heads/main/diagnostics.lua"))()
--
-- The report is printed to the executor console, copied to the clipboard,
-- and saved to peripheral.wtf/diagnostics.txt when writefile is available.

local BASE = "https://raw.githubusercontent.com/mistahcomputah22-ctrl/peripheral.wtf/refs/heads/main/"
local cacheBust = "?v=" .. tostring(math.floor(os.time())) .. "-" .. tostring(math.random(1000, 9999))
local url = BASE .. "modules/diagnostics.lua" .. cacheBust

local ok, src = pcall(function()
    return game:HttpGet(url)
end)
if not ok or type(src) ~= "string" or #src < 32 then
    return warn("[peripheral.wtf] Failed to download diagnostics: " .. tostring(src))
end

local chunk, compileErr = loadstring(src, "@modules/diagnostics.lua")
if not chunk then
    return warn("[peripheral.wtf] Diagnostics compile error: " .. tostring(compileErr))
end

local module = chunk()
if type(module) ~= "function" then
    return warn("[peripheral.wtf] Diagnostics module has an unexpected shape")
end

module({})

local run = getgenv().peripheralDiagnostics
if type(run) ~= "function" then
    return warn("[peripheral.wtf] Diagnostics did not register")
end

run()
