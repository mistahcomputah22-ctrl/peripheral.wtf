--!nocheck
-- ============================================================
-- AR2 Bullets.Fire Inspector
-- Standalone: does NOT need peripheral.wtf loaded, and the loader
-- never downloads this file. It is a diagnostic only.
--
-- Run after joining AR2:
--   loadstring(game:HttpGet("https://raw.githubusercontent.com/mistahcomputah22-ctrl/peripheral.wtf/refs/heads/main/inspect.lua"))()
--
-- What it does:
--   1. Finds the real Bullets module (not just the known path) and dumps its
--      table, Fire upvalues, constants and source location.
--   2. Walks the equipped tool / weapon config and the Character camera.
--   3. Lists bullet/weapon remotes and, on demand, logs outgoing calls.
--   4. Arms a hook around Bullets.Fire and records the exact arguments the
--      game passes on each shot (origin, direction, weaponData, shotId).
--
-- Commands after it loads:
--   ar2Inspect.report()          print the full static report
--   ar2Inspect.capture(5, 60)    capture 5 shots within 60 seconds
--   ar2Inspect.watch(300)        capture every shot for 5 minutes
--   ar2Inspect.off()             restore every hook
--   ar2Inspect.source()          save the decompiled Bullets module
--   ar2Inspect.find("Spread")    print matching source lines
--   ar2Inspect.save()            write report file + clipboard
--   ar2Inspect.copy("text")      copy text to clipboard
--   ar2Inspect.help()
-- ============================================================

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer

local typeof = typeof or type
local pack = table.pack or function(...) return { n = select("#", ...), ... } end

local rawGetUpvalue = (debug and debug.getupvalue) or getupvalue
local rawGetInfo = debug and debug.getinfo
local rawInfo = debug and debug.info
local rawGetConstants = debug and debug.getconstants

local state = {
    static = {},
    capture = {},
    bullets = nil,
    bulletsModule = nil,
    fire = nil,
    source = nil,
    sourceMethod = nil,
    layouts = nil,
    serializer = nil,
    repl = nil,
    capturing = false,
    captureLeft = 0,
    captureUntil = 0,
    fireLogs = {},
    replLogs = {},
    fireHook = nil,
    oldFire = nil,
    oldSend = nil,
    oldFetch = nil,
}

-- ------------------------------------------------------------
-- small helpers
-- ------------------------------------------------------------

