--!optimize 2
--!nocheck

return function(Ctx)
    local Services    = Ctx.Services
    local RunService  = Services.RunService
    local Players     = Services.Players
    local LocalPlayer = Services.LocalPlayer
    local V2          = Ctx.Math.V2
    local RGB         = Ctx.Math.RGB
    local State       = Ctx.State
    local globals     = Ctx.globals
    local Visuals     = Ctx.Visuals
    local setrenderproperty = type(setrenderproperty) == "function"
        and setrenderproperty
        or function(obj, prop, value) obj[prop] = value end

    local hitmarkerActive = true
    local hitmarkerConns = {}
    local hmGeneration = 0
    local function trackConn(conn)
        if not hitmarkerActive then
            pcall(function() conn:Disconnect() end)
            return conn
        end
        hitmarkerConns[#hitmarkerConns + 1] = conn
        return conn
    end

    -- Shot log: upper-left text log below chat.
-- "hit <username> in <bodyPart> for <dmg> at <studs> studs"
-- "shot invalidated" when a hit fails to register server-side.
local shotLogEntries = {}
local MAX_SHOT_LOG = 10
local SHOT_LOG_LIFE = 6 -- seconds each entry stays on screen
local SHOT_CONFIRM_WINDOW = 1.5 -- seconds to wait for the server's "Bullet Damage"
local CONFIRM_COLOR = RGB(120, 255, 120)

local function shotText(username, dmg, part, dist, suffix)
    return string.format("hit %s for %s dmg at %s at %sm%s",
        tostring(username), tostring(dmg), tostring(part or "?"), tostring(dist), suffix or "")
end

local function addShotLog(username, part, damage, distance, invalidated)
    local text, color
    if invalidated then
        text = "shot invalidated"
        color = RGB(255, 60, 60)
    else
        text = shotText(username,
            type(damage) == "number" and math.floor(damage + 0.5) or "?",
            part,
            type(distance) == "number" and math.floor(distance + 0.5) or "?")
        color = RGB(255, 255, 255)
    end

    table.insert(shotLogEntries, 1, {
        text = text,
        color = color,
        username = username,
        part = part,
        dmg = type(damage) == "number" and math.floor(damage + 0.5) or "?",
        dist = type(distance) == "number" and math.floor(distance + 0.5) or "?",
        expireAt = os.clock() + SHOT_LOG_LIFE,
        confirmed = false, -- flips true when the server sends "Bullet Damage"
        drawing = nil,
    })

    while #shotLogEntries > MAX_SHOT_LOG do
        local old = table.remove(shotLogEntries)
        if old.drawing then
            pcall(function() old.drawing:Destroy() end)
        end
    end
end

-- The game feeds inbound "Bullet Damage" (Client.Libraries.Bullets) into its
-- damage numbers + hit feedback, so receiving it proves the hit registered
-- server-side. Mark the newest unconfirmed entry; a3 of that packet is the
-- damage the server actually applied, so show that number.
local function confirmNewestShot(serverDamage)
    for _, e in ipairs(shotLogEntries) do
        if not e.confirmed then
            e.confirmed = true
            if not e.invalidated then
                if type(serverDamage) == "number" then
                    e.dmg = math.floor(serverDamage + 0.5)
                end
                e.text = shotText(e.username, e.dmg, e.part, e.dist, " (confirmed)")
                e.color = CONFIRM_COLOR
                e._text, e._color = nil, nil -- force redraw next frame
            end
            return
        end
    end
end

local logHidden = false

-- Anchor the log below the game's actual chat box. PlayerGui.Chat's message
-- window sits at ~16,10 and its input TextBox at ~15,212 (bottom ≈ 237), but
-- layout can shift, so read it live and fall back to a sane constant if the
-- chat GUI ever moves or disappears.
local chatGuiCache = nil

-- Hoisted out of getChatBottomY's per-frame pcall so the shot-log render path
-- (Heartbeat) no longer allocates a closure for these protected calls every
-- frame. Bodies are byte-identical to the inline closures they replace.
local function findChatBoxPos(chat)
    local box = chat:FindFirstChild("TextBox")
        or chat:FindFirstChild("ScrollingFrame")
    if not box then
        for _, v in ipairs(chat:GetChildren()) do
            if v:IsA("ScrollingFrame") then box = v break end
        end
    end
    if not box then return nil end
    return box.AbsolutePosition, box.AbsoluteSize
end

local function getTextBoxSize(chat)
    return chat.TextBox.AbsolutePosition, chat.TextBox.AbsoluteSize
end

local function getChatBottomY()
    if not chatGuiCache then
        local ok, pg = pcall(function() return LocalPlayer:FindFirstChildOfClass("PlayerGui") end)
        chatGuiCache = (ok and pg and pg:FindFirstChild("Chat")) or false
    end
    local chat = chatGuiCache
    if not chat then return 245 end
    if not chat.Parent then -- chat GUI was destroyed; re-find it next frame
        chatGuiCache = nil
        return 245
    end

    local bottom
    local okP, pos, size = pcall(findChatBoxPos, chat)
    if okP and pos then
        bottom = pos.Y + size.Y
        if chat:FindFirstChild("ScrollingFrame") and chat:FindFirstChild("TextBox") then
            local okT, tpos, tsize = pcall(getTextBoxSize, chat)
            if okT and tpos then bottom = math.max(bottom, tpos.Y + tsize.Y) end
        end
    end
    if not bottom then return 245 end
    return math.max(90, bottom + 10)
end

local function renderShotLog()
    if not globals.ShotLogEnabled then
        -- One hide pass, then coast: no per-frame work while the log is off.
        if not logHidden then
            logHidden = true
            for _, e in ipairs(shotLogEntries) do
                if e.drawing then
                    pcall(function() e.drawing.Visible = false end)
                    e._vis = false
                end
            end
        end
        return
    end
    logHidden = false

    local now = os.clock()
    -- Anchor the shot log below the crosshair (center of screen).
    local Camera = Services.Camera
    local vp = Camera and Camera.ViewportSize
    local y = (vp and vp.Y / 2 + 40) or 400

    -- expire old entries
    local i = 1
    while i <= #shotLogEntries do
        if now >= shotLogEntries[i].expireAt then
            local old = table.remove(shotLogEntries, i)
            if old.drawing then
                pcall(function() old.drawing:Destroy() end)
            end
        else
            i = i + 1
        end
    end

    -- shots the server never confirmed inside the window
    for _, e in ipairs(shotLogEntries) do
        if not e.confirmed and not e.invalidated
            and now >= e.expireAt - SHOT_LOG_LIFE + SHOT_CONFIRM_WINDOW then
            e.invalidated = true
            e.text = "shot invalidated"
            e.color = RGB(255, 60, 60)
            e._text, e._color = nil, nil
        end
    end

    -- draw remaining entries; only write a property when its value changed
    for _, e in ipairs(shotLogEntries) do
        if not e.drawing then
            e.drawing = Visuals.makeText(14, 20)
            e._text, e._posY, e._color, e._vis = nil, nil, nil, nil
        end
        if e._text ~= e.text then
            e._text = e.text
            setrenderproperty(e.drawing, "Text", e.text)
        end
        if e._posY ~= y then
            e._posY = y
            setrenderproperty(e.drawing, "Position", V2(10, y))
        end
        if e._color ~= e.color then
            e._color = e.color
            setrenderproperty(e.drawing, "Color", e.color)
        end
        if not e._vis then
            e._vis = true
            setrenderproperty(e.drawing, "Visible", true)
        end
        y = y + 18
    end
end

local hitSound = Instance.new("Sound")
    -- Classic built-in hitmarker sound (the "old" sound), loaded instantly and
    -- never moderated. Plays at 100% volume.
    hitSound.SoundId = "rbxasset://sounds/bip.wav"
    hitSound.Volume  = 1
    hitSound.Parent  = Services.Workspace

    local function playHitSound()
        if not hitSound then return end
        hitSound.Volume = 1
        hitSound.PlaybackSpeed = 1.15 + math.random() * 0.15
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

        -- Generation token: a second hit inside Duration replaces the marker;
        -- only the newest hit's hide timer may turn the lines off.
        hmGeneration += 1
        local gen = hmGeneration
        task.delay(globals.Hitmarker.Duration, function()
            if hmGeneration ~= gen then return end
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

    -- "Bullet Damage" listener state (declared here so cleanupHitmarker,
    -- which is defined below, closes over the same locals).
    local bulletDamageHooked = false
    local bulletDamageConn = nil

    local function getBulletsModule()
        -- Try the direct library path first (works in AR2), then fall back to
        -- the Framework require path used by other modules.
        local ok, Bullets = pcall(function()
            return require(Services.ReplicatedStorage.Client.Libraries.Bullets)
        end)
        if ok and type(Bullets) == "table" then return Bullets end

        local ok2, Framework = pcall(function()
            return require(Services.ReplicatedFirst.Framework)
        end)
        if not ok2 or type(Framework) ~= "table" or type(Framework.require) ~= "function" then
            return nil
        end
        local ok3, Bullets2 = pcall(function()
            return Framework.require("Libraries", "Bullets")
        end)
        if not ok3 or type(Bullets2) ~= "table" then return nil end
        return Bullets2
    end

    local function connectLocalHit()
        if localHitConn then return end
        local Bullets = getBulletsModule()
        if not Bullets then return end

        -- Approach 1: Bullets.LocalHit custom signal (AR2's native hit feed).
        local LH = Bullets.LocalHit
        if type(LH) == "table" or type(LH) == "function" then
            local function onLocalHit(hitPart, weaponConfig, damageArg, position)
                if not hitmarkerActive or not globals.Hitmarker.Enabled then return end
                if not hitPart or not hitPart.Parent then return end

                local charModel = hitPart:FindFirstAncestorOfClass("Model")
                if not charModel then return end

                local lpChar = LocalPlayer.Character
                if charModel == lpChar then return end

                local username = Players:GetPlayerFromCharacter(charModel)
                username = username and username.Name or charModel.Name
                local partName = hitPart.Name

                local damage = 0
                if type(damageArg) == "number" then
                    damage = damageArg
                elseif type(damageArg) == "table" and type(damageArg.Damage) == "number" then
                    damage = damageArg.Damage
                end

                local distance = 0
                local lpHrp = lpChar and lpChar:FindFirstChild("HumanoidRootPart")
                if lpHrp and position then
                    distance = (lpHrp.Position - position).Magnitude
                end

                addShotLog(username, partName, damage, distance, false)
                fireHitmarker(false)
            end

            if type(LH.Enable) == "function" then
                pcall(function() LH:Enable() end)
            end
            local okConn = pcall(function()
                if type(LH.Connect) == "function" then
                    localHitConn = LH:Connect(onLocalHit)
                end
            end)
            if localHitConn then
                return
            end
            localHitConn = nil
        end

        -- Approach 2: Hook Bullets.Fire to register unconfirmed shots in the
        -- log so the "shot invalidated" logic works even when Bullets.LocalHit
        -- is unavailable. Does NOT fire hitmarker visuals here -- those only
        -- fire on actual hit confirmation (LocalHit or Bullet Damage).
        local origFire = Bullets.Fire
        if type(origFire) == "function" and not rawget(State, "_hmFireHook") then
            State._hmFireHook = true
            Bullets.Fire = function(self, playerController, weaponInstance, weaponData, origin, direction, shotId)
                -- Shots are only logged on actual hit confirmation (LocalHit /
                -- Bullet Damage). Registering every local shot here used to flood
                -- the shot log with speculative "shot invalidated" entries when
                -- the server never sends Bullet Damage packets.
                local results = table.pack(origFire(self, playerController, weaponInstance, weaponData, origin, direction, shotId))
                return table.unpack(results, 1, results.n)
            end
        end
    end

    local function cleanupHitmarker()
        hitmarkerActive = false
        if localHitConn then
            pcall(function() localHitConn:Disconnect() end)
            localHitConn = nil
        end
        bulletDamageHooked = false
        if bulletDamageConn then
            pcall(function() bulletDamageConn:Disconnect() end)
            bulletDamageConn = nil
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
        -- destroy shot log drawings
        for _, e in ipairs(shotLogEntries) do
            if e.drawing then
                pcall(function() e.drawing:Destroy() end)
            end
        end
        table.clear(shotLogEntries)
    end

    -- Try to connect immediately; retry after a delay if the module isn't
    -- loaded yet (Framework may not have initialized all libraries at startup).
    connectLocalHit()
    if not localHitConn then
        task.delay(2, connectLocalHit)
        task.delay(5, connectLocalHit)
    end

    -- Server-confirmed hits: subscribe our own "Bullet Damage" listener on
    -- the game's Network dispatcher (the same packet its damage numbers run
    -- on) and confirm the newest shot-log entry with it.
    local function connectBulletDamage()
        if bulletDamageHooked then return end
        local ok, network = pcall(function()
            return require(Services.ReplicatedStorage.Client.Libraries.Network)
        end)
        if not ok or type(network) ~= "table" then return end

        -- Try each network API pattern in order, stopping at the first success
        -- so we don't keep overwriting the handler (and spamming
        -- "Network overwrite: Bullet Damage" in the console).
        local bound = false
        if type(network.Add) == "function" then
            local ok = pcall(network.Add, network, "Bullet Damage", function(a1, a2, a3, a4)
                if not hitmarkerActive then return end
                confirmNewestShot(type(a3) == "number" and a3 or nil)
            end)
            bound = ok
        end
        if not bound and type(network.Connect) == "function" then
            local ok = pcall(network.Connect, network, "Bullet Damage", function(a1, a2, a3, a4)
                if not hitmarkerActive then return end
                confirmNewestShot(type(a3) == "number" and a3 or nil)
            end)
            bound = ok
        end
        if not bound and type(network.on) == "function" then
            local ok = pcall(network.on, network, "Bullet Damage", function(a1, a2, a3, a4)
                if not hitmarkerActive then return end
                confirmNewestShot(type(a3) == "number" and a3 or nil)
            end)
            bound = ok
        end

        if bound then
            bulletDamageHooked = true
            bulletDamageConn = true
        end
    end
    connectBulletDamage()
    if not bulletDamageHooked then
        task.delay(2, connectBulletDamage)
        task.delay(5, connectBulletDamage)
    end

    -- Render shot log every frame
    trackConn(RunService.Heartbeat:Connect(renderShotLog))

    Visuals.playHitSound     = playHitSound
    Visuals.fireHitmarker    = fireHitmarker
    Visuals.cleanupHitmarker = cleanupHitmarker
end
