--!optimize 2
--!nocheck

return function(Ctx)
    local Services    = Ctx.Services
    local Players     = Services.Players
    local LocalPlayer = Services.LocalPlayer
    local V2          = Ctx.Math.V2
    local State       = Ctx.State
    local globals     = Ctx.globals
    local Visuals     = Ctx.Visuals
    local setrenderproperty = type(setrenderproperty) == "function"
        and setrenderproperty
        or function(obj, prop, value) obj[prop] = value end

    local hitmarkerActive = true
    local hitmarkerConns = {}
    local function trackConn(conn)
        if not hitmarkerActive then
            pcall(function() conn:Disconnect() end)
            return conn
        end
        hitmarkerConns[#hitmarkerConns + 1] = conn
        return conn
    end

    local hitSound = Instance.new("Sound")
    hitSound.SoundId = "rbxassetid://4764109000"
    hitSound.Volume  = State.hitSoundVolume
    hitSound.Parent  = workspace

    local function playHitSound()
        hitSound.Volume = State.hitSoundVolume
        hitSound:Play()
    end

    local function fireHitmarker(isKill)
        if not globals.Hitmarker.Enabled then return end
        local Camera = Services.Camera
        if not Camera or not Camera.ViewportSize then return end

        local col   = isKill and globals.Hitmarker.KillColor or globals.Hitmarker.Color
        local size  = globals.Hitmarker.Size
        local thick = globals.Hitmarker.Outline and 2 or 1
        local cx    = Camera.ViewportSize.X / 2
        local cy    = Camera.ViewportSize.Y / 2

        for i = 1, 4 do
            if not State.hmLines[i] then
                State.hmLines[i] = Visuals.makeLine(6)
            end
        end

        local offsets = {
            { V2(cx - size, cy - size), V2(cx - 3, cy - 3) },
            { V2(cx + size, cy - size), V2(cx + 3, cy - 3) },
            { V2(cx - size, cy + size), V2(cx - 3, cy + 3) },
            { V2(cx + size, cy + size), V2(cx + 3, cy + 3) },
        }

        for i, pair in ipairs(offsets) do
            local l = State.hmLines[i]
            setrenderproperty(l, "From",      pair[1])
            setrenderproperty(l, "To",        pair[2])
            setrenderproperty(l, "Color",     col)
            setrenderproperty(l, "Thickness", thick)
            setrenderproperty(l, "Visible",   true)
        end

        if globals.Hitmarker.Sound then playHitSound() end

        task.delay(globals.Hitmarker.Duration, function()
            for i = 1, 4 do
                if State.hmLines[i] then
                    setrenderproperty(State.hmLines[i], "Visible", false)
                end
            end
        end)
    end

    local function hookHitmarkerForPlayer(player)
        if player == LocalPlayer then return end
        local function watchChar(char)
            if not hitmarkerActive then return end
            local hum = char:WaitForChild("Humanoid", 5)
            if not hum or not hitmarkerActive then return end
            local lastHP = hum.Health
            trackConn(hum:GetPropertyChangedSignal("Health"):Connect(function()
                local newHP = hum.Health
                if newHP < lastHP then
                    fireHitmarker(newHP <= 0)
                end
                lastHP = newHP
            end))
        end
        if player.Character then task.spawn(watchChar, player.Character) end
        trackConn(player.CharacterAdded:Connect(function(char) task.spawn(watchChar, char) end))
    end

    local function cleanupHitmarker()
        hitmarkerActive = false
        for _, conn in ipairs(hitmarkerConns) do
            pcall(function() conn:Disconnect() end)
        end
        table.clear(hitmarkerConns)
        for i = 1, 4 do
            if State.hmLines[i] then
                pcall(setrenderproperty, State.hmLines[i], "Visible", false)
            end
        end
        if hitSound then
            pcall(function()
                hitSound:Stop()
                hitSound:Destroy()
            end)
            hitSound = nil
        end
    end

    for _, p in ipairs(Players:GetPlayers()) do hookHitmarkerForPlayer(p) end
    trackConn(Players.PlayerAdded:Connect(hookHitmarkerForPlayer))

    Visuals.playHitSound     = playHitSound
    Visuals.fireHitmarker    = fireHitmarker
    Visuals.cleanupHitmarker = cleanupHitmarker
end