local function add(lines, fmt, ...)
    if select("#", ...) > 0 then
        lines[#lines + 1] = string.format(fmt, ...)
    else
        lines[#lines + 1] = fmt
    end
end

local function section(lines, title)
    lines[#lines + 1] = ""
    lines[#lines + 1] = "=== " .. title .. " ==="
end

local function clip(text, max)
    text = tostring(text)
    if #text <= max then return text end
    return text:sub(1, max) .. "..."
end

local function printLines(lines, chunk)
    chunk = chunk or 20
    for i = 1, #lines, chunk do
        print(table.concat(lines, "\n", i, math.min(i + chunk - 1, #lines)))
    end
end

local function fullName(instance)
    if typeof(instance) ~= "Instance" then return tostring(instance) end
    local ok, name = pcall(function() return instance:GetFullName() end)
    return ok and name or instance.Name
end

local function sourceOf(fn)
    if type(fn) ~= "function" then return "?" end
    if type(rawGetInfo) == "function" then
        local ok, info = pcall(rawGetInfo, fn, "S")
        if ok and type(info) == "table" then
            return tostring(info.source or info.short_src or "?")
                .. ":" .. tostring(info.linedefined or 0)
        end
    end
    if type(rawInfo) == "function" then
        local ok, src, line = pcall(rawInfo, fn, "sl")
        if ok then
            return tostring(src or "?") .. ":" .. tostring(line or 0)
        end
    end
    return "?"
end

local function nameOf(fn)
    if type(fn) ~= "function" then return nil end
    if type(rawGetInfo) == "function" then
        local ok, info = pcall(rawGetInfo, fn)
        if ok and type(info) == "table"
            and type(info.name) == "string" and info.name ~= "" then
            return info.name
        end
    end
    if type(rawInfo) == "function" then
        local ok, name = pcall(rawInfo, fn, "n")
        if ok and type(name) == "string" and name ~= "" then
            return name
        end
    end
    return nil
end

-- Executors return (name, value), (value, name), or just value.
-- Normalise to (name, value) without dropping a value when the name is nil.
local function readUpvalue(fn, index)
    if type(rawGetUpvalue) ~= "function" then return nil, nil end
    local ok, a, b = pcall(rawGetUpvalue, fn, index)
    if not ok then return nil, nil end
    if type(a) == "string" and type(b) == "string" then return a, b end
    if type(a) == "string" then return a, b end
    if type(b) == "string" then return b, a end
    if a == nil and b ~= nil then return nil, b end
    if b == nil and a ~= nil then return nil, a end
    return nil, nil
end

local function sortedKeys(t)
    local keys = {}
    if type(t) ~= "table" then return keys end
    for k in next, t do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

local function previewKeys(t, max)
    if type(t) ~= "table" then return "-" end
    local keys = sortedKeys(t)
    local out = {}
    for i = 1, math.min(#keys, max or 20) do
        out[#out + 1] = tostring(keys[i])
    end
    if #keys > (max or 20) then out[#out + 1] = "..." end
    return table.concat(out, ", ")
end

local function constSummary(fn, maxStrings, maxNumbers)
    if type(rawGetConstants) ~= "function" then return "unavailable" end
    local ok, consts = pcall(rawGetConstants, fn)
    if not ok or type(consts) ~= "table" then return "unavailable" end

    local strings, numbers, seen = {}, {}, {}
    for _, constant in ipairs(consts) do
        if type(constant) == "string" then
            if #constant <= 80 and not seen[constant] then
                seen[constant] = true
                strings[#strings + 1] = string.format("%q", constant)
            end
        elseif type(constant) == "number" then
            numbers[#numbers + 1] = string.format("%.4g", constant)
        end
    end

    local function cap(list, max)
        if #list > max then
            local copy = {}
            for i = 1, max do copy[i] = list[i] end
            copy[#copy + 1] = "..."
            return copy
        end
        return list
    end

    strings = cap(strings, maxStrings or 16)
    numbers = cap(numbers, maxNumbers or 8)
    return "strings={" .. table.concat(strings, ", ") .. "}"
        .. " nums={" .. table.concat(numbers, ", ") .. "}"
end

local function describe(value, depth)
    depth = depth or 0
    if value == nil then return "nil" end

    local kind = typeof(value)
    if kind == "Instance" then
        return value.ClassName .. " " .. fullName(value)
    elseif kind == "Vector3" then
        return string.format("Vector3(%.3f, %.3f, %.3f)", value.X, value.Y, value.Z)
    elseif kind == "Vector2" then
        return string.format("Vector2(%.3f, %.3f)", value.X, value.Y)
    elseif kind == "CFrame" then
        local p = value.Position
        return string.format("CFrame(%.3f, %.3f, %.3f)", p.X, p.Y, p.Z)
    elseif kind == "Color3" then
        return string.format("Color3(%d,%d,%d)", value.R * 255, value.G * 255, value.B * 255)
    elseif type(value) == "function" then
        return "function " .. (nameOf(value) or "?") .. " " .. sourceOf(value)
    elseif type(value) == "table" then
        if depth >= 2 then return "table" end
        local parts, count = {}, 0
        local ok, err = pcall(function()
            for k, v in next, value do
                count += 1
                if count > 8 then break end
                parts[#parts + 1] = tostring(k) .. "=" .. describe(v, depth + 1)
            end
        end)
        if not ok then return "table <" .. tostring(err) .. ">" end
        local suffix = count > 8 and ", ..." or ""
        return "table{" .. table.concat(parts, ", ") .. suffix .. "}"
    elseif type(value) == "string" then
        return clip(string.format("%q", value), 100)
    end

    local ok, text = pcall(tostring, value)
    return ok and text or ("<" .. kind .. ">")
end

local function dumpFunctionLines(lines, fn, indent, upLimit, deep)
    indent = indent or "  "
    upLimit = upLimit or 14
    add(lines, "%sfunction name=%s src=%s", indent, tostring(nameOf(fn)), sourceOf(fn))
    add(lines, "%sconsts: %s", indent, constSummary(fn, 18, 8))
    for i = 1, upLimit do
        local name, value = readUpvalue(fn, i)
        if name == nil and value == nil then break end
        add(lines, "%s  uv%d %s = %s", indent, i, tostring(name or "?"), describe(value, 1))
        if type(value) == "function" then
            add(lines, "%s      name=%s src=%s", indent, tostring(nameOf(value)), sourceOf(value))
            if deep then
                add(lines, "%s        consts: %s", indent, constSummary(value, 12, 6))
                for inner = 1, 10 do
                    local innerName, innerValue = readUpvalue(value, inner)
                    if innerName == nil and innerValue == nil then break end
                    add(lines, "%s        uv%d %s = %s", indent, inner,
                        tostring(innerName or "?"),
                        clip(describe(innerValue, 1), 220))
                end
            end
        elseif type(value) == "table" then
            add(lines, "%s      keys: %s", indent, previewKeys(value, 16))
        end
    end
end

local function addTable(lines, value, indent, depth, maxKeys)
    if type(value) ~= "table" then
        add(lines, "%s%s", indent, clip(describe(value, depth or 1), 300))
        return
    end
    local keys = sortedKeys(value)
    local limit = math.min(#keys, maxKeys or 30)
    for i = 1, limit do
        local key = keys[i]
        local item = value[key]
        if type(item) == "table" then
            add(lines, "%s%s = table{%s}", indent, tostring(key), previewKeys(item, 24))
        else
            add(lines, "%s%s = %s", indent, tostring(key), clip(describe(item, depth or 1), 300))
        end
    end
    if #keys > limit then
        add(lines, "%s... %d more keys", indent, #keys - limit)
    end
end

-- ------------------------------------------------------------
-- module discovery
-- ------------------------------------------------------------

local function caseFind(text, needle)
    return type(text) == "string"
        and text:lower():find(needle:lower(), 1, true) ~= nil
end

local function requireModule(instance)
    local ok, result = pcall(require, instance)
    if ok then return result end
    return nil, result
end

local function loadedModules()
    if type(getloadedmodules) ~= "function" then return {} end
    local ok, modules = pcall(getloadedmodules)
    if ok and type(modules) == "table" then return modules end
    return {}
end

local function collectModulesNamed(fragment)
    local out, seen = {}, {}
    local function push(instance)
        if not instance or seen[instance] then return end
        seen[instance] = true
        out[#out + 1] = instance
    end

    for _, module in next, loadedModules() do
        if typeof(module) == "Instance" and module:IsA("ModuleScript")
            and caseFind(module.Name, fragment) then
            push(module)
        end
    end

    local roots = { ReplicatedStorage }
    local okFirst, first = pcall(function() return game:GetService("ReplicatedFirst") end)
    if okFirst and first then roots[#roots + 1] = first end

    for _, root in ipairs(roots) do
        local ok, descendants = pcall(function() return root:GetDescendants() end)
        if ok and type(descendants) == "table" then
            for _, instance in ipairs(descendants) do
                if instance:IsA("ModuleScript") and caseFind(instance.Name, fragment) then
                    push(instance)
                end
            end
        end
    end
    return out
end

local function findFireFunction(moduleTable)
    if type(moduleTable) ~= "table" then return nil end
    if type(moduleTable.Fire) == "function" then
        return moduleTable.Fire, "Fire", moduleTable
    end
    for key, value in next, moduleTable do
        if type(key) == "string" and caseFind(key, "fire")
            and type(value) == "function" then
            return value, key, moduleTable
        end
    end
    for key, value in next, moduleTable do
        if type(value) == "table" and type(value.Fire) == "function" then
            return value.Fire, "Fire", value
        end
    end
    return nil
end

local function locateBullets(force)
    if state.bullets and not force then
        return state.bullets, state.bulletsModule
    end
    state.bullets = nil
    state.bulletsModule = nil
    state.fire = nil
    state.fireKey = nil
    state.locateError = nil

    local modules = collectModulesNamed("Bullets")
    for _, module in ipairs(modules) do
        local result, err = requireModule(module)
        local fire, fireKey, owner = findFireFunction(result)
        if fire and fireKey then
            if fire == state.fireHook and state.oldFire then
                fire = state.oldFire
            end
            state.bullets = result
            state.bulletsModule = module
            state.fire = fire
            state.fireKey = fireKey
            state.fireOwner = owner or result
            return result, module
        end
        state.locateError = err or ("module " .. fullName(module) .. " has no Fire function")
    end
    return nil
end

local function instanceSource(instance)
    if typeof(instance) ~= "Instance" then return nil, "not an instance" end

    if type(decompile) == "function" then
        local ok, source = pcall(decompile, instance)
        if ok and type(source) == "string" and #source > 0 then
            return source, "decompile"
        end
    end

    if type(getscriptbytecode) == "function" then
        local ok, code = pcall(getscriptbytecode, instance)
        if ok and type(code) == "string" and #code > 0 then
            if type(decompile) == "function" then
                local ok2, source = pcall(decompile, code)
                if ok2 and type(source) == "string" and #source > 0 then
                    return source, "bytecode+decompile"
                end
            end
            return code, "bytecode"
        end
    end

    local okMethod, method = pcall(function() return instance.Decompile end)
    if okMethod and type(method) == "function" then
        local ok, source = pcall(method, instance)
        if ok and type(source) == "string" and #source > 0 then
            return source, "instance:Decompile"
        end
    end

    local okDebug, debugDecompile = pcall(function() return debug.decompile end)
    if okDebug and type(debugDecompile) == "function" then
        local ok, source = pcall(debugDecompile, instance)
        if ok and type(source) == "string" and #source > 0 then
            return source, "debug.decompile"
        end
    end

    return nil, "no decompiler available"
end

local function ensureSource()
    if state.source then return state.source end
    local _, module = locateBullets()
    if not module then return nil end
    local source, method = instanceSource(module)
    state.source = source
    state.sourceMethod = method
    return source
end

local function copyText(text)
    if type(setclipboard) == "function" then
        return pcall(setclipboard, text)
    end
    if type(toclipboard) == "function" then
        return pcall(toclipboard, text)
    end
    return false
end

-- ------------------------------------------------------------
-- static report
-- ------------------------------------------------------------

local function capabilities()
    local lines = {}
    add(lines, "executor: decompile=%s bytecode=%s constants=%s getinfo=%s",
        tostring(type(decompile) == "function"),
        tostring(type(getscriptbytecode) == "function"),
        tostring(type(rawGetConstants) == "function"),
        tostring(type(rawGetInfo) == "function"))
    add(lines, "          getupvalue=%s hookfunction=%s hookmetamethod=%s mousemoverel=%s",
        tostring(type(rawGetUpvalue) == "function"),
        tostring(type(hookfunction) == "function"),
        tostring(type(hookmetamethod) == "function"),
        tostring(type(mousemoverel) == "function"))
    add(lines, "          clipboard=%s writefile=%s loadedmodules=%s",
        tostring(type(setclipboard) == "function" or type(toclipboard) == "function"),
        tostring(type(writefile) == "function"),
        tostring(type(getloadedmodules) == "function"))
    return lines
end

local function weaponLines()
    local lines = {}
    local character = LocalPlayer and LocalPlayer.Character
    local backpack = LocalPlayer and LocalPlayer:FindFirstChildOfClass("Backpack")
    local tools = {}

    for _, container in ipairs({ character, backpack }) do
        if container then
            for _, child in ipairs(container:GetChildren()) do
                if child:IsA("Tool") then tools[#tools + 1] = child end
            end
        end
    end

    add(lines, "tools found: %d", #tools)
    for index, tool in ipairs(tools) do
        add(lines, "tool[%d] %s", index, fullName(tool))
        local okAttrs, attrs = pcall(function() return tool:GetAttributes() end)
        if okAttrs and type(attrs) == "table" then
            for key, value in next, attrs do
                add(lines, "  attr %s = %s", tostring(key), clip(describe(value, 2), 220))
            end
        end
        local shown = 0
        for _, child in ipairs(tool:GetChildren()) do
            shown += 1
            if shown > 24 then
                add(lines, "  ... more children")
                break
            end
            add(lines, "  %s [%s] %s", child.Name, child.ClassName,
                clip(describe(child, 1), 220))
        end
    end
    return lines
end

local function movementLines()
    local lines = {}
    local character = LocalPlayer and LocalPlayer.Character
    if not character then
        add(lines, "no character")
        return lines
    end

    add(lines, "character: %s", fullName(character))
    local humanoid = character:FindFirstChildOfClass("Humanoid")
    if humanoid then
        local okState, stateName = pcall(function() return humanoid:GetState() end)
        add(lines, "humanoid: state=%s walkSpeed=%.2f jumpPower=%.2f",
            okState and tostring(stateName) or "?",
            humanoid.WalkSpeed or 0, humanoid.JumpPower or 0)
    else
        add(lines, "humanoid: missing")
    end

    local root = character:FindFirstChild("HumanoidRootPart") or character.PrimaryPart
    if root then
        local okVelocity, velocity = pcall(function()
            return root.AssemblyLinearVelocity
        end)
        if okVelocity and velocity then
            add(lines, "root velocity: %.3f, %.3f, %.3f | speed=%.3f",
                velocity.X, velocity.Y, velocity.Z, velocity.Magnitude)
        end
        local okPosition, position = pcall(function() return root.Position end)
        if okPosition and position then
            add(lines, "root position: %.3f, %.3f, %.3f",
                position.X, position.Y, position.Z)
        end
        local okOwner, owner = pcall(function() return root:GetNetworkOwner() end)
        add(lines, "network owner: %s",
            okOwner and tostring(owner) or "unavailable")
    else
        add(lines, "root part: missing")
    end
    return lines
end

local function cameraLines(full)
    local lines = {}
    local okRequire, Cameras = pcall(function()
        return require(ReplicatedStorage.Client.Libraries.Cameras)
    end)
    if not okRequire or not Cameras then
        add(lines, "Cameras module: unavailable (%s)", tostring(Cameras))
        return lines
    end
    add(lines, "Cameras keys: %s", previewKeys(Cameras, 40))

    local okCamera, camera = pcall(function() return Cameras:GetCamera("Character") end)
    if not okCamera or not camera then
        add(lines, "Character camera: unavailable")
        return lines
    end
    add(lines, "Character camera keys: %s", previewKeys(camera, 30))
    if type(camera.Step) == "function" then
        local upLimit = full and 30 or 12
        dumpFunctionLines(lines, camera.Step, "  Step ", upLimit)
    end
    return lines
end

local function remoteMatches(name)
    local lower = tostring(name):lower()
    local words = { "fire", "shoot", "bullet", "weapon", "gun", "hit",
        "damage", "reload", "spread", "recoil" }
    for _, word in ipairs(words) do
        if lower:find(word, 1, true) then return true end
    end
    return false
end

local function remoteLines(onlyRemote)
    local lines = {}
    local ok, descendants = pcall(function() return ReplicatedStorage:GetDescendants() end)
    if not ok or type(descendants) ~= "table" then
        add(lines, "ReplicatedStorage descendants unavailable")
        return lines
    end
    local count = 0
    for _, instance in ipairs(descendants) do
        if instance:IsA("RemoteEvent") or instance:IsA("UnreliableRemoteEvent")
            or instance:IsA("RemoteFunction") then
            if remoteMatches(instance.Name) then
                count += 1
                add(lines, "  %-18s %s", instance.ClassName, fullName(instance))
            end
        end
    end
    add(lines, "matching remotes: %d", count)
    return lines
end

local function buildStaticReport(full)
    local lines = {}
    section(lines, "executor")
    local caps = capabilities()
    for _, line in ipairs(caps) do lines[#lines + 1] = line end

    section(lines, "modules")
    local bullets, module = locateBullets(true)
    if not bullets then
        add(lines, "Bullets module: NOT FOUND")
        if state.locateError then
            add(lines, "last require error: %s", tostring(state.locateError))
        end
        local candidates = collectModulesNamed("Bullet")
        add(lines, "modules containing 'Bullet': %d", #candidates)
        for i = 1, math.min(#candidates, 20) do
            add(lines, "  %s", fullName(candidates[i]))
        end
    else
        add(lines, "Bullets module: %s", fullName(module))
        add(lines, "keys: %s", previewKeys(bullets, 60))
        add(lines, "Fire key: %s | type=%s", tostring(state.fireKey), typeof(state.fire))

        section(lines, "Bullets." .. tostring(state.fireKey))
        dumpFunctionLines(lines, state.fire, "  ", full and 24 or 12, full)

        local functionCount = 0
        local functionLimit = full and 24 or 6
        for key, value in next, bullets do
            if type(value) == "function" and key ~= state.fireKey then
                functionCount += 1
                if functionCount <= functionLimit then
                    section(lines, "Bullets." .. tostring(key))
                    dumpFunctionLines(lines, value, "  ", full and 14 or 6)
                end
            end
        end
        add(lines, "other functions: %d (shown %d)",
            functionCount, math.min(functionCount, functionLimit))
    end

    section(lines, "weapon")
    local weapons = weaponLines()
    for _, line in ipairs(weapons) do lines[#lines + 1] = line end

    section(lines, "movement")
    local movement = movementLines()
    for _, line in ipairs(movement) do lines[#lines + 1] = line end

    section(lines, "camera")
    local camera = cameraLines(full)
    for _, line in ipairs(camera) do lines[#lines + 1] = line end

    section(lines, "remotes")
    local remotes = remoteLines()
    for _, line in ipairs(remotes) do lines[#lines + 1] = line end

    section(lines, "source")
    if module then
        local source, method = instanceSource(module)
        state.source = source
        state.sourceMethod = method
        if source then
            add(lines, "decompiled: %d bytes via %s", #source, method)
        else
            add(lines, "decompiled: unavailable (%s)", tostring(method))
        end
    end

    state.static = lines
    return lines
end

local function printStaticReport(full)
    local lines = buildStaticReport(full)
    printLines(lines, 40)
end

-- ------------------------------------------------------------
-- live capture
-- ------------------------------------------------------------

local function recordRemote(name, args)
    if not state.capturing then return end
    state.replLogs[#state.replLogs + 1] = {
        time = os.clock(),
        name = name,
        args = args,
    }
    if #state.replLogs > 60 then table.remove(state.replLogs, 1) end
end

local function installRemoteHook()
    if state.metamethodHooked then return true end
    if type(getnamecallmethod) ~= "function" then return false end

    local hook = function(self, ...)
        local method = getnamecallmethod()
        if state.capturing
            and (method == "FireServer" or method == "InvokeServer") then
            if typeof(self) == "Instance" and remoteMatches(self.Name) then
                recordRemote(fullName(self), pack(...))
            end
        end
        local previous = state.oldNamecall
        if type(previous) == "function" then
            return previous(self, ...)
        end
        local fn = self[method]
        if type(fn) == "function" then
            return fn(self, ...)
        end
        error("ar2Inspect: __namecall passthrough failed", 2)
    end

    -- Prefer the raw metatable so the original method is known exactly.
    if type(getrawmetatable) == "function"
        and type(setreadonly) == "function" then
        local okMt, mt = pcall(getrawmetatable, game)
        if okMt and type(mt) == "table"
            and type(mt.__namecall) == "function" then
            local wasReadonly = true
            if type(getreadonly) == "function" then
                local okReadonly, value = pcall(getreadonly, mt)
                if okReadonly then wasReadonly = value end
            end

            local previous = mt.__namecall
            pcall(setreadonly, mt, false)
            local okSet = pcall(function() mt.__namecall = hook end)
            if wasReadonly then pcall(setreadonly, mt, true) end

            if okSet then
                state.oldNamecall = previous
                state.namecallTable = mt
                state.namecallHook = hook
                state.namecallMode = "raw"
                state.metamethodHooked = true
                return true
            end
        end
    end

    if type(hookmetamethod) ~= "function" then return false end
    local previous
    local ok = pcall(function()
        previous = hookmetamethod(game, "__namecall", hook)
    end)
    if not ok or type(previous) ~= "function" then return false end

    state.oldNamecall = previous
    state.namecallHook = hook
    state.namecallMode = "hook"
    state.metamethodHooked = true
    return true
end

local function recordFire(args)
    if not state.capturing then return end
    local camera = Workspace.CurrentCamera
    state.fireLogs[#state.fireLogs + 1] = {
        time = os.clock(),
        args = args,
        look = camera and camera.CFrame.LookVector or nil,
    }
    if #state.fireLogs > 40 then table.remove(state.fireLogs, 1) end

    print(string.format("[AR2] Fire #%d | args=%d", #state.fireLogs, args.n))
    for index = 1, args.n do
        local value = args[index]
        if typeof(value) == "Vector3" then
            print(string.format("  arg%d Vector3(%.4f, %.4f, %.4f) len=%.4f",
                index, value.X, value.Y, value.Z, value.Magnitude))
        elseif typeof(value) == "Instance" then
            print(string.format("  arg%d %s %s", index, value.ClassName,
                fullName(value)))
        elseif type(value) == "table" then
            print(string.format("  arg%d table{%s}", index, previewKeys(value, 14)))
        else
            print(string.format("  arg%d %s = %s", index, typeof(value),
                clip(describe(value, 1), 160)))
        end
    end
end

local function installFireHook()
    local bullets = locateBullets(true)
    if not bullets then return false, "Bullets module not found" end

    local owner = state.fireOwner or bullets
    local fireKey = state.fireKey
    local fire = owner[fireKey]
    if type(fire) ~= "function" then
        return false, "Bullets." .. tostring(fireKey) .. " is not a function"
    end
    if fire == state.fireHook then return true end

    state.oldFire = fire
    local function hook(...)
        recordFire(pack(...))
        return state.oldFire(...)
    end
    owner[fireKey] = hook
    state.fireHook = hook
    state.fireHookOwner = owner

    if owner[fireKey] ~= hook then
        state.fireHook = nil
        state.fireHookOwner = nil
        return false, "Bullets table rejected the hook"
    end
    return true
end

-- If the game cached Bullets.Fire in a local upvalue, replacing the table
-- entry will not intercept shots. This scan shows every live reference so we
-- know whether a deeper patch is needed.
local function fireReferenceScan()
    local target = state.oldFire or state.fire
    if type(target) ~= "function" then return nil, 0 end

    local found, seen = {}, {}
    local checked = 0

    local function scan(fn, label)
        if type(fn) ~= "function" or seen[fn] then return end
        seen[fn] = true
        checked += 1
        if checked % 250 == 0 then task.wait() end

        for index = 1, 40 do
            local name, value = readUpvalue(fn, index)
            if name == nil and value == nil then break end
            if value == target then
                found[#found + 1] = string.format(
                    "%s uv%d %s | %s",
                    label, index, tostring(name), sourceOf(fn))
            end
        end
    end

    for _, module in next, loadedModules() do
        local result = requireModule(module)
        if type(result) == "table" then
            for key, value in next, result do
                if type(value) == "function" then
                    scan(value, fullName(module) .. "." .. tostring(key))
                end
            end
        end
    end

    if type(getgc) == "function" then
        local ok, objects = pcall(getgc, true)
        if ok and type(objects) == "table" then
            for _, object in next, objects do
                if type(object) == "function" then
                    scan(object, "gc")
                end
            end
        end
    end

    return found, checked
end

local function buildFireLines()
    local lines = {}
    add(lines, "=== Bullets.Fire capture (%d shots) ===", #state.fireLogs)
    if #state.fireLogs == 0 then
        add(lines, "no calls captured")
        add(lines, "if you fired while this was armed, run ar2Inspect.refs():")
        add(lines, "the game may have cached Bullets.Fire in a local upvalue.")
        return lines
    end

    for shot, entry in ipairs(state.fireLogs) do
        add(lines, "")
        add(lines, "-- shot %d at %.3f --", shot, entry.time)
        add(lines, "arg count: %d", entry.args.n)
        if entry.look then
            add(lines, "camera look: %.4f, %.4f, %.4f",
                entry.look.X, entry.look.Y, entry.look.Z)
        end

        for index = 1, entry.args.n do
            local value = entry.args[index]
            add(lines, "arg%d [%s] %s", index, typeof(value),
                clip(describe(value, 1), 400))
            if typeof(value) == "Vector3" then
                add(lines, "     x=%.5f y=%.5f z=%.5f len=%.5f",
                    value.X, value.Y, value.Z, value.Magnitude)
                if entry.look and value.Magnitude > 0 then
                    local dot = math.clamp(value.Unit:Dot(entry.look), -1, 1)
                    add(lines, "     dot(camera look)=%.5f | angle=%.2f deg",
                        dot, math.deg(math.acos(dot)))
                end
            elseif type(value) == "table" then
                addTable(lines, value, "     ", 2, 30)
            end
        end
    end
    return lines
end

local function buildRemoteLines()
    local lines = {}
    add(lines, "=== remote calls captured (%d) ===", #state.replLogs)
    for index, entry in ipairs(state.replLogs) do
        add(lines, "")
        add(lines, "-- %d at %.3f --", index, entry.time)
        add(lines, "remote: %s", entry.name)
        for argIndex = 1, entry.args.n do
            local value = entry.args[argIndex]
            add(lines, "arg%d [%s] %s", argIndex, typeof(value),
                clip(describe(value, 1), 300))
            if type(value) == "table" then
                addTable(lines, value, "   ", 2, 20)
            end
        end
    end
    return lines
end

local function finishCapture()
    if not state.capturing then return end
    state.capturing = false

    local fireLines = buildFireLines()
    local remoteLinesOut = buildRemoteLines()
    state.fireLines = fireLines
    state.remoteLines = remoteLinesOut

    local combined = {}
    for _, line in ipairs(fireLines) do combined[#combined + 1] = line end
    combined[#combined + 1] = ""
    for _, line in ipairs(remoteLinesOut) do combined[#combined + 1] = line end
    state.captureLines = combined

    print("[AR2] capture finished | shots=" .. #state.fireLogs
        .. " remotes=" .. #state.replLogs)
    printLines(fireLines, 30)
    if #state.replLogs > 0 then
        printLines(remoteLinesOut, 30)
    end
end

local function capture(count, seconds)
    count = math.max(1, tonumber(count) or 3)
    seconds = math.max(5, tonumber(seconds) or 60)

    state.fireLogs = {}
    state.replLogs = {}
    state.captureUntil = os.clock() + seconds
    state.capturing = true
    state.captureToken = (state.captureToken or 0) + 1
    local token = state.captureToken

    local ok, err = installFireHook()
    if not ok then
        state.capturing = false
        print("[AR2] capture failed: " .. tostring(err))
        return false
    end
    local remoteHooked = installRemoteHook()

    print(string.format(
        "[AR2] capture armed | shoot %d time(s) within %ds | remote hook=%s",
        count, seconds, tostring(remoteHooked)))

    task.spawn(function()
        while state.capturing do
            task.wait(0.2)
            if token ~= state.captureToken then return end
            if os.clock() >= state.captureUntil then break end
            if #state.fireLogs >= count then break end
        end
        if token ~= state.captureToken then return end
        finishCapture()
    end)
    return true
end

-- ------------------------------------------------------------
-- source helpers
-- ------------------------------------------------------------

local function sourceLineList()
    if state.sourceLines then return state.sourceLines end
    local source = ensureSource()
    if not source then return {} end
    local out = {}
    for line in (source .. "\n"):gmatch("(.-)\n") do
        out[#out + 1] = line
    end
    state.sourceLines = out
    return out
end

local function sourceCommand()
    local source = ensureSource()
    if not source then
        print("[AR2] source unavailable: " .. tostring(state.sourceMethod))
        return
    end

    local path = "ar2_bullets_module.lua"
    local saved = false
    if type(writefile) == "function" then
        saved = pcall(writefile, path, source)
    end
    local copied = copyText(source)

    print(string.format(
        "[AR2] source %d bytes | method=%s | file=%s | clipboard=%s",
        #source,
        tostring(state.sourceMethod),
        saved and path or "unavailable",
        tostring(copied)))

    if not saved then
        local all = sourceLineList()
        local limit = math.min(#all, 300)
        local shown = {}
        for index = 1, limit do shown[index] = all[index] end
        if #all > limit then
            shown[#shown + 1] = string.format("... %d more lines", #all - limit)
        end
        printLines(shown, 60)
    end
end

local function findInSource(pattern)
    if pattern == nil or tostring(pattern) == "" then
        print("[AR2] usage: ar2Inspect.find(\"Spread\")")
        return
    end
    local lines = sourceLineList()
    if #lines == 0 then
        print("[AR2] source unavailable: " .. tostring(state.sourceMethod))
        return
    end

    local needle = tostring(pattern):lower()
    local out, matches = {}, 0
    for index, line in ipairs(lines) do
        if line:lower():find(needle, 1, true) then
            matches += 1
            if matches <= 60 then
                out[#out + 1] = string.format("%5d | %s", index, line)
            end
        end
    end
    out[#out + 1] = "matches: " .. matches
    printLines(out, 40)
end

local function saveReport()
    local lines = buildStaticReport(true)
    if state.captureLines then
        lines[#lines + 1] = ""
        for _, line in ipairs(state.captureLines) do lines[#lines + 1] = line end
    end
    if state.refLines then
        lines[#lines + 1] = ""
        for _, line in ipairs(state.refLines) do lines[#lines + 1] = line end
    end

    local text = table.concat(lines, "\n")
    local path = "ar2_bullets_report.txt"
    local saved = false
    if type(writefile) == "function" then
        saved = pcall(writefile, path, text)
    end
    local copied = copyText(text)

    print(string.format(
        "[AR2] report %d bytes | file=%s | clipboard=%s",
        #text,
        saved and path or "unavailable",
        tostring(copied)))
end

local function uninstall()
    state.capturing = false

    if state.fireHookOwner and state.oldFire and state.fireKey then
        pcall(function()
            if state.fireHookOwner[state.fireKey] == state.fireHook then
                state.fireHookOwner[state.fireKey] = state.oldFire
            end
        end)
    end
    state.fireHook = nil
    state.fireHookOwner = nil

    if state.metamethodHooked and state.oldNamecall then
        if state.namecallMode == "raw" and state.namecallTable then
            local mt = state.namecallTable
            if mt.__namecall == state.namecallHook then
                if type(setreadonly) == "function" then
                    pcall(setreadonly, mt, false)
                end
                pcall(function() mt.__namecall = state.oldNamecall end)
                if type(setreadonly) == "function" then
                    pcall(setreadonly, mt, true)
                end
            end
        elseif state.namecallMode == "hook" and type(hookmetamethod) == "function" then
            pcall(hookmetamethod, game, "__namecall", state.oldNamecall)
        elseif type(restorefunction) == "function" then
            pcall(restorefunction, state.oldNamecall)
        elseif type(hookmetamethod) == "function" then
            pcall(hookmetamethod, game, "__namecall", state.oldNamecall)
        end
    end
    state.namecallTable = nil
    state.namecallHook = nil
    state.namecallMode = nil
    state.metamethodHooked = false
    print("[AR2] hooks off")
end

-- ------------------------------------------------------------
-- public commands
-- ------------------------------------------------------------

local api = {}

function api.report()
    printStaticReport(true)
end

function api.dump()
    printStaticReport(true)
end

function api.capture(count, seconds)
    return capture(count, seconds)
end

function api.watch(seconds)
    return capture(9999, seconds or 300)
end

function api.off()
    uninstall()
end

function api.source()
    sourceCommand()
end

function api.refs()
    local found, checked = fireReferenceScan()
    if not found then
        print("[AR2] no Fire function to scan")
        return
    end
    local lines = {}
    add(lines, "=== cached Bullets.Fire references ===")
    add(lines, "functions scanned: %d", checked)
    add(lines, "gc scan: %s", tostring(type(getgc) == "function"))
    add(lines, "references found: %d", #found)
    for index = 1, math.min(#found, 80) do
        add(lines, "%4d. %s", index, found[index])
    end
    if #found > 80 then
        add(lines, "... %d more", #found - 80)
    end
    state.refLines = lines
    printLines(lines, 40)
end

function api.find(pattern)
    findInSource(pattern)
end

function api.weapon()
    printLines(weaponLines(), 30)
end

function api.movement()
    printLines(movementLines(), 30)
end

function api.camera()
    printLines(cameraLines(true), 30)
end

function api.remotes()
    printLines(remoteLines(), 30)
end

function api.save()
    saveReport()
end

function api.copy(text)
    local value = text == nil and "" or tostring(text)
    local ok = copyText(value)
    if ok then
        print("[AR2] copied " .. #value .. " bytes")
    else
        print("[AR2] clipboard unavailable")
    end
end

function api.clear()
    state.fireLogs = {}
    state.replLogs = {}
    state.captureLines = nil
    state.fireLines = nil
    state.remoteLines = nil
    print("[AR2] logs cleared")
end

function api.status()
    print(string.format(
        "[AR2] bullets=%s fire=%s source=%s capturing=%s shots=%d remotes=%d",
        state.bulletsModule and fullName(state.bulletsModule) or "none",
        tostring(state.fireKey),
        state.source and (tostring(#state.source) .. " bytes") or "none",
        tostring(state.capturing),
        #state.fireLogs,
        #state.replLogs))
end

function api.help()
    print([[
[AR2 Bullets.Fire inspector]
  ar2Inspect.report()          full static report (module, Fire, camera, weapon, remotes)
  ar2Inspect.capture(3, 60)    arm hook; shoot 3 times within 60s
  ar2Inspect.watch(300)        capture every shot for 5 minutes
  ar2Inspect.off()             restore Bullets.Fire and __namecall
  ar2Inspect.source()          save/decompile the whole Bullets module
  ar2Inspect.find("Spread")    show source lines matching text
  ar2Inspect.refs()            find cached references to Bullets.Fire
  ar2Inspect.weapon()          equipped tool + attributes
  ar2Inspect.movement()        humanoid state, velocity, network owner
  ar2Inspect.camera()          Character camera Step upvalues
  ar2Inspect.remotes()         list bullet/weapon remotes
  ar2Inspect.save()            write ar2_bullets_report.txt + clipboard
  ar2Inspect.copy("text")      copy text to clipboard
  ar2Inspect.clear()           clear captured shots
  ar2Inspect.status()          current state

Recommended order:
  1. Run this script BEFORE peripheral.wtf so the capture sees stock Fire.
  2. ar2Inspect.capture(3, 60), equip a gun, fire 3 shots.
  3. ar2Inspect.save()
  4. Send me ar2_bullets_report.txt (or paste the clipboard).]])
end

local env = (type(getgenv) == "function" and getgenv()) or _G
if type(env.ar2Inspect) == "table"
    and type(env.ar2Inspect.off) == "function" then
    pcall(env.ar2Inspect.off)
end
env.ar2Inspect = api

print("[AR2 inspect] standalone loaded. ar2Inspect.help() for commands.")
printLines(buildStaticReport(false), 40)

