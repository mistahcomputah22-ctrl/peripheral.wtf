--!optimize 2
--!nocheck

-- peripheral.wtf game script scanner
-- Finds anti-cheat / movement scripts and remotes, then reports string
-- constants and recognizable source snippets. Run from Settings -> Script ->
-- Scan Game Scripts, or standalone through scanner.lua in the repo root.
return function(Ctx)
    Ctx = Ctx or {}

    local HOT_KEYWORDS = {
        "anticheat", "anti-cheat", "anti_cheat", "anti cheat",
        "exploit", "cheat", "ban", "kick", "detect", "validate",
        "ratelimit", "rate limit", "setback", "rubberband",
        "character state report", "movestate sync", "request physics state sync",
        "update character position", "camera cframe report", "networksyncheartbeat",
        "suspicious", "violation", "punish",
    }

    local MOVE_KEYWORDS = {
        "movement", "movestate", "walkspeed", "jumppower", "humanoid",
        "rootpart", "assemblylinearvelocity", "networkowner", "physics",
        "replication", "velocity", "teleport", "noclip",
    }

    local ALL_KEYWORDS = {}
    for _, value in ipairs(HOT_KEYWORDS) do ALL_KEYWORDS[#ALL_KEYWORDS + 1] = value end
    for _, value in ipairs(MOVE_KEYWORDS) do ALL_KEYWORDS[#ALL_KEYWORDS + 1] = value end

    local SERVICES = {
        "ReplicatedStorage", "ReplicatedFirst", "StarterPlayer", "StarterGui",
        "Workspace", "Players", "Lighting", "SoundService", "Teams",
    }

    local deepLimit = 220
    local timeLimit = 30

    local function fullName(instance)
        local ok, name = pcall(function() return instance:GetFullName() end)
        return ok and name or tostring(instance)
    end

    local function collectScripts()
        local scripts, seen = {}, {}

        local function add(instance)
            if instance and not seen[instance] and instance:IsA("LuaSourceContainer") then
                seen[instance] = true
                scripts[#scripts + 1] = instance
            end
        end

        if type(getscripts) == "function" then
            local ok, list = pcall(getscripts)
            if ok and type(list) == "table" then
                for _, instance in ipairs(list) do add(instance) end
            end
        end

        for _, serviceName in ipairs(SERVICES) do
            local ok, service = pcall(function() return game:GetService(serviceName) end)
            if ok and service then
                local okDesc, descendants = pcall(function() return service:GetDescendants() end)
                if okDesc and type(descendants) == "table" then
                    for _, instance in ipairs(descendants) do add(instance) end
                end
            end
        end

        return scripts
    end

    local function getText(script)
        local ok, source = pcall(function() return script.Source end)
        if ok and type(source) == "string" and #source > 0 then
            return source, "source"
        end

        if type(decompile) == "function" then
            local okDec, text = pcall(decompile, script)
            if okDec and type(text) == "string" and #text > 0 then
                return text, "decompile"
            end
            if type(getscriptbytecode) == "function" then
                local okByte, bytecode = pcall(getscriptbytecode, script)
                if okByte and type(bytecode) == "string" and #bytecode > 0 then
                    local okDec2, text2 = pcall(decompile, bytecode)
                    if okDec2 and type(text2) == "string" and #text2 > 0 then
                        return text2, "decompile(bytecode)"
                    end
                end
            end
        end

        if type(getscriptbytecode) == "function" then
            local okByte, bytecode = pcall(getscriptbytecode, script)
            if okByte and type(bytecode) == "string" and #bytecode > 0 then
                return bytecode, "bytecode"
            end
        end

        return nil, nil
    end

    local function clean(text)
        return (text:gsub("[^\9\10\13\32-\126]", "."))
    end

    local function findHits(text, keywords, maxPerKeyword)
        local lower = text:lower()
        local hits = {}
        for _, keyword in ipairs(keywords) do
            local start, count = 1, 0
            local needle = keyword:lower()
            while count < maxPerKeyword do
                local first, last = lower:find(needle, start, true)
                if not first then break end
                local snippet = text:sub(math.max(1, first - 80), math.min(#text, last + 120))
                hits[#hits + 1] = {
                    keyword = keyword,
                    snippet = clean(snippet:gsub("%s+", " ")),
                }
                start = last + 1
                count += 1
            end
        end
        return hits
    end

    local function collectRemotes()
        local remotes, seen = {}, {}

        local function add(instance)
            if instance and not seen[instance] and (
                instance:IsA("RemoteEvent")
                or instance:IsA("RemoteFunction")
                or instance:IsA("UnreliableRemoteEvent")
            ) then
                seen[instance] = true
                remotes[#remotes + 1] = instance
            end
        end

        if type(getscripts) == "function" then
            local ok, list = pcall(getscripts)
            if ok and type(list) == "table" then
                for _, instance in ipairs(list) do add(instance) end
            end
        end
        for _, serviceName in ipairs({ "ReplicatedStorage", "Workspace", "Players", "StarterPlayer" }) do
            local ok, service = pcall(function() return game:GetService(serviceName) end)
            if ok and service then
                local okDesc, descendants = pcall(function() return service:GetDescendants() end)
                if okDesc and type(descendants) == "table" then
                    for _, instance in ipairs(descendants) do add(instance) end
                end
            end
        end
        return remotes
    end

    local function emit(report)
        local copied = false
        if type(setclipboard) == "function" then
            copied = pcall(setclipboard, report)
        elseif type(toclipboard) == "function" then
            copied = pcall(toclipboard, report)
        end

        local saved = false
        if type(writefile) == "function" then
            if type(isfolder) == "function" and type(makefolder) == "function" then
                pcall(function()
                    if not isfolder("peripheral.wtf") then makefolder("peripheral.wtf") end
                end)
            end
            saved = pcall(writefile, "peripheral.wtf/scan.txt", report)
        end

        print(report)
        print(string.format(
            "[peripheral.wtf] Scan complete. clipboard=%s file=%s",
            tostring(copied), tostring(saved)
        ))
    end

    local function run()
        local startedAt = os.clock()
        local lines = {}
        lines[#lines + 1] = "=== peripheral.wtf script scan ==="
        lines[#lines + 1] = "time: " .. os.date("%Y-%m-%d %H:%M:%S")

        local scripts = collectScripts()
        lines[#lines + 1] = "scripts found: " .. tostring(#scripts)

        local nameHits, sourceHits = {}, {}
        local scanned, noText = 0, 0

        for index, script in ipairs(scripts) do
            if os.clock() - startedAt > timeLimit then
                lines[#lines + 1] = "!! deep scan stopped at " .. tostring(scanned) .. " scripts (time limit)"
                break
            end

            local path = fullName(script)
            local lowerPath = path:lower()
            for _, keyword in ipairs(ALL_KEYWORDS) do
                if lowerPath:find(keyword, 1, true) then
                    nameHits[#nameHits + 1] = path .. " [" .. script.ClassName .. "] ~ \"" .. keyword .. "\""
                    break
                end
            end

            if scanned < deepLimit then
                scanned += 1
                local text, method = getText(script)
                if text then
                    local hot = findHits(text, HOT_KEYWORDS, 2)
                    local move = findHits(text, MOVE_KEYWORDS, 1)
                    if #hot > 0 or #move > 0 then
                        sourceHits[#sourceHits + 1] = {
                            path = path,
                            class = script.ClassName,
                            method = method,
                            size = #text,
                            hot = hot,
                            move = move,
                        }
                    end
                else
                    noText += 1
                end
            end
        end

        lines[#lines + 1] = string.format(
            "deep scanned: %d | no readable source: %d | name hits: %d | source hits: %d",
            scanned, noText, #nameHits, #sourceHits
        )

        lines[#lines + 1] = ""
        lines[#lines + 1] = "--- scripts by name ---"
        for i = 1, math.min(#nameHits, 80) do
            lines[#lines + 1] = "  " .. nameHits[i]
        end
        if #nameHits == 0 then lines[#lines + 1] = "  (none)" end

        lines[#lines + 1] = ""
        lines[#lines + 1] = "--- source hits (hot first) ---"
        table.sort(sourceHits, function(a, b)
            local ah, bh = #a.hot > 0, #b.hot > 0
            if ah ~= bh then return ah end
            return a.path < b.path
        end)
        if #sourceHits == 0 then
            lines[#lines + 1] = "  (no readable source contained the keywords)"
        end
        for _, hit in ipairs(sourceHits) do
            lines[#lines + 1] = string.format(
                "[%s] %s (%s, %d bytes, %s)",
                #hit.hot > 0 and "HOT" or "MOVE",
                hit.path, hit.class, hit.size, hit.method
            )
            for _, entry in ipairs(hit.hot) do
                lines[#lines + 1] = "  <" .. entry.keyword .. "> " .. entry.snippet
            end
            for _, entry in ipairs(hit.move) do
                lines[#lines + 1] = "  (" .. entry.keyword .. ") " .. entry.snippet
            end
        end

        local remotes = collectRemotes()
        lines[#lines + 1] = ""
        lines[#lines + 1] = "--- remotes ---"
        local shown = 0
        for _, remote in ipairs(remotes) do
            local path = fullName(remote)
            local lowerPath = path:lower()
            local flagged = false
            for _, keyword in ipairs(HOT_KEYWORDS) do
                if lowerPath:find(keyword, 1, true) then flagged = true break end
            end
            if flagged or shown < 40 then
                lines[#lines + 1] = string.format(
                    "  %s [%s]%s", path, remote.ClassName, flagged and "  <== HOT" or ""
                )
                shown += 1
                if shown >= 100 then break end
            end
        end
        if shown == 0 then lines[#lines + 1] = "  (none)" end

        lines[#lines + 1] = ""
        lines[#lines + 1] = "--- helpers ---"
        lines[#lines + 1] = "  peripheralScan.run()            rescan"
        lines[#lines + 1] = "  peripheralScan.find('keyword')  custom keyword"
        lines[#lines + 1] = "  peripheralScan.dump('path')     full source of matching scripts"
        lines[#lines + 1] = "=== end ==="

        emit(table.concat(lines, "\n"))
    end

    local function find(keyword)
        keyword = tostring(keyword or "")
        if keyword == "" then
            return warn("[peripheral.wtf] usage: peripheralScan.find('keyword')")
        end

        local scripts = collectScripts()
        local lines = {}
        lines[#lines + 1] = "=== keyword scan: " .. keyword .. " ==="

        for _, script in ipairs(scripts) do
            local text, method = getText(script)
            if text and text:lower():find(keyword:lower(), 1, true) then
                lines[#lines + 1] = string.format(
                    "[%s] %s (%s)", method, fullName(script), script.ClassName
                )
                local hits = findHits(text, { keyword }, 4)
                for _, entry in ipairs(hits) do
                    lines[#lines + 1] = "  " .. entry.snippet
                end
            end
        end

        local report = table.concat(lines, "\n")
        if type(setclipboard) == "function" then pcall(setclipboard, report) end
        print(report)
    end

    local function dump(query)
        query = tostring(query or "")
        if query == "" then
            return warn("[peripheral.wtf] usage: peripheralScan.dump('path or name')")
        end

        local needle = query:lower()
        local found = 0
        for _, script in ipairs(collectScripts()) do
            local path = fullName(script)
            if path:lower():find(needle, 1, true) then
                local text, method = getText(script)
                print("")
                print(string.format(
                    "===== %s (%s, %s) =====", path, script.ClassName, method or "no source"
                ))
                print(text or "<source unavailable>")
                found += 1
                if found >= 10 then
                    print("[peripheral.wtf] dump limit reached (10)")
                    break
                end
            end
        end
        print("[peripheral.wtf] dump matched " .. tostring(found) .. " script(s)")
    end

    getgenv().peripheralScan = {
        run = run,
        find = find,
        dump = dump,
        keywords = ALL_KEYWORDS,
    }
    Ctx.Scanner = { run = run, find = find, dump = dump }
end
