--!optimize 2
--!nocheck

return function(Ctx)
    local network = require(game:GetService("ReplicatedStorage").Client.Libraries.Network)
    local oldSend = network.Send

    -- Packet names are static; a hash lookup beats scanning two arrays on
    -- every single network send.
    local bannedPackets = {}
    for _, name in next, Ctx.Constants.CrashBanPackets do bannedPackets[name] = true end
    for _, name in next, Ctx.Constants.BanPackets      do bannedPackets[name] = true end

    local networkMT = getrawmetatable(network)
    if networkMT and rawget(networkMT, "__namecall") then
        local oldNamecall = rawget(networkMT, "__namecall")
        setreadonly(networkMT, false)
        networkMT.__namecall = function(self, ...)
            local method = getnamecallmethod()
            if method == "Send" then
                return network.Send(self, ...)
            end
            return oldNamecall(self, ...)
        end
        setreadonly(networkMT, true)
    end

    setreadonly(network, false)
    network.Send = function(self, name, ...)
        if bannedPackets[name] then return end

        if name == "Camera Report" or name == "Camera CFrame Report" then
            local data = { ... }
            if data[2] == "FreeCam" or data[2] == "Default" then data[2] = "Character" end
            return oldSend(self, name, table.unpack(data))
        end

        return oldSend(self, name, ...)
    end
    setreadonly(network, true)

    Ctx.Network = network
end
