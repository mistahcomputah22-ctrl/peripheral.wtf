--!optimize 2
--!nocheck

return function(Ctx)
    local Services         = Ctx.Services
    local RunService       = Services.RunService
    local UserInputService = Services.UserInputService
    local LocalPlayer      = Services.LocalPlayer
    local V2               = Ctx.Math.V2
    local RGB              = Ctx.Math.RGB
    local State            = Ctx.State
    local globals          = Ctx.globals
    local applyProps       = Ctx.Utils.applyProps
    local Visuals          = Ctx.Visuals

    local function makeLine(zindex)
        local l = Drawing.new("Line")
        l.Visible   = false
        l.Thickness = 1
        l.ZIndex    = zindex or 1
        return l
    end

    local function makeQuad()
        local q = Drawing.new("Quad")
        q.Visible      = false
        q.Filled       = true
        q.Transparency = 0.6
        q.ZIndex       = 0
        return q
    end

    local function makeText(size, zindex)
        local t = Drawing.new("Text")
        t.Size         = size or 13
        t.Font         = 2
        t.Center       = true
        t.Outline      = true
        t.OutlineColor = RGB(0, 0, 0)
        t.ZIndex       = zindex or 5
        t.Visible      = false
        return t
    end

    local function initDrawings()
        local silentVisParams = RaycastParams.new()
        silentVisParams.FilterType = Enum.RaycastFilterType.Blacklist

        applyProps(State.FOVCircle, {
            Visible   = false,
            Thickness = 1.5,
            NumSides  = 64,
            Filled    = false,
            Color     = RGB(0, 0, 255),
        })

        applyProps(State.SnapLine, {
            Visible   = false,
            Color     = RGB(0, 0, 255),
            Thickness = 1.5,
            ZIndex    = 2,
        })

        for i = 1, 8 do
            State.chLines[i] = applyProps(Drawing.new("Line"), {
                Visible   = false,
                Thickness = 1.5,
                ZIndex    = 3,
            })
        end

        applyProps(State.chDot,           { Visible = false, Filled = true,  ZIndex = 5, NumSides = 16 })
        applyProps(State.chDotOutline,    { Visible = false, Filled = false, ZIndex = 4, NumSides = 16 })
        applyProps(State.chCircle,        { Visible = false, Filled = false, ZIndex = 5, NumSides = 64 })
        applyProps(State.chCircleOutline, { Visible = false, Filled = false, ZIndex = 4, NumSides = 64 })

        applyProps(State.visText, {
            Visible      = false,
            Size         = 14,
            Font         = 2,
            Center       = true,
            Outline      = true,
            OutlineColor = RGB(0, 0, 0),
            ZIndex       = 10,
        })

        return silentVisParams
    end

    local silentVisParams = initDrawings()

    local function tweenNumber(from, to, duration, callback)
        local startTime = tick()
        local conn
        conn = RunService.Heartbeat:Connect(function()
            local alpha = math.clamp((tick() - startTime) / duration, 0, 1)
            callback(from + (to - from) * alpha)
            if alpha >= 1 then conn:Disconnect() end
        end)
    end

    local function bulletTracer(origin, position, transparency, color, lifetime)
        local terrain = workspace.Terrain
        local a0 = Instance.new("Attachment")
        local a1 = Instance.new("Attachment")
        a0.Position = origin
        a1.Position = position
        a0.Parent   = terrain
        a1.Parent   = terrain

        local beam = Instance.new("Beam")
        beam.FaceCamera    = true
        beam.LightEmission = 1
        beam.Texture       = "rbxassetid://2382169232"
        beam.Width0        = 0.2
        beam.Width1        = 0.2
        beam.Color         = ColorSequence.new(color)
        beam.Transparency  = NumberSequence.new(transparency)
        beam.Attachment0   = a0
        beam.Attachment1   = a1
        beam.Parent        = terrain

        local half = lifetime / 2
        task.delay(half, function()
            tweenNumber(transparency, 1, half, function(t)
                if beam.Parent then beam.Transparency = NumberSequence.new(t) end
            end)
            task.delay(half, function()
                beam:Destroy()
                a0:Destroy()
                a1:Destroy()
            end)
        end)
    end

    local _crosshairVisRP = RaycastParams.new()
    _crosshairVisRP.FilterType = Enum.RaycastFilterType.Blacklist

    local VIS_GREEN = RGB(0, 255, 0)
    local VIS_RED   = RGB(255, 0, 0)

    -- Only touch a Drawing property when its value actually changed, so a
    -- static crosshair costs zero property writes per frame.
    local propCache = {}
    local function setProp(obj, prop, value)
        local c = propCache[obj]
        if not c then
            c = {}
            propCache[obj] = c
        end
        if c[prop] ~= value then
            c[prop] = value
            setrenderproperty(obj, prop, value)
        end
    end

    -- Offsets only depend on size/gap, so rebuild them when those change.
    local crossGeo = { s = nil, g = nil, ax = {}, ay = {}, bx = {}, by = {} }
    local function updateCrossGeo(s, g)
        local c = crossGeo
        if c.s == s and c.g == g then return end
        c.s, c.g = s, g
        local ax, ay, bx, by = c.ax, c.ay, c.bx, c.by
        ax[1], ay[1], bx[1], by[1] = -s - g, 0, -g, 0
        ax[2], ay[2], bx[2], by[2] =  g, 0,  s + g, 0
        ax[3], ay[3], bx[3], by[3] =  0, -s - g, 0, -g
        ax[4], ay[4], bx[4], by[4] =  0, g, 0, s + g
    end

    -- Reuse endpoint Vector2s while the crosshair is stationary instead of
    -- allocating a fresh pair for every line on every frame.
    local endpointCache = {}
    local function endpoint(idx, cx, cy, dx, dy)
        local c = endpointCache[idx]
        if not c then
            c = { cx = cx, cy = cy, dx = dx, dy = dy, v = V2(cx + dx, cy + dy) }
            endpointCache[idx] = c
        elseif c.cx ~= cx or c.cy ~= cy or c.dx ~= dx or c.dy ~= dy then
            c.cx, c.cy, c.dx, c.dy = cx, cy, dx, dy
            c.v = V2(cx + dx, cy + dy)
        end
        return c.v
    end

    local function hideCrosshair()
        for i = 1, 8 do setProp(State.chLines[i], "Visible", false) end
        setProp(State.chDot,           "Visible", false)
        setProp(State.chDotOutline,    "Visible", false)
        setProp(State.chCircle,        "Visible", false)
        setProp(State.chCircleOutline, "Visible", false)
    end

    local _visFilter = {}

    local function drawCrosshair()
        if not globals.Crosshair.Enabled then
            hideCrosshair()
            setProp(State.visText, "Visible", false)
            return
        end

        local Camera = Services.Camera
        if not Camera or not Camera.ViewportSize then return end

        local cfg = globals.Crosshair
        local vp  = Camera.ViewportSize
        local center = cfg.FollowMouse
            and UserInputService:GetMouseLocation()
            or  V2(vp.X / 2, vp.Y / 2)
        local cx, cy = center.X, center.Y

        local s     = cfg.Size
        local g     = cfg.Gap
        local col   = cfg.Color
        local ocol  = cfg.OutlineColor
        local thick = cfg.Thickness
        local style = cfg.Style

        State.spinAngle = cfg.Spin and (State.spinAngle + 2) % 360 or 0
        local cosA, sinA = 1, 0
        if cfg.Spin then
            local a = math.rad(State.spinAngle)
            cosA, sinA = math.cos(a), math.sin(a)
        end

        updateCrossGeo(s, g)

        local function setLine(idx, from, to, color, thickness)
            local l = State.chLines[idx]
            setProp(l, "From",      from)
            setProp(l, "To",        to)
            setProp(l, "Color",     color)
            setProp(l, "Thickness", thickness)
            setProp(l, "Visible",   true)
        end

        local geo = crossGeo
        local function drawPair(lineIdx, ai, color, thickness)
            local dx1, dy1 = geo.ax[ai], geo.ay[ai]
            local dx2, dy2 = geo.bx[ai], geo.by[ai]
            local rx1 = dx1 * cosA - dy1 * sinA
            local ry1 = dx1 * sinA + dy1 * cosA
            local rx2 = dx2 * cosA - dy2 * sinA
            local ry2 = dx2 * sinA + dy2 * cosA
            setLine(
                lineIdx,
                endpoint(lineIdx * 2 - 1, cx, cy, rx1, ry1),
                endpoint(lineIdx * 2,     cx, cy, rx2, ry2),
                color, thickness
            )
        end

        if style == "Cross" or style == "TCross" then
            local pairsToDraw = style == "TCross" and 3 or 4
            if cfg.Outline then
                for i = 1, pairsToDraw do drawPair(i, i, ocol, thick + 2) end
            else
                for i = 1, 4 do setProp(State.chLines[i], "Visible", false) end
            end
            for i = 1, pairsToDraw do drawPair(i + 4, i, col, thick) end
            for i = pairsToDraw + 1, 4 do
                setProp(State.chLines[i],     "Visible", false)
                setProp(State.chLines[i + 4], "Visible", false)
            end

            setProp(State.chCircle,        "Visible", false)
            setProp(State.chCircleOutline, "Visible", false)

            if cfg.Dot then
                setProp(State.chDot, "Position", center)
                setProp(State.chDot, "Radius",   cfg.DotSize)
                setProp(State.chDot, "Color",    col)
                setProp(State.chDot, "Visible",  true)
            else
                setProp(State.chDot, "Visible", false)
            end
            if cfg.Dot and cfg.Outline then
                setProp(State.chDotOutline, "Position",  center)
                setProp(State.chDotOutline, "Radius",    cfg.DotSize + 1.5)
                setProp(State.chDotOutline, "Color",     ocol)
                setProp(State.chDotOutline, "Thickness", 1.5)
                setProp(State.chDotOutline, "Visible",   true)
            else
                setProp(State.chDotOutline, "Visible", false)
            end

        elseif style == "Circle" then
            for i = 1, 8 do setProp(State.chLines[i], "Visible", false) end
            setProp(State.chDot,        "Visible", false)
            setProp(State.chDotOutline, "Visible", false)

            if cfg.Outline then
                setProp(State.chCircleOutline, "Position",  center)
                setProp(State.chCircleOutline, "Radius",    s + 1)
                setProp(State.chCircleOutline, "Color",     ocol)
                setProp(State.chCircleOutline, "Thickness", thick + 2)
                setProp(State.chCircleOutline, "Visible",   true)
            else
                setProp(State.chCircleOutline, "Visible", false)
            end
            setProp(State.chCircle, "Position",  center)
            setProp(State.chCircle, "Radius",    s)
            setProp(State.chCircle, "Color",     col)
            setProp(State.chCircle, "Thickness", thick)
            setProp(State.chCircle, "Visible",   true)

        elseif style == "Dot" then
            for i = 1, 8 do setProp(State.chLines[i], "Visible", false) end
            setProp(State.chCircle,        "Visible", false)
            setProp(State.chCircleOutline, "Visible", false)

            if cfg.Outline then
                setProp(State.chDotOutline, "Position",  center)
                setProp(State.chDotOutline, "Radius",    cfg.DotSize + 1.5)
                setProp(State.chDotOutline, "Color",     ocol)
                setProp(State.chDotOutline, "Thickness", 1.5)
                setProp(State.chDotOutline, "Visible",   true)
            else
                setProp(State.chDotOutline, "Visible", false)
            end
            setProp(State.chDot, "Position", center)
            setProp(State.chDot, "Radius",   cfg.DotSize)
            setProp(State.chDot, "Color",    col)
            setProp(State.chDot, "Visible",  true)
        else
            hideCrosshair()
        end

        if cfg.ShowVisibility and State.CurrentTargetPart then
            local data      = State.CurrentTarget and State.ESPObjects[State.CurrentTarget]
            local char      = data and data.Character
            local checkPart = (data and data.Head) or State.CurrentTargetPart
            local now       = tick()

            -- Visibility changes slowly; 10 Hz is plenty and saves a raycast
            -- on every rendered frame.
            if checkPart ~= State._crosshairVisPart or now >= (State._crosshairVisNext or 0) then
                State._crosshairVisPart = checkPart
                State._crosshairVisNext = now + 0.1

                table.clear(_visFilter)
                _visFilter[1] = LocalPlayer.Character
                if char then _visFilter[2] = char end
                _crosshairVisRP.FilterDescendantsInstances = _visFilter

                local camPos  = Camera.CFrame.Position
                local result  = workspace:Raycast(camPos, checkPart.Position - camPos, _crosshairVisRP)
                local visible = result == nil
                State._crosshairVisResult = visible
                setProp(State.visText, "Text",  visible and "Visible" or "Not visible")
                setProp(State.visText, "Color", visible and VIS_GREEN or VIS_RED)
            end

            setProp(State.visText, "Position", V2(cx, cy + s + g + 25))
            setProp(State.visText, "Visible",  true)
        else
            State._crosshairVisPart = nil
            State._crosshairVisNext = 0
            setProp(State.visText, "Visible", false)
        end
    end

    Visuals.silentVisParams = silentVisParams
    Visuals.makeLine        = makeLine
    Visuals.makeQuad        = makeQuad
    Visuals.makeText        = makeText
    Visuals.tweenNumber     = tweenNumber
    Visuals.bulletTracer    = bulletTracer
    Visuals.drawCrosshair   = drawCrosshair
end
