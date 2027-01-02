--!optimize 2
--!nocheck

-- Player ESP with two performance additions on top of the original per-frame
-- update loop:
--   * View-frustum culling in camera space (culls players outside the FOV cone
--     before the expensive WorldToViewportPoint call).
--   * Object pooling: Drawing objects are reused across players (join / respawn
--     / leave) instead of being created and destroyed each time.
--
-- Removed from the earlier overhaul: no distance-tiered update throttling and
-- no interpolation -- every player updates every frame at the raw projected
-- position, exactly as before.

return function(Ctx)
    local Services      = Ctx.Services
    local Players       = Services.Players
    local Workspace     = Services.Workspace
    local LocalPlayer   = Services.LocalPlayer
    local clamp         = Ctx.Math.clamp
    local V2            = Ctx.Math.V2
    local RGB           = Ctx.Math.RGB
    local mfloor        = Ctx.Math.mfloor
    local mabs          = Ctx.Math.mabs
    local msqrt         = Ctx.Math.msqrt
    local mmax          = math.max
    local Constants     = Ctx.Constants
    local HEALTH_TTL    = Constants.HEALTH_TTL
    local WEAPON_TTL    = Constants.WEAPON_TTL
    local CULL_MARGIN   = Constants.CULL_MARGIN
    local State         = Ctx.State
    local globals       = Ctx.globals
    local applyProps    = Ctx.Utils.applyProps
    local makeLine      = Ctx.Visuals.makeLine
    local makeQuad      = Ctx.Visuals.makeQuad
    local makeText      = Ctx.Visuals.makeText
    local ESP           = Ctx.ESP
    local IsVisible     = ESP.IsVisible
    local setrenderproperty = type(setrenderproperty) == "function"
        and setrenderproperty
        or function(obj, prop, value) obj[prop] = value end

    -- cloneref is executor-specific; fall back to the instance itself when it
    -- is missing so ESP setup never throws on executors without it.
    local function safeRef(inst)
        if type(cloneref) == "function" then return cloneref(inst) end
        return inst
    end

    local BLACK     = RGB(0, 0, 0)
    local TEXT_GREY = RGB(215, 215, 215)

    local TOP_OFF   = 3.00
    local BOT_OFF   = 2.36
    local ROOT_FRAC = TOP_OFF / (TOP_OFF + BOT_OFF)

    local FAR_RENDER_LIMIT    = 1500
    local FAR_RENDER_LIMIT_SQ = FAR_RENDER_LIMIT * FAR_RENDER_LIMIT

    -- Object pool: Drawing objects reused across players instead of created on
    -- join/respawn and destroyed on leave. Keyed by drawing kind. Backed by
    -- State so the pool survives module reloads and can be cleared on unload.
    local drawPool    = State.ESPDrawPool or { Line = {}, Quad = {}, Text = {} }
    local drawKind    = State.DrawKind or setmetatable({}, { __mode = "k" })
    State.ESPDrawPool = drawPool
    State.DrawKind    = drawKind

    local function poolAcquire(kind)
        local pool = drawPool[kind]
        local obj = #pool > 0 and table.remove(pool)
        if not obj then
            if kind == "Line" then obj = makeLine()
            elseif kind == "Quad" then obj = makeQuad()
            elseif kind == "Text" then obj = makeText(13, 5)
            else obj = makeLine() end
        end
        drawKind[obj] = kind
        pcall(function() setrenderproperty(obj, "Visible", false) end)
        return obj
    end

    local function poolRelease(obj)
        if not obj then return end
        local kind = drawKind[obj]
        local pool = kind and drawPool[kind]
        if pool then
            pcall(function() setrenderproperty(obj, "Visible", false) end)
            table.insert(pool, obj)
        else
            pcall(function() obj:Remove() end)
        end
    end

    local function clearDrawPool()
        for kind, pool in next, drawPool do
            for i = 1, #pool do
                pcall(function() pool[i]:Remove() end)
            end
            table.clear(pool)
        end
    end

    local function propCache(data, obj)
        local c = data._c[obj]
        if not c then
            c = {}
            data._c[obj] = c
        end
        return c
    end

    local function setVis(data, obj, vis)
        if not obj then return end
        local c = propCache(data, obj)
        if c.vis ~= vis then
            c.vis = vis
            if vis then data._allHidden = false end
            setrenderproperty(obj, "Visible", vis)
        end
    end

    local function setColor(data, obj, color)
        local c = propCache(data, obj)
        if c.color ~= color then
            c.color = color
            setrenderproperty(obj, "Color", color)
        end
    end

    local function setText(data, obj, text)
        local c = propCache(data, obj)
        if c.text ~= text then
            c.text = text
            setrenderproperty(obj, "Text", text)
        end
    end

    local function registerDraw(data, key, kind, size, zindex)
        local obj = poolAcquire(kind)
        if size and obj.Size ~= size then
            setrenderproperty(obj, "Size", size)
        end
        if zindex and obj.ZIndex ~= zindex then
            setrenderproperty(obj, "ZIndex", zindex)
        end
        data[key] = obj
        data._drawList[#data._drawList + 1] = obj
        data._c[obj] = { vis = false }
        return obj
    end

    local function drawLine(data, obj, x1, y1, x2, y2, color)
        local c = propCache(data, obj)
        setColor(data, obj, color)
        if c.fx ~= x1 or c.fy ~= y1 then
            c.fx, c.fy = x1, y1
            setrenderproperty(obj, "From", V2(x1, y1))
        end
        if c.tx ~= x2 or c.ty ~= y2 then
            c.tx, c.ty = x2, y2
            setrenderproperty(obj, "To", V2(x2, y2))
        end
        setVis(data, obj, true)
    end

    local function drawText(data, obj, text, color, x, y)
        local c = propCache(data, obj)
        setText(data, obj, text)
        setColor(data, obj, color)
        if c.px ~= x or c.py ~= y then
            c.px, c.py = x, y
            setrenderproperty(obj, "Position", V2(x, y))
        end
        setVis(data, obj, true)
    end

    local function hideAll(data)
        if data._allHidden then return end
        local list = data._drawList
        for i = 1, #list do
            local obj = list[i]
            local c = data._c[obj]
            if c and c.vis then
                c.vis = false
                setrenderproperty(obj, "Visible", false)
            end
        end
        if data._highlightOn then
            data._highlightOn = false
            if data.Highlight then data.Highlight.Enabled = false end
        end
        data._allHidden = true
    end

    local function CreateESP(player)
        if player == LocalPlayer then return end

        local highlight = Instance.new("Highlight")
        highlight.FillColor           = globals.Chams.Color
        highlight.FillTransparency    = globals.Chams.FillTransparency
        highlight.OutlineColor        = globals.Chams.OutlineColor
        highlight.OutlineTransparency = globals.Chams.OutlineTransparency
        highlight.Enabled             = false
        highlight.Parent              = nil

        local data = {
            Highlight = highlight,

            Character    = nil,
            Humanoid     = nil,
            Root         = nil,
            Head         = nil,
            LastDistance = nil,

            CharacterAddedConn    = nil,
            CharacterRemovingConn = nil,
            ChildAddedConn        = nil,
            FolderRemovedConn     = nil,
            PlayerClass           = nil,

            _drawList      = {},
            _c             = {},
            _allHidden     = false,
            _nameText      = player.Name,
            _uid           = player.UserId,
            _distInt       = -1,
            _distStr       = "",
            _hpInt         = -1,
            _mhpInt        = -1,
            _hpStr         = "",
            _hpBucket      = -1,
            _hpCol         = nil,
            _highlightOn   = false,
            _chamVis       = true,
            _nextChamVis   = 0,
            _chamColor     = nil,
            _chamFill      = nil,
            _chamOutColor  = nil,
            _chamOutTrans  = nil,
            _nextW2V       = 0,
            _cachedTop     = nil,
            _cachedBot     = nil,
        }
        State.ESPObjects[player] = data

        registerDraw(data, "BoxTop",    "Line")
        registerDraw(data, "BoxBottom", "Line")
        registerDraw(data, "BoxLeft",   "Line")
        registerDraw(data, "BoxRight",  "Line")
        registerDraw(data, "BoxFilled", "Quad")
        -- Hairline box outlines: explicit 1px so they stay thin on every theme.
        for _, k in ipairs({ "BoxTop", "BoxBottom", "BoxLeft", "BoxRight" }) do
            data[k].Thickness = 1
        end

        local corners = {
            registerDraw(data, "CornerTLH", "Line"), registerDraw(data, "CornerTLV", "Line"),
            registerDraw(data, "CornerTRH", "Line"), registerDraw(data, "CornerTRV", "Line"),
            registerDraw(data, "CornerBLH", "Line"), registerDraw(data, "CornerBLV", "Line"),
            registerDraw(data, "CornerBRH", "Line"), registerDraw(data, "CornerBRV", "Line"),
        }
        for i = 1, #corners do corners[i].Thickness = 1 end

        local hpBG = registerDraw(data, "HPBarBG", "Line")
        hpBG.Thickness = 5; hpBG.Visible = false
        local hpFG = registerDraw(data, "HPBar", "Line")
        hpFG.Thickness = 3; hpFG.Visible = false

        registerDraw(data, "NameDraw", "Text", 13, 5)
        registerDraw(data, "WeapDraw", "Text", 12, 5)
        registerDraw(data, "DistDraw", "Text", 12, 5)
        registerDraw(data, "HPLabel",  "Text", 11, 5)
        applyProps(data.HPLabel, {
            Size = 11, Font = 2, Center = true, Outline = true,
            OutlineColor = RGB(0, 0, 0), ZIndex = 5,
        })

        local tracer = registerDraw(data, "Tracer", "Line", nil, 1)
        tracer.Thickness = 1.5
    end

    local function RemoveESP(player)
        local data = State.ESPObjects[player]
        if not data then return end

        if data.CharacterAddedConn    then data.CharacterAddedConn:Disconnect() end
        if data.CharacterRemovingConn then data.CharacterRemovingConn:Disconnect() end
        if data.ChildAddedConn        then data.ChildAddedConn:Disconnect() end
        if data.FolderRemovedConn     then data.FolderRemovedConn:Disconnect() end

        if data.Highlight then data.Highlight:Destroy() end

        for i = 1, #data._drawList do
            poolRelease(data._drawList[i])
        end
        table.clear(data._drawList)
        table.clear(data._c)

        State.ESPObjects[player]              = nil
        State.HealthCache[player.UserId]      = nil
        State.WeaponCache[player]             = nil
        State.VelocityTracker[player.UserId]  = nil
        State.AR2CharacterCache[player.UserId] = nil
    end

    local function SetupChams(player)
        if player == LocalPlayer then return end

        local function findCharModel(playerRef)
            local charFolder = Workspace:FindFirstChild("Characters")
            if charFolder then
                local byName = charFolder:FindFirstChild(playerRef.Name)
                if byName and byName:IsA("Model") then return safeRef(byName) end
                for _, model in ipairs(charFolder:GetChildren()) do
                    if model:IsA("Model") and Players:GetPlayerFromCharacter(model) == playerRef then
                        return safeRef(model)
                    end
                end
            end
            return playerRef.Character and safeRef(playerRef.Character) or nil
        end

        local function handleCharacter(character)
            local data = State.ESPObjects[player]
            if not data then return end
            if data.ChildAddedConn then
                data.ChildAddedConn:Disconnect()
                data.ChildAddedConn = nil
            end
            local newRoot = character:FindFirstChild("HumanoidRootPart")
            local newHead = character:FindFirstChild("Head")
            data.Character = character
            data.Humanoid  = character:FindFirstChildOfClass("Humanoid")
            data.Root      = newRoot
            data.Head      = newHead
            data._chamVis  = true
            data._nextChamVis = 0
            if data.Highlight then
                local hl = data.Highlight
                if not pcall(function() hl.Parent = character end) then
                    hl = Instance.new("Highlight")
                    hl.FillColor           = globals.Chams.Color
                    hl.FillTransparency    = globals.Chams.FillTransparency
                    hl.OutlineColor        = globals.Chams.OutlineColor
                    hl.OutlineTransparency = globals.Chams.OutlineTransparency
                    hl.Enabled             = false
                    pcall(function() hl.Parent = character end)
                    data.Highlight = hl
                end
                hl.Enabled        = globals.Chams.Enabled
                data._highlightOn = globals.Chams.Enabled
                data._allHidden   = false
            end
            if not (data.Humanoid and data.Root and data.Head) then
                local conn
                conn = character.ChildAdded:Connect(function(child)
                    if child:IsA("Humanoid") then data.Humanoid = child
                    elseif child.Name == "HumanoidRootPart" then data.Root = child
                    elseif child.Name == "Head" then data.Head = child end
                    if data.Humanoid and data.Root and data.Head then
                        conn:Disconnect()
                        data.ChildAddedConn = nil
                    end
                end)
                data.ChildAddedConn = conn
            end
        end

        local function handleRemoving()
            local data = State.ESPObjects[player]
            if not data then return end
            if data.ChildAddedConn then
                data.ChildAddedConn:Disconnect()
                data.ChildAddedConn = nil
            end
            data.Character = nil
            data.Humanoid  = nil
            data.Root      = nil
            data.Head      = nil
            if data.Highlight then
                pcall(function()
                    data.Highlight.Enabled = false
                    data.Highlight.Parent  = nil
                end)
            end
            data._highlightOn = false
            State.HealthCache[player.UserId] = nil
            State.WeaponCache[player]        = nil
        end

        local data = State.ESPObjects[player]
        if not data then return end

        if data.CharacterAddedConn    then data.CharacterAddedConn:Disconnect() end
        if data.CharacterRemovingConn then data.CharacterRemovingConn:Disconnect() end

        data.CharacterAddedConn = player.CharacterAdded:Connect(function(char)
            task.wait(0.1)
            handleCharacter(findCharModel(player) or char)
        end)
        data.CharacterRemovingConn = player.CharacterRemoving:Connect(handleRemoving)

        local charFolder = Workspace:FindFirstChild("Characters")
        if charFolder then
            local model = findCharModel(player)
            if model then
                handleCharacter(model)
            else
                local watchConn
                watchConn = charFolder.ChildAdded:Connect(function(child)
                    if child:IsA("Model") and Players:GetPlayerFromCharacter(child) == player then
                        watchConn:Disconnect()
                        handleCharacter(child)
                    end
                end)
                data.ChildAddedConn = watchConn
            end

            if data.FolderRemovedConn then data.FolderRemovedConn:Disconnect() end
            data.FolderRemovedConn = charFolder.ChildRemoved:Connect(function(child)
                if child:IsA("Model") and Players:GetPlayerFromCharacter(child) == player then
                    handleRemoving()
                end
            end)
        end
    end

    local function setupPlayerESP(player)
        if player == LocalPlayer then return end
        if State.ESPObjects[player] then return end
        CreateESP(player)
        SetupChams(player)
    end

    local scheduleRebuildCache

    for _, player in ipairs(Players:GetPlayers()) do setupPlayerESP(player) end

    State.Connections.playerAddedConn = Players.PlayerAdded:Connect(function(player)
        if Ctx.Library and Ctx.Library.Notify then
            Ctx.Library:Notify(player.Name .. " joined the server", 4)
        end
        if scheduleRebuildCache then scheduleRebuildCache(1.0) end
        task.wait(0.5)
        if Players:FindFirstChild(player.Name) ~= player then return end
        setupPlayerESP(player)
    end)

    State.Connections.playerRemovingConn = Players.PlayerRemoving:Connect(function(player)
        if Ctx.Library and Ctx.Library.Notify then
            Ctx.Library:Notify(player.Name .. " left the server", 4)
        end
        if scheduleRebuildCache then scheduleRebuildCache(0.1) end
        RemoveESP(player)
    end)

    local function rebuildAR2CharacterCache()
        table.clear(State.AR2CharacterCache)
        if type(filtergc) ~= "function" then
            table.clear(State.HealthCache)
            return
        end

        local okGc, objects = pcall(filtergc, "table", { Keys = { "UserId", "Health" } })
        if not okGc or type(objects) ~= "table" then
            table.clear(State.HealthCache)
            return
        end

        for _, obj in next, objects do
            if type(obj) ~= "table" then continue end
            local uid     = rawget(obj, "UserId")
            local health  = rawget(obj, "Health")
            local isDead  = rawget(obj, "IsDead")
            if type(uid) == "number"
                and type(health) == "table"
                and type(rawget(health, "Value")) == "number"
                and type(rawget(health, "Max")) == "number"
                and rawget(health, "Value") > 0
                and isDead ~= true
            then
                local existing = State.AR2CharacterCache[uid]
                local existHP  = existing and rawget(rawget(existing, "Health") or {}, "Value") or -1
                if rawget(health, "Value") > existHP then
                    State.AR2CharacterCache[uid] = obj
                end
            end
        end
        table.clear(State.HealthCache)
    end

    task.defer(rebuildAR2CharacterCache)

    local cacheRebuildPending = false
    scheduleRebuildCache = function(delay)
        if cacheRebuildPending then return end
        cacheRebuildPending = true
        task.delay(delay, function()
            local ok, err = pcall(rebuildAR2CharacterCache)
            cacheRebuildPending = false
            if not ok then
                warn("[peripheral.wtf] AR2 character cache rebuild: " .. tostring(err))
            end
        end)
    end

    -- `now` is supplied by the caller: UpdateESP samples tick() once per frame
    -- and shares it with every entity instead of re-sampling per player.
    local function getCachedHealth(player, data, ar2Char, now)
        local uid = data._uid
        local c   = State.HealthCache[uid]
        if c and (now - c.t) < HEALTH_TTL then return c.hp, c.mhp end

        local hp, mhp = 0, 100
        if ar2Char then
            local ht = rawget(ar2Char, "Health")
            if type(ht) == "table" then
                hp  = tonumber(rawget(ht, "Value")) or 0
                mhp = tonumber(rawget(ht, "Max"))   or 100
            end
        end

        if hp == 0 and data.Humanoid then
            hp  = data.Humanoid.Health
            mhp = data.Humanoid.MaxHealth
        end

        mhp = mmax(mhp, 1)
        hp  = clamp(hp, 0, mhp)
        if c then
            c.hp, c.mhp, c.t = hp, mhp, now
        else
            State.HealthCache[uid] = { hp = hp, mhp = mhp, t = now }
        end
        return hp, mhp
    end

    local function getCachedWeapon(player, character, now)
        local c   = State.WeaponCache[player]
        if c and (now - c.t) < WEAPON_TTL then return c.nm, c.eq end

        local nm, eq = "Unarmed", false
        pcall(function()
            local folder = character:FindFirstChild("Equipped")
            if folder then
                local w = folder:FindFirstChildOfClass("Model")
                if w then nm = w.Name; eq = true end
            end
        end)
        if c then
            c.nm, c.eq, c.t = nm, eq, now
        else
            State.WeaponCache[player] = { nm = nm, eq = eq, t = now }
        end
        return nm, eq
    end

    local espActive = true
    local function UpdateESP(mousePos, vpX, vpY)
        local esp = globals.ESP

        State.RaycastCount       = 0
        State.AimbotRaycastCount = 0
        State.VisibilityFrame   += 1
        local frameId = State.VisibilityFrame
        local now = tick()

        if frameId % 300 == 0 then
            for part in next, State.VisibilityCache do
                if not part or not part.Parent then State.VisibilityCache[part] = nil end
            end
            for uid, c in next, State.HealthCache do
                if (now - c.t) > 2 then State.HealthCache[uid] = nil end
            end
            for plr, c in next, State.WeaponCache do
                if (now - c.t) > 2 then State.WeaponCache[plr] = nil end
            end
        end

        if not esp.Enabled then
            if espActive then
                espActive = false
                for _, data in next, State.ESPObjects do hideAll(data) end
            end
            return
        end
        espActive = true

        local Camera = Services.Camera
        if not Camera then return end

        local camCF     = Camera.CFrame
        local camPos    = camCF.Position
        local lookVec   = camCF.LookVector
        local rightVec  = camCF.RightVector
        local upVec     = camCF.UpVector
        local fov       = Camera.FieldOfView
        local vTan      = math.tan(math.rad(fov * 0.5))
        local aspect    = vpX / mmax(vpY, 1)

        local maxDist   = esp.MaxDistance
        local maxDistSq = maxDist * maxDist

        local showBox     = esp.Box
        local showFilled  = esp.BoxFilled
        local showCorner  = esp.CornerBox
        local showHPBar   = esp.HealthBar
        local showHPText  = esp.HealthText
        local showName    = esp.ShowName
        local showWeapon  = esp.EquippedItem
        local showDist    = esp.ShowDistance
        local showTracers = esp.Tracers

        local showChams = globals.Chams.Enabled
        local chamsFill, chamsColor, chamsOutC, chamsOutT, chamsVis, chamsTeam
        if showChams then
            local ch = globals.Chams
            chamsFill, chamsColor, chamsOutC, chamsOutT = ch.FillTransparency, ch.Color, ch.OutlineColor, ch.OutlineTransparency
            chamsVis, chamsTeam = ch.VisibleOnly, ch.TeamCheck
        end

        local boxColor    = esp.BoxColor
        local cornerColor = esp.CornerColor
        local tracerColor = esp.TracerColor
        local tracerOrigin = esp.TracerOrigin
        local nameColor   = esp.NameColor
        local hpLow, hpNorm = esp.HealthLowColor, esp.HealthNormalColor

        -- Frame-invariant projection constants, hoisted out of the player loop.
        -- tan/aspect/division are computed once per frame instead of per player.
        local vpXHalf = vpX * 0.5
        local vpYHalf = vpY * 0.5
        -- vTan (= tan(rad(FOV*0.5))) and aspect were computed above; reuse
        -- them here instead of re-running math.rad + math.tan for the same FOV.
        local tanHf   = mmax(vTan, 0.0001)
        -- FieldOfView of 0 makes tanHf == 0, which divides by zero below.
        local invTan  = 1 / tanHf
        local scaleX  = vpXHalf / (tanHf * aspect)
        local scaleY  = vpYHalf * invTan

        -- Tracer origin depends only on frame-invariant values (origin mode,
        -- viewport size, mouse position), so resolve it once per frame instead
        -- of per player.
        local tracerOx, tracerOy = vpXHalf, vpY
        if     tracerOrigin == "Center" then tracerOx, tracerOy = vpXHalf, vpYHalf
        elseif tracerOrigin == "Mouse"  then tracerOx, tracerOy = mousePos.X, mousePos.Y
        elseif tracerOrigin == "Top"    then tracerOx, tracerOy = vpXHalf, 0
        end

        for player, data in next, State.ESPObjects do
            local character = data.Character
            local humanoid  = data.Humanoid
            local root      = data.Root
            local head      = data.Head

            if not (character and character.Parent
                and humanoid and humanoid.Health > 0
                and root and root.Parent
                and head and head.Parent) then
                hideAll(data); continue
            end

            local rootPos = root.Position
            local dx = rootPos.X - camPos.X
            local dy = rootPos.Y - camPos.Y
            local dz = rootPos.Z - camPos.Z
            local distSq = dx * dx + dy * dy + dz * dz

            if distSq > maxDistSq then
                hideAll(data); continue
            end

            -- View-frustum cull in camera space. Rejects players outside the
            -- FOV cone (and behind the camera) using only dot products, so the
            -- relatively expensive WorldToViewportPoint is never called for
            -- them.
            local vz = dx * lookVec.X + dy * lookVec.Y + dz * lookVec.Z
            if vz <= 0.25 then
                hideAll(data); continue
            end
            local vx = dx * rightVec.X + dy * rightVec.Y + dz * rightVec.Z
            local vy = dx * upVec.X    + dy * upVec.Y    + dz * upVec.Z
            local vLimit = vz * vTan * 1.05
            local hLimit = vLimit * aspect * 1.05
            if vx < -hLimit or vx > hLimit or vy < -vLimit or vy > vLimit then
                hideAll(data); continue
            end

            -- Project the root to screen with distance-based throttling and manual projection.
            -- Close players update every frame; distant players update every 3 frames.
            -- Uses scalar math (no Vector3 allocations) and frame-hoisted tan/aspect constants.
            local nearRange = distSq <= FAR_RENDER_LIMIT_SQ
            local throttleInterval = nearRange and 0 or 0.05 -- ~3 frames at 60fps

            local topX, topY, botX, botY
            if now >= data._nextW2V or nearRange then
                data._nextW2V = now + throttleInterval

                -- Manual projection using camera-relative coordinates (faster than WorldToViewportPoint)
                -- Camera vectors are frame-hoisted (lookVec, rightVec, upVec); no CFrame re-read.
                local ty = rootPos.Y + TOP_OFF
                local rlx = rootPos.X - camPos.X
                local rly = ty - camPos.Y
                local rlz = rootPos.Z - camPos.Z

                local z = rlx * lookVec.X + rly * lookVec.Y + rlz * lookVec.Z
                if z <= 0 then
                    hideAll(data); continue
                end

                local x = rlx * rightVec.X + rly * rightVec.Y + rlz * rightVec.Z
                local y = rlx * upVec.X + rly * upVec.Y + rlz * upVec.Z

                -- Convert to screen coordinates using hoisted scale constants.
                topX = vpXHalf + x * scaleX / z
                topY = vpYHalf - y * scaleY / z

                data._cachedTop = { X = topX, Y = topY }

                botX, botY = topX, topY
                if nearRange or showDist or showWeapon or showTracers then
                    local bty = rootPos.Y - BOT_OFF
                    local brlx = rootPos.X - camPos.X
                    local brly = bty - camPos.Y
                    local brlz = rootPos.Z - camPos.Z

                    local botZ = brlx * lookVec.X + brly * lookVec.Y + brlz * lookVec.Z
                    if botZ <= 0 then
                        hideAll(data); continue
                    end

                    local botXWorld = brlx * rightVec.X + brly * rightVec.Y + brlz * rightVec.Z
                    local botYWorld = brlx * upVec.X + brly * upVec.Y + brlz * upVec.Z

                    botX = vpXHalf + botXWorld * scaleX / botZ
                    botY = vpYHalf - botYWorld * scaleY / botZ
                    data._cachedBot = { X = botX, Y = botY }
                end
            elseif data._cachedTop then
                -- Use cached projection for throttled updates
                topX, topY = data._cachedTop.X, data._cachedTop.Y
                if data._cachedBot then
                    botX, botY = data._cachedBot.X, data._cachedBot.Y
                else
                    botX, botY = topX, topY
                end
            else
                hideAll(data); continue
            end

            local height     = mabs(botY - topY)
            local width      = height * 0.5
            local left       = topX - width * 0.5
            local right      = topX + width * 0.5
            local top, bot   = topY, botY

            if right < -CULL_MARGIN or left > vpX + CULL_MARGIN
                or bot < -CULL_MARGIN or top > vpY + CULL_MARGIN then
                hideAll(data); continue
            end

            if showChams and data.Highlight then
                local use = true
                if chamsTeam and ESP.IsTeammate(player) then use = false end
                if use and chamsVis then
                    if now >= data._nextChamVis then
                        data._chamVis = IsVisible(head, character, camPos, false)
                        data._nextChamVis = now + 0.12
                    end
                    use = data._chamVis
                end
                if data._chamColor ~= chamsColor then
                    data._chamColor = chamsColor
                    data.Highlight.FillColor = chamsColor
                end
                if data._chamFill ~= chamsFill then
                    data._chamFill = chamsFill
                    data.Highlight.FillTransparency = chamsFill
                end
                if data._chamOutColor ~= chamsOutC then
                    data._chamOutColor = chamsOutC
                    data.Highlight.OutlineColor = chamsOutC
                end
                if data._chamOutTrans ~= chamsOutT then
                    data._chamOutTrans = chamsOutT
                    data.Highlight.OutlineTransparency = chamsOutT
                end
                if data._highlightOn ~= use then
                    data._highlightOn = use
                    data.Highlight.Enabled = use
                    if use then data._allHidden = false end
                end
            elseif data._highlightOn then
                data._highlightOn = false
                if data.Highlight then data.Highlight.Enabled = false end
            end

            local hpRatio, hpCol, hpText
            if nearRange and (showHPBar or showHPText) then
                local ar2Char = State.AR2CharacterCache[data._uid]
                local hp, mhp = getCachedHealth(player, data, ar2Char, now)
                hpRatio = hp / mhp

                local bucket = mfloor(hpRatio * 20)
                if bucket ~= data._hpBucket then
                    data._hpBucket = bucket
                    data._hpCol = hpLow:Lerp(hpNorm, bucket / 20)
                end
                hpCol = data._hpCol

                if showHPText then
                    local hpI, mhpI = mfloor(hp), mfloor(mhp)
                    if hpI ~= data._hpInt or mhpI ~= data._mhpInt then
                        data._hpInt, data._mhpInt = hpI, mhpI
                        data._hpStr = hpI .. "/" .. mhpI
                    end
                    hpText = data._hpStr
                end
            end

            if showBox and nearRange then
                drawLine(data, data.BoxTop,    left,  top, right, top, boxColor)
                drawLine(data, data.BoxBottom, left,  bot, right, bot, boxColor)
                drawLine(data, data.BoxLeft,   left,  top, left,  bot, boxColor)
                drawLine(data, data.BoxRight,  right, top, right, bot, boxColor)
            else
                setVis(data, data.BoxTop, false)
                setVis(data, data.BoxBottom, false)
                setVis(data, data.BoxLeft, false)
                setVis(data, data.BoxRight, false)
            end

            if showFilled and nearRange then
                setColor(data, data.BoxFilled, boxColor)
                -- Change-gate the quad points exactly like drawLine gates
                -- Line.From/To: identical renders, fewer V2 allocations and
                -- property writes while the box is stationary.
                local fc = propCache(data, data.BoxFilled)
                if fc.qax ~= left or fc.qay ~= top then
                    fc.qax, fc.qay = left, top
                    setrenderproperty(data.BoxFilled, "PointA", V2(left, top))
                end
                if fc.qbx ~= right or fc.qby ~= top then
                    fc.qbx, fc.qby = right, top
                    setrenderproperty(data.BoxFilled, "PointB", V2(right, top))
                end
                if fc.qcx ~= right or fc.qcy ~= bot then
                    fc.qcx, fc.qcy = right, bot
                    setrenderproperty(data.BoxFilled, "PointC", V2(right, bot))
                end
                if fc.qdx ~= left or fc.qdy ~= bot then
                    fc.qdx, fc.qdy = left, bot
                    setrenderproperty(data.BoxFilled, "PointD", V2(left, bot))
                end
                setVis(data, data.BoxFilled, true)
            else
                setVis(data, data.BoxFilled, false)
            end

            if showCorner and nearRange then
                local cw = mmax(height * 0.07, (right - left) * 0.25)
                local ch = mmax(height * 0.07, (bot - top) * 0.25)
                drawLine(data, data.CornerTLH, left,  top, left + cw, top, cornerColor)
                drawLine(data, data.CornerTLV, left,  top, left,  top + ch, cornerColor)
                drawLine(data, data.CornerTRH, right, top, right - cw, top, cornerColor)
                drawLine(data, data.CornerTRV, right, top, right,  top + ch, cornerColor)
                drawLine(data, data.CornerBLH, left,  bot, left + cw, bot, cornerColor)
                drawLine(data, data.CornerBLV, left,  bot, left,  bot - ch, cornerColor)
                drawLine(data, data.CornerBRH, right, bot, right - cw, bot, cornerColor)
                drawLine(data, data.CornerBRV, right, bot, right,  bot - ch, cornerColor)
            else
                setVis(data, data.CornerTLH, false); setVis(data, data.CornerTLV, false)
                setVis(data, data.CornerTRH, false); setVis(data, data.CornerTRV, false)
                setVis(data, data.CornerBLH, false); setVis(data, data.CornerBLV, false)
                setVis(data, data.CornerBRH, false); setVis(data, data.CornerBRV, false)
            end

            if hpRatio then
                if showHPBar then
                    local barX    = left - 6
                    local fillTop = bot - (bot - top) * hpRatio
                    drawLine(data, data.HPBarBG, barX, top, barX, bot, BLACK)
                    drawLine(data, data.HPBar, barX, fillTop, barX, bot, hpCol)
                else
                    setVis(data, data.HPBarBG, false)
                    setVis(data, data.HPBar, false)
                end
                if showHPText then
                    drawText(data, data.HPLabel, hpText, hpCol, left - 18, top + (bot - top) * 0.5 - 5)
                else
                    setVis(data, data.HPLabel, false)
                end
            else
                setVis(data, data.HPBarBG, false)
                setVis(data, data.HPBar, false)
                setVis(data, data.HPLabel, false)
            end

            local cx = topX

            if showName then
                drawText(data, data.NameDraw, data._nameText, nameColor, cx, top - 16)
            else
                setVis(data, data.NameDraw, false)
            end

            local labelY = bot + 2

            if showWeapon then
                local nm = getCachedWeapon(player, character, now)
                drawText(data, data.WeapDraw, nm, TEXT_GREY, cx, labelY)
                labelY = labelY + 13
            else
                setVis(data, data.WeapDraw, false)
            end

            if showDist then
                local dInt = mfloor(msqrt(distSq))
                if dInt ~= data._distInt then
                    data._distInt = dInt
                    data._distStr = dInt .. "m"
                end
                drawText(data, data.DistDraw, data._distStr, TEXT_GREY, cx, labelY)
            else
                setVis(data, data.DistDraw, false)
            end

            if showTracers then
                local rootX = topX + (botX - topX) * ROOT_FRAC
                local rootY = topY + (botY - topY) * ROOT_FRAC
                drawLine(data, data.Tracer, tracerOx, tracerOy, rootX, rootY, tracerColor)
            else
                setVis(data, data.Tracer, false)
            end
        end
    end

    ESP.RemoveESP       = RemoveESP
    ESP.UpdateESP       = UpdateESP
    ESP.PoolAcquire     = poolAcquire
    ESP.PoolRelease     = poolRelease
    ESP.clearDrawPool   = clearDrawPool
end
