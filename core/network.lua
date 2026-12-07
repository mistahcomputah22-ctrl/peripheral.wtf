--!optimize 2
--!nocheck

return function(Ctx)
    local State = Ctx.State

    local network = require(game:GetService("ReplicatedStorage").Client.Libraries.Network)
    local oldSend = network.Send

    local networkMT = getrawmetatable(network)
    if networkMT and rawget(networkMT, "__namecall") then
        local oldNamecall = rawget(networkMT, "__namecall")
        setreadonly(networkMT, false)
        networkMT.__namecall = function(self, ...)
            local method = getnamecallmethod()
            if method == "Send" then
                local name = select(1, ...)
                local args = { select(2, ...) }
                return network.Send(self, name, table.unpack(args))
            end
            return oldNamecall(self, ...)
        end
        setreadonly(networkMT, true)
    end

    setreadonly(network, false)
    network.Send = function(self, name, ...)
        for _, banned in next, State.CrashBanPackets do if name == banned then return end end
        for _, banned in next, State.BanPackets      do if name == banned then return end end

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
