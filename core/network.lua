--!optimize 2
--!nocheck

return function(Ctx)
    local Services    = Ctx.Services
    local LocalPlayer = Services.LocalPlayer
    local globals     = Ctx.globals

    local network  = require(game:GetService("ReplicatedStorage").Client.Libraries.Network)
    local oldSend  = network.Send
    local oldFetch = network.Fetch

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
            if math.abs(velocity.Y) > 1 or hum.FloorMaterial == Enum.Material.Air then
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

    -- The report also carries RootVelocity. Our real flight speed is hidden
    -- from Roblox's replication during Heartbeat, so keep the reported value
    -- in the same envelope or the two checks disagree.
    local function spoofReportVelocity(args, hrp)
        local actual  = hrp.AssemblyLinearVelocity
        local desired = Ctx.Fly and Ctx.Fly.realVelocity

        local function matches(value, candidate)
            if not candidate or candidate.Magnitude <= NETWORK_VELOCITY_CAP then return false end
            return (value - candidate).Magnitude <= math.max(2, candidate.Magnitude * 0.2)
        end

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
        if math.abs(velocity.Y) <= 1 and hum.FloorMaterial ~= Enum.Material.Air then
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
                        if type(getnamecallmethod) == "function" then
                            local okMethod, value = pcall(getnamecallmethod)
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

    -- Ammo dupe. AR2 reloads are client-initiated — "Initiated" opens a
    -- server-side reload session, "Committed" completes the transfer, and
    -- "Clear" closes it. What a commit transfers depends on the gun:
    --   box-mag guns  -> the ammo item IS the magazine, so the commit swaps
    --                    a fresh mag in and returns the old one to
    --                    inventory: replaying it dupes MAGS AS ITEMS
    --   internal mags -> the commit moves one round: replaying it dupes
    --                    rounds into the mag
    -- With AmmoDupe enabled we announce a longer LoopCount on "Initiated"
    -- so the session length matches, replay the last "Committed" N times
    -- while the session is still open (the game's own "Clear" is held back
    -- until the replays are done), then let the "Clear" through. If the
    -- server validates per commit the replays do nothing; if it trusts the
    -- open session, mags/rounds dupe. Default off.
    local dupeSession = 0
    local lastCommit = nil
    local heldClear = nil

    local function flushHeldClear()
        if not heldClear then return end
        local hc = heldClear
        heldClear = nil
        pcall(oldSend, hc.self, "Character Reload Firearm Clear", table.unpack(hc.args, 1, hc.args.n))
    end

    local function wrappedSend(self, name, ...)
        if bannedPackets[name] then return end

        local dupeCfg = globals.AmmoDupe
        if dupeCfg and dupeCfg.Enabled and (dupeCfg.Times or 0) > 0 then
            local times = math.floor(dupeCfg.Times)

            if name == "Character Reload Firearm Initiated" then
                flushHeldClear() -- a reload interrupted the previous one
                dupeSession += 1
                lastCommit = nil
                local args = table.pack(...)
                if type(args[3]) == "table" then
                    -- Announce the longer session without touching the
                    -- game's own case table (it drives the reload animation).
                    local copy = table.clone(args[3])
                    copy.LoopCount = (copy.LoopCount or 0) + times
                    args[3] = copy
                end
                return oldSend(self, name, table.unpack(args, 1, args.n))
            end

            if name == "Character Reload Firearm Committed" then
                lastCommit = table.pack(...)
                return oldSend(self, name, table.unpack(lastCommit, 1, lastCommit.n))
            end

            if name == "Character Reload Firearm Clear" then
                dupeSession += 1
                local session = dupeSession
                local clearArgs = table.pack(...)
                local commitArgs = lastCommit
                lastCommit = nil
                if commitArgs then
                    heldClear = { self = self, args = clearArgs }
                    for i = 1, times do
                        -- Jittered spacing so the replays don't land on a
                        -- robotic fixed grid.
                        task.delay(i * 0.1 + math.random() * 0.04, function()
                            if session ~= dupeSession then return end
                            if not (globals.AmmoDupe and globals.AmmoDupe.Enabled) then return end
                            pcall(oldSend, self, "Character Reload Firearm Committed",
                                table.unpack(commitArgs, 1, commitArgs.n))
                        end)
                    end
                    task.delay(times * 0.12 + 0.05, function()
                        if session ~= dupeSession then return end
                        flushHeldClear()
                    end)
                    return
                end
                return oldSend(self, name, table.unpack(clearArgs, 1, clearArgs.n))
            end
        end

        if name == "Character State Report" then
            local args = table.pack(...)
            prepareStateReport(args)
            return oldSend(self, name, table.unpack(args, 1, args.n))
        end

        if name == "Camera Report" or name == "Camera CFrame Report" then
            local data = { ... }
            if data[2] == "FreeCam" or data[2] == "Default" then data[2] = "Character" end
            return oldSend(self, name, table.unpack(data))
        end

        return oldSend(self, name, ...)
    end

    local function wrappedFetch(self, name, ...)
        if bannedPackets[name] then return end

        if name == "Character State Report" then
            local args = table.pack(...)
            prepareStateReport(args)
            return oldFetch(self, name, table.unpack(args, 1, args.n))
        end

        return oldFetch(self, name, ...)
    end

    local hookedNetwork = false
    if type(oldSend) == "function" then
        setReadonlySafe(network, false)
        local okSend = pcall(function() network.Send = wrappedSend end)
        local okFetch = true
        if type(oldFetch) == "function" then
            okFetch = pcall(function() network.Fetch = wrappedFetch end)
        end
        setReadonlySafe(network, true)
        hookedNetwork = okSend and okFetch
    end

    local function restoreNetwork()
        if not hookedNetwork and not namecallHooked then return end

        setReadonlySafe(network, false)
        if hookedNetwork then
            pcall(function()
                if network.Send ~= oldSend then network.Send = oldSend end
                if type(oldFetch) == "function" and network.Fetch ~= oldFetch then
                    network.Fetch = oldFetch
                end
            end)
        end
        if namecallHooked and networkMT and oldNamecall then
            setReadonlySafe(networkMT, false)
            pcall(rawset, networkMT, "__namecall", oldNamecall)
            setReadonlySafe(networkMT, true)
            namecallHooked = false
        end
        setReadonlySafe(network, true)
        hookedNetwork = false
    end

    Ctx.Network        = network
    Ctx.NetworkRestore = restoreNetwork
end
