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
    local State       = Ctx.State
    local globals     = Ctx.globals
    local Combat      = Ctx.Combat
    local ZERO        = V3(0, 0, 0)

    function State.Prediction:setEnabled(enabled)
        if State.Connections.predConn then
            State.Connections.predConn:Disconnect()
            State.Connections.predConn = nil
        end
        if not enabled then return end

        State.Connections.predConn = RunService.Heartbeat:Connect(function(dt)
            for obj, data in next, State.Prediction.Players do
                local charFolder = Workspace:FindFirstChild("Characters")
                local char = (charFolder and charFolder:FindFirstChild(obj.Name)) or obj.Character
                if not char or not char.PrimaryPart then
                    data.Velocity     = ZERO
                    data.LastPosition = nil
                    data.Position     = nil
                    continue
                end
                local pos = char.PrimaryPart.Position
                if not data.LastPosition then
                    data.LastPosition = pos
                    data.Position     = pos
                    continue
                end
                if dt < 0.001 then continue end
                data.Velocity     = (pos - data.LastPosition) / dt
                data.LastPosition = pos
                data.Position     = pos
            end
        end)
    end

    function State.Prediction:add(obj)
        State.Prediction.Players[obj] = { Velocity = ZERO }
    end

    function State.Prediction:remove(obj)
        State.Prediction.Players[obj] = nil
    end

    function State.Prediction:velocity(obj)
        local d = State.Prediction.Players[obj]
        return d and d.Velocity or ZERO
    end

    local charToPlayer = {}
    -- Per-character HRP cache so the heartbeat loop does not FindFirstChild
    -- into every model every frame. Weak keys let removed characters GC.
    local hrpCache = setmetatable({}, { __mode = "k" })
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
        State.Prediction:remove(p)
    end))

    local function cleanupPredictionTracking()
        for _, conn in ipairs(trackingConns) do
            pcall(function() conn:Disconnect() end)
        end
        table.clear(trackingConns)
        table.clear(charToPlayer)
        table.clear(hrpCache)
    end

    local function updateVelocityTracker()
        -- The tracker only feeds aimbot/silent-aim velocity prediction; skip
        -- the workspace walk entirely when nobody is using it.
        local silentPred = (globals.SilentAim.Enabled or globals.Wallbang.Enabled)
            and (State.perfectSilentAim or globals.PredictionEnabled)
        if not globals.Aimbot.Prediction and not silentPred then return end

        local chars = getCharsFolder()
        if not chars then return end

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
            local now = tick()

            if not State.VelocityTracker[uid] then
                State.VelocityTracker[uid] = {
                    lastPos        = hrp.Position,
                    lastTick       = now,
                    smoothed       = V3(0, 0, 0),
                    prevSmoothed   = V3(0, 0, 0),
                    strafeDetected = false,
                    accel          = V3(0, 0, 0),
                    lastDt         = 0,
                }
                continue
            end

            local tracker = State.VelocityTracker[uid]
            local dt      = now - tracker.lastTick
            if dt < 0.01 then continue end

            local rawVel = (hrp.Position - tracker.lastPos) / dt
            tracker.lastPos  = hrp.Position
            tracker.lastTick = now

            local prev        = tracker.smoothed
            local alpha       = clamp(dt * 28, 0.2, 0.7)
            local newSmoothed = prev + (rawVel - prev) * alpha
            tracker.lastDt    = dt

            local horizVel = V3(newSmoothed.X, 0, newSmoothed.Z)
            if horizVel.Magnitude > 23 then
                horizVel    = horizVel.Unit * 23
                newSmoothed = V3(horizVel.X, newSmoothed.Y, horizVel.Z)
            end
            newSmoothed = V3(newSmoothed.X, clamp(newSmoothed.Y, -80, 80), newSmoothed.Z)

            local strafeX = prev.X ~= 0 and (newSmoothed.X / prev.X) < -0.3
            local strafeZ = prev.Z ~= 0 and (newSmoothed.Z / prev.Z) < -0.3
            tracker.strafeDetected = strafeX or strafeZ

            local finalVel = newSmoothed
            if strafeX then finalVel = V3(finalVel.X * 0.3, finalVel.Y, finalVel.Z) end
            if strafeZ then finalVel = V3(finalVel.X, finalVel.Y, finalVel.Z * 0.3) end

            local rawAccel = (finalVel - prev) / dt
            tracker.accel = V3(
                clamp(rawAccel.X, -200, 200),
                clamp(rawAccel.Y, -200, 200),
                clamp(rawAccel.Z, -200, 200)
            )

            tracker.prevSmoothed = prev
            tracker.smoothed     = finalVel
        end
    end

    local velTrackerConn = RunService.Heartbeat:Connect(updateVelocityTracker)

    local function getSmoothedVelocity(player)
        local t = State.VelocityTracker[player.UserId]
        return t and t.smoothed or V3(0, 0, 0)
    end

    local function isStrafing(player)
        local t = State.VelocityTracker[player.UserId]
        return t and t.strafeDetected or false
    end

    Combat.velTrackerConn        = velTrackerConn
    Combat.getSmoothedVelocity   = getSmoothedVelocity
    Combat.isStrafing            = isStrafing
    Combat.cleanupPrediction     = cleanupPredictionTracking
end
