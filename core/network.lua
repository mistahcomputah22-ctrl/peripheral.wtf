--!optimize 2
--!nocheck

return function(Ctx)
    local Services    = Ctx.Services
    local LocalPlayer = Services.LocalPlayer
    local globals     = Ctx.globals

    local network, oldSend, oldFetch = {}, nil, nil
    local okNetwork = pcall(function()
        local mod = require(Services.ReplicatedStorage.Client.Libraries.Network)
        network = mod
        oldSend = mod.Send
        oldFetch = mod.Fetch
    end)
    if not okNetwork or type(oldSend) ~= "function" then
        warn("[peripheral.wtf] Network library unavailable; remote hooks disabled")
        network, oldSend, oldFetch = {}, nil, nil
    end

    -- Packet names are static; a hash lookup beats scanning two arrays on
    -- every single network send.
    local bannedPackets = {}
    for _, name in next, Ctx.Constants.CrashBanPackets do bannedPackets[name] = true end
    for _, name in next, Ctx.Constants.BanPackets      do bannedPackets[name] = true end

    -- AR2 shuffles the Character State Report arguments with a seeded random
    -- (NetworkSyncHeartbeat) so index-based spoofing breaks between updates.
    -- The only string value in the report is MoveState, so identify it by
    -- value instead of by position. This works for both the older Send path
    -- and the newer Fetch path.
    local validMoveStates = {
        Walking        = true,
        Running        = true,
        Climbing       = true,
        Swimming       = true,
        SprintSwimming = true,
        Sitting        = true,
        Crouching      = true,
        Falling        = true,
        Freefall       = true,
        Jumping        = true,
        Vaulting       = true,
    }

    local stateFlip = false
    local NETWORK_VELOCITY_CAP = 14

    -- Hoisted invariants: stdlib math functions and enum items never change at
    -- runtime, so load-time locals are identical to per-packet lookups.
    local mabs         = math.abs
    local mmax         = math.max
    local AIR_MATERIAL = Enum.Material.Air

    local function getFlyCharacter()
        if not (globals.Fly and globals.Fly.Enabled) then return nil end

        local char = LocalPlayer.Character
        if not char or not char.Parent then return nil end

        local hum = char:FindFirstChildOfClass("Humanoid")
        local hrp = char:FindFirstChild("HumanoidRootPart")
        if not hum or not hrp or hum.Health <= 0 or hum.SeatPart then return nil end

        return hum, hrp
    end

    local function spoofStateReport(args, hum, hrp)
        local original
        for i = 1, #args do
            local value = args[i]
            if type(value) == "string" and validMoveStates[value] then
                original = value
                break
            end
        end
        if not original then return end

        local desired
        if original == "Swimming" or original == "SprintSwimming" then
            desired = "SprintSwimming"
        elseif original == "Falling" or original == "Freefall" or original == "Jumping" then
            -- Airborne states are what trip AR2's teleport check. Alternate
            -- between the two states ARS.RED has used for years: Climbing
            -- allows vertical movement, Running keeps the packet legal.
            stateFlip = not stateFlip
            desired = stateFlip and "Climbing" or "Running"
        else
            local velocity = hrp.AssemblyLinearVelocity
            if mabs(velocity.Y) > 1 or hum.FloorMaterial == AIR_MATERIAL then
                stateFlip = not stateFlip
                desired = stateFlip and "Climbing" or "Running"
            else
                desired = "Running"
            end
        end

        for i = 1, #args do
            local value = args[i]
            if type(value) == "string" and validMoveStates[value] then
                args[i] = desired
            end
        end
    end

    -- Hoisted out of spoofReportVelocity: it captured nothing but constants,
    -- so one module-level function beats a fresh closure per packet.
    local function matches(value, candidate)
        if not candidate or candidate.Magnitude <= NETWORK_VELOCITY_CAP then return false end
        return (value - candidate).Magnitude <= mmax(2, candidate.Magnitude * 0.2)
    end

    local function spoofReportVelocity(args, hrp)
        local actual  = hrp.AssemblyLinearVelocity
        local desired = Ctx.Fly and Ctx.Fly.realVelocity

        for i = 1, #args do
            local value = args[i]
            if typeof(value) == "Vector3" and value.Magnitude > NETWORK_VELOCITY_CAP then
                if matches(value, actual) or matches(value, desired) then
                    args[i] = value.Unit * NETWORK_VELOCITY_CAP
                end
            end
        end
    end

    -- No Fall Damage: rewrite only the airborne states (Falling/Freefall/
    -- Jumping) to the Climbing/Running pair ARS.RED uses for fly, and only
    -- while actually airborne, so walking/seated/crouching reports and the
    -- landing report itself go through untouched. Velocity reports are NOT
    -- rewritten on this path - without fly, physics replication already
    -- matches what the server sees.
    local AIRBORNE_STATES = {
        Falling  = true,
        Freefall = true,
        Jumping  = true,
    }

    local function spoofFallState(args, hum, hrp)
        local velocity = hrp.AssemblyLinearVelocity
        if mabs(velocity.Y) <= 1 and hum.FloorMaterial ~= AIR_MATERIAL then
            return -- grounded; let the real state through
        end
        stateFlip = not stateFlip
        local desired = stateFlip and "Climbing" or "Running"
        for i = 1, #args do
            local value = args[i]
            if type(value) == "string" and AIRBORNE_STATES[value] then
                args[i] = desired
            end
        end
    end

    local function prepareStateReport(args)
        local hum, hrp = getFlyCharacter()
        if not hum and globals.NoFallDamage then
            local char = LocalPlayer.Character
            if char and char.Parent then
                local h = char:FindFirstChildOfClass("Humanoid")
                local r = char:FindFirstChild("HumanoidRootPart")
                if h and r and h.Health > 0 and not h.SeatPart then
                    hum, hrp = h, r
                end
            end
        end
        if not hum then return end

        if globals.Fly and globals.Fly.Enabled then
            spoofStateReport(args, hum, hrp)
            spoofReportVelocity(args, hrp)
        else
            spoofFallState(args, hum, hrp)
        end
    end

    local function setReadonlySafe(obj, value)
        if type(setreadonly) == "function" then
            pcall(setreadonly, obj, value)
        end
    end

    -- getnamecallmethod is an executor global that never changes at runtime;
    -- capture it (and its type check) once instead of per namecall.
    local getNcm    = getnamecallmethod
    local canGetNcm = type(getNcm) == "function"

    local networkMT, oldNamecall
    local namecallHooked = false
    if type(getrawmetatable) == "function" and type(setreadonly) == "function" then
        local okMt, mt = pcall(getrawmetatable, network)
        if okMt and mt then
            local mtx = rawget(mt, "__namecall")
            if type(mtx) == "function" then
                networkMT    = mt
                oldNamecall  = mtx
                local okHook = pcall(function()
                    setreadonly(mt, false)
                    rawset(mt, "__namecall", function(self, ...)
                        local method
                        if canGetNcm then
                            local okMethod, value = pcall(getNcm)
                            if okMethod then method = value end
                        end
                        if method == "Send" then
                            return network.Send(self, ...)
                        elseif method == "Fetch" and type(network.Fetch) == "function" then
                            return network.Fetch(self, ...)
                        end
                        return oldNamecall(self, ...)
                    end)
                end)
                if okHook then
                    namecallHooked = true
                else
                    pcall(rawset, mt, "__namecall", oldNamecall)
                    networkMT, oldNamecall = nil, nil
                end
                pcall(setreadonly, mt, true)
            end
        end
    end

    local function networkLayer(prevSend, name, ...)
        if bannedPackets[name] then return end

        if name == "Character State Report" then
            -- prepareStateReport only mutates args when Fly or NoFallDamage is
            -- enabled; with both off it provably no-ops, so skip the per-packet
            -- pack/unpack round-trip on the hottest packet.
            if not (globals.Fly and globals.Fly.Enabled) and not globals.NoFallDamage then
                return oldSend(network, name, ...)
            end
            local args = table.pack(...)
            prepareStateReport(args)
            return oldSend(network, name, table.unpack(args, 1, args.n))
        end

        if name == "Camera Report" or name == "Camera CFrame Report" then
            local data = { ... }
            if data[2] == "FreeCam" or data[2] == "Default" then data[2] = "Character" end
            return oldSend(network, name, table.unpack(data))
        end

        return prevSend(name, ...)
    end

    local function wrappedFetch(self, name, ...)
        if bannedPackets[name] then return end

        if name == "Character State Report" then
            -- See networkLayer: the pack/unpack round-trip is only needed when
            -- Fly or NoFallDamage can mutate args.
            if not (globals.Fly and globals.Fly.Enabled) and not globals.NoFallDamage then
                return oldFetch(self, name, ...)
            end
            local args = table.pack(...)
            prepareStateReport(args)
            return oldFetch(self, name, table.unpack(args, 1, args.n))
        end

        return oldFetch(self, name, ...)
    end

    -- Central Network.Send hook manager. Melee backshot, NoFallDamage and the
    -- library itself each register a layer keyed by feature, so no feature can
    -- overwrite another's hook and every restore tears its own layer down.
    local sendLayers = {}
    local hookedNetwork = false
    local realSend = function(name, ...)
        return oldSend(network, name, ...)
    end
    local function rebuildSendChain()
        local chain = realSend
        for _, item in ipairs(sendLayers) do
            local prev = chain
            chain = function(name, ...)
                return item.layer(prev, name, ...)
            end
        end
        setReadonlySafe(network, false)
        local ok = pcall(function() network.Send = chain end)
        setReadonlySafe(network, true)
        hookedNetwork = ok
    end
    local function addSendLayer(key, layer)
        for i, item in ipairs(sendLayers) do
            if item.key == key then
                item.layer = layer
                rebuildSendChain()
                return
            end
        end
        table.insert(sendLayers, { key = key, layer = layer })
        rebuildSendChain()
    end
    local function removeSendLayer(key)
        for i = #sendLayers, 1, -1 do
            if sendLayers[i].key == key then
                table.remove(sendLayers, i)
            end
        end
        rebuildSendChain()
    end
    local function restoreSendLayers()
        sendLayers = {}
        setReadonlySafe(network, false)
        pcall(function() network.Send = oldSend end)
        setReadonlySafe(network, true)
        hookedNetwork = false
    end

    if type(oldSend) == "function" then
        addSendLayer("network", networkLayer)
    end

    local function restoreNetwork()
        if not hookedNetwork and not namecallHooked then return end

        restoreSendLayers()
        if type(oldFetch) == "function" then
            setReadonlySafe(network, false)
            pcall(function()
                if network.Fetch ~= oldFetch then
                    network.Fetch = oldFetch
                end
            end)
            setReadonlySafe(network, true)
        end
        if namecallHooked and networkMT and oldNamecall then
            setReadonlySafe(networkMT, false)
            pcall(rawset, networkMT, "__namecall", oldNamecall)
            setReadonlySafe(networkMT, true)
            namecallHooked = false
        end
    end

    -- Ctx.Network is a proxy over the real module table: it exposes every
    -- field of `network` (Send, Fetch, etc.) via __index, while letting us
    -- attach AddSendLayer/RemoveSendLayer without touching the readonly
    -- module table itself.
    local networkApi = setmetatable({}, { __index = network })
    networkApi.AddSendLayer   = addSendLayer
    networkApi.RemoveSendLayer = removeSendLayer
    networkApi.RestoreSendLayers = restoreSendLayers
    Ctx.Network = networkApi
    Ctx.NetworkRestore = restoreNetwork
end
