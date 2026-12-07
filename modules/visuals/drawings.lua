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

    local function hideCrosshair()
        for _, l in ipairs(State.chLines) do setrenderproperty(l, "Visible", false) end
        setrenderproperty(State.chDot,           "Visible", false)
        setrenderproperty(State.chDotOutline,    "Visible", false)
        setrenderproperty(State.chCircle,        "Visible", false)
        setrenderproperty(State.chCircleOutline, "Visible", false)
    end

    local function drawCrosshair()
        if not globals.Crosshair.Enabled then
            hideCrosshair()
            setrenderproperty(State.visText, "Visible", false)
            return
        end

        local Camera = Services.Camera
        if not Camera or not Camera.ViewportSize then return end

        local center = globals.Crosshair.FollowMouse
            and UserInputService:GetMouseLocation()
            or  V2(Camera.ViewportSize.X / 2, Camera.ViewportSize.Y / 2)

        local s     = globals.Crosshair.Size
        local g     = globals.Crosshair.Gap
        local col   = globals.Crosshair.Color
        local ocol  = globals.Crosshair.OutlineColor
        local thick = globals.Crosshair.Thickness
        local style = globals.Crosshair.Style

        State.spinAngle = globals.Crosshair.Spin and (State.spinAngle + 2) % 360 or 0
        local angle = math.rad(State.spinAngle)

        hideCrosshair()

        local function setLine(idx, from, to, color, thickness)
            local l = State.chLines[idx]
            setrenderproperty(l, "From",      from)
            setrenderproperty(l, "To",        to)
            setrenderproperty(l, "Color",     color)
            setrenderproperty(l, "Thickness", thickness)
            setrenderproperty(l, "Visible",   true)
        end

        local function rotatePoint(p, a)
            local dx, dy = p.X - center.X, p.Y - center.Y
            local c, s_  = math.cos(a), math.sin(a)
            return V2(center.X + dx * c - dy * s_, center.Y + dx * s_ + dy * c)
        end

        if style == "Cross" or style == "TCross" then
            local offsets = {
                { V2(-s - g, 0), V2(-g, 0) },
                { V2(g, 0),      V2(s + g, 0) },
                { V2(0, -s - g), V2(0, -g) },
                { V2(0, g),      V2(0, s + g) },
            }
            if style == "TCross" then table.remove(offsets, 3) end

            if globals.Crosshair.Outline then
                for i, pair in ipairs(offsets) do
                    setLine(i, rotatePoint(center + pair[1], angle), rotatePoint(center + pair[2], angle), ocol, thick + 2)
                end
            end
            for i, pair in ipairs(offsets) do
                setLine(i + 4, rotatePoint(center + pair[1], angle), rotatePoint(center + pair[2], angle), col, thick)
            end

        elseif style == "Circle" then
            if globals.Crosshair.Outline then
                setrenderproperty(State.chCircleOutline, "Position",  center)
                setrenderproperty(State.chCircleOutline, "Radius",    s + 1)
                setrenderproperty(State.chCircleOutline, "Color",     ocol)
                setrenderproperty(State.chCircleOutline, "Thickness", thick + 2)
                setrenderproperty(State.chCircleOutline, "Visible",   true)
            end
            setrenderproperty(State.chCircle, "Position",  center)
            setrenderproperty(State.chCircle, "Radius",    s)
            setrenderproperty(State.chCircle, "Color",     col)
            setrenderproperty(State.chCircle, "Thickness", thick)
            setrenderproperty(State.chCircle, "Visible",   true)

        elseif style == "Dot" then
            if globals.Crosshair.Outline then
                setrenderproperty(State.chDotOutline, "Position",  center)
                setrenderproperty(State.chDotOutline, "Radius",    globals.Crosshair.DotSize + 1.5)
                setrenderproperty(State.chDotOutline, "Color",     ocol)
                setrenderproperty(State.chDotOutline, "Thickness", 1.5)
                setrenderproperty(State.chDotOutline, "Visible",   true)
            end
            setrenderproperty(State.chDot, "Position", center)
            setrenderproperty(State.chDot, "Radius",   globals.Crosshair.DotSize)
            setrenderproperty(State.chDot, "Color",    col)
            setrenderproperty(State.chDot, "Visible",  true)
        end

        if globals.Crosshair.Dot and (style == "Cross" or style == "TCross") then
            setrenderproperty(State.chDot, "Position", center)
            setrenderproperty(State.chDot, "Radius",   globals.Crosshair.DotSize)
            setrenderproperty(State.chDot, "Color",    col)
            setrenderproperty(State.chDot, "Visible",  true)
        end

        if globals.Crosshair.ShowVisibility and State.CurrentTargetPart then
            local data      = State.CurrentTarget and State.ESPObjects[State.CurrentTarget]
            local char      = data and data.Character
            local checkPart = (data and data.Head) or State.CurrentTargetPart

            local filterList = { LocalPlayer.Character }
            if char then filterList[#filterList + 1] = char end
            _crosshairVisRP.FilterDescendantsInstances = filterList

            local camPos  = Camera.CFrame.Position
            local result  = workspace:Raycast(camPos, checkPart.Position - camPos, _crosshairVisRP)
            local visible = result == nil

            setrenderproperty(State.visText, "Position", V2(center.X, center.Y + s + g + 25))
            setrenderproperty(State.visText, "Text",     visible and "Visible" or "Not visible")
            setrenderproperty(State.visText, "Color",    visible and RGB(0, 255, 0) or RGB(255, 0, 0))
            setrenderproperty(State.visText, "Visible",  true)
        else
            setrenderproperty(State.visText, "Visible", false)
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
