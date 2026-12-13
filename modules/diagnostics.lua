--!optimize 2
--!nocheck

-- peripheral.wtf diagnostics
-- Works both inside the loaded script (Settings -> Script -> Run Diagnostics)
-- and as a standalone script via diagnostics.lua in the repo root. The menu
-- version can read live State/hook tables; the standalone version still
-- inspects Bullets.Fire, the Character camera recoil processor, the network
-- state report and fly rubberbanding.
return function(Ctx)
    Ctx = Ctx or {}

    local getUpvalue   = (debug and debug.getupvalue) or getupvalue
    local getinfo      = debug and debug.getinfo
    local getconstants = debug and debug.getconstants

    local function readUpvalue(fn, index)
        if type(getUpvalue) ~= "function" then return nil, nil end
        local ok, a, b = pcall(getUpvalue, fn, index)
        if not ok then return nil, nil end
        if type(a) == "string" and b ~= nil then return b, a end
        if type(b) == "string" and a ~= nil then return a, b end
        if type(a) == "string" then return nil, a end
        return a, nil
    end

    local function sourceOf(fn)
        if type(fn) ~= "function" or type(getinfo) ~= "function" then return "?" end
        local ok, info = pcall(getinfo, fn, "S")
        if ok and type(info) == "table" then
            return tostring(info.source or "?") .. ":" .. tostring(info.linedefined or 0)
        end
        return "?"
    end

    local function describeValue(value)
        local kind = typeof(value)
        if kind == "Vector3" then
            return string.format("Vector3(%.2f, %.2f, %.2f)", value.X, value.Y, value.Z)
        elseif kind == "Vector2" then
            return string.format("Vector2(%.2f, %.2f)", value.X, value.Y)
        elseif kind == "table" then
            local parts, count = {}, 0
            for key, item in next, value do
                count += 1
                if count > 8 then
                    parts[#parts + 1] = "..."
                    break
                end
                if type(item) == "number" then
                    parts[#parts + 1] = string.format("%s=%.4f", tostring(key), item)
                else
                    parts[#parts + 1] = tostring(key) .. "=" .. typeof(item)
                end
            end
            return "{" .. table.concat(parts, ", ") .. "}"
        elseif kind == "string" then
            return string.format("%q", value)
        elseif kind == "function" then
            return "function " .. sourceOf(value)
        end
        return tostring(value)
    end

    local function interestingConstants(fn)
        if type(fn) ~= "function" or type(getconstants) ~= "function" then return nil end
        local ok, consts = pcall(getconstants, fn)
        if not ok or type(consts) ~= "table" then return nil end
        local hits = {}
        for _, value in ipairs(consts) do
            if type(value) == "string" then
                local lower = value:lower()
                if lower:find("recoil", 1, true)
                    or lower:find("impulse", 1, true)
                    or lower:find("pitch", 1, true)
                    or lower:find("mousedelta", 1, true)
                    or lower:find("spread", 1, true) then
                    if #hits < 10 then hits[#hits + 1] = value end
                end
            end
        end
        if #hits > 0 then return table.concat(hits, ",") end
        return nil
    end

    local function dumpUpvalues(lines, label, fn, maxIndex)
        lines[#lines + 1] = label .. ": " .. typeof(fn) .. " " .. sourceOf(fn)
        if type(fn) ~= "function" then return end
        for i = 1, maxIndex or 48 do
            local value, name = readUpvalue(fn, i)
            if value == nil and name == nil then break end
            local extra = ""
            if type(value) == "function" then
                extra = " src=" .. sourceOf(value)
                local consts = interestingConstants(value)
                if consts then extra = extra .. " consts=[" .. consts .. "]" end
            elseif type(value) == "table" then
                extra = " " .. describeValue(value)
            end
            lines[#lines + 1] = string.format(
                "  uv%d %-22s %s%s", i, tostring(name or "?"), typeof(value), extra
            )
            if type(value) == "function" and type(name) == "string" then
                local lower = name:lower()
                if lower:find("impulse", 1, true) or lower:find("recoil", 1, true) then
                    for j = 1, 12 do
                        local inner, innerName = readUpvalue(value, j)
                        if inner == nil and innerName == nil then break end
                        local detail = type(inner) == "table" and (" " .. describeValue(inner)) or ""
                        lines[#lines + 1] = string.format(
                            "    .uv%d %-18s %s%s", j, tostring(innerName or "?"), typeof(inner), detail
                        )
                    end
                end
            end
        end
    end

    local function inspectBullets(lines)
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local ok, Bullets = pcall(require, ReplicatedStorage.Client.Libraries.Bullets)
        if not ok or not Bullets then
            lines[#lines + 1] = "Bullets library: NOT FOUND (" .. tostring(Bullets) .. ")"
            return
        end
        local fire = Bullets.Fire
        lines[#lines + 1] = "Bullets library: found"
        lines[#lines + 1] = "Bullets.Fire source: " .. sourceOf(fire)
        local wrapped = sourceOf(fire):find("silent_aim", 1, true) ~= nil
        lines[#lines + 1] = "silent_aim hook: " .. (wrapped and "INSTALLED" or "not installed")

        dumpUpvalues(lines, "Bullets.Fire upvalues", fire, 48)

        -- Follow silent_aim's State.originalFire back to the game function so
        -- the report shows the real upvalue layout and getFireImpulse.
        if wrapped then
            local original
            for i = 1, 40 do
                local value = readUpvalue(fire, i)
                if type(value) == "table" and type(value.originalFire) == "function" then
                    original = value.originalFire
                    break
                end
            end
            if original then
                lines[#lines + 1] = ""
                dumpUpvalues(lines, "Original Fire (State.originalFire)", original, 48)
            else
                lines[#lines + 1] = "Original Fire: could not unwrap silent_aim State table"
            end
        end
    end

    local function inspectRecoil(lines, context)
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local ok, Cameras = pcall(require, ReplicatedStorage.Client.Libraries.Cameras)
        if not ok or not Cameras then
            lines[#lines + 1] = "Cameras library: NOT FOUND (" .. tostring(Cameras) .. ")"
            return
        end
        local ok2, camera = pcall(function() return Cameras:GetCamera("Character") end)
        if not ok2 or not camera or type(camera.Step) ~= "function" then
            lines[#lines + 1] = "Character camera: NOT FOUND"
            return
        end

        lines[#lines + 1] = "Character camera: found"
        lines[#lines + 1] = "Step source: " .. sourceOf(camera.Step)

        local processorIndex, processor
        local fallbackIndex, fallbackValue
        for i = 1, 80 do
            local value, name = readUpvalue(camera.Step, i)
            if value == nil and name == nil then break end
            if type(value) == "function" and type(name) == "string" then
                local lower = name:lower()
                if lower:find("firearmrecoil", 1, true) then
                    processorIndex, processor = i, value
                    break
                end
                if not fallbackIndex and lower:find("recoil", 1, true) then
                    fallbackIndex, fallbackValue = i, value
                end
            end
        end
        if not processor then
            processorIndex, processor = fallbackIndex, fallbackValue
        end

        -- Executors that do not expose upvalue names: identify the processor
        -- by the QueuedMouseDelta / Pitch string constants it uses.
        if not processor and type(getconstants) == "function" then
            local weakIndex, weakValue
            for i = 1, 80 do
                local value = readUpvalue(camera.Step, i)
                if value == nil then break end
                if type(value) == "function" then
                    local okc, consts = pcall(getconstants, value)
                    if okc and type(consts) == "table" then
                        local hasQueued, hasPitch = false, false
                        for _, constant in ipairs(consts) do
                            if type(constant) == "string" then
                                if constant:find("QueuedMouseDelta", 1, true) then hasQueued = true end
                                if constant:find("Pitch", 1, true) then hasPitch = true end
                            end
                        end
                        if hasQueued and hasPitch then
                            processorIndex, processor = i, value
                            break
                        end
                        if not weakIndex and (hasQueued or hasPitch) then
                            weakIndex, weakValue = i, value
                        end
                    end
                end
            end
            if not processor then
                processorIndex, processor = weakIndex, weakValue
            end
        end

        if processor then
            lines[#lines + 1] = string.format(
                "recoil processor: uv%d src=%s", processorIndex, sourceOf(processor)
            )
            local wrapped = sourceOf(processor):find("weapon_mods", 1, true) ~= nil
            lines[#lines + 1] = "camera recoil hook: " .. (wrapped and "INSTALLED" or "not installed")

            local real = processor
            if wrapped then
                for i = 1, 12 do
                    local value = readUpvalue(processor, i)
                    if type(value) == "function"
                        and not sourceOf(value):find("weapon_mods", 1, true) then
                        real = value
                        break
                    end
                end
            end
            local rotationData = readUpvalue(real, 1)
            lines[#lines + 1] = "rotationData (uv1): " .. describeValue(rotationData)
        else
            lines[#lines + 1] = "recoil processor: NOT FOUND"
        end

        lines[#lines + 1] = "mousemoverel: " .. type(mousemoverel)
        local okSens, sens = pcall(function()
            return UserSettings().GameSettings.MouseSensitivity
        end)
        lines[#lines + 1] = "MouseSensitivity: " .. (okSens and tostring(sens) or "unavailable")

        local State = context and context.State
        if State then
            lines[#lines + 1] = string.format(
                "State: strength=%d%% | cameraStep=%s | wrapper=%s | pitchKey=%s",
                math.floor((State.noRecoilStrength or 0) * 100 + 0.5),
                State.cameraStep and "set" or "nil",
                State.cameraRecoilWrapper and "set" or "nil",
                tostring(State.cameraPitchKey)
            )
            lines[#lines + 1] = "State camera rotation: " .. describeValue(State.cameraRotationData)
            lines[#lines + 1] = string.format(
                "Fire hook state: originalFireFunction=%s | recoilIndex=%s | recoilName=%s",
                State.originalFireFunction and sourceOf(State.originalFireFunction) or "nil",
                tostring(State.recoilUpvalIndex),
                tostring(State.recoilUpvalName)
            )
            if State.originalFireFunction and type(State.recoilUpvalIndex) == "number" then
                local live = readUpvalue(State.originalFireFunction, State.recoilUpvalIndex)
                local liveSource = type(live) == "function" and sourceOf(live) or "nil"
                lines[#lines + 1] = "getFireImpulse hook: "
                    .. (liveSource:find("weapon_mods", 1, true) and "INSTALLED" or "not installed")
                    .. " (" .. liveSource .. ")"
            end
        end
    end

    local function inspectNetworkReport(lines)
        local ReplicatedStorage = game:GetService("ReplicatedStorage")
        local ok, network = pcall(require, ReplicatedStorage.Client.Libraries.Network)
        if not ok or not network then
            lines[#lines + 1] = "Network library: NOT FOUND (" .. tostring(network) .. ")"
            return
        end

        local oldSend  = network.Send
        local oldFetch = network.Fetch
        local captured = {}
        local sendCount, fetchCount = 0, 0

        local function record(channel, args)
            if #captured >= 10 then return end
            local parts = {}
            for i = 1, #args do
                local value = args[i]
                local kind = typeof(value)
                if kind == "string" or kind == "number" or kind == "boolean" then
                    parts[#parts + 1] = tostring(value)
                elseif kind == "Vector3" or kind == "Vector2" then
                    parts[#parts + 1] = describeValue(value)
                else
                    parts[#parts + 1] = "<" .. kind .. ">"
                end
            end
            captured[#captured + 1] = channel .. ": " .. table.concat(parts, ", ")
        end

        -- network.lua leaves the library readonly; unlock it while we wrap.
        local writable = pcall(function() setreadonly(network, false) end)

        local installedSend, installedFetch
        if type(oldSend) == "function" then
            installedSend = pcall(function()
                network.Send = function(self, name, ...)
                    if name == "Character State Report" then
                        sendCount += 1
                        record("Send", table.pack(...))
                    end
                    return oldSend(self, name, ...)
                end
            end)
        end
        if type(oldFetch) == "function" then
            installedFetch = pcall(function()
                network.Fetch = function(self, name, ...)
                    if name == "Character State Report" then
                        fetchCount += 1
                        record("Fetch", table.pack(...))
                    end
                    return oldFetch(self, name, ...)
                end
            end)
        end

        task.wait(2.5)

        if installedSend then pcall(function() network.Send = oldSend end) end
        if installedFetch then pcall(function() network.Fetch = oldFetch end) end
        if writable then pcall(function() setreadonly(network, true) end) end

        lines[#lines + 1] = string.format(
            "Character State Report in 2.5s: Send=%d Fetch=%d", sendCount, fetchCount
        )
        for _, entry in ipairs(captured) do
            lines[#lines + 1] = "  " .. entry
        end
        if sendCount == 0 and fetchCount == 0 then
            lines[#lines + 1] = "  (no reports captured; stand still or move for a moment and rerun)"
        end
    end

    local function inspectFly(lines, context)
        local Players     = game:GetService("Players")
        local RunService  = game:GetService("RunService")
        local LocalPlayer = Players.LocalPlayer
        local globals     = context and context.globals
        local State       = context and context.State

        local speedSetting = globals and globals.Fly and globals.Fly.Speed
        lines[#lines + 1] = string.format(
            "Fly enabled=%s | speed=%s | cheat loaded=%s",
            tostring(globals and globals.Fly and globals.Fly.Enabled),
            tostring(speedSetting),
            tostring(globals ~= nil)
        )

        local char = LocalPlayer.Character
        if not char then
            lines[#lines + 1] = "Character: NOT SPAWNED"
            return
        end
        local hum = char:FindFirstChildOfClass("Humanoid")
        local hrp = char:FindFirstChild("HumanoidRootPart")
        if not hum or not hrp then
            lines[#lines + 1] = "Character: missing Humanoid/HumanoidRootPart"
            return
        end

        local anchoredCount = 0
        local anchorConn = hrp:GetPropertyChangedSignal("Anchored"):Connect(function()
            if hrp.Anchored then anchoredCount += 1 end
        end)

        local frames, reverseSnaps, maxSpeed, maxStep, moved = 0, 0, 0, 0, 0
        local lastPos = hrp.Position
        local conn = RunService.Heartbeat:Connect(function()
            local pos = hrp.Position
            local vel = hrp.AssemblyLinearVelocity
            local delta = pos - lastPos
            local distance = delta.Magnitude
            local speed = vel.Magnitude

            frames += 1
            moved += distance
            if speed > maxSpeed then maxSpeed = speed end
            if distance > maxStep then maxStep = distance end
            -- Rubberbanding shows up as a step against the current velocity.
            if speed > 2 and distance > 3 and delta:Dot(vel) < -2 then
                reverseSnaps += 1
            end
            lastPos = pos
        end)

        task.wait(4)
        conn:Disconnect()
        anchorConn:Disconnect()

        local okOwner, owner = pcall(function() return hrp:GetNetworkOwner() end)
        lines[#lines + 1] = string.format(
            "HRP: anchored=%s | owner=%s | velocity=%s | speed=%.1f",
            tostring(hrp.Anchored),
            okOwner and tostring(owner and owner.Name) or "unavailable",
            describeValue(hrp.AssemblyLinearVelocity),
            hrp.AssemblyLinearVelocity.Magnitude
        )
        lines[#lines + 1] = string.format(
            "Humanoid: state=%s | platformStand=%s | floor=%s | seated=%s | walkSpeed=%.1f",
            tostring(hum:GetState()), tostring(hum.PlatformStand),
            tostring(hum.FloorMaterial), tostring(hum.SeatPart ~= nil), hum.WalkSpeed
        )
        lines[#lines + 1] = string.format(
            "4s sample: frames=%d | maxSpeed=%.1f | maxStep=%.1f | moved=%.1f | anchorSetbacks=%d | reverseSnaps=%d",
            frames, maxSpeed, maxStep, moved, anchoredCount, reverseSnaps
        )
        if State and State.Connections then
            lines[#lines + 1] = string.format(
                "State connections: render=%s | heartbeat? n/a",
                tostring(State.Connections.renderConn ~= nil)
            )
        end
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
            saved = pcall(writefile, "peripheral.wtf/diagnostics.txt", report)
        end

        print(report)
        print(string.format(
            "[peripheral.wtf] Diagnostics complete. clipboard=%s file=%s",
            tostring(copied), tostring(saved)
        ))
    end

    local function run()
        local lines = {}
        lines[#lines + 1] = "=== peripheral.wtf diagnostics ==="
        lines[#lines + 1] = "time: " .. os.date("%Y-%m-%d %H:%M:%S")

        local placeOk, placeId = pcall(function() return game.PlaceId end)
        local jobOk, jobId = pcall(function() return game.JobId end)
        lines[#lines + 1] = string.format(
            "place: %s | job: %s",
            placeOk and tostring(placeId) or "?",
            jobOk and tostring(jobId) or "?"
        )

        if Ctx.globals then
            local g = Ctx.globals
            lines[#lines + 1] = string.format(
                "cheat: loaded | fly=%s | noRecoil=%d%%",
                tostring(g.Fly and g.Fly.Enabled),
                math.floor(((Ctx.State and Ctx.State.noRecoilStrength) or 0) * 100 + 0.5)
            )
        else
            lines[#lines + 1] = "cheat: not loaded (standalone mode)"
        end

        local function section(title, fn)
            lines[#lines + 1] = ""
            lines[#lines + 1] = "--- " .. title .. " ---"
            local ok, err = pcall(fn)
            if not ok then lines[#lines + 1] = "ERROR: " .. tostring(err) end
        end

        section("Bullets.Fire / No Recoil", function() inspectBullets(lines) end)
        section("Camera recoil / No Recoil", function() inspectRecoil(lines, Ctx) end)
        section("Network / state report", function() inspectNetworkReport(lines) end)
        section("Fly / rubberband", function() inspectFly(lines, Ctx) end)

        lines[#lines + 1] = ""
        lines[#lines + 1] = "=== end ==="
        emit(table.concat(lines, "\n"))
    end

    -- Shared with the standalone diagnostics.lua runner.
    getgenv().peripheralDiagnostics = run
    Ctx.Diagnostics = { run = run }
end
