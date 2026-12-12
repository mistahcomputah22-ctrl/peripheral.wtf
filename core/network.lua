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

    local function prepareStateReport(args)
        local hum, hrp = getFlyCharacter()
        if not hum then return end
        spoofStateReport(args, hum, hrp)
        spoofReportVelocity(args, hrp)
    end

    local networkMT = getrawmetatable(network)
    if networkMT and rawget(networkMT, "__namecall") then
        local oldNamecall = rawget(networkMT, "__namecall")
        setreadonly(networkMT, false)
        networkMT.__namecall = function(self, ...)
            local method = getnamecallmethod()
            if method == "Send" then
                return network.Send(self, ...)
            elseif method == "Fetch" and type(network.Fetch) == "function" then
                return network.Fetch(self, ...)
            end
            return oldNamecall(self, ...)
        end
        setreadonly(networkMT, true)
    end

    setreadonly(network, false)
    network.Send = function(self, name, ...)
        if bannedPackets[name] then return end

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

    if type(oldFetch) == "function" then
        network.Fetch = function(self, name, ...)
            if bannedPackets[name] then return end

            if name == "Character State Report" then
                local args = table.pack(...)
                prepareStateReport(args)
                return oldFetch(self, name, table.unpack(args, 1, args.n))
            end

            return oldFetch(self, name, ...)
        end
    end
    setreadonly(network, true)

    Ctx.Network = network
end
