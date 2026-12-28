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

    -- AR2 hit confirmation: Libraries.Bullets fires LocalHit on every local
    -- shot hit with (hitPart, weaponConfig, damageArg, position). Connect to
    -- it instead of watching Humanoid.Health (which is a decoy pinned at 100
    -- in AR2 — real health never syncs client-side).
    local localHitConn = nil

    local function getBulletsModule()
        local ok, Framework = pcall(function()
            return require(game:GetService("ReplicatedFirst").Framework)
        end)
        if not ok or type(Framework) ~= "table" or type(Framework.require) ~= "function" then
            return nil
        end
        local ok2, Bullets = pcall(function()
            return Framework.require("Libraries", "Bullets")
        end)
        if not ok2 or type(Bullets) ~= "table" then return nil end
        return Bullets
    end

    local function connectLocalHit()
        if localHitConn then return end
        local Bullets = getBulletsModule()
        if not Bullets or not Bullets.LocalHit then return end

        local function onLocalHit(hitPart, weaponConfig, damageArg, position)
            if not hitmarkerActive or not globals.Hitmarker.Enabled then return end
            if not hitPart or not hitPart.Parent then return end

            -- Check if the hit part belongs to a character model
            local charModel = hitPart:FindFirstAncestorOfClass("Model")
            if not charModel then return end

            -- Skip if it's the local player's own character
            local lpChar = LocalPlayer.Character
            if charModel == lpChar then return end

            -- Verify it's actually a player character (has Humanoid)
            local hum = charModel:FindFirstChildOfClass("Humanoid")
            if not hum then return end

            -- Fire hitmarker (kill detection not available - victim health
            -- never syncs client-side, so always use normal color)
            fireHitmarker(false)
        end

        localHitConn = Bullets.LocalHit:Connect(onLocalHit)
    end

    local function cleanupHitmarker()
        hitmarkerActive = false
        if localHitConn then
            pcall(function() localHitConn:Disconnect() end)
            localHitConn = nil
        end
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

    -- Try to connect immediately; retry after a delay if the module isn't
    -- loaded yet (Framework may not have initialized all libraries at startup).
    connectLocalHit()
    if not localHitConn then
        task.delay(2, connectLocalHit)
        task.delay(5, connectLocalHit)
    end

    Visuals.playHitSound     = playHitSound
    Visuals.fireHitmarker    = fireHitmarker
    Visuals.cleanupHitmarker = cleanupHitmarker
end
