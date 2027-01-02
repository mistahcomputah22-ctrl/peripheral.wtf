--!optimize 2
--!nocheck

return function(Ctx)
    local Services    = Ctx.Services
    local Players     = Services.Players
    local RunService  = Services.RunService
    local Workspace   = Services.Workspace
    local LocalPlayer = Services.LocalPlayer
    local clamp       = Ctx.Math.clamp
    local V3          = Ctx.Math.V3
local msqrt       = Ctx.Math.msqrt
    local State       = Ctx.State
    local globals     = Ctx.globals
    local Combat      = Ctx.Combat
    local ZERO        = V3(0, 0, 0)

    -- NOTE: the legacy State.Prediction add/remove/velocity/setEnabled system
    -- used to live here but had no callers (the VelocityTracker below is the
    -- real prediction feed) and was removed. Cleanup's
    -- Ctx.Combat.cleanupPrediction call only disconnects the tracker conns.

    local charToPlayer = {}
    -- Per-character HRP cache so the heartbeat loop does not FindFirstChild
    -- into every model every frame. Weak keys let removed characters GC.
    local hrpCache = setmetatable({}, { __mode = "k" })
    -- Per-character Humanoid cache; avoids FindFirstChildOfClass every frame.
    local humCache = setmetatable({}, { __mode = "k" })
    local trackingConns = {}

    -- Cached "Characters" folder; only re-searched when the cached reference
    -- is nil or has been unparented (map load / respawn edge cases).
    local charsFolder = Workspace:FindFirstChild("Characters")
    local function getCharsFolder()
        local folder = charsFolder
        if folder and folder.Parent then return folder end
        folder = Workspace:FindFirstChild("Characters")
        charsFolder = folder
        return folder
    end

    local function trackConn(conn)
        trackingConns[#trackingConns + 1] = conn
        return conn
    end

    local function clearPlayerChars(player, keepChar)
        for char, owner in pairs(charToPlayer) do
            if owner == player and char ~= keepChar then
                charToPlayer[char] = nil
                hrpCache[char] = nil
                humCache[char] = nil
            end
        end
    end

    local function watchPlayer(p)
        if p.Character then charToPlayer[p.Character] = p end
        trackConn(p.CharacterAdded:Connect(function(c)
            clearPlayerChars(p, c)
            charToPlayer[c] = p
        end))
        trackConn(p.CharacterRemoving:Connect(function(c)
            charToPlayer[c] = nil
        end))
    end

    for _, p in ipairs(Players:GetPlayers()) do watchPlayer(p) end
    trackConn(Players.PlayerAdded:Connect(watchPlayer))
    trackConn(Players.PlayerRemoving:Connect(function(p)
        clearPlayerChars(p, nil)
        State.VelocityTracker[p.UserId] = nil
    end))

    local function cleanupPredictionTracking()
        for _, conn in ipairs(trackingConns) do
            pcall(function() conn:Disconnect() end)
        end
        table.clear(trackingConns)
        table.clear(charToPlayer)
        table.clear(hrpCache)
        table.clear(humCache)
    end

    local function updateVelocityTracker()
        -- The tracker only feeds aimbot/silent-aim velocity prediction; skip
        -- the workspace walk entirely when nobody is using it.
        local silentPred = (globals.SilentAim.Enabled or globals.Wallbang.Enabled)
            and (State.perfectSilentAim or globals.PredictionEnabled)
        if not globals.Aimbot.Prediction and not silentPred then return end

        local chars = getCharsFolder()
        if not chars then return end

        -- One timestamp per frame: every player's velocity sample shares it
        -- instead of re-reading tick() per player.
        local now = tick()
        for _, model in ipairs(chars:GetChildren()) do
            local player = charToPlayer[model]
            if not player or player == LocalPlayer then continue end
            local hrp = hrpCache[model]
            if hrp == nil or hrp.Parent ~= model then
                hrp = model:FindFirstChild("HumanoidRootPart")
                hrpCache[model] = hrp
            end
            if not hrp then continue end

            local uid = player.UserId
            local tracker = State.VelocityTracker[uid]
            if not tracker then
                -- First time seeing this player: seed the tracker with the
                -- current position so dt is valid on the next frame.
                tracker = {
                    lastPosX    = hrp.Position.X,
                    lastPosY    = hrp.Position.Y,
                    lastPosZ    = hrp.Position.Z,
                    lastTick    = now,
                    smoothed    = ZERO,
                    lastHDirX   = 0,
                    lastHDirZ   = 0,
                    hDirChanges = 0,
                    jitterScore = 0,
                }
                State.VelocityTracker[uid] = tracker
                continue
            end

            local dt = now - tracker.lastTick
            if dt < 0.01 then continue end

            -- Read Humanoid state for jump detection (in-air targets need
            -- ballistic vertical prediction, not smoothed ground velocity).
            local hum = humCache[model]
            if hum == nil then
                hum = model:FindFirstChildOfClass("Humanoid")
                humCache[model] = hum
            end
            local humState = hum and hum:GetState()
            local isJumping = humState == Enum.HumanoidStateType.Jumping
                or humState == Enum.HumanoidStateType.Freefall
            local grounded = hum and hum.FloorMaterial ~= Enum.Material.Air
                and humState ~= Enum.HumanoidStateType.Freefall

            -- Raw velocity in scalar components (no Vector3 allocation).
            local rawVelX = (hrp.Position.X - tracker.lastPosX) / dt
            local rawVelY = (hrp.Position.Y - tracker.lastPosY) / dt
            local rawVelZ = (hrp.Position.Z - tracker.lastPosZ) / dt
            tracker.lastPosX = hrp.Position.X
            tracker.lastPosY = hrp.Position.Y
            tracker.lastPosZ = hrp.Position.Z
            tracker.lastTick = now
            tracker.lastDt   = dt

            local prev        = tracker.smoothed
            -- Jitter (rapid left/right strafing) reduces smoothing so the
            -- tracker snaps to direction changes instead of lagging behind.
            local jitter = tracker.jitterScore or 0
            local alpha = clamp(dt * (28 + jitter * 40), 0.25, 0.85)
            local sx = prev.X + (rawVelX - prev.X) * alpha
            local sy = prev.Y + (rawVelY - prev.Y) * alpha
            local sz = prev.Z + (rawVelZ - prev.Z) * alpha

            -- Store instantaneous raw velocity (used when jittering or jumping).
            tracker.rawVelX = rawVelX
            tracker.rawVelY = rawVelY
            tracker.rawVelZ = rawVelZ

            -- Jitter score: count horizontal direction flips over the last
            -- few samples. High score = target is strafing erratically.
            local hDirX = rawVelX > 0.5 and 1 or (rawVelX < -0.5 and -1 or 0)
            local hDirZ = rawVelZ > 0.5 and 1 or (rawVelZ < -0.5 and -1 or 0)
            if tracker.lastHDirX and hDirX ~= 0 and hDirX ~= tracker.lastHDirX then
                tracker.hDirChanges = (tracker.hDirChanges or 0) + 1
                tracker.hDirChangeTick = now
            end
            if tracker.lastHDirZ and hDirZ ~= 0 and hDirZ ~= tracker.lastHDirZ then
                tracker.hDirChanges = (tracker.hDirChanges or 0) + 1
                tracker.hDirChangeTick = now
            end
            tracker.lastHDirX = hDirX
            tracker.lastHDirZ = hDirZ
            -- Decay jitter score over time; recent direction changes keep it high.
            local jitterAge = now - (tracker.hDirChangeTick or 0)
            if jitterAge < 1.0 then
                tracker.jitterScore = clamp((tracker.hDirChanges or 0) / 6.0, 0, 1)
            else
                tracker.jitterScore = clamp((tracker.jitterScore or 0) - dt, 0, 1)
                if tracker.jitterScore <= 0 then tracker.hDirChanges = 0 end
            end

            tracker.isJumping = isJumping and true or false
            tracker.grounded  = grounded and true or false

            -- Horizontal speed cap: loosen when jumping or jittering so we
            -- don't clamp away real movement speed. Grounded walkers cap at
            -- ~23 studs/s; jumpers and strafers can go higher.
            local hcap = 23
            if isJumping then hcap = 70 elseif jitter > 0.3 then hcap = 45 end
            local hmag = msqrt(sx * sx + sz * sz)
            if hmag > hcap then
                local s = hcap / hmag
                sx, sz = sx * s, sz * s
            end
            -- Vertical: jumpers keep their real vertical velocity; grounded
            -- targets are clamped to prevent gravity noise from skewing aim.
            local vyCap = isJumping and 160 or 80
            sy = clamp(sy, -vyCap, vyCap)

            local strafeX = prev.X ~= 0 and (sx / prev.X) < -0.3
            local strafeZ = prev.Z ~= 0 and (sz / prev.Z) < -0.3
            tracker.strafeDetected = strafeX or strafeZ

            if strafeX then sx = sx * 0.5 end
            if strafeZ then sz = sz * 0.5 end

            tracker.prevSmoothed = prev
            tracker.smoothed     = V3(sx, sy, sz)

            local rawAccelX = (sx - prev.X) / dt
            local rawAccelY = (sy - prev.Y) / dt
            local rawAccelZ = (sz - prev.Z) / dt
            tracker.accel = V3(
                clamp(rawAccelX, -250, 250),
                clamp(rawAccelY, -250, 250),
                clamp(rawAccelZ, -250, 250)
            )
        end
    end

    local velTrackerConn = RunService.Heartbeat:Connect(updateVelocityTracker)

    local function getSmoothedVelocity(player)
        local t = State.VelocityTracker[player.UserId]
        return t and t.smoothed or ZERO
    end

    local function isStrafing(player)
        local t = State.VelocityTracker[player.UserId]
        return t and t.strafeDetected or false
    end

    local function getTracker(player)
        return State.VelocityTracker[player.UserId]
    end

    local function getRawVelocity(player)
        local t = State.VelocityTracker[player.UserId]
        if not t then return ZERO end
        return V3(t.rawVelX or 0, t.rawVelY or 0, t.rawVelZ or 0)
    end

    local function isTargetJumping(player)
        local t = State.VelocityTracker[player.UserId]
        return t and t.isJumping or false
    end

    local function getJitterScore(player)
        local t = State.VelocityTracker[player.UserId]
        return t and t.jitterScore or 0
    end

    Combat.velTrackerConn        = velTrackerConn
    Combat.getSmoothedVelocity   = getSmoothedVelocity
    Combat.getRawVelocity        = getRawVelocity
    Combat.isStrafing            = isStrafing
    Combat.isTargetJumping       = isTargetJumping
    Combat.getJitterScore        = getJitterScore
    Combat.getTracker            = getTracker
    Combat.cleanupPrediction     = cleanupPredictionTracking
end
