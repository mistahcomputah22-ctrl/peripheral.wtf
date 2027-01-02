--!optimize 2
--!nocheck

if getgenv().CheatLoaded then
    return print("[peripheral.wtf] Already Loaded!")
end

if type(getconnections) == "function" then
    local okConns, conns = pcall(getconnections, game:GetService("ScriptContext").Error)
    if okConns and type(conns) == "table" then
        for _, connection in next, conns do
            pcall(function() connection:Disable() end)
        end
    end
end

-- peripheral.wtf consolidated loader
--
-- Every module source is inlined below as a Lua string chunk and compiled
-- with loadstring(). This removes the readfile() dependency entirely: the
-- executor's readfile resolves from its own download cache rather than real
-- disk, so newly added module files (e.g. modules/combat/melee.lua) were
-- missing with "Module file not found". Embedding the sources avoids that.
--
-- Load order: ui/library.lua first (raw script; exports getgenv().library),
-- then core/module files as loadstring() chunks, ui/setup.lua last.
--


local INLINE = {
    ["ui/library.lua"] = [=[
-- Modified support for Krnl and others

--LIBRARY START
--Services
getgenv().runService = game:GetService"RunService"
getgenv().textService = game:GetService"TextService"
getgenv().inputService = game:GetService"UserInputService"
getgenv().tweenService = game:GetService"TweenService"

-- Same service objects, but closure bodies read upvalues instead of globals
-- on every input event / RenderStepped frame. Nothing reassigns these.
local runService = getgenv().runService
local textService = getgenv().textService
local inputService = getgenv().inputService

if getgenv().library then
    pcall(function() getgenv().library:Unload() end)
end

local library = {design = getgenv().design == "kali" and "kali" or "uwuware", tabs = {}, draggable = true, flags = {}, title = "CheatX", open = false, popup = nil, instances = {}, connections = {}, options = {}, notifications = {}, tabSize = 0, theme = {}, foldername = "cheatx_cnfgs", fileext = ".txt"}
getgenv().library = library

--Locals
local dragging, dragInput, dragStart, startPos, dragObject

local blacklistedKeys = { --add or remove keys if you find the need to
    Enum.KeyCode.Unknown,Enum.KeyCode.W,Enum.KeyCode.A,Enum.KeyCode.S,Enum.KeyCode.D,Enum.KeyCode.Slash,Enum.KeyCode.Tab,Enum.KeyCode.Escape
}
local whitelistedMouseinputs = { --add or remove mouse inputs if you find the need to
    Enum.UserInputType.MouseButton1,Enum.UserInputType.MouseButton2,Enum.UserInputType.MouseButton3
}

-- Tips are fixed at widget construction and font metrics never change, so
-- each distinct tip is measured once instead of on every hover event.
local tipWidths = {}
local function getTipWidth(tip)
    local w = tipWidths[tip]
    if w == nil then
        w = textService:GetTextSize(tip, 15, Enum.Font.Code, Vector2.new(9e9, 9e9)).X
        tipWidths[tip] = w
    end
    return w
end

--Functions
library.round = function(num, bracket)
    if typeof(num) == "Vector2" then
        return Vector2.new(library.round(num.X), library.round(num.Y))
    elseif typeof(num) == "Vector3" then
        return Vector3.new(library.round(num.X), library.round(num.Y), library.round(num.Z))
    elseif typeof(num) == "Color3" then
        return library.round(num.r * 255), library.round(num.g * 255), library.round(num.b * 255)
    else
        return num - num % (bracket or 1);
    end
end

--From: https://devforum.roblox.com/t/how-to-create-a-simple-rainbow-effect-using-tweenService/221849/2
-- 20 Hz is plenty for a hue cycle; an every-frame wait() here burned a
-- fromHSV + tick per frame even with no chroma elements and the menu closed.
local chromaColor
spawn(function()
    while library do
        chromaColor = Color3.fromHSV(tick() % 6 / 6, 1, 1)
        task.wait(0.05)
    end
end)

function library:Create(class, properties)
    properties = properties or {}
    if not class then return end
    local a = class == "Square" or class == "Line" or class == "Text" or class == "Quad" or class == "Circle" or class == "Triangle"
    local t = a and Drawing or Instance
    local inst = t.new(class)
    for property, value in next, properties do
        inst[property] = value
    end
    table.insert(self.instances, {object = inst, method = a})
    return inst
end

function library:AddConnection(connection, name, callback)
    callback = type(name) == "function" and name or callback
    connection = connection:connect(callback)
    if name ~= callback then
        self.connections[name] = connection
    else
        table.insert(self.connections, connection)
    end
    return connection
end

function library:Unload()
    for _, c in next, self.connections do
        c:Disconnect()
    end
    for _, i in next, self.instances do
        if i.method then
            pcall(function() i.object:Remove() end)
        else
            i.object:Destroy()
        end
    end
    for _, o in next, self.options do
        if o.type == "toggle" then
            coroutine.resume(coroutine.create(o.SetState, o))
        end
    end
    library = nil
    getgenv().library = nil
end

function library:LoadConfig(config)
    if table.find(self:GetConfigs(), config) then
        local Read, Config = pcall(function() return game:GetService"HttpService":JSONDecode(readfile(self.foldername .. "/" .. config .. self.fileext)) end)
        Config = Read and Config or {}
        for _, option in next, self.options do
            if option.hasInit then
                if option.type ~= "button" and option.flag and not option.skipflag then
                    if option.type == "toggle" then
                        spawn(function() option:SetState(Config[option.flag] == 1) end)
                    elseif option.type == "color" then
                        if Config[option.flag] then
                            spawn(function() option:SetColor(Config[option.flag]) end)
                            if option.trans then
                                spawn(function() option:SetTrans(Config[option.flag .. " Transparency"]) end)
                            end
                        end
                    elseif option.type == "bind" then
                        spawn(function() option:SetKey(Config[option.flag]) end)
                    else
                        spawn(function() option:SetValue(Config[option.flag]) end)
                    end
                end
            end
        end
    end
end

function library:SaveConfig(config)
    local Config = {}
    if table.find(self:GetConfigs(), config) then
        Config = game:GetService"HttpService":JSONDecode(readfile(self.foldername .. "/" .. config .. self.fileext))
    end
    for _, option in next, self.options do
        if option.type ~= "button" and option.flag and not option.skipflag then
            if option.type == "toggle" then
                Config[option.flag] = option.state and 1 or 0
            elseif option.type == "color" then
                Config[option.flag] = {option.color.r, option.color.g, option.color.b}
                if option.trans then
                    Config[option.flag .. " Transparency"] = option.trans
                end
            elseif option.type == "bind" then
                if option.key ~= "none" then
                    Config[option.flag] = option.key
                end
            elseif option.type == "list" then
                Config[option.flag] = option.value
            else
                Config[option.flag] = option.value
            end
        end
    end
    writefile(self.foldername .. "/" .. config .. self.fileext, game:GetService"HttpService":JSONEncode(Config))
end

function library:GetConfigs()
    if type(isfolder) ~= "function" or type(listfiles) ~= "function" then
        return {}
    end
    if not isfolder(self.foldername) then
        if type(makefolder) == "function" then
            pcall(makefolder, self.foldername)
        end
        return {}
    end
    local okList, listing = pcall(listfiles, self.foldername)
    if not okList or type(listing) ~= "table" then
        return {}
    end
    local files = {}
    local a = 0
    local fileext = self.fileext
    local prefixWin = self.foldername .. "\\"
    local prefixNix = self.foldername .. "/"
    for i, v in next, listing do
        if type(v) == "string" and v:sub(#v - #fileext + 1, #v) == fileext then
            a = a + 1
            v = v:gsub(prefixWin, "")
            v = v:gsub(prefixNix, "")
            v = v:gsub(fileext, "")
            table.insert(files, a, v)
        end
    end
    return files
end

library.createLabel = function(option, parent)
    option.main = library:Create("TextLabel", {
        LayoutOrder = option.position,
        Position = UDim2.new(0, 6, 0, 0),
        Size = UDim2.new(1, -12, 0, 24),
        BackgroundTransparency = 1,
        TextSize = 15,
        Font = Enum.Font.Code,
        TextColor3 = Color3.new(1, 1, 1),
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        TextWrapped = true,
        Parent = parent
    })

    setmetatable(option, {__newindex = function(t, i, v)
        if i == "Text" then
            option.main.Text = tostring(v)
            option.main.Size = UDim2.new(1, -12, 0, textService:GetTextSize(option.main.Text, 15, Enum.Font.Code, Vector2.new(option.main.AbsoluteSize.X, 9e9)).Y + 6)
        end
    end})
    option.Text = option.text
end

library.createDivider = function(option, parent)
    option.main = library:Create("Frame", {
        LayoutOrder = option.position,
        Size = UDim2.new(1, 0, 0, 18),
        BackgroundTransparency = 1,
        Parent = parent
    })

    library:Create("Frame", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 0),
        Size = UDim2.new(1, -24, 0, 1),
        BackgroundColor3 = Color3.fromRGB(60, 60, 60),
        BorderColor3 = Color3.new(),
        Parent = option.main
    })

    option.title = library:Create("TextLabel", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(0.5, 0, 0.5, 0),
        BackgroundColor3 = Color3.fromRGB(30, 30, 30),
        BorderSizePixel = 0,
        TextColor3 =  Color3.new(1, 1, 1),
        TextSize = 15,
        Font = Enum.Font.Code,
        TextXAlignment = Enum.TextXAlignment.Center,
        Parent = option.main
    })

    setmetatable(option, {__newindex = function(t, i, v)
        if i == "Text" then
            if v then
                option.title.Text = tostring(v)
                option.title.Size = UDim2.new(0, textService:GetTextSize(option.title.Text, 15, Enum.Font.Code, Vector2.new(9e9, 9e9)).X + 12, 0, 20)
                option.main.Size = UDim2.new(1, 0, 0, 18)
            else
                option.title.Text = ""
                option.title.Size = UDim2.new()
                option.main.Size = UDim2.new(1, 0, 0, 6)
            end
        end
    end})
    option.Text = option.text
end

library.createToggle = function(option, parent)
    option.hasInit = true

    option.main = library:Create("Frame", {
        LayoutOrder = option.position,
        Size = UDim2.new(1, 0, 0, 20),
        BackgroundTransparency = 1,
        Parent = parent
    })

    local tickbox
    local tickboxOverlay
    if option.style then
        tickbox = library:Create("ImageLabel", {
            Position = UDim2.new(0, 6, 0, 4),
            Size = UDim2.new(0, 12, 0, 12),
            BackgroundTransparency = 1,
            Image = "rbxassetid://3570695787",
            ImageColor3 = Color3.new(),
            Parent = option.main
        })

        library:Create("ImageLabel", {
            AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.new(0.5, 0, 0.5, 0),
            Size = UDim2.new(1, -2, 1, -2),
            BackgroundTransparency = 1,
            Image = "rbxassetid://3570695787",
            ImageColor3 = Color3.fromRGB(60, 60, 60),
            Parent = tickbox
        })

        library:Create("ImageLabel", {
            AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.new(0.5, 0, 0.5, 0),
            Size = UDim2.new(1, -6, 1, -6),
            BackgroundTransparency = 1,
            Image = "rbxassetid://3570695787",
            ImageColor3 = Color3.fromRGB(40, 40, 40),
            Parent = tickbox
        })

        tickboxOverlay = library:Create("ImageLabel", {
            AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.new(0.5, 0, 0.5, 0),
            Size = UDim2.new(1, -6, 1, -6),
            BackgroundTransparency = 1,
            Image = "rbxassetid://3570695787",
            ImageColor3 = library.flags["Menu Accent Color"],
            Visible = option.state,
            Parent = tickbox
        })

        library:Create("ImageLabel", {
            AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.new(0.5, 0, 0.5, 0),
            Size = UDim2.new(1, 0, 1, 0),
            BackgroundTransparency = 1,
            Image = "rbxassetid://5941353943",
            ImageTransparency = 0.6,
            Parent = tickbox
        })

        table.insert(library.theme, tickboxOverlay)
    else
        tickbox = library:Create("Frame", {
            Position = UDim2.new(0, 6, 0, 4),
            Size = UDim2.new(0, 12, 0, 12),
            BackgroundColor3 = library.flags["Menu Accent Color"],
            BorderColor3 = Color3.new(),
            Parent = option.main
        })

        tickboxOverlay = library:Create("ImageLabel", {
            Size = UDim2.new(1, 0, 1, 0),
            BackgroundTransparency = option.state and 1 or 0,
            BackgroundColor3 = Color3.fromRGB(50, 50, 50),
            BorderColor3 = Color3.new(),
            Image = "rbxassetid://4155801252",
            ImageTransparency = 0.6,
            ImageColor3 = Color3.new(),
            Parent = tickbox
        })

        library:Create("ImageLabel", {
            Size = UDim2.new(1, 0, 1, 0),
            BackgroundTransparency = 1,
            Image = "rbxassetid://2592362371",
            ImageColor3 = Color3.fromRGB(60, 60, 60),
            ScaleType = Enum.ScaleType.Slice,
            SliceCenter = Rect.new(2, 2, 62, 62),
            Parent = tickbox
        })

        library:Create("ImageLabel", {
            Size = UDim2.new(1, -2, 1, -2),
            Position = UDim2.new(0, 1, 0, 1),
            BackgroundTransparency = 1,
            Image = "rbxassetid://2592362371",
            ImageColor3 = Color3.new(),
            ScaleType = Enum.ScaleType.Slice,
            SliceCenter = Rect.new(2, 2, 62, 62),
            Parent = tickbox
        })

        table.insert(library.theme, tickbox)
    end

    option.interest = library:Create("Frame", {
        Position = UDim2.new(0, 0, 0, 0),
        Size = UDim2.new(1, 0, 0, 20),
        BackgroundTransparency = 1,
        Parent = option.main
    })

    option.title = library:Create("TextLabel", {
        Position = UDim2.new(0, 24, 0, 0),
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Text = option.text,
        TextColor3 =  option.state and Color3.fromRGB(210, 210, 210) or Color3.fromRGB(180, 180, 180),
        TextSize = 15,
        Font = Enum.Font.Code,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = option.interest
    })

    option.interest.InputBegan:connect(function(input)
        if input.UserInputType.Name == "MouseButton1" then
            option:SetState(not option.state)
        end
        if input.UserInputType.Name == "MouseMovement" then
            if not library.warning and not library.slider then
                if option.style then
                    tickbox.ImageColor3 = library.flags["Menu Accent Color"]
                    --tweenService:Create(tickbox, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {ImageColor3 = library.flags["Menu Accent Color"]}):Play()
                else
                    tickbox.BorderColor3 = library.flags["Menu Accent Color"]
                    tickboxOverlay.BorderColor3 = library.flags["Menu Accent Color"]
                    --tweenService:Create(tickbox, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {BorderColor3 = library.flags["Menu Accent Color"]}):Play()
                    --tweenService:Create(tickboxOverlay, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {BorderColor3 = library.flags["Menu Accent Color"]}):Play()
                end
            end
            if option.tip then
                library.tooltip.Text = option.tip
                library.tooltip.Size = UDim2.new(0, getTipWidth(option.tip), 0, 20)
            end
        end
    end)

    option.interest.InputChanged:connect(function(input)
        if input.UserInputType.Name == "MouseMovement" then
            if option.tip then
                library.tooltip.Position = UDim2.new(0, input.Position.X + 26, 0, input.Position.Y + 36)
            end
        end
    end)

    option.interest.InputEnded:connect(function(input)
        if input.UserInputType.Name == "MouseMovement" then
            if option.style then
                tickbox.ImageColor3 = Color3.new()
                --tweenService:Create(tickbox, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {ImageColor3 = Color3.new()}):Play()
            else
                tickbox.BorderColor3 = Color3.new()
                tickboxOverlay.BorderColor3 = Color3.new()
                --tweenService:Create(tickbox, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {BorderColor3 = Color3.new()}):Play()
                --tweenService:Create(tickboxOverlay, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {BorderColor3 = Color3.new()}):Play()
            end
            library.tooltip.Position = UDim2.new(2)
        end
    end)

    function option:SetState(state, nocallback)
        state = typeof(state) == "boolean" and state
        state = state or false
        library.flags[self.flag] = state
        self.state = state
        option.title.TextColor3 = state and Color3.fromRGB(210, 210, 210) or Color3.fromRGB(160, 160, 160)
        if option.style then
            tickboxOverlay.Visible = state
        else
            tickboxOverlay.BackgroundTransparency = state and 1 or 0
        end
        if not nocallback then
            self.callback(state)
        end
    end

    if option.state ~= nil then
        delay(1, function()
            if library then
                option.callback(option.state)
            end
        end)
    end

    setmetatable(option, {__newindex = function(t, i, v)
        if i == "Text" then
            option.title.Text = tostring(v)
        end
    end})
end

library.createButton = function(option, parent)
    option.hasInit = true

    option.main = library:Create("Frame", {
        LayoutOrder = option.position,
        Size = UDim2.new(1, 0, 0, 28),
        BackgroundTransparency = 1,
        Parent = parent
    })

    option.title = library:Create("TextLabel", {
        AnchorPoint = Vector2.new(0.5, 1),
        Position = UDim2.new(0.5, 0, 1, -5),
        Size = UDim2.new(1, -12, 0, 20),
        BackgroundColor3 = Color3.fromRGB(50, 50, 50),
        BorderColor3 = Color3.new(),
        Text = option.text,
        TextColor3 = Color3.new(1, 1, 1),
        TextSize = 15,
        Font = Enum.Font.Code,
        Parent = option.main
    })

    library:Create("ImageLabel", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2592362371",
        ImageColor3 = Color3.fromRGB(60, 60, 60),
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(2, 2, 62, 62),
        Parent = option.title
    })

    library:Create("ImageLabel", {
        Size = UDim2.new(1, -2, 1, -2),
        Position = UDim2.new(0, 1, 0, 1),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2592362371",
        ImageColor3 = Color3.new(),
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(2, 2, 62, 62),
        Parent = option.title
    })

    library:Create("UIGradient", {
        Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0, Color3.fromRGB(180, 180, 180)),
            ColorSequenceKeypoint.new(1, Color3.fromRGB(253, 253, 253)),
        }),
        Rotation = -90,
        Parent = option.title
    })

    option.title.InputBegan:connect(function(input)
        if input.UserInputType.Name == "MouseButton1" then
            option.callback()
            if library then
                library.flags[option.flag] = true
            end
            if option.tip then
                library.tooltip.Text = option.tip
                library.tooltip.Size = UDim2.new(0, getTipWidth(option.tip), 0, 20)
            end
        end
        if input.UserInputType.Name == "MouseMovement" then
            if not library.warning and not library.slider then
                option.title.BorderColor3 = library.flags["Menu Accent Color"]
            end
        end
    end)

    option.title.InputChanged:connect(function(input)
        if input.UserInputType.Name == "MouseMovement" then
            if option.tip then
                library.tooltip.Position = UDim2.new(0, input.Position.X + 26, 0, input.Position.Y + 36)
            end
        end
    end)

    option.title.InputEnded:connect(function(input)
        if input.UserInputType.Name == "MouseMovement" then
            option.title.BorderColor3 = Color3.new()
            library.tooltip.Position = UDim2.new(2)
        end
    end)
end

library.createBind = function(option, parent)
    option.hasInit = true

    local binding
    local holding
    local Loop

    if option.sub then
        option.main = option:getMain()
    else
        option.main = option.main or library:Create("Frame", {
            LayoutOrder = option.position,
            Size = UDim2.new(1, 0, 0, 20),
            BackgroundTransparency = 1,
            Parent = parent
        })

        library:Create("TextLabel", {
            Position = UDim2.new(0, 6, 0, 0),
            Size = UDim2.new(1, -12, 1, 0),
            BackgroundTransparency = 1,
            Text = option.text,
            TextSize = 15,
            Font = Enum.Font.Code,
            TextColor3 = Color3.fromRGB(210, 210, 210),
            TextXAlignment = Enum.TextXAlignment.Left,
            Parent = option.main
        })
    end

    local bindinput = library:Create(option.sub and "TextButton" or "TextLabel", {
        Position = UDim2.new(1, -6 - (option.subpos or 0), 0, option.sub and 2 or 3),
        SizeConstraint = Enum.SizeConstraint.RelativeYY,
        BackgroundColor3 = Color3.fromRGB(30, 30, 30),
        BorderSizePixel = 0,
        TextSize = 15,
        Font = Enum.Font.Code,
        TextColor3 = Color3.fromRGB(160, 160, 160),
        TextXAlignment = Enum.TextXAlignment.Right,
        Parent = option.main
    })

    if option.sub then
        bindinput.AutoButtonColor = false
    end

    local interest = option.sub and bindinput or option.main
    local inContact
    interest.InputEnded:connect(function(input)
        if input.UserInputType.Name == "MouseButton1" then
            binding = true
            bindinput.Text = "[...]"
            bindinput.Size = UDim2.new(0, -textService:GetTextSize(bindinput.Text, 16, Enum.Font.Code, Vector2.new(9e9, 9e9)).X, 0, 16)
            bindinput.TextColor3 = library.flags["Menu Accent Color"]
        end
    end)

    library:AddConnection(inputService.InputBegan, function(input)
        if inputService:GetFocusedTextBox() then return end
        if binding then
            local key = (table.find(whitelistedMouseinputs, input.UserInputType) and not option.nomouse) and input.UserInputType
            option:SetKey(key or (not table.find(blacklistedKeys, input.KeyCode)) and input.KeyCode)
        else
            if (input.KeyCode.Name == option.key or input.UserInputType.Name == option.key) and not binding then
                if option.mode == "toggle" then
                    library.flags[option.flag] = not library.flags[option.flag]
                    option.callback(library.flags[option.flag], 0)
                else
                    library.flags[option.flag] = true
                    if Loop then Loop:Disconnect() option.callback(true, 0) end
                    Loop = library:AddConnection(runService.RenderStepped, function(step)
                        if not inputService:GetFocusedTextBox() then
                            option.callback(nil, step)
                        end
                    end)
                end
            end
        end
    end)

    library:AddConnection(inputService.InputEnded, function(input)
        if option.key ~= "none" then
            if input.KeyCode.Name == option.key or input.UserInputType.Name == option.key then
                if Loop then
                    Loop:Disconnect()
                    library.flags[option.flag] = false
                    option.callback(true, 0)
                end
            end
        end
    end)

    function option:SetKey(key)
        binding = false
        bindinput.TextColor3 = Color3.fromRGB(160, 160, 160)
        if Loop then Loop:Disconnect() library.flags[option.flag] = false option.callback(true, 0) end
        self.key = (key and key.Name) or key or self.key
        if self.key == "Backspace" then
            self.key = "none"
            bindinput.Text = "[NONE]"
        else
            local a = self.key
            if self.key:match"Mouse" then
                a = self.key:gsub("Button", ""):gsub("Mouse", "M")
            elseif self.key:match"Shift" or self.key:match"Alt" or self.key:match"Control" then
                a = self.key:gsub("Left", "L"):gsub("Right", "R")
            end
            bindinput.Text = "[" .. a:gsub("Control", "CTRL"):upper() .. "]"
        end
        bindinput.Size = UDim2.new(0, -textService:GetTextSize(bindinput.Text, 16, Enum.Font.Code, Vector2.new(9e9, 9e9)).X, 0, 16)
    end
    option:SetKey()
end

library.createSlider = function(option, parent)
    option.hasInit = true

    if option.sub then
        option.main = option:getMain()
        option.main.Size = UDim2.new(1, 0, 0, 42)
    else
        option.main = library:Create("Frame", {
            LayoutOrder = option.position,
            Size = UDim2.new(1, 0, 0, option.textpos and 24 or 40),
            BackgroundTransparency = 1,
            Parent = parent
        })
    end

    option.slider = library:Create("Frame", {
        Position = UDim2.new(0, 6, 0, (option.sub and 22 or option.textpos and 4 or 20)),
        Size = UDim2.new(1, -12, 0, 16),
        BackgroundColor3 = Color3.fromRGB(50, 50, 50),
        BorderColor3 = Color3.new(),
        Parent = option.main
    })

    library:Create("ImageLabel", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2454009026",
        ImageColor3 = Color3.new(),
        ImageTransparency = 0.8,
        Parent = option.slider
    })

    option.fill = library:Create("Frame", {
        BackgroundColor3 = library.flags["Menu Accent Color"],
        BorderSizePixel = 0,
        Parent = option.slider
    })

    library:Create("ImageLabel", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2592362371",
        ImageColor3 = Color3.fromRGB(60, 60, 60),
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(2, 2, 62, 62),
        Parent = option.slider
    })

    library:Create("ImageLabel", {
        Size = UDim2.new(1, -2, 1, -2),
        Position = UDim2.new(0, 1, 0, 1),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2592362371",
        ImageColor3 = Color3.new(),
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(2, 2, 62, 62),
        Parent = option.slider
    })

    -- option.text and option.suffix never change for a slider, so the label
    -- prefix is built once instead of on every drag event.
    local titlePrefix = (option.text == "nil" and "" or option.text .. ": ")

    option.title = library:Create("TextBox", {
        Position = UDim2.new((option.sub or option.textpos) and 0.5 or 0, (option.sub or option.textpos) and 0 or 6, 0, 0),
        Size = UDim2.new(0, 0, 0, (option.sub or option.textpos) and 14 or 18),
        BackgroundTransparency = 1,
        Text = titlePrefix .. option.value .. option.suffix,
        TextSize = (option.sub or option.textpos) and 14 or 15,
        Font = Enum.Font.Code,
        TextColor3 = Color3.fromRGB(210, 210, 210),
        TextXAlignment = Enum.TextXAlignment[(option.sub or option.textpos) and "Center" or "Left"],
        Parent = (option.sub or option.textpos) and option.slider or option.main
    })
    table.insert(library.theme, option.fill)

    library:Create("UIGradient", {
        Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0, Color3.fromRGB(115, 115, 115)),
            ColorSequenceKeypoint.new(1, Color3.new(1, 1, 1)),
        }),
        Rotation = -90,
        Parent = option.fill
    })

    if option.min >= 0 then
        option.fill.Size = UDim2.new((option.value - option.min) / (option.max - option.min), 0, 1, 0)
    else
        option.fill.Position = UDim2.new((0 - option.min) / (option.max - option.min), 0, 0, 0)
        option.fill.Size = UDim2.new(option.value / (option.max - option.min), 0, 1, 0)
    end

    local manualInput
    option.title.Focused:connect(function()
        if not manualInput then
            option.title:ReleaseFocus()
            option.title.Text = titlePrefix .. option.value .. option.suffix
        end
    end)

    option.title.FocusLost:connect(function()
        option.slider.BorderColor3 = Color3.new()
        if manualInput then
            if tonumber(option.title.Text) then
                option:SetValue(tonumber(option.title.Text))
            else
                option.title.Text = titlePrefix .. option.value .. option.suffix
            end
        end
        manualInput = false
    end)

    local interest = (option.sub or option.textpos) and option.slider or option.main
    interest.InputBegan:connect(function(input)
        if input.UserInputType.Name == "MouseButton1" then
            if inputService:IsKeyDown(Enum.KeyCode.LeftControl) or inputService:IsKeyDown(Enum.KeyCode.RightControl) then
                manualInput = true
                option.title:CaptureFocus()
            else
                library.slider = option
                option.slider.BorderColor3 = library.flags["Menu Accent Color"]
                option:SetValue(option.min + ((input.Position.X - option.slider.AbsolutePosition.X) / option.slider.AbsoluteSize.X) * (option.max - option.min))
            end
        end
        if input.UserInputType.Name == "MouseMovement" then
            if not library.warning and not library.slider then
                option.slider.BorderColor3 = library.flags["Menu Accent Color"]
            end
            if option.tip then
                library.tooltip.Text = option.tip
                library.tooltip.Size = UDim2.new(0, getTipWidth(option.tip), 0, 20)
            end
        end
    end)

    interest.InputChanged:connect(function(input)
        if input.UserInputType.Name == "MouseMovement" then
            if option.tip then
                library.tooltip.Position = UDim2.new(0, input.Position.X + 26, 0, input.Position.Y + 36)
            end
        end
    end)

    interest.InputEnded:connect(function(input)
        if input.UserInputType.Name == "MouseMovement" then
            library.tooltip.Position = UDim2.new(2)
            if option ~= library.slider then
                option.slider.BorderColor3 = Color3.new()
                --option.fill.BorderColor3 = Color3.new()
            end
        end
    end)

    function option:SetValue(value, nocallback)
        if typeof(value) ~= "number" then value = 0 end
        value = library.round(value, option.float)
        value = math.clamp(value, self.min, self.max)
        if self.min >= 0 then
            local target = UDim2.new((value - self.min) / (self.max - self.min), 0, 1, 0)
            local ok = pcall(function() option.fill:TweenSize(target, "Out", "Quad", 0.05, true) end)
            if not ok then option.fill.Size = target end
        else
            local posTarget = UDim2.new((0 - self.min) / (self.max - self.min), 0, 0, 0)
            local sizeTarget = UDim2.new(value / (self.max - self.min), 0, 1, 0)
            local ok = pcall(function()
                option.fill:TweenPosition(posTarget, "Out", "Quad", 0.05, true)
                option.fill:TweenSize(sizeTarget, "Out", "Quad", 0.1, true)
            end)
            if not ok then
                option.fill.Position = posTarget
                option.fill.Size = sizeTarget
            end
        end
        library.flags[self.flag] = value
        self.value = value
        option.title.Text = titlePrefix .. option.value .. option.suffix
        if not nocallback then
            self.callback(value)
        end
    end
    delay(1, function()
        if library then
            option:SetValue(option.value)
        end
    end)
end

library.createList = function(option, parent)
    option.hasInit = true

    if option.sub then
        option.main = option:getMain()
        option.main.Size = UDim2.new(1, 0, 0, 48)
    else
        option.main = library:Create("Frame", {
            LayoutOrder = option.position,
            Size = UDim2.new(1, 0, 0, option.text == "nil" and 30 or 48),
            BackgroundTransparency = 1,
            Parent = parent
        })

        if option.text ~= "nil" then
            library:Create("TextLabel", {
                Position = UDim2.new(0, 6, 0, 0),
                Size = UDim2.new(1, -12, 0, 18),
                BackgroundTransparency = 1,
                Text = option.text,
                TextSize = 15,
                Font = Enum.Font.Code,
                TextColor3 = Color3.fromRGB(210, 210, 210),
                TextXAlignment = Enum.TextXAlignment.Left,
                Parent = option.main
            })
        end
    end

    local function getMultiText()
        local s = ""
        for _, value in next, option.values do
            s = s .. (option.value[value] and (tostring(value) .. ", ") or "")
        end
        return string.sub(s, 1, #s - 2)
    end

    option.listvalue = library:Create("TextLabel", {
        Position = UDim2.new(0, 6, 0, (option.text == "nil" and not option.sub) and 4 or 22),
        Size = UDim2.new(1, -12, 0, 22),
        BackgroundColor3 = Color3.fromRGB(50, 50, 50),
        BorderColor3 = Color3.new(),
        Text = " " .. (typeof(option.value) == "string" and option.value or getMultiText()),
        TextSize = 15,
        Font = Enum.Font.Code,
        TextColor3 = Color3.fromRGB(210, 210, 210),
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
        Parent = option.main
    })

    library:Create("ImageLabel", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2454009026",
        ImageColor3 = Color3.new(),
        ImageTransparency = 0.8,
        Parent = option.listvalue
    })

    library:Create("ImageLabel", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2592362371",
        ImageColor3 = Color3.fromRGB(60, 60, 60),
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(2, 2, 62, 62),
        Parent = option.listvalue
    })

    library:Create("ImageLabel", {
        Size = UDim2.new(1, -2, 1, -2),
        Position = UDim2.new(0, 1, 0, 1),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2592362371",
        ImageColor3 = Color3.new(),
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(2, 2, 62, 62),
        Parent = option.listvalue
    })

    option.arrow = library:Create("ImageLabel", {
        Position = UDim2.new(1, -16, 0, 7),
        Size = UDim2.new(0, 8, 0, 8),
        Rotation = 90,
        BackgroundTransparency = 1,
        Image = "rbxassetid://4918373417",
        ImageColor3 = Color3.new(1, 1, 1),
        ScaleType = Enum.ScaleType.Fit,
        ImageTransparency = 0.4,
        Parent = option.listvalue
    })

    option.holder = library:Create("TextButton", {
        ZIndex = 4,
        BackgroundColor3 = Color3.fromRGB(40, 40, 40),
        BorderColor3 = Color3.new(),
        Text = "",
        AutoButtonColor = false,
        Visible = false,
        Parent = library.base
    })

    option.content = library:Create("ScrollingFrame", {
        ZIndex = 4,
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarImageColor3 = Color3.new(),
        ScrollBarThickness = 3,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        VerticalScrollBarInset = Enum.ScrollBarInset.Always,
        TopImage = "rbxasset://textures/ui/Scroll/scroll-middle.png",
        BottomImage = "rbxasset://textures/ui/Scroll/scroll-middle.png",
        Parent = option.holder
    })

    library:Create("ImageLabel", {
        ZIndex = 4,
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2592362371",
        ImageColor3 = Color3.fromRGB(60, 60, 60),
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(2, 2, 62, 62),
        Parent = option.holder
    })

    library:Create("ImageLabel", {
        ZIndex = 4,
        Size = UDim2.new(1, -2, 1, -2),
        Position = UDim2.new(0, 1, 0, 1),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2592362371",
        ImageColor3 = Color3.new(),
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(2, 2, 62, 62),
        Parent = option.holder
    })

    local layout = library:Create("UIListLayout", {
        Padding = UDim.new(0, 2),
        Parent = option.content
    })

    library:Create("UIPadding", {
        PaddingTop = UDim.new(0, 4),
        PaddingLeft = UDim.new(0, 4),
        Parent = option.content
    })

    local valueCount = 0
    layout.Changed:connect(function()
        option.holder.Size = UDim2.new(0, option.listvalue.AbsoluteSize.X, 0, 8 + (valueCount > option.max and (-2 + (option.max * 22)) or layout.AbsoluteContentSize.Y))
        option.content.CanvasSize = UDim2.new(0, 0, 0, 8 + layout.AbsoluteContentSize.Y)
    end)
    local interest = option.sub and option.listvalue or option.main

    option.listvalue.InputBegan:connect(function(input)
        if input.UserInputType.Name == "MouseButton1" then
            if library.popup == option then library.popup:Close() return end
            if library.popup then
                library.popup:Close()
            end
            option.arrow.Rotation = -90
            option.open = true
            option.holder.Visible = true
            local pos = option.main.AbsolutePosition
            option.holder.Position = UDim2.new(0, pos.X + 6, 0, pos.Y + ((option.text == "nil" and not option.sub) and 66 or 84))
            library.popup = option
            option.listvalue.BorderColor3 = library.flags["Menu Accent Color"]
        end
        if input.UserInputType.Name == "MouseMovement" then
            if not library.warning and not library.slider then
                option.listvalue.BorderColor3 = library.flags["Menu Accent Color"]
            end
        end
    end)

    option.listvalue.InputEnded:connect(function(input)
        if input.UserInputType.Name == "MouseMovement" then
            if not option.open then
                option.listvalue.BorderColor3 = Color3.new()
            end
        end
    end)

    interest.InputBegan:connect(function(input)
        if input.UserInputType.Name == "MouseMovement" then
            if option.tip then
                library.tooltip.Text = option.tip
                library.tooltip.Size = UDim2.new(0, getTipWidth(option.tip), 0, 20)
            end
        end
    end)

    interest.InputChanged:connect(function(input)
        if input.UserInputType.Name == "MouseMovement" then
            if option.tip then
                library.tooltip.Position = UDim2.new(0, input.Position.X + 26, 0, input.Position.Y + 36)
            end
        end
    end)

    interest.InputEnded:connect(function(input)
        if input.UserInputType.Name == "MouseMovement" then
            library.tooltip.Position = UDim2.new(2)
        end
    end)

    local selected
    function option:AddValue(value, state)
        if self.labels[value] then return end
        valueCount = valueCount + 1

        if self.multiselect then
            self.values[value] = state
        else
            if not table.find(self.values, value) then
                table.insert(self.values, value)
            end
        end

        local label = library:Create("TextLabel", {
            ZIndex = 4,
            Size = UDim2.new(1, 0, 0, 20),
            BackgroundTransparency = 1,
            Text = value,
            TextSize = 15,
            Font = Enum.Font.Code,
            TextTransparency = self.multiselect and (self.value[value] and 1 or 0) or self.value == value and 1 or 0,
            TextColor3 = Color3.fromRGB(210, 210, 210),
            TextXAlignment = Enum.TextXAlignment.Left,
            Parent = option.content
        })
        self.labels[value] = label

        local labelOverlay = library:Create("TextLabel", {
            ZIndex = 4,
            Size = UDim2.new(1, 0, 1, 0),
            BackgroundTransparency = 0.8,
            Text = " " ..value,
            TextSize = 15,
            Font = Enum.Font.Code,
            TextColor3 = library.flags["Menu Accent Color"],
            TextXAlignment = Enum.TextXAlignment.Left,
            Visible = self.multiselect and self.value[value] or self.value == value,
            Parent = label
        })
        selected = selected or self.value == value and labelOverlay
        table.insert(library.theme, labelOverlay)

        label.InputBegan:connect(function(input)
            if input.UserInputType.Name == "MouseButton1" then
                if self.multiselect then
                    self.value[value] = not self.value[value]
                    self:SetValue(self.value)
                else
                    self:SetValue(value)
                    self:Close()
                end
            end
        end)
    end

    for i, value in next, option.values do
        option:AddValue(tostring(typeof(i) == "number" and value or i))
    end

    function option:RemoveValue(value)
        local label = self.labels[value]
        if label then
            label:Destroy()
            self.labels[value] = nil
            valueCount = valueCount - 1
            if self.multiselect then
                self.values[value] = nil
                self:SetValue(self.value)
            else
                table.remove(self.values, table.find(self.values, value))
                if self.value == value then
                    selected = nil
                    self:SetValue(self.values[1] or "")
                end
            end
        end
    end

    function option:SetValue(value, nocallback)
        if self.multiselect and typeof(value) ~= "table" then
            value = {}
            for i,v in next, self.values do
                value[v] = false
            end
        end
        self.value = typeof(value) == "table" and value or tostring(table.find(self.values, value) and value or self.values[1])
        library.flags[self.flag] = self.value
        option.listvalue.Text = " " .. (self.multiselect and getMultiText() or self.value)
        if self.multiselect then
            for name, label in next, self.labels do
                label.TextTransparency = self.value[name] and 1 or 0
                if label:FindFirstChild"TextLabel" then
                    label.TextLabel.Visible = self.value[name]
                end
            end
        else
            if selected then
                selected.TextTransparency = 0
                if selected:FindFirstChild"TextLabel" then
                    selected.TextLabel.Visible = false
                end
            end
            if self.labels[self.value] then
                selected = self.labels[self.value]
                selected.TextTransparency = 1
                if selected:FindFirstChild"TextLabel" then
                    selected.TextLabel.Visible = true
                end
            end
        end
        if not nocallback then
            self.callback(self.value)
        end
    end
    delay(1, function()
        if library then
            option:SetValue(option.value)
        end
    end)

    function option:Close()
        library.popup = nil
        option.arrow.Rotation = 90
        self.open = false
        option.holder.Visible = false
        option.listvalue.BorderColor3 = Color3.new()
    end

    return option
end

library.createBox = function(option, parent)
    option.hasInit = true

    option.main = library:Create("Frame", {
        LayoutOrder = option.position,
        Size = UDim2.new(1, 0, 0, option.text == "nil" and 28 or 44),
        BackgroundTransparency = 1,
        Parent = parent
    })

    if option.text ~= "nil" then
        option.title = library:Create("TextLabel", {
            Position = UDim2.new(0, 6, 0, 0),
            Size = UDim2.new(1, -12, 0, 18),
            BackgroundTransparency = 1,
            Text = option.text,
            TextSize = 15,
            Font = Enum.Font.Code,
            TextColor3 = Color3.fromRGB(210, 210, 210),
            TextXAlignment = Enum.TextXAlignment.Left,
            Parent = option.main
        })
    end

    option.holder = library:Create("Frame", {
        Position = UDim2.new(0, 6, 0, option.text == "nil" and 4 or 20),
        Size = UDim2.new(1, -12, 0, 20),
        BackgroundColor3 = Color3.fromRGB(50, 50, 50),
        BorderColor3 = Color3.new(),
        Parent = option.main
    })

    library:Create("ImageLabel", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2454009026",
        ImageColor3 = Color3.new(),
        ImageTransparency = 0.8,
        Parent = option.holder
    })

    library:Create("ImageLabel", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2592362371",
        ImageColor3 = Color3.fromRGB(60, 60, 60),
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(2, 2, 62, 62),
        Parent = option.holder
    })

    library:Create("ImageLabel", {
        Size = UDim2.new(1, -2, 1, -2),
        Position = UDim2.new(0, 1, 0, 1),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2592362371",
        ImageColor3 = Color3.new(),
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(2, 2, 62, 62),
        Parent = option.holder
    })

    local inputvalue = library:Create("TextBox", {
        Position = UDim2.new(0, 4, 0, 0),
        Size = UDim2.new(1, -4, 1, 0),
        BackgroundTransparency = 1,
        Text = "  " .. option.value,
        TextSize = 15,
        Font = Enum.Font.Code,
        TextColor3 = Color3.new(1, 1, 1),
        TextXAlignment = Enum.TextXAlignment.Left,
        TextWrapped = true,
        ClearTextOnFocus = false,
        Parent = option.holder
    })

    inputvalue.FocusLost:connect(function(enter)
        option.holder.BorderColor3 = Color3.new()
        option:SetValue(inputvalue.Text, enter)
    end)

    inputvalue.Focused:connect(function()
        option.holder.BorderColor3 = library.flags["Menu Accent Color"]
    end)

    inputvalue.InputBegan:connect(function(input)
        if input.UserInputType.Name == "MouseButton1" then
            inputvalue.Text = ""
        end
        if input.UserInputType.Name == "MouseMovement" then
            if not library.warning and not library.slider then
                option.holder.BorderColor3 = library.flags["Menu Accent Color"]
            end
            if option.tip then
                library.tooltip.Text = option.tip
                library.tooltip.Size = UDim2.new(0, getTipWidth(option.tip), 0, 20)
            end
        end
    end)

    inputvalue.InputChanged:connect(function(input)
        if input.UserInputType.Name == "MouseMovement" then
            if option.tip then
                library.tooltip.Position = UDim2.new(0, input.Position.X + 26, 0, input.Position.Y + 36)
            end
        end
    end)

    inputvalue.InputEnded:connect(function(input)
        if input.UserInputType.Name == "MouseMovement" then
            if not inputvalue:IsFocused() then
                option.holder.BorderColor3 = Color3.new()
            end
            library.tooltip.Position = UDim2.new(2)
        end
    end)

    function option:SetValue(value, enter)
        if tostring(value) == "" then
            inputvalue.Text = self.value
        else
            library.flags[self.flag] = tostring(value)
            self.value = tostring(value)
            inputvalue.Text = self.value
            self.callback(value, enter)
        end
    end
    delay(1, function()
        if library then
            option:SetValue(option.value)
        end
    end)
end

library.createColorPickerWindow = function(option)
    option.mainHolder = library:Create("TextButton", {
        ZIndex = 4,
        --Position = UDim2.new(1, -184, 1, 6),
        Size = UDim2.new(0, option.trans and 200 or 184, 0, 264),
        BackgroundColor3 = Color3.fromRGB(40, 40, 40),
        BorderColor3 = Color3.new(),
        AutoButtonColor = false,
        Visible = false,
        Parent = library.base
    })

    option.rgbBox = library:Create("Frame", {
        Position = UDim2.new(0, 6, 0, 214),
        Size = UDim2.new(0, (option.mainHolder.AbsoluteSize.X - 12), 0, 20),
        BackgroundColor3 = Color3.fromRGB(57, 57, 57),
        BorderColor3 = Color3.new(),
        ZIndex = 5;
        Parent = option.mainHolder
    })

    library:Create("ImageLabel", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2454009026",
        ImageColor3 = Color3.new(),
        ImageTransparency = 0.8,
        ZIndex = 6;
        Parent = option.rgbBox
    })

    library:Create("ImageLabel", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2592362371",
        ImageColor3 = Color3.fromRGB(60, 60, 60),
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(2, 2, 62, 62),
        ZIndex = 6;
        Parent = option.rgbBox
    })

    library:Create("ImageLabel", {
        Size = UDim2.new(1, -2, 1, -2),
        Position = UDim2.new(0, 1, 0, 1),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2592362371",
        ImageColor3 = Color3.new(),
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(2, 2, 62, 62),
        ZIndex = 6;
        Parent = option.rgbBox
    })

    option.rgbInput = library:Create("TextBox", {
        Position = UDim2.new(0, 4, 0, 0),
        Size = UDim2.new(1, -4, 1, 0),
        BackgroundTransparency = 1,
        Text = tostring(option.color),
        TextSize = 14,
        Font = Enum.Font.Code,
        TextColor3 = Color3.new(1, 1, 1),
        TextXAlignment = Enum.TextXAlignment.Center,
        TextWrapped = true,
        ClearTextOnFocus = false,
        ZIndex = 6;
        Parent = option.rgbBox
    })

    option.hexBox = option.rgbBox:Clone()
    option.hexBox.Position = UDim2.new(0, 6, 0, 238)
    -- option.hexBox.Size = UDim2.new(0, (option.mainHolder.AbsoluteSize.X/2 - 10), 0, 20)
    option.hexBox.Parent = option.mainHolder
    option.hexInput = option.hexBox.TextBox;

    library:Create("ImageLabel", {
        ZIndex = 4,
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2592362371",
        ImageColor3 = Color3.fromRGB(60, 60, 60),
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(2, 2, 62, 62),
        Parent = option.mainHolder
    })

    library:Create("ImageLabel", {
        ZIndex = 4,
        Size = UDim2.new(1, -2, 1, -2),
        Position = UDim2.new(0, 1, 0, 1),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2592362371",
        ImageColor3 = Color3.new(),
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(2, 2, 62, 62),
        Parent = option.mainHolder
    })

    local hue, sat, val = Color3.toHSV(option.color)
    hue, sat, val = hue == 0 and 1 or hue, sat + 0.005, val - 0.005
    local editinghue
    local editingsatval
    local editingtrans

    local transMain
    if option.trans then
        transMain = library:Create("ImageLabel", {
            ZIndex = 5,
            Size = UDim2.new(1, 0, 1, 0),
            BackgroundTransparency = 1,
            Image = "rbxassetid://2454009026",
            ImageColor3 = Color3.fromHSV(hue, 1, 1),
            Rotation = 180,
            Parent = library:Create("ImageLabel", {
                ZIndex = 4,
                AnchorPoint = Vector2.new(1, 0),
                Position = UDim2.new(1, -6, 0, 6),
                Size = UDim2.new(0, 10, 1, -60),
                BorderColor3 = Color3.new(),
                Image = "rbxassetid://4632082392",
                ScaleType = Enum.ScaleType.Tile,
                TileSize = UDim2.new(0, 5, 0, 5),
                Parent = option.mainHolder
            })
        })

        option.transSlider = library:Create("Frame", {
            ZIndex = 5,
            Position = UDim2.new(0, 0, option.trans, 0),
            Size = UDim2.new(1, 0, 0, 2),
            BackgroundColor3 = Color3.fromRGB(38, 41, 65),
            BorderColor3 = Color3.fromRGB(255, 255, 255),
            Parent = transMain
        })

        transMain.InputBegan:connect(function(Input)
            if Input.UserInputType.Name == "MouseButton1" then
                editingtrans = true
                option:SetTrans(1 - ((Input.Position.Y - transMain.AbsolutePosition.Y) / transMain.AbsoluteSize.Y))
            end
        end)

        transMain.InputEnded:connect(function(Input)
            if Input.UserInputType.Name == "MouseButton1" then
                editingtrans = false
            end
        end)
    end

    local hueMain = library:Create("Frame", {
        ZIndex = 4,
        AnchorPoint = Vector2.new(0, 1),
        Position = UDim2.new(0, 6, 1, -54),
        Size = UDim2.new(1, option.trans and -28 or -12, 0, 10),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BorderColor3 = Color3.new(),
        Parent = option.mainHolder
    })

    local Gradient = library:Create("UIGradient", {
        Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 0, 0)),
            ColorSequenceKeypoint.new(0.17, Color3.fromRGB(255, 0, 255)),
            ColorSequenceKeypoint.new(0.33, Color3.fromRGB(0, 0, 255)),
            ColorSequenceKeypoint.new(0.5, Color3.fromRGB(0, 255, 255)),
            ColorSequenceKeypoint.new(0.67, Color3.fromRGB(0, 255, 0)),
            ColorSequenceKeypoint.new(0.83, Color3.fromRGB(255, 255, 0)),
            ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 0, 0)),
        }),
        Parent = hueMain
    })

    local hueSlider = library:Create("Frame", {
        ZIndex = 4,
        Position = UDim2.new(1 - hue, 0, 0, 0),
        Size = UDim2.new(0, 2, 1, 0),
        BackgroundColor3 = Color3.fromRGB(255, 255, 255),
        BorderColor3 = Color3.new(),
        Parent = hueMain
    })

    hueMain.InputBegan:connect(function(Input)
        if Input.UserInputType.Name == "MouseButton1" then
            editinghue = true
            X = (hueMain.AbsolutePosition.X + hueMain.AbsoluteSize.X) - hueMain.AbsolutePosition.X
            X = math.clamp((Input.Position.X - hueMain.AbsolutePosition.X) / X, 0, 0.995)
            option:SetColor(Color3.fromHSV(1 - X, sat, val))
        end
    end)

    hueMain.InputEnded:connect(function(Input)
        if Input.UserInputType.Name == "MouseButton1" then
            editinghue = false
        end
    end)

    local satval = library:Create("ImageLabel", {
        ZIndex = 4,
        Position = UDim2.new(0, 6, 0, 6),
        Size = UDim2.new(1, option.trans and -28 or -12, 1, -74),
        BackgroundColor3 = Color3.fromHSV(hue, 1, 1),
        BorderColor3 = Color3.new(),
        Image = "rbxassetid://4155801252",
        ClipsDescendants = true,
        Parent = option.mainHolder
    })

    local satvalSlider = library:Create("Frame", {
        ZIndex = 4,
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(sat, 0, 1 - val, 0),
        Size = UDim2.new(0, 4, 0, 4),
        Rotation = 45,
        BackgroundColor3 = Color3.fromRGB(255, 255, 255),
        Parent = satval
    })

    satval.InputBegan:connect(function(Input)
        if Input.UserInputType.Name == "MouseButton1" then
            editingsatval = true
            X = (satval.AbsolutePosition.X + satval.AbsoluteSize.X) - satval.AbsolutePosition.X
            Y = (satval.AbsolutePosition.Y + satval.AbsoluteSize.Y) - satval.AbsolutePosition.Y
            X = math.clamp((Input.Position.X - satval.AbsolutePosition.X) / X, 0.005, 1)
            Y = math.clamp((Input.Position.Y - satval.AbsolutePosition.Y) / Y, 0, 0.995)
            option:SetColor(Color3.fromHSV(hue, X, 1 - Y))
        end
    end)

    library:AddConnection(inputService.InputChanged, function(Input)
        if Input.UserInputType.Name == "MouseMovement" then
            if editingsatval then
                X = (satval.AbsolutePosition.X + satval.AbsoluteSize.X) - satval.AbsolutePosition.X
                Y = (satval.AbsolutePosition.Y + satval.AbsoluteSize.Y) - satval.AbsolutePosition.Y
                X = math.clamp((Input.Position.X - satval.AbsolutePosition.X) / X, 0.005, 1)
                Y = math.clamp((Input.Position.Y - satval.AbsolutePosition.Y) / Y, 0, 0.995)
                option:SetColor(Color3.fromHSV(hue, X, 1 - Y))
            elseif editinghue then
                X = (hueMain.AbsolutePosition.X + hueMain.AbsoluteSize.X) - hueMain.AbsolutePosition.X
                X = math.clamp((Input.Position.X - hueMain.AbsolutePosition.X) / X, 0, 0.995)
                option:SetColor(Color3.fromHSV(1 - X, sat, val))
            elseif editingtrans then
                option:SetTrans(1 - ((Input.Position.Y - transMain.AbsolutePosition.Y) / transMain.AbsoluteSize.Y))
            end
        end
    end)

    satval.InputEnded:connect(function(Input)
        if Input.UserInputType.Name == "MouseButton1" then
            editingsatval = false
        end
    end)

    local r, g, b = library.round(option.color)
    option.hexInput.Text = string.format("#%02x%02x%02x", r, g, b)
    option.rgbInput.Text = table.concat({r, g, b}, ",")

    option.rgbInput.FocusLost:connect(function()
        local r, g, b = option.rgbInput.Text:gsub("%s+", ""):match("(%d+),(%d+),(%d+)")
        if r and g and b then
            local color = Color3.fromRGB(tonumber(r), tonumber(g), tonumber(b))
            return option:SetColor(color)
        end

        local r, g, b = library.round(option.color)
        option.rgbInput.Text = table.concat({r, g, b}, ",")
    end)

    option.hexInput.FocusLost:connect(function()
        local r, g, b = option.hexInput.Text:match("#?(..)(..)(..)")
        if r and g and b then
            local color = Color3.fromRGB(tonumber("0x"..r), tonumber("0x"..g), tonumber("0x"..b))
            return option:SetColor(color)
        end

        local r, g, b = library.round(option.color)
        option.hexInput.Text = string.format("#%02x%02x%02x", r, g, b)
    end)

    function option:updateVisuals(Color)
        hue, sat, val = Color3.toHSV(Color)
        hue = hue == 0 and 1 or hue
        satval.BackgroundColor3 = Color3.fromHSV(hue, 1, 1)
        if option.trans then
            transMain.ImageColor3 = Color3.fromHSV(hue, 1, 1)
        end
        hueSlider.Position = UDim2.new(1 - hue, 0, 0, 0)
        satvalSlider.Position = UDim2.new(sat, 0, 1 - val, 0)

        local r, g, b = library.round(Color3.fromHSV(hue, sat, val))

        option.hexInput.Text = string.format("#%02x%02x%02x", r, g, b)
        option.rgbInput.Text = table.concat({r, g, b}, ",")
    end

    return option
end

library.createColor = function(option, parent)
    option.hasInit = true

    if option.sub then
        option.main = option:getMain()
    else
        option.main = library:Create("Frame", {
            LayoutOrder = option.position,
            Size = UDim2.new(1, 0, 0, 20),
            BackgroundTransparency = 1,
            Parent = parent
        })

        option.title = library:Create("TextLabel", {
            Position = UDim2.new(0, 6, 0, 0),
            Size = UDim2.new(1, -12, 1, 0),
            BackgroundTransparency = 1,
            Text = option.text,
            TextSize = 15,
            Font = Enum.Font.Code,
            TextColor3 = Color3.fromRGB(210, 210, 210),
            TextXAlignment = Enum.TextXAlignment.Left,
            Parent = option.main
        })
    end

    option.visualize = library:Create(option.sub and "TextButton" or "Frame", {
        Position = UDim2.new(1, -(option.subpos or 0) - 24, 0, 4),
        Size = UDim2.new(0, 18, 0, 12),
        SizeConstraint = Enum.SizeConstraint.RelativeYY,
        BackgroundColor3 = option.color,
        BorderColor3 = Color3.new(),
        Parent = option.main
    })

    library:Create("ImageLabel", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2454009026",
        ImageColor3 = Color3.new(),
        ImageTransparency = 0.6,
        Parent = option.visualize
    })

    library:Create("ImageLabel", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2592362371",
        ImageColor3 = Color3.fromRGB(60, 60, 60),
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(2, 2, 62, 62),
        Parent = option.visualize
    })

    library:Create("ImageLabel", {
        Size = UDim2.new(1, -2, 1, -2),
        Position = UDim2.new(0, 1, 0, 1),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2592362371",
        ImageColor3 = Color3.new(),
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(2, 2, 62, 62),
        Parent = option.visualize
    })

    local interest = option.sub and option.visualize or option.main

    if option.sub then
        option.visualize.Text = ""
        option.visualize.AutoButtonColor = false
    end

    interest.InputBegan:connect(function(input)
        if input.UserInputType.Name == "MouseButton1" then
            if not option.mainHolder then library.createColorPickerWindow(option) end
            if library.popup == option then library.popup:Close() return end
            if library.popup then library.popup:Close() end
            option.open = true
            local pos = option.main.AbsolutePosition
            option.mainHolder.Position = UDim2.new(0, pos.X + 36 + (option.trans and -16 or 0), 0, pos.Y + 56)
            option.mainHolder.Visible = true
            library.popup = option
            option.visualize.BorderColor3 = library.flags["Menu Accent Color"]
        end
        if input.UserInputType.Name == "MouseMovement" then
            if not library.warning and not library.slider then
                option.visualize.BorderColor3 = library.flags["Menu Accent Color"]
            end
            if option.tip then
                library.tooltip.Text = option.tip
                library.tooltip.Size = UDim2.new(0, getTipWidth(option.tip), 0, 20)
            end
        end
    end)

    interest.InputChanged:connect(function(input)
        if input.UserInputType.Name == "MouseMovement" then
            if option.tip then
                library.tooltip.Position = UDim2.new(0, input.Position.X + 26, 0, input.Position.Y + 36)
            end
        end
    end)

    interest.InputEnded:connect(function(input)
        if input.UserInputType.Name == "MouseMovement" then
            if not option.open then
                option.visualize.BorderColor3 = Color3.new()
            end
            library.tooltip.Position = UDim2.new(2)
        end
    end)

    function option:SetColor(newColor, nocallback)
        if typeof(newColor) == "table" then
            newColor = Color3.new(newColor[1], newColor[2], newColor[3])
        end
        newColor = newColor or Color3.new(1, 1, 1)
        if self.mainHolder then
            self:updateVisuals(newColor)
        end
        option.visualize.BackgroundColor3 = newColor
        library.flags[self.flag] = newColor
        self.color = newColor
        if not nocallback then
            self.callback(newColor)
        end
    end

    if option.trans then
        function option:SetTrans(value, manual)
            value = math.clamp(tonumber(value) or 0, 0, 1)
            if self.transSlider then
                self.transSlider.Position = UDim2.new(0, 0, value, 0)
            end
            self.trans = value
            library.flags[self.flag .. " Transparency"] = 1 - value
            self.calltrans(value)
        end
        option:SetTrans(option.trans)
    end

    delay(1, function()
        if library then
            option:SetColor(option.color)
        end
    end)

    function option:Close()
        library.popup = nil
        self.open = false
        self.mainHolder.Visible = false
        option.visualize.BorderColor3 = Color3.new()
    end
end

function library:AddTab(title, pos)
    local tab = {canInit = true, tabs = {}, columns = {}, title = tostring(title)}
    table.insert(self.tabs, pos or #self.tabs + 1, tab)

    function tab:AddColumn()
        local column = {sections = {}, position = #self.columns, canInit = true, tab = self}
        table.insert(self.columns, column)

        function column:AddSection(title)
            local section = {title = tostring(title), options = {}, canInit = true, column = self}
            table.insert(self.sections, section)

            function section:AddLabel(text)
                local option = {text = text}
                option.section = self
                option.type = "label"
                option.position = #self.options
                option.canInit = true
                table.insert(self.options, option)

                if library.hasInit and self.hasInit then
                    library.createLabel(option, self.content)
                else
                    option.Init = library.createLabel
                end

                return option
            end

            function section:AddDivider(text)
                local option = {text = text}
                option.section = self
                option.type = "divider"
                option.position = #self.options
                option.canInit = true
                table.insert(self.options, option)

                if library.hasInit and self.hasInit then
                    library.createDivider(option, self.content)
                else
                    option.Init = library.createDivider
                end

                return option
            end

            function section:AddToggle(option)
                option = typeof(option) == "table" and option or {}
                option.section = self
                option.text = tostring(option.text)
                option.state = option.state == nil and nil or (typeof(option.state) == "boolean" and option.state or false)
                option.callback = typeof(option.callback) == "function" and option.callback or function() end
                option.type = "toggle"
                option.position = #self.options
                option.flag = (library.flagprefix and library.flagprefix .. " " or "") .. (option.flag or option.text)
                option.subcount = 0
                option.canInit = (option.canInit ~= nil and option.canInit) or true
                option.tip = option.tip and tostring(option.tip)
                option.style = option.style == 2
                library.flags[option.flag] = option.state
                table.insert(self.options, option)
                library.options[option.flag] = option

                function option:AddColor(subOption)
                    subOption = typeof(subOption) == "table" and subOption or {}
                    subOption.sub = true
                    subOption.subpos = self.subcount * 24
                    function subOption:getMain() return option.main end
                    self.subcount = self.subcount + 1
                    return section:AddColor(subOption)
                end

                function option:AddBind(subOption)
                    subOption = typeof(subOption) == "table" and subOption or {}
                    subOption.sub = true
                    subOption.subpos = self.subcount * 24
                    function subOption:getMain() return option.main end
                    self.subcount = self.subcount + 1
                    return section:AddBind(subOption)
                end

                function option:AddList(subOption)
                    subOption = typeof(subOption) == "table" and subOption or {}
                    subOption.sub = true
                    function subOption:getMain() return option.main end
                    self.subcount = self.subcount + 1
                    return section:AddList(subOption)
                end

                function option:AddSlider(subOption)
                    subOption = typeof(subOption) == "table" and subOption or {}
                    subOption.sub = true
                    function subOption:getMain() return option.main end
                    self.subcount = self.subcount + 1
                    return section:AddSlider(subOption)
                end

                if library.hasInit and self.hasInit then
                    library.createToggle(option, self.content)
                else
                    option.Init = library.createToggle
                end

                return option
            end

            function section:AddButton(option)
                option = typeof(option) == "table" and option or {}
                option.section = self
                option.text = tostring(option.text)
                option.callback = typeof(option.callback) == "function" and option.callback or function() end
                option.type = "button"
                option.position = #self.options
                option.flag = (library.flagprefix and library.flagprefix .. " " or "") .. (option.flag or option.text)
                option.subcount = 0
                option.canInit = (option.canInit ~= nil and option.canInit) or true
                option.tip = option.tip and tostring(option.tip)
                table.insert(self.options, option)
                library.options[option.flag] = option

                function option:AddBind(subOption)
                    subOption = typeof(subOption) == "table" and subOption or {}
                    subOption.sub = true
                    subOption.subpos = self.subcount * 24
                    function subOption:getMain() option.main.Size = UDim2.new(1, 0, 0, 40) return option.main end
                    self.subcount = self.subcount + 1
                    return section:AddBind(subOption)
                end

                function option:AddColor(subOption)
                    subOption = typeof(subOption) == "table" and subOption or {}
                    subOption.sub = true
                    subOption.subpos = self.subcount * 24
                    function subOption:getMain() option.main.Size = UDim2.new(1, 0, 0, 40) return option.main end
                    self.subcount = self.subcount + 1
                    return section:AddColor(subOption)
                end

                if library.hasInit and self.hasInit then
                    library.createButton(option, self.content)
                else
                    option.Init = library.createButton
                end

                return option
            end

            function section:AddBind(option)
                option = typeof(option) == "table" and option or {}
                option.section = self
                option.text = tostring(option.text)
                option.key = (option.key and option.key.Name) or option.key or "none"
                option.nomouse = typeof(option.nomouse) == "boolean" and option.nomouse or false
                option.mode = typeof(option.mode) == "string" and (option.mode == "toggle" or option.mode == "hold" and option.mode) or "toggle"
                option.callback = typeof(option.callback) == "function" and option.callback or function() end
                option.type = "bind"
                option.position = #self.options
                option.flag = (library.flagprefix and library.flagprefix .. " " or "") .. (option.flag or option.text)
                option.canInit = (option.canInit ~= nil and option.canInit) or true
                option.tip = option.tip and tostring(option.tip)
                table.insert(self.options, option)
                library.options[option.flag] = option

                if library.hasInit and self.hasInit then
                    library.createBind(option, self.content)
                else
                    option.Init = library.createBind
                end

                return option
            end

            function section:AddSlider(option)
                option = typeof(option) == "table" and option or {}
                option.section = self
                option.text = tostring(option.text)
                option.min = typeof(option.min) == "number" and option.min or 0
                option.max = typeof(option.max) == "number" and option.max or 0
                option.value = option.min < 0 and 0 or math.clamp(typeof(option.value) == "number" and option.value or option.min, option.min, option.max)
                option.callback = typeof(option.callback) == "function" and option.callback or function() end
                option.float = typeof(option.value) == "number" and option.float or 1
                option.suffix = option.suffix and tostring(option.suffix) or ""
                option.textpos = option.textpos == 2
                option.type = "slider"
                option.position = #self.options
                option.flag = (library.flagprefix and library.flagprefix .. " " or "") .. (option.flag or option.text)
                option.subcount = 0
                option.canInit = (option.canInit ~= nil and option.canInit) or true
                option.tip = option.tip and tostring(option.tip)
                library.flags[option.flag] = option.value
                table.insert(self.options, option)
                library.options[option.flag] = option

                function option:AddColor(subOption)
                    subOption = typeof(subOption) == "table" and subOption or {}
                    subOption.sub = true
                    subOption.subpos = self.subcount * 24
                    function subOption:getMain() return option.main end
                    self.subcount = self.subcount + 1
                    return section:AddColor(subOption)
                end

                function option:AddBind(subOption)
                    subOption = typeof(subOption) == "table" and subOption or {}
                    subOption.sub = true
                    subOption.subpos = self.subcount * 24
                    function subOption:getMain() return option.main end
                    self.subcount = self.subcount + 1
                    return section:AddBind(subOption)
                end

                if library.hasInit and self.hasInit then
                    library.createSlider(option, self.content)
                else
                    option.Init = library.createSlider
                end

                return option
            end

            function section:AddList(option)
                option = typeof(option) == "table" and option or {}
                option.section = self
                option.text = tostring(option.text)
                option.values = typeof(option.values) == "table" and option.values or {}
                option.callback = typeof(option.callback) == "function" and option.callback or function() end
                option.multiselect = typeof(option.multiselect) == "boolean" and option.multiselect or false
                --option.groupbox = (not option.multiselect) and (typeof(option.groupbox) == "boolean" and option.groupbox or false)
                option.value = option.multiselect and (typeof(option.value) == "table" and option.value or {}) or tostring(option.value or option.values[1] or "")
                if option.multiselect then
                    for i,v in next, option.values do
                        option.value[v] = false
                    end
                end
                option.max = option.max or 4
                option.open = false
                option.type = "list"
                option.position = #self.options
                option.labels = {}
                option.flag = (library.flagprefix and library.flagprefix .. " " or "") .. (option.flag or option.text)
                option.subcount = 0
                option.canInit = (option.canInit ~= nil and option.canInit) or true
                option.tip = option.tip and tostring(option.tip)
                library.flags[option.flag] = option.value
                table.insert(self.options, option)
                library.options[option.flag] = option

                function option:AddValue(value, state)
                    if self.multiselect then
                        self.values[value] = state
                    else
                        table.insert(self.values, value)
                    end
                end

                function option:AddColor(subOption)
                    subOption = typeof(subOption) == "table" and subOption or {}
                    subOption.sub = true
                    subOption.subpos = self.subcount * 24
                    function subOption:getMain() return option.main end
                    self.subcount = self.subcount + 1
                    return section:AddColor(subOption)
                end

                function option:AddBind(subOption)
                    subOption = typeof(subOption) == "table" and subOption or {}
                    subOption.sub = true
                    subOption.subpos = self.subcount * 24
                    function subOption:getMain() return option.main end
                    self.subcount = self.subcount + 1
                    return section:AddBind(subOption)
                end

                if library.hasInit and self.hasInit then
                    library.createList(option, self.content)
                else
                    option.Init = library.createList
                end

                return option
            end

            function section:AddBox(option)
                option = typeof(option) == "table" and option or {}
                option.section = self
                option.text = tostring(option.text)
                option.value = tostring(option.value or "")
                option.callback = typeof(option.callback) == "function" and option.callback or function() end
                option.type = "box"
                option.position = #self.options
                option.flag = (library.flagprefix and library.flagprefix .. " " or "") .. (option.flag or option.text)
                option.canInit = (option.canInit ~= nil and option.canInit) or true
                option.tip = option.tip and tostring(option.tip)
                library.flags[option.flag] = option.value
                table.insert(self.options, option)
                library.options[option.flag] = option

                if library.hasInit and self.hasInit then
                    library.createBox(option, self.content)
                else
                    option.Init = library.createBox
                end

                return option
            end

            function section:AddColor(option)
                option = typeof(option) == "table" and option or {}
                option.section = self
                option.text = tostring(option.text)
                option.color = typeof(option.color) == "table" and Color3.new(option.color[1], option.color[2], option.color[3]) or option.color or Color3.new(1, 1, 1)
                option.callback = typeof(option.callback) == "function" and option.callback or function() end
                option.calltrans = typeof(option.calltrans) == "function" and option.calltrans or (option.calltrans == 1 and option.callback) or function() end
                option.open = false
                option.trans = tonumber(option.trans)
                option.subcount = 1
                option.type = "color"
                option.position = #self.options
                option.flag = (library.flagprefix and library.flagprefix .. " " or "") .. (option.flag or option.text)
                option.canInit = (option.canInit ~= nil and option.canInit) or true
                option.tip = option.tip and tostring(option.tip)
                library.flags[option.flag] = option.color
                table.insert(self.options, option)
                library.options[option.flag] = option

                function option:AddColor(subOption)
                    subOption = typeof(subOption) == "table" and subOption or {}
                    subOption.sub = true
                    subOption.subpos = self.subcount * 24
                    function subOption:getMain() return option.main end
                    self.subcount = self.subcount + 1
                    return section:AddColor(subOption)
                end

                if option.trans then
                    library.flags[option.flag .. " Transparency"] = option.trans
                end

                if library.hasInit and self.hasInit then
                    library.createColor(option, self.content)
                else
                    option.Init = library.createColor
                end

                return option
            end

            function section:SetTitle(newTitle)
                self.title = tostring(newTitle)
                if self.titleText then
                    self.titleText.Text = tostring(newTitle)
                end
            end

            function section:Init()
                if self.hasInit then return end
                self.hasInit = true

                self.main = library:Create("Frame", {
                    BackgroundColor3 = Color3.fromRGB(30, 30, 30),
                    BorderColor3 = Color3.new(),
                    Parent = column.main
                })

                self.content = library:Create("Frame", {
                    Size = UDim2.new(1, 0, 1, 0),
                    BackgroundColor3 = Color3.fromRGB(30, 30, 30),
                    BorderColor3 = Color3.fromRGB(60, 60, 60),
                    BorderMode = Enum.BorderMode.Inset,
                    Parent = self.main
                })

                library:Create("ImageLabel", {
                    Size = UDim2.new(1, -2, 1, -2),
                    Position = UDim2.new(0, 1, 0, 1),
                    BackgroundTransparency = 1,
                    Image = "rbxassetid://2592362371",
                    ImageColor3 = Color3.new(),
                    ScaleType = Enum.ScaleType.Slice,
                    SliceCenter = Rect.new(2, 2, 62, 62),
                    Parent = self.main
                })

                table.insert(library.theme, library:Create("Frame", {
                    Size = UDim2.new(1, 0, 0, 1),
                    BackgroundColor3 = library.flags["Menu Accent Color"],
                    BorderSizePixel = 0,
                    BorderMode = Enum.BorderMode.Inset,
                    Parent = self.main
                }))

                local layout = library:Create("UIListLayout", {
                    HorizontalAlignment = Enum.HorizontalAlignment.Center,
                    SortOrder = Enum.SortOrder.LayoutOrder,
                    Padding = UDim.new(0, 2),
                    Parent = self.content
                })

                library:Create("UIPadding", {
                    PaddingTop = UDim.new(0, 12),
                    Parent = self.content
                })

                self.titleText = library:Create("TextLabel", {
                    AnchorPoint = Vector2.new(0, 0.5),
                    Position = UDim2.new(0, 12, 0, 0),
                    Size = UDim2.new(0, textService:GetTextSize(self.title, 15, Enum.Font.Code, Vector2.new(9e9, 9e9)).X + 10, 0, 3),
                    BackgroundColor3 = Color3.fromRGB(30, 30, 30),
                    BorderSizePixel = 0,
                    Text = self.title,
                    TextSize = 15,
                    Font = Enum.Font.Code,
                    TextColor3 = Color3.new(1, 1, 1),
                    Parent = self.main
                })

                layout.Changed:connect(function()
                    self.main.Size = UDim2.new(1, 0, 0, layout.AbsoluteContentSize.Y + 16)
                end)

                for _, option in next, self.options do
                    if option.canInit then
                        option.Init(option, self.content)
                    end
                end
            end

            if library.hasInit and self.hasInit then
                section:Init()
            end

            return section
        end

        function column:Init()
            if self.hasInit then return end
            self.hasInit = true

            self.main = library:Create("ScrollingFrame", {
                ZIndex = 2,
                Position = UDim2.new(0, 6 + (self.position * 239), 0, 2),
                Size = UDim2.new(0, 233, 1, -4),
                BackgroundTransparency = 1,
                BorderSizePixel = 0,
                ScrollBarImageColor3 = Color3.fromRGB(),
                ScrollBarThickness = 4,
                VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar,
                ScrollingDirection = Enum.ScrollingDirection.Y,
                Visible = false,
                Parent = library.columnHolder
            })

            local layout = library:Create("UIListLayout", {
                HorizontalAlignment = Enum.HorizontalAlignment.Center,
                SortOrder = Enum.SortOrder.LayoutOrder,
                Padding = UDim.new(0, 12),
                Parent = self.main
            })

            library:Create("UIPadding", {
                PaddingTop = UDim.new(0, 8),
                PaddingLeft = UDim.new(0, 2),
                PaddingRight = UDim.new(0, 2),
                Parent = self.main
            })

            layout.Changed:connect(function()
                self.main.CanvasSize = UDim2.new(0, 0, 0, layout.AbsoluteContentSize.Y + 14)
            end)

            for _, section in next, self.sections do
                if section.canInit and #section.options > 0 then
                    section:Init()
                end
            end
        end

        if library.hasInit and self.hasInit then
            column:Init()
        end

        return column
    end

    function tab:Init()
        if self.hasInit then return end
        self.hasInit = true
        local size = textService:GetTextSize(self.title, 18, Enum.Font.Code, Vector2.new(9e9, 9e9)).X + 10

        self.button = library:Create("TextLabel", {
            Position = UDim2.new(0, library.tabSize, 0, 22),
            Size = UDim2.new(0, size, 0, 30),
            BackgroundTransparency = 1,
            Text = self.title,
            TextColor3 = Color3.new(1, 1, 1),
            TextSize = 15,
            Font = Enum.Font.Code,
            TextWrapped = true,
            ClipsDescendants = true,
            Parent = library.main
        })
        library.tabSize = library.tabSize + size

        self.button.InputBegan:connect(function(input)
            if input.UserInputType.Name == "MouseButton1" then
                library:selectTab(self)
            end
        end)

        for _, column in next, self.columns do
            if column.canInit then
                column:Init()
            end
        end
    end

    if self.hasInit then
        tab:Init()
    end

    return tab
end

function library:AddWarning(warning)
    warning = typeof(warning) == "table" and warning or {}
    warning.text = tostring(warning.text)
    warning.type = warning.type == "confirm" and "confirm" or ""

    local answer
    function warning:Show()
        library.warning = warning
        if warning.main and warning.type == "" then return end
        if library.popup then library.popup:Close() end
        if not warning.main then
            warning.main = library:Create("TextButton", {
                ZIndex = 2,
                Size = UDim2.new(1, 0, 1, 0),
                BackgroundTransparency = 0.6,
                BackgroundColor3 = Color3.new(),
                BorderSizePixel = 0,
                Text = "",
                AutoButtonColor = false,
                Parent = library.main
            })

            warning.message = library:Create("TextLabel", {
                ZIndex = 2,
                Position = UDim2.new(0, 20, 0.5, -60),
                Size = UDim2.new(1, -40, 0, 40),
                BackgroundTransparency = 1,
                TextSize = 16,
                Font = Enum.Font.Code,
                TextColor3 = Color3.new(1, 1, 1),
                TextWrapped = true,
                RichText = true,
                Parent = warning.main
            })

            if warning.type == "confirm" then
                local button = library:Create("TextLabel", {
                    ZIndex = 2,
                    Position = UDim2.new(0.5, -105, 0.5, -10),
                    Size = UDim2.new(0, 100, 0, 20),
                    BackgroundColor3 = Color3.fromRGB(40, 40, 40),
                    BorderColor3 = Color3.new(),
                    Text = "Yes",
                    TextSize = 16,
                    Font = Enum.Font.Code,
                    TextColor3 = Color3.new(1, 1, 1),
                    Parent = warning.main
                })

                library:Create("ImageLabel", {
                    ZIndex = 2,
                    Size = UDim2.new(1, 0, 1, 0),
                    BackgroundTransparency = 1,
                    Image = "rbxassetid://2454009026",
                    ImageColor3 = Color3.new(),
                    ImageTransparency = 0.8,
                    Parent = button
                })

                library:Create("ImageLabel", {
                    ZIndex = 2,
                    Size = UDim2.new(1, 0, 1, 0),
                    BackgroundTransparency = 1,
                    Image = "rbxassetid://2592362371",
                    ImageColor3 = Color3.fromRGB(60, 60, 60),
                    ScaleType = Enum.ScaleType.Slice,
                    SliceCenter = Rect.new(2, 2, 62, 62),
                    Parent = button
                })

                local button1 = library:Create("TextLabel", {
                    ZIndex = 2,
                    Position = UDim2.new(0.5, 5, 0.5, -10),
                    Size = UDim2.new(0, 100, 0, 20),
                    BackgroundColor3 = Color3.fromRGB(40, 40, 40),
                    BorderColor3 = Color3.new(),
                    Text = "No",
                    TextSize = 16,
                    Font = Enum.Font.Code,
                    TextColor3 = Color3.new(1, 1, 1),
                    Parent = warning.main
                })

                library:Create("ImageLabel", {
                    ZIndex = 2,
                    Size = UDim2.new(1, 0, 1, 0),
                    BackgroundTransparency = 1,
                    Image = "rbxassetid://2454009026",
                    ImageColor3 = Color3.new(),
                    ImageTransparency = 0.8,
                    Parent = button1
                })

                library:Create("ImageLabel", {
                    ZIndex = 2,
                    Size = UDim2.new(1, 0, 1, 0),
                    BackgroundTransparency = 1,
                    Image = "rbxassetid://2592362371",
                    ImageColor3 = Color3.fromRGB(60, 60, 60),
                    ScaleType = Enum.ScaleType.Slice,
                    SliceCenter = Rect.new(2, 2, 62, 62),
                    Parent = button1
                })

                button.InputBegan:connect(function(input)
                    if input.UserInputType.Name == "MouseButton1" then
                        answer = true
                    end
                end)

                button1.InputBegan:connect(function(input)
                    if input.UserInputType.Name == "MouseButton1" then
                        answer = false
                    end
                end)
            else
                local button = library:Create("TextLabel", {
                    ZIndex = 2,
                    Position = UDim2.new(0.5, -50, 0.5, -10),
                    Size = UDim2.new(0, 100, 0, 20),
                    BackgroundColor3 = Color3.fromRGB(30, 30, 30),
                    BorderColor3 = Color3.new(),
                    Text = "OK",
                    TextSize = 16,
                    Font = Enum.Font.Code,
                    TextColor3 = Color3.new(1, 1, 1),
                    Parent = warning.main
                })

                library:Create("ImageLabel", {
                    ZIndex = 2,
                    Size = UDim2.new(1, 0, 1, 0),
                    BackgroundTransparency = 1,
                    Image = "rbxassetid://2454009026",
                    ImageColor3 = Color3.new(),
                    ImageTransparency = 0.8,
                    Parent = button
                })

                library:Create("ImageLabel", {
                    ZIndex = 2,
                    AnchorPoint = Vector2.new(0.5, 0.5),
                    Position = UDim2.new(0.5, 0, 0.5, 0),
                    Size = UDim2.new(1, -2, 1, -2),
                    BackgroundTransparency = 1,
                    Image = "rbxassetid://3570695787",
                    ImageColor3 = Color3.fromRGB(50, 50, 50),
                    Parent = button
                })

                button.InputBegan:connect(function(input)
                    if input.UserInputType.Name == "MouseButton1" then
                        answer = true
                    end
                end)
            end
        end
        warning.main.Visible = true
        warning.message.Text = warning.text

        repeat task.wait()
        until answer ~= nil
        spawn(warning.Close)
        library.warning = nil
        return answer
    end

    function warning:Close()
        answer = nil
        if not warning.main then return end
        warning.main.Visible = false
    end

    return warning
end

function library:Close()
    self.open = not self.open
    if self.main then
        if self.popup then
            self.popup:Close()
        end
        self.main.Visible = self.open
        -- Re-sync the tab highlight once the menu is actually visible, in
        -- case tab sizes were not measurable while it was hidden.
        if self.open and self.currentTab and self.currentTab.button then
            pcall(function()
                self.tabHighlight.Position = UDim2.new(0, self.currentTab.button.Position.X.Offset, 0, 50)
                self.tabHighlight.Size = UDim2.new(0, self.currentTab.button.AbsoluteSize.X, 0, -1)
            end)
        end
    end
end

function library:Init()
    if self.hasInit then return end
    self.hasInit = true

    self.base = library:Create("ScreenGui", {
        IgnoreGuiInset = true,
        ResetOnSpawn = false,
        ZIndexBehavior = Enum.ZIndexBehavior.Global,
    })
    -- PlayerGui exists in every executor and is always writable. No
    -- gethui/CoreGui/syn detection needed: the GUI must be parented before
    -- the first tween or TweenService throws.
    self.base.Parent = game:GetService("Players").LocalPlayer.PlayerGui

    self.main = self:Create("ImageButton", {
        AutoButtonColor = false,
        Position = UDim2.new(0, 100, 0, 46),
        Size = UDim2.new(0, 500, 0, 600),
        BackgroundColor3 = Color3.fromRGB(20, 20, 20),
        BorderColor3 = Color3.new(),
        ScaleType = Enum.ScaleType.Tile,
        Modal = true,
        Visible = false,
        Parent = self.base
    })

    self.top = self:Create("Frame", {
        Size = UDim2.new(1, 0, 0, 50),
        BackgroundColor3 = Color3.fromRGB(30, 30, 30),
        BorderColor3 = Color3.new(),
        Parent = self.main
    })

    self:Create("TextLabel", {
        Position = UDim2.new(0, 6, 0, -1),
        Size = UDim2.new(0, 0, 0, 20),
        BackgroundTransparency = 1,
        Text = tostring(self.title),
        Font = Enum.Font.Code,
        TextSize = 18,
        TextColor3 = Color3.new(1, 1, 1),
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = self.main
    })

    table.insert(library.theme, self:Create("Frame", {
        Size = UDim2.new(1, 0, 0, 1),
        Position = UDim2.new(0, 0, 0, 24),
        BackgroundColor3 = library.flags["Menu Accent Color"],
        BorderSizePixel = 0,
        Parent = self.main
    }))

    library:Create("ImageLabel", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2454009026",
        ImageColor3 = Color3.new(),
        ImageTransparency = 0.4,
        Parent = top
    })

    self.tabHighlight = self:Create("Frame", {
        BackgroundColor3 = library.flags["Menu Accent Color"],
        BorderSizePixel = 0,
        Parent = self.main
    })
    table.insert(library.theme, self.tabHighlight)

    self.columnHolder = self:Create("Frame", {
        Position = UDim2.new(0, 5, 0, 55),
        Size = UDim2.new(1, -10, 1, -60),
        BackgroundTransparency = 1,
        Parent = self.main
    })

    self.tooltip = self:Create("TextLabel", {
        ZIndex = 2,
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        TextSize = 15,
        Font = Enum.Font.Code,
        TextColor3 = Color3.new(1, 1, 1),
        Visible = true,
        Parent = self.base
    })

    self:Create("Frame", {
        AnchorPoint = Vector2.new(0.5, 0),
        Position = UDim2.new(0.5, 0, 0, 0),
        Size = UDim2.new(1, 10, 1, 0),
        Style = Enum.FrameStyle.RobloxRound,
        Parent = self.tooltip
    })

    self:Create("ImageLabel", {
        Size = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2592362371",
        ImageColor3 = Color3.fromRGB(60, 60, 60),
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(2, 2, 62, 62),
        Parent = self.main
    })

    self:Create("ImageLabel", {
        Size = UDim2.new(1, -2, 1, -2),
        Position = UDim2.new(0, 1, 0, 1),
        BackgroundTransparency = 1,
        Image = "rbxassetid://2592362371",
        ImageColor3 = Color3.new(),
        ScaleType = Enum.ScaleType.Slice,
        SliceCenter = Rect.new(2, 2, 62, 62),
        Parent = self.main
    })

    self.top.InputBegan:connect(function(input)
        if input.UserInputType.Name == "MouseButton1" then
            dragObject = self.main
            dragging = true
            dragStart = input.Position
            startPos = dragObject.Position
            if library.popup then library.popup:Close() end
        end
    end)
    self.top.InputChanged:connect(function(input)
        if dragging and input.UserInputType.Name == "MouseMovement" then
            dragInput = input
        end
    end)
    self.top.InputEnded:connect(function(input)
        if input.UserInputType.Name == "MouseButton1" then
            dragging = false
        end
    end)

    function self:selectTab(tab)
        if self.currentTab == tab then return end
        if library.popup then library.popup:Close() end
        if self.currentTab then
            self.currentTab.button.TextColor3 = Color3.fromRGB(255, 255, 255)
            for _, column in next, self.currentTab.columns do
                column.main.Visible = false
            end
        end
        self.main.Size = UDim2.new(0, 16 + ((#tab.columns < 2 and 2 or #tab.columns) * 239), 0, 600)
        self.currentTab = tab
        tab.button.TextColor3 = library.flags["Menu Accent Color"]
        pcall(function()
            self.tabHighlight:TweenPosition(UDim2.new(0, tab.button.Position.X.Offset, 0, 50), "Out", "Quad", 0.2, true)
            self.tabHighlight:TweenSize(UDim2.new(0, tab.button.AbsoluteSize.X, 0, -1), "Out", "Quad", 0.1, true)
        end)
        for _, column in next, tab.columns do
            column.main.Visible = true
        end
    end

    spawn(function()
        while library do
            task.wait(1)
            pcall(function()
                local listOption = self.options and self.options["Config List"]
                if not listOption or type(listOption.values) ~= "table" then return end
                local Configs = self:GetConfigs()
                for _, config in next, Configs do
                    if not table.find(listOption.values, config) then
                        listOption:AddValue(config)
                    end
                end
                for _, config in next, listOption.values do
                    if not table.find(Configs, config) then
                        listOption:RemoveValue(config)
                    end
                end
            end)
        end
    end)

    for _, tab in next, self.tabs do
        if tab.canInit then
            tab:Init()
            self:selectTab(tab)
        end
    end

    self:AddConnection(inputService.InputEnded, function(input)
        if input.UserInputType.Name == "MouseButton1" and self.slider then
            self.slider.slider.BorderColor3 = Color3.new()
            self.slider = nil
        end
    end)

    self:AddConnection(inputService.InputChanged, function(input)
        if not self.open then return end

        if input.UserInputType.Name == "MouseMovement" then

            if self.slider then
                self.slider:SetValue(self.slider.min + ((input.Position.X - self.slider.slider.AbsolutePosition.X) / self.slider.slider.AbsoluteSize.X) * (self.slider.max - self.slider.min))
            end
        end
        if input == dragInput and dragging and library.draggable then
            local delta = input.Position - dragStart
            local yPos = (startPos.Y.Offset + delta.Y) < -36 and -36 or startPos.Y.Offset + delta.Y
            local target = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, yPos)
            local ok = pcall(function() dragObject:TweenPosition(target, "Out", "Quint", 0.1, true) end)
            if not ok then dragObject.Position = target end
        end
    end)

    -- Executor hooks are optional: some executors restrict game metamethods,
    -- and a failed hook must never take the whole UI down with it.
    if type(hookmetamethod) == "function" then
        pcall(function()
            local Old_index
            Old_index = hookmetamethod(game, "__index", function(t, i)
                return Old_index(t, i)
            end)

            local Old_new
            Old_new = hookmetamethod(game, "__newindex", function(t, i, v)
                return Old_new(t, i, v)
            end)
        end)
    end

    if not getgenv().silent then
        delay(1, function() self:Close() end)
    end
end

local function promptLib()
    local RunService = game:GetService("RunService")
    local CoreGui = game:GetService("CoreGui")

    local ErrorPrompt = getrenv().require(CoreGui.RobloxGui.Modules.ErrorPrompt)
    local function NewScreen(ScreenName)
        local Screen = Instance.new("ScreenGui")
        Screen.Name = ScreenName
        Screen.ResetOnSpawn = false
        Screen.IgnoreGuiInset = true
        sethiddenproperty(Screen,
        "OnTopOfCoreBlur",true)
        Screen.RobloxLocked = true
        Screen.Parent = CoreGui
        return Screen
    end

    return function(Title,Message,Buttons)
        local Screen = NewScreen("Prompt")
        local Prompt = ErrorPrompt.new("Default",{
            MessageTextScaled = false,
            PlayAnimation = false,
            HideErrorCode = true
        })
        for Index,Button in pairs(Buttons) do
            local Old = Button.Callback
            Button.Callback = function(...)
                RunService:SetRobloxGuiFocused(false)
                Prompt:_close()
                Screen:Destroy()
                return Old(...)
            end
        end

        Prompt:setErrorTitle(Title)
        Prompt:updateButtons(Buttons)
        Prompt:setParent(Screen)
        RunService:SetRobloxGuiFocused(true)
        Prompt:_open(Message)
        return Prompt,Screen
    end
end

--LIBRARY END

]=],
    ["core/services.lua"] = [=[
return function(Ctx)
    local Players           = game:GetService("Players")
    local RunService        = game:GetService("RunService")
    local UserInputService  = game:GetService("UserInputService")
    local CollectionService = game:GetService("CollectionService")
    local Lighting          = game:GetService("Lighting")
    local Workspace         = game:GetService("Workspace")
    local ReplicatedStorage = game:GetService("ReplicatedStorage")
    local ReplicatedFirst   = game:GetService("ReplicatedFirst")
    local VirtualUser       = game:GetService("VirtualUser")
    local LocalPlayer       = Players.LocalPlayer

    -- Mirror of Services.Camera, kept in sync by the handler below; the ESP
    -- hot path reads this local instead of the table field.
    local Camera = Workspace.CurrentCamera

    local Services = {
        Players           = Players,
        RunService        = RunService,
        UserInputService  = UserInputService,
        CollectionService = CollectionService,
        Lighting          = Lighting,
        Workspace         = Workspace,
        ReplicatedStorage = ReplicatedStorage,
        ReplicatedFirst   = ReplicatedFirst,
        VirtualUser       = VirtualUser,
        LocalPlayer       = LocalPlayer,
        Camera            = Workspace.CurrentCamera,
    }

    Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
        Camera = Workspace.CurrentCamera
        Services.Camera = Camera
    end)

    local V2 = Vector2.new
    local V3 = Vector3.new

    local Math = {
        clamp  = math.clamp,
        huge   = math.huge,
        V2     = V2,
        V3     = V3,
        CFrame = CFrame,
        RGB    = Color3.fromRGB,
        mfloor = math.floor,
        mabs   = math.abs,
        msqrt  = math.sqrt,
    }

    -- FindFirstChild instead of WaitForChild: a missing Client/Configs path
    -- (executor cache, stripped place, etc.) must not yield forever and block
    -- the whole loader. resolveModule treats a nil Configs as "no data".
    local ClientFolder = ReplicatedStorage:FindFirstChild("Client")
    local Configs      = ClientFolder and ClientFolder:FindFirstChild("Configs")

    local function resolveModule(name: string): any
        if not Configs then return nil end
        local mod = Configs:FindFirstChild(name)
        if not mod then return nil end
        local ok, data = pcall(require, mod)
        return ok and data or nil
    end

    local ItemData = resolveModule("ItemData") or {}
    local Globals  = resolveModule("globals") or {}

    local function getWeaponPhysics(weaponName: string): (number, number)
        local fireConfig = ItemData[weaponName] and ItemData[weaponName].FireConfig
        local velocity   = fireConfig and fireConfig.MuzzleVelocity
        local speed      = (type(velocity) == "number" and velocity > 100) and velocity or 4700
        local gravity    = (type(Globals.ProjectileGravity) == "number" and Globals.ProjectileGravity) or -31.392
        return speed, gravity
    end

    -- Vector2 is an immutable value type, so the shared zero is identical to
    -- a fresh V2(0, 0) on every camera-missing call.
    local ZERO_V2 = V2(0, 0)

    local function WorldToScreen(pos)
        local cam = Camera
        if not cam then return ZERO_V2, false, 0 end
        local p, vis = cam:WorldToViewportPoint(pos)
        local z = p.Z
        return V2(p.X, p.Y), vis and z > 0, z
    end

    local setRenderProperty = type(setrenderproperty) == "function"
        and setrenderproperty
        or function(obj, prop, value) obj[prop] = value end
    local isRenderObj = type(isrenderobj) == "function" and isrenderobj or nil

    local function applyProps(obj, props)
        local isRender = isRenderObj ~= nil and isRenderObj(obj)
        for k, v in pairs(props) do
            if isRender then
                setRenderProperty(obj, k, v)
            else
                obj[k] = v
            end
        end
        return obj
    end

    Ctx.Services = Services
    Ctx.Math     = Math
    Ctx.Utils    = {
        resolveModule    = resolveModule,
        getWeaponPhysics = getWeaponPhysics,
        WorldToScreen    = WorldToScreen,
        applyProps       = applyProps,
    }

    Ctx.World   = Ctx.World   or {}
    Ctx.Visuals = Ctx.Visuals or {}
    Ctx.Misc    = Ctx.Misc    or {}
    Ctx.ESP     = Ctx.ESP     or {}
    Ctx.Combat  = Ctx.Combat  or {}
    Ctx.UI      = Ctx.UI      or {}

    -- Shared require cache: modules are resolved once per path and cached, so
    -- the same client library / class isn't re-required (and re-loaded) every
    -- time a feature module asks for it. Players class, Framework, Bullets and
    -- Network are each asked for by several modules.
    local requireCache = {}
    local function cachedRequire(path)
        if requireCache[path] ~= nil then return requireCache[path] end
        local ok, result = pcall(require, path)
        requireCache[path] = ok and result or false
        return requireCache[path]
    end
    Ctx.Require = cachedRequire
end

]=],
    ["core/constants.lua"] = [=[
--!optimize 2
--!nocheck

return function(Ctx)
    local Utils = Ctx.Utils

    local ESP_DRAW_KEYS = {
        "BoxTop", "BoxBottom", "BoxLeft", "BoxRight", "BoxFilled",
        "CornerTLH", "CornerTLV", "CornerTRH", "CornerTRV",
        "CornerBLH", "CornerBLV", "CornerBRH", "CornerBRV",
        "HPBarBG", "HPBar", "NameDraw", "WeapDraw", "DistDraw", "Tracer", "HPLabel",
    }

    local Constants = {
        HEALTH_TTL      = 0.09,
        WEAPON_TTL      = 0.25,
        CULL_MARGIN     = 32,
        ESP_DRAW_KEYS   = ESP_DRAW_KEYS,
        ESP_KEY_COUNT   = #ESP_DRAW_KEYS,
        projectile_grav = -31.392,
        ItemData        = Utils.resolveModule("ItemData") or {},
        Globals         = Utils.resolveModule("globals") or {},

        WallbangMaterials = {
            [Enum.Material.Plastic]       = 1.0,
            [Enum.Material.SmoothPlastic] = 1.0,
            [Enum.Material.Wood]          = 1.2,
            [Enum.Material.WoodPlanks]    = 1.2,
            [Enum.Material.Concrete]      = 2.5,
            [Enum.Material.Brick]         = 2.2,
            [Enum.Material.Cobblestone]   = 2.4,
            [Enum.Material.Metal]         = 3.5,
            [Enum.Material.DiamondPlate]  = 3.8,
            [Enum.Material.Foil]          = 0.4,
            [Enum.Material.Fabric]        = 0.3,
            [Enum.Material.Glass]         = 0.2,
            [Enum.Material.Ice]           = 0.5,
            [Enum.Material.Sand]          = 1.8,
            [Enum.Material.Mud]           = 2.0,
            [Enum.Material.Rock]          = 2.8,
            [Enum.Material.Granite]       = 3.0,
            [Enum.Material.Marble]        = 3.0,
            [Enum.Material.Slate]         = 2.6,
            [Enum.Material.Sandstone]     = 2.3,
            [Enum.Material.CorrodedMetal] = 3.2,
            [Enum.Material.Neon]          = 0.5,
            [Enum.Material.ForceField]    = 9999,
        },

        KillInsults = {
            '%s was pwned by fun.xyz 😂',
            '%s imagine being so bad',
            '%s didnt have fun.xyz',
            'Smoking that %s pack 😂',
            '%s got wrecked by fun.xyz 😂',
            'Can %s even spell "competent"? 🤔',
            '%s must be allergic to winning. 🤧',
            '%s is like a lost puppy without fun.xyz. 🐶',
            '%s, did your brain take a vacation without you? 🧠🏖️',
            "You're a walking cautionary tale, %s. ⚠️",
            '%s is a masterpiece of incompetence. 🎨👎',
            '%s stormtroopers aim better than you.',
            "you're a disgrace to your family, %s",
            '%s Dogged on by fun.xyz LAWL!',
            "Hey %s, try beating your own record of failure. 🥇",
            "%s, you're the kind of person who trips over their own shadow. 🌑",
            "Even a blindfolded archer has better aim than %s. 🏹",
            "%s's performance is like watching a train wreck in slow motion. 🚂💥",
            "If stupidity were a superpower, %s would be invincible. 🦸‍♂️",
            "I've seen more ambition in a sloth than in %s. 🦥",
        },

        CrashBanPackets = {
            'Zombie Pushback Force Request',
            'Movestate Sync Request',
            'Update Character Position',
            'Request Physics State Sync',
            'Map Icon History Sync',
            'Playerlist Staff Icon Get',
            'Inventory Sync Request',
            'Wardrobe Resync Request',
            'Door Interact ',
            'Sorry Mate, Wrong Path :/',
            'Chat Message Send',
            'Ping Return',
        },

        BanPackets = {
            'Bullet Impact Interaction',
            'Animation State Fetch',
        },

        CharacterTargets = {
            "Head", "UpperTorso", "LowerTorso",
            "LeftUpperArm",  "LeftLowerArm",  "LeftHand",
            "RightUpperArm", "RightLowerArm", "RightHand",
            "LeftUpperLeg",  "LeftLowerLeg",  "LeftFoot",
            "RightUpperLeg", "RightLowerLeg", "RightFoot",
            "Torso", "Left Arm", "Right Arm", "Left Leg", "Right Leg",
        },

        RandomParts = {
            "Head", "HumanoidRootPart", "UpperTorso",
            "LeftUpperArm", "RightUpperArm",
        },
    }

    Ctx.Constants = Constants
end

]=],
    ["core/state.lua"] = [=[
--!optimize 2
--!nocheck

return function(Ctx)
    local Services    = Ctx.Services
    local Lighting    = Services.Lighting
    local LocalPlayer = Services.LocalPlayer
    local RGB         = Ctx.Math.RGB
    local Constants   = Ctx.Constants

    local State = {
        FrameTimer          = tick(),
        FrameCounter        = 0,
        FPS                 = 60,
        lastWatermarkString = "",

        watermarkEnabled = true,
        WatermarkGui     = nil,
        WatermarkInfo    = nil,
        UpdateWatermark  = nil,

        Connections = {
            renderConn         = nil,
            inputBeganConn     = nil,
            inputEndedConn     = nil,
            cameraConn         = nil,
            playerAddedConn    = nil,
            playerRemovingConn = nil,
            predConn           = nil,
            cameraStepConn     = nil,
            charAppearedConn   = nil,
            charGunConn        = nil,
            charClassConn      = nil,
            weaponCharConn     = nil,
            charEquipResetConn = nil,
            lightingConn       = nil,
            lightingConn2      = nil,
        },

        RayParams           = RaycastParams.new(),
        IgnoreList          = {},
        VisibilityCache     = setmetatable({}, { __mode = "k" }),
        VisPosThreshold     = 2.5,
        VisCacheTTL         = 0.60,
        MaxRaycastsPerFrame = 2,
        MaxAimbotRaycasts   = 5,
        RaycastCount        = 0,
        AimbotRaycastCount  = 0,
        VisibilityFrame     = 0,

        HealthCache = {},
        WeaponCache = {},

        lightingSnapshot = {
            Brightness     = Lighting.Brightness,
            ClockTime      = Lighting.ClockTime,
            FogEnd         = Lighting.FogEnd,
            FogStart       = Lighting.FogStart,
            GlobalShadows  = Lighting.GlobalShadows,
            Ambient        = Lighting.Ambient,
            OutdoorAmbient = Lighting.OutdoorAmbient,
            EnvironmentDiffuseScale  = Lighting.EnvironmentDiffuseScale,
            EnvironmentSpecularScale = Lighting.EnvironmentSpecularScale,
        },
        customLightMode         = false,
        lightingMode            = "Main Menu",
        actualLightingMode      = nil,
        originalLightingSetMode = nil,
        AR2Lighting             = nil,

        CurrentTarget          = nil,
        CurrentTargetPart      = nil,
        CurrentTargetScreenPos = nil,
        AimbotActive           = false,
        -- (legacy State.Prediction table removed; see modules/combat/prediction.lua)
        PlayerClass            = nil,
        playerClass            = nil,

        originalFire         = nil,
        originalFireFunction = nil,
        originalRecoilUpval  = nil,
        originalSpreadUpval  = nil,
        recoilUpvalIndex     = nil,
        spreadUpvalIndex     = nil,
        recoilUpvalName      = nil,
        spreadUpvalName      = nil,
        noRecoilStrength     = 0,
        noRecoilMode         = "off",
        noRecoilWarned       = false,
        noRecoilWatchdog     = false,
        noRecoilFireSlot     = nil,
        recoilDataHooks      = nil,
        footstepsMuted       = false,
        cameraStep           = nil,
        cameraRecoilUpvalIndex = nil,
        originalCameraRecoil = nil,
        cameraRotationData   = nil,
        cameraRecoilWrapper  = nil,
        cameraPitchKey       = nil,
        cameraYawKey         = nil,
        cameraInstance       = nil,
        cameraRecoilName     = nil,
        originalFireModes    = {},
        unlockFiremodes      = false,
        bulletSpeed          = 4700,
        triggerbotShooting   = false,
        triggerbotClass      = nil,
        triggerbotItem       = nil,
        triggerbotLastShot   = 0,
        triggerbotPulseToken = nil,
        perfectSilentAim     = true,

        instantReloadEnabled = false,
        originalOnReload     = nil,
        reloadHooked         = false,

        allFireModes       = false,
        allFireModes_table = { "Automatic", "Semiautomatic", "Burst" },
        allFireModesConn   = nil,
        allFireModesPending = nil,
        gunEquipConn       = nil,
        reloadEquipConn    = nil,
        reloadChildConn    = nil,
        fireModeEquipConn  = nil,
        fireModeChildConn  = nil,

        equipAnywhere       = false,
        equipAnywhereHooked = false,

        magicEnabled    = false,
        magicRange      = 1500,
        magicScanRadius = 8,

        originalUsername = LocalPlayer and LocalPlayer.Name or "Player",
        spoofedUsername  = LocalPlayer and LocalPlayer.Name or "Player",

        charEnabled  = false,
        charColor    = RGB(255, 0, 0),
        charMaterial = Enum.Material.ForceField,
        charOriginal = {},

        gunEnabled  = false,
        gunColor    = RGB(255, 255, 255),
        gunMaterial = Enum.Material.Plastic,
        gunOriginal = {},

        hitSoundEnabled = false,
        hitSoundVolume  = 0.7,
        hitSound        = nil,

        hiddenTrees   = {},
        hiddenFoliage = {},

        wallbangTagConn = nil,
        wallbangTagged  = setmetatable({}, { __mode = "k" }),

        FOVCircle       = Drawing.new("Circle"),
        SnapLine        = Drawing.new("Line"),
        chLines         = {},
        hmLines         = {},
        chDot           = Drawing.new("Circle"),
        chDotOutline    = Drawing.new("Circle"),
        chCircle        = Drawing.new("Circle"),
        chCircleOutline = Drawing.new("Circle"),
        spinAngle       = 0,
        customFOVActive = false,
        fovTweenConn    = nil,

        ESPObjects              = {},
        CorpseESP               = {},
        corpseListenerInstalled = false,
        AR2CharacterCache       = {},
        VelocityTracker         = {},

        VehicleESPObjects = {},
        vehicleESPConns   = {},

        wallbangDepth     = 80,
        wallbangFalloff   = 0.6,
        wallbangMaterials = Constants.WallbangMaterials,
        KillInsults       = Constants.KillInsults,
        CrashBanPackets   = Constants.CrashBanPackets,
        BanPackets        = Constants.BanPackets,
        CharacterTargets  = Constants.CharacterTargets,
        RandomParts       = Constants.RandomParts,
    }

    local globals = {
        ESP = {
            Enabled           = true,
            Box               = true,
            BoxFilled         = false,
            BoxColor          = RGB(255, 255, 255),
            CornerBox         = false,
            CornerColor       = RGB(255, 255, 255),
            ShowName          = true,
            ShowDistance      = true,
            NameColor         = RGB(255, 255, 255),
            HealthBar         = true,
            HealthText        = true,
            HealthLowColor    = RGB(255, 50, 50),
            HealthNormalColor = RGB(50, 255, 50),
            EquippedItem      = true,
            Tracers           = false,
            TracerColor       = RGB(0, 0, 255),
            TracerOrigin      = "Bottom",
            MaxDistance       = 2000,
        },

        VehicleESP = {
            Enabled        = false,
            MaxDistEnabled = true,
            MaxDistance    = 1000,
            ShowNames      = true,
            ShowDistance   = true,
            NameColor      = RGB(255, 255, 255),
        },

        NoDamageTint  = { Enabled = false },
        SkyboxEnabled = false,
        CurrentSkybox = "Purple Nebula",

        Corpse = {
            Enabled       = true,
            ShowName      = true,
            ShowDistance  = false,
            DistanceCheck = false,
            MaxDistance   = 2000,
            Color         = RGB(255, 60, 60),
        },

        Chams = {
            Enabled             = false,
            Color               = RGB(255, 0, 255),
            FillTransparency    = 0.5,
            OutlineColor        = RGB(255, 255, 255),
            OutlineTransparency = 0,
            VisibleOnly         = false,
            TeamCheck           = true,
        },

        Aimbot = {
            Enabled       = false,
            Key           = Enum.UserInputType.MouseButton2,
            Mode          = "FOV",
            FOV           = 150,
            Sensitivity   = 50,
            Priority      = { "Head" },
            TeamCheck     = true,
            VisibleOnly   = true,
            Prediction    = false,
            ShowFOV       = true,
            FOVColor      = RGB(170, 85, 255),
            ShowSnapLines = true,
            SnapLineColor = RGB(170, 85, 255),
        },

        SilentAim = {
            Enabled       = false,
            TargetPart    = "Head",
            FOV           = 150,
            TargetMaxDist = 2050,
            TeamCheck     = false,
            VisibleCheck  = false,
            Prediction    = true,
        },

        Triggerbot = {
            Enabled       = false,
            TargetPart    = "Head",
            FOV           = 120,
            MaxDistance   = 2050,
            DistanceCheck = true,
            VisibleCheck  = true,
            TeamCheck     = true,
            FireRate      = 0,
        },

        MagicAim = {
            on             = false,
            fov            = 250,
            ignoreFov      = false,
            maxDist        = 1200,
            maxBend        = 180,
            part           = "Head",
            visCheck       = false,
            dropComp       = true,
            bulletSpeed    = 0,
            killSpread     = true,
            originShift    = true,
            redirectChance = 100,
        },

        MagicBullet = {
            searchRadius = 10,
            forwardNudge = 1,
        },

        Wallbang = { Enabled = false },

        Crosshair = {
            Enabled        = true,
            Style          = "Cross",
            Size           = 8,
            Length         = 8,
            Thickness      = 1.5,
            Gap            = 4,
            Color          = RGB(170, 85, 255),
            OutlineColor   = RGB(0, 0, 0),
            Outline        = true,
            Dot            = false,
            DotSize        = 2,
            Spin           = false,
            FollowMouse    = false,
        },

        Hitmarker = {
            Enabled   = false,
            Size      = 8,
            Outline   = true,
            Sound     = false,
            Color     = RGB(255, 255, 255),
            KillColor = RGB(255, 80, 80),
            Duration  = 0.25,
        },
        ShotLogEnabled = false,
        MeleeBackshot  = false,
        ZombieHealth   = false,

        Tracer = {
            Enabled      = true,
            Color        = RGB(0, 0, 255),
            Transparency = 0,
            Lifetime     = 0.4,
        },

        Lighting = {
            FullBright   = false,
            NoFog        = false,
            Ambient      = false,
            AmbientColor = RGB(255, 255, 255),
            CustomTime   = false,
            TimeValue    = 12,
        },

        KillSay           = { Enabled = false },
        ZombieCircle      = { Enabled = false, Radius = 8, Speed = 90 },
        Fly               = { Enabled = false, Speed = 60 },
        zombieList        = {},
        GlobalFlinchMod   = 1,
        PredictionEnabled = false,
        BulletDropEnabled = false,

        -- Feature toggles (see modules: network.lua / misc.lua / melee.lua)
        NoFallDamage      = false,
        InfiniteJump      = false,
        AntiAFK           = false,
        ZombieFarm        = { Enabled = false, Range = 9, Interval = 0.6 },
    }

    Ctx.State   = State
    Ctx.globals = globals
end

]=],
    ["core/network.lua"] = [=[
--!optimize 2
--!nocheck

return function(Ctx)
    local Services    = Ctx.Services
    local LocalPlayer = Services.LocalPlayer
    local globals     = Ctx.globals

    local network, oldSend, oldFetch = {}, nil, nil
    local okNetwork = pcall(function()
        local mod = require(Services.ReplicatedStorage.Client.Libraries.Network)
        network = mod
        oldSend = mod.Send
        oldFetch = mod.Fetch
    end)
    if not okNetwork or type(oldSend) ~= "function" then
        warn("[peripheral.wtf] Network library unavailable; remote hooks disabled")
        network, oldSend, oldFetch = {}, nil, nil
    end

    -- Packet names are static; a hash lookup beats scanning two arrays on
    -- every single network send.
    local bannedPackets = {}
    for _, name in next, Ctx.Constants.CrashBanPackets do bannedPackets[name] = true end
    for _, name in next, Ctx.Constants.BanPackets      do bannedPackets[name] = true end

    -- AR2 shuffles the Character State Report arguments with a seeded random
    -- (NetworkSyncHeartbeat) so index-based spoofing breaks between updates.
    -- The only string value in the report is MoveState, so identify it by
    -- value instead of by position. This works for both the older Send path
    -- and the newer Fetch path.
    local validMoveStates = {
        Walking        = true,
        Running        = true,
        Climbing       = true,
        Swimming       = true,
        SprintSwimming = true,
        Sitting        = true,
        Crouching      = true,
        Falling        = true,
        Freefall       = true,
        Jumping        = true,
        Vaulting       = true,
    }

    local stateFlip = false
    local NETWORK_VELOCITY_CAP = 14

    -- Hoisted invariants: stdlib math functions and enum items never change at
    -- runtime, so load-time locals are identical to per-packet lookups.
    local mabs         = math.abs
    local mmax         = math.max
    local AIR_MATERIAL = Enum.Material.Air

    local function getFlyCharacter()
        if not (globals.Fly and globals.Fly.Enabled) then return nil end

        local char = LocalPlayer.Character
        if not char or not char.Parent then return nil end

        local hum = char:FindFirstChildOfClass("Humanoid")
        local hrp = char:FindFirstChild("HumanoidRootPart")
        if not hum or not hrp or hum.Health <= 0 or hum.SeatPart then return nil end

        return hum, hrp
    end

    local function spoofStateReport(args, hum, hrp)
        local original
        for i = 1, #args do
            local value = args[i]
            if type(value) == "string" and validMoveStates[value] then
                original = value
                break
            end
        end
        if not original then return end

        local desired
        if original == "Swimming" or original == "SprintSwimming" then
            desired = "SprintSwimming"
        elseif original == "Falling" or original == "Freefall" or original == "Jumping" then
            -- Airborne states are what trip AR2's teleport check. Alternate
            -- between the two states ARS.RED has used for years: Climbing
            -- allows vertical movement, Running keeps the packet legal.
            stateFlip = not stateFlip
            desired = stateFlip and "Climbing" or "Running"
        else
            local velocity = hrp.AssemblyLinearVelocity
            if mabs(velocity.Y) > 1 or hum.FloorMaterial == AIR_MATERIAL then
                stateFlip = not stateFlip
                desired = stateFlip and "Climbing" or "Running"
            else
                desired = "Running"
            end
        end

        for i = 1, #args do
            local value = args[i]
            if type(value) == "string" and validMoveStates[value] then
                args[i] = desired
            end
        end
    end

    -- Hoisted out of spoofReportVelocity: it captured nothing but constants,
    -- so one module-level function beats a fresh closure per packet.
    local function matches(value, candidate)
        if not candidate or candidate.Magnitude <= NETWORK_VELOCITY_CAP then return false end
        return (value - candidate).Magnitude <= mmax(2, candidate.Magnitude * 0.2)
    end

    local function spoofReportVelocity(args, hrp)
        local actual  = hrp.AssemblyLinearVelocity
        local desired = Ctx.Fly and Ctx.Fly.realVelocity

        for i = 1, #args do
            local value = args[i]
            if typeof(value) == "Vector3" and value.Magnitude > NETWORK_VELOCITY_CAP then
                if matches(value, actual) or matches(value, desired) then
                    args[i] = value.Unit * NETWORK_VELOCITY_CAP
                end
            end
        end
    end

    -- No Fall Damage: rewrite only the airborne states (Falling/Freefall/
    -- Jumping) to the Climbing/Running pair ARS.RED uses for fly, and only
    -- while actually airborne, so walking/seated/crouching reports and the
    -- landing report itself go through untouched. Velocity reports are NOT
    -- rewritten on this path - without fly, physics replication already
    -- matches what the server sees.
    local AIRBORNE_STATES = {
        Falling  = true,
        Freefall = true,
        Jumping  = true,
    }

    local function spoofFallState(args, hum, hrp)
        local velocity = hrp.AssemblyLinearVelocity
        if mabs(velocity.Y) <= 1 and hum.FloorMaterial ~= AIR_MATERIAL then
            return -- grounded; let the real state through
        end
        stateFlip = not stateFlip
        local desired = stateFlip and "Climbing" or "Running"
        for i = 1, #args do
            local value = args[i]
            if type(value) == "string" and AIRBORNE_STATES[value] then
                args[i] = desired
            end
        end
    end

    local function prepareStateReport(args)
        local hum, hrp = getFlyCharacter()
        if not hum and globals.NoFallDamage then
            local char = LocalPlayer.Character
            if char and char.Parent then
                local h = char:FindFirstChildOfClass("Humanoid")
                local r = char:FindFirstChild("HumanoidRootPart")
                if h and r and h.Health > 0 and not h.SeatPart then
                    hum, hrp = h, r
                end
            end
        end
        if not hum then return end

        if globals.Fly and globals.Fly.Enabled then
            spoofStateReport(args, hum, hrp)
            spoofReportVelocity(args, hrp)
        else
            spoofFallState(args, hum, hrp)
        end
    end

    local function setReadonlySafe(obj, value)
        if type(setreadonly) == "function" then
            pcall(setreadonly, obj, value)
        end
    end

    -- getnamecallmethod is an executor global that never changes at runtime;
    -- capture it (and its type check) once instead of per namecall.
    local getNcm    = getnamecallmethod
    local canGetNcm = type(getNcm) == "function"

    local networkMT, oldNamecall
    local namecallHooked = false
    if type(getrawmetatable) == "function" and type(setreadonly) == "function" then
        local okMt, mt = pcall(getrawmetatable, network)
        if okMt and mt then
            local mtx = rawget(mt, "__namecall")
            if type(mtx) == "function" then
                networkMT    = mt
                oldNamecall  = mtx
                local okHook = pcall(function()
                    setreadonly(mt, false)
                    rawset(mt, "__namecall", function(self, ...)
                        local method
                        if canGetNcm then
                            local okMethod, value = pcall(getNcm)
                            if okMethod then method = value end
                        end
                        if method == "Send" then
                            return network.Send(self, ...)
                        elseif method == "Fetch" and type(network.Fetch) == "function" then
                            return network.Fetch(self, ...)
                        end
                        return oldNamecall(self, ...)
                    end)
                end)
                if okHook then
                    namecallHooked = true
                else
                    pcall(rawset, mt, "__namecall", oldNamecall)
                    networkMT, oldNamecall = nil, nil
                end
                pcall(setreadonly, mt, true)
            end
        end
    end

    local function networkLayer(prevSend, name, ...)
        if bannedPackets[name] then return end

        if name == "Character State Report" then
            -- prepareStateReport only mutates args when Fly or NoFallDamage is
            -- enabled; with both off it provably no-ops, so skip the per-packet
            -- pack/unpack round-trip on the hottest packet.
            if not (globals.Fly and globals.Fly.Enabled) and not globals.NoFallDamage then
                return oldSend(network, name, ...)
            end
            local args = table.pack(...)
            prepareStateReport(args)
            return oldSend(network, name, table.unpack(args, 1, args.n))
        end

        if name == "Camera Report" or name == "Camera CFrame Report" then
            local data = { ... }
            if data[2] == "FreeCam" or data[2] == "Default" then data[2] = "Character" end
            return oldSend(network, name, table.unpack(data))
        end

        return prevSend(name, ...)
    end

    local function wrappedFetch(self, name, ...)
        if bannedPackets[name] then return end

        if name == "Character State Report" then
            -- See networkLayer: the pack/unpack round-trip is only needed when
            -- Fly or NoFallDamage can mutate args.
            if not (globals.Fly and globals.Fly.Enabled) and not globals.NoFallDamage then
                return oldFetch(self, name, ...)
            end
            local args = table.pack(...)
            prepareStateReport(args)
            return oldFetch(self, name, table.unpack(args, 1, args.n))
        end

        return oldFetch(self, name, ...)
    end

    -- Central Network.Send hook manager. Melee backshot, NoFallDamage and the
    -- library itself each register a layer keyed by feature, so no feature can
    -- overwrite another's hook and every restore tears its own layer down.
    local sendLayers = {}
    local hookedNetwork = false
    local realSend = function(name, ...)
        return oldSend(network, name, ...)
    end
    local function rebuildSendChain()
        local chain = realSend
        for _, item in ipairs(sendLayers) do
            local prev = chain
            chain = function(name, ...)
                return item.layer(prev, name, ...)
            end
        end
        setReadonlySafe(network, false)
        local ok = pcall(function() network.Send = chain end)
        setReadonlySafe(network, true)
        hookedNetwork = ok
    end
    local function addSendLayer(key, layer)
        for i, item in ipairs(sendLayers) do
            if item.key == key then
                item.layer = layer
                rebuildSendChain()
                return
            end
        end
        table.insert(sendLayers, { key = key, layer = layer })
        rebuildSendChain()
    end
    local function removeSendLayer(key)
        for i = #sendLayers, 1, -1 do
            if sendLayers[i].key == key then
                table.remove(sendLayers, i)
            end
        end
        rebuildSendChain()
    end
    local function restoreSendLayers()
        sendLayers = {}
        setReadonlySafe(network, false)
        pcall(function() network.Send = oldSend end)
        setReadonlySafe(network, true)
        hookedNetwork = false
    end

    if type(oldSend) == "function" then
        addSendLayer("network", networkLayer)
    end

    local function restoreNetwork()
        if not hookedNetwork and not namecallHooked then return end

        restoreSendLayers()
        if type(oldFetch) == "function" then
            setReadonlySafe(network, false)
            pcall(function()
                if network.Fetch ~= oldFetch then
                    network.Fetch = oldFetch
                end
            end)
            setReadonlySafe(network, true)
        end
        if namecallHooked and networkMT and oldNamecall then
            setReadonlySafe(networkMT, false)
            pcall(rawset, networkMT, "__namecall", oldNamecall)
            setReadonlySafe(networkMT, true)
            namecallHooked = false
        end
    end

    -- Ctx.Network is a proxy over the real module table: it exposes every
    -- field of `network` (Send, Fetch, etc.) via __index, while letting us
    -- attach AddSendLayer/RemoveSendLayer without touching the readonly
    -- module table itself.
    local networkApi = setmetatable({}, { __index = network })
    networkApi.AddSendLayer   = addSendLayer
    networkApi.RemoveSendLayer = removeSendLayer
    networkApi.RestoreSendLayers = restoreSendLayers
    Ctx.Network = networkApi
    Ctx.NetworkRestore = restoreNetwork
end

]=],
    ["core/reflection.lua"] = [=[
--!optimize 2
--!nocheck

-- Shared function introspection helpers. Executors disagree on whether debug
-- returns (name, value) or (value, name), and some strip names entirely, so
-- every consumer goes through this normalisation layer.

return function(Ctx)
    local executorGetUpvalue   = type(getupvalue) == "function" and getupvalue or nil
    local executorSetUpvalue   = type(setupvalue) == "function" and setupvalue or nil
    local debugGetUpvalue      = debug and debug.getupvalue
    local debugSetUpvalue      = debug and debug.setupvalue
    local executorGetInfo      = type(getinfo) == "function" and getinfo or nil
    local debugGetInfo         = debug and debug.getinfo
    local debugInfo            = debug and debug.info
    local executorGetConstants = type(getconstants) == "function" and getconstants or nil
    local debugGetConstants    = debug and debug.getconstants
    local debugGetConstant     = debug and debug.getconstant
    local debugGetUpvalueName  = debug and debug.getupvaluename

    local getUpvalue = type(executorGetUpvalue) == "function" and executorGetUpvalue
        or (type(debugGetUpvalue) == "function" and debugGetUpvalue or nil)
    local setUpvalueFn = type(executorSetUpvalue) == "function" and executorSetUpvalue
        or (type(debugSetUpvalue) == "function" and debugSetUpvalue or nil)

    local Reflection = {}

    -- Always returns (value, name). Works with standard Lua (name, value),
    -- executor (value, name), and stripped variants that omit the name.
    local upvalueOrder = nil -- "name_value" or "value_name" once observed

    local function lookupUpvalueName(fn, index)
        if type(debugGetUpvalueName) ~= "function" then return nil end
        local ok, name = pcall(debugGetUpvalueName, fn, index)
        if ok and type(name) == "string" and name ~= "" then return name end
        return nil
    end

    function Reflection.readUpvalue(fn, index)
        if type(getUpvalue) ~= "function" then return nil, nil end
        local ok, a, b = pcall(getUpvalue, fn, index)
        if not ok or (a == nil and b == nil) then return nil, nil end

        -- One unambiguous non-string value pins the executor's return order.
        if a ~= nil and type(a) ~= "string" and type(b) == "string" then
            upvalueOrder = "value_name"
            return a, b
        end
        if type(a) == "string" and b ~= nil and type(b) ~= "string" then
            upvalueOrder = "name_value"
            return b, a
        end

        local reported = lookupUpvalueName(fn, index)

        if type(a) == "string" and type(b) == "string" then
            if reported == b and reported ~= a then
                upvalueOrder = "value_name"
                return a, b
            end
            if reported ~= a and upvalueOrder == "value_name" then
                return a, b
            end
            upvalueOrder = "name_value"
            return b, a
        end

        if a == nil then
            -- (nil, value) from a stripped name_value executor, unless the
            -- second slot is the reported name of a nil-valued upvalue.
            if reported ~= nil and reported == b then
                upvalueOrder = "value_name"
                return nil, b
            end
            if type(b) ~= "string" then upvalueOrder = "name_value" end
            return b, nil
        end

        if b == nil then
            if type(a) ~= "string" then
                upvalueOrder = "value_name"
                return a, nil
            end
            if reported == a then
                upvalueOrder = "name_value"
                return nil, a
            end
            if reported == nil then
                if upvalueOrder == "name_value" then return nil, a end
                upvalueOrder = "value_name"
                return a, nil
            end
            if upvalueOrder == "value_name" then return a, nil end
            upvalueOrder = "name_value"
            return nil, a
        end

        -- Both slots non-nil, neither is a non-string value mixed with a name.
        if upvalueOrder == "value_name" then return a, b end
        upvalueOrder = "name_value"
        return b, a
    end

    function Reflection.setUpvalue(fn, index, value)
        if type(setUpvalueFn) ~= "function" then return false end
        local ok = pcall(setUpvalueFn, fn, index, value)
        return ok
    end

    function Reflection.functionName(fn)
        if type(fn) ~= "function" then return nil end

        if type(debugInfo) == "function" then
            local ok, name = pcall(debugInfo, fn, "n")
            if ok and type(name) == "string" and name ~= "" then return name end
        end

        if type(executorGetInfo) == "function" then
            local ok, info = pcall(executorGetInfo, fn)
            if ok then
                if type(info) == "table" and type(info.name) == "string"
                    and info.name ~= "" then
                    return info.name
                elseif type(info) == "string" and info ~= "" then
                    return info
                end
            end
            local ok2, info2 = pcall(executorGetInfo, fn, "n")
            if ok2 then
                if type(info2) == "string" and info2 ~= "" then return info2 end
                if type(info2) == "table" and type(info2.name) == "string"
                    and info2.name ~= "" then
                    return info2.name
                end
            end
        end

        if type(debugGetInfo) == "function" then
            local ok, info = pcall(debugGetInfo, fn)
            if ok then
                if type(info) == "table" and type(info.name) == "string"
                    and info.name ~= "" then
                    return info.name
                elseif type(info) == "string" and info ~= "" then
                    return info
                end
            end
            local ok2, info2 = pcall(debugGetInfo, fn, "n")
            if ok2 then
                if type(info2) == "string" and info2 ~= "" then return info2 end
                if type(info2) == "table" and type(info2.name) == "string"
                    and info2.name ~= "" then
                    return info2.name
                end
            end
        end

        return nil
    end

    function Reflection.getConstants(fn)
        if type(fn) ~= "function" then return nil end

        if type(executorGetConstants) == "function" then
            local ok, constants = pcall(executorGetConstants, fn)
            if ok and type(constants) == "table" then return constants end
        end
        if type(debugGetConstants) == "function" then
            local ok, constants = pcall(debugGetConstants, fn)
            if ok and type(constants) == "table" then return constants end
        end
        if type(debugGetConstant) == "function" then
            local constants = {}
            for i = 1, 512 do
                local ok, value = pcall(debugGetConstant, fn, i)
                if not ok or value == nil then break end
                constants[#constants + 1] = value
            end
            if #constants > 0 then return constants end
        end
        return nil
    end

    function Reflection.constantText(fn)
        local constants = Reflection.getConstants(fn)
        if type(constants) ~= "table" then return "" end
        local parts = {}
        for _, value in ipairs(constants) do
            if type(value) == "string" then
                parts[#parts + 1] = value:lower()
            end
        end
        return table.concat(parts, "\0")
    end

    -- Finds the first function upvalue whose own name, executor metadata or
    -- stored upvalue name contains one of the lowercase patterns. The fallback
    -- slot is only used when the helper exists as a function but names are
    -- stripped.
    function Reflection.findUpvalue(fn, patterns, fallbackIndex, limit)
        if type(fn) ~= "function" or type(patterns) ~= "table" then return nil end
        limit = tonumber(limit) or 64
        local fallbackValue, fallbackName

        for i = 1, limit do
            local value, upName = Reflection.readUpvalue(fn, i)
            if value == nil and upName == nil then break end

            if i == fallbackIndex then
                fallbackValue, fallbackName = value, upName
            end

            if type(value) == "function" then
                local meta      = Reflection.functionName(value)
                local metaLower = type(meta) == "string" and meta:lower() or ""
                local upLower   = type(upName) == "string" and upName:lower() or ""
                for _, pattern in ipairs(patterns) do
                    local needle = type(pattern) == "string" and pattern:lower() or ""
                    if needle ~= ""
                        and (metaLower:find(needle, 1, true)
                            or upLower:find(needle, 1, true)) then
                        return i, value, meta or upName
                    end
                end
            end
        end

        if type(fallbackValue) == "function" then
            return fallbackIndex, fallbackValue, fallbackName
        end
        return nil, nil, nil
    end

    Ctx.Reflection = Reflection
end

]=],
    ["modules/world/environment.lua"] = [=[
--!optimize 2
--!nocheck

return function(Ctx)
    local Services          = Ctx.Services
    local Lighting          = Services.Lighting
    local RunService        = Services.RunService
    local ReplicatedStorage = Services.ReplicatedStorage
    local Workspace         = Services.Workspace
    local RGB               = Ctx.Math.RGB
    local State             = Ctx.State
    local globals           = Ctx.globals
    local World             = Ctx.World

    local applyLighting

    local WHITE = RGB(255, 255, 255)

    -- Snapshot the atmosphere the first time we touch it so toggling all
    -- lighting options back off restores the map's original haze. The
    -- reference itself is cached; a stale one (map swap) is detected by the
    -- cheap .Parent check instead of a FindFirstChildOfClass scan per pass.
    local atmosphereSnapshot = nil
    local cachedAtmosphere = nil
    local function snapshotAtmosphere(atmo)
        atmosphereSnapshot = {
            Density = atmo.Density,
            Offset  = atmo.Offset,
            Haze    = atmo.Haze,
            Glare   = atmo.Glare,
        }
    end

    local function getAtmosphere()
        local atmo = cachedAtmosphere
        if atmo and atmo.Parent == Lighting then
            if not atmosphereSnapshot then
                snapshotAtmosphere(atmo)
            end
            return atmo
        end
        atmo = Lighting:FindFirstChildOfClass("Atmosphere")
        cachedAtmosphere = atmo
        if atmo and not atmosphereSnapshot then
            snapshotAtmosphere(atmo)
        end
        return atmo
    end

    local function rawIndex(inst, prop) return inst[prop] end
    local function rawSet(inst, prop, value) inst[prop] = value end

    -- Shadow-value cache: after a write we trust our own value for
    -- VERIFY_INTERVAL and skip the per-frame property read entirely; on
    -- expiry one real read confirms the game has not overwritten the
    -- property behind our back (AR2's controller does on mode changes).
    local VERIFY_INTERVAL = 0.25
    local shadowProps = setmetatable({}, { __mode = "k" })

    -- `now` is optional so per-frame callers (enforceActiveLighting) can
    -- sample tick() once per pass instead of once per property. Cache entries
    -- are reused in place instead of reallocated on every write; nothing else
    -- holds a reference to an entry table.
    local function setProp(inst, prop, value, now)
        local shadow = shadowProps[inst]
        local entry = shadow and shadow[prop]

        if not now then now = tick() end

        if entry and entry.value == value
            and (now - entry.verifiedAt) < VERIFY_INTERVAL then
            return
        end

        local ok, current = pcall(rawIndex, inst, prop)
        if not ok then return end

        if not shadow then
            shadow = {}
            shadowProps[inst] = shadow
        end
        if not entry then
            entry = {}
            shadow[prop] = entry
        end
        entry.value = value
        entry.verifiedAt = now

        if current ~= value then
            pcall(rawSet, inst, prop, value)
        end
    end

    local damageFadeOriginal = setmetatable({}, { __mode = "k" })

    local function applyNoDamageTint(enabled)
        if enabled then
            local damageFade = Lighting:FindFirstChild("DamageFade")
            if not damageFade then return end
            if damageFadeOriginal[damageFade] == nil then
                local ok, original = pcall(function() return damageFade.Enabled end)
                damageFadeOriginal[damageFade] = ok and original or true
            end
            damageFade.Enabled = false
        else
            for damageFade, original in pairs(damageFadeOriginal) do
                pcall(function() damageFade.Enabled = original end)
                damageFadeOriginal[damageFade] = nil
            end
        end
    end

    local Skybox = Instance.new("Sky")
    Skybox.Name = "peripheralSkybox"
    local Skyboxes = {
        ["Purple Nebula"]   = { SkyboxBk = "rbxassetid://159454299",  SkyboxDn = "rbxassetid://159454296",  SkyboxFt = "rbxassetid://159454293",  SkyboxLf = "rbxassetid://159454286",  SkyboxRt = "rbxassetid://159454300",  SkyboxUp = "rbxassetid://159454288" },
        ["Neptune"]         = { SkyboxBk = "rbxassetid://218955819",  SkyboxDn = "rbxassetid://218953419",  SkyboxFt = "rbxassetid://218954524",  SkyboxLf = "rbxassetid://218958493",  SkyboxRt = "rbxassetid://218957134",  SkyboxUp = "rbxassetid://218950090" },
        ["Redshift"]        = { SkyboxBk = "rbxassetid://401664839",  SkyboxDn = "rbxassetid://401664862",  SkyboxFt = "rbxassetid://401664960",  SkyboxLf = "rbxassetid://401664881",  SkyboxRt = "rbxassetid://401664901",  SkyboxUp = "rbxassetid://401664936" },
        ["Aesthetic Night"] = { SkyboxBk = "rbxassetid://1045964490", SkyboxDn = "rbxassetid://1045964368", SkyboxFt = "rbxassetid://1045964655", SkyboxLf = "rbxassetid://1045964655", SkyboxRt = "rbxassetid://1045964655", SkyboxUp = "rbxassetid://1045962969" },
        ["Pink Daylight"]   = { SkyboxBk = "rbxassetid://271042516",  SkyboxDn = "rbxassetid://271077243",  SkyboxFt = "rbxassetid://271042556",  SkyboxLf = "rbxassetid://271042310",  SkyboxRt = "rbxassetid://271042467",  SkyboxUp = "rbxassetid://271077958" },
        ["Setting Sun"]     = { SkyboxBk = "rbxassetid://626460377",  SkyboxDn = "rbxassetid://626460216",  SkyboxFt = "rbxassetid://626460513",  SkyboxLf = "rbxassetid://626473032",  SkyboxRt = "rbxassetid://626458639",  SkyboxUp = "rbxassetid://626460625" },
        ["Fade Blue"]       = { SkyboxBk = "rbxassetid://153695414",  SkyboxDn = "rbxassetid://153695352",  SkyboxFt = "rbxassetid://153695452",  SkyboxLf = "rbxassetid://153695320",  SkyboxRt = "rbxassetid://153695383",  SkyboxUp = "rbxassetid://153695471" },
        ["Elegant Morning"] = { SkyboxBk = "rbxassetid://153767241",  SkyboxDn = "rbxassetid://153767216",  SkyboxFt = "rbxassetid://153767266",  SkyboxLf = "rbxassetid://153767200",  SkyboxRt = "rbxassetid://153767231",  SkyboxUp = "rbxassetid://153767288" },
    }

    local function applySkybox(name)
        local s = Skyboxes[name]
        if not s then return end
        for k, v in pairs(s) do
            if Skybox[k] ~= v then Skybox[k] = v end
        end
    end

    local savedGameSkies = {}
    local lightingSkyDirty = true -- force one scan when skybox is first enabled

    -- The game's lighting controller recreates/strips Sky instances whenever
    -- it re-applies a mode, so stash map skies instead of destroying them.
    -- Only scans Lighting when its children actually changed; otherwise the
    -- RenderStepped lighting loop used to call Lighting:GetChildren() every
    -- frame, allocating a fresh child array each time.
    local function hideGameSkies()
        if not lightingSkyDirty then return end
        lightingSkyDirty = false
        for _, child in ipairs(Lighting:GetChildren()) do
            if child:IsA("Sky") and child ~= Skybox then
                savedGameSkies[child] = true
                child.Parent = nil
            end
        end
    end

    local function markLightingDirty()
        lightingSkyDirty = true
    end

    -- Re-hides skies the game adds after a mode change without scanning
    -- Lighting every frame.
    local function watchLighting()
        pcall(function()
            Lighting.ChildAdded:Connect(markLightingDirty)
            Lighting.ChildRemoved:Connect(markLightingDirty)
        end)
    end

    local function restoreGameSkies()
        for sky in pairs(savedGameSkies) do
            if sky then
                pcall(function() sky.Parent = Lighting end)
            end
        end
        table.clear(savedGameSkies)
    end

    local function enforceSkybox()
        if not globals.SkyboxEnabled then return end
        hideGameSkies()
        if Skybox.Parent ~= Lighting then
            Skybox.Parent = Lighting
        end
        applySkybox(globals.CurrentSkybox)
    end

    watchLighting()

    local function setSkyboxEnabled(enabled, name)
        if enabled then
            globals.SkyboxEnabled = true
            if name then globals.CurrentSkybox = name end
            enforceSkybox()
        else
            globals.SkyboxEnabled = false
            Skybox.Parent = nil
            restoreGameSkies()
        end
        if applyLighting then applyLighting() end
    end

    local cloudOriginal = setmetatable({}, { __mode = "k" })

    local function setRemoveClouds(enabled)
        if enabled then
            local terrain = Workspace:FindFirstChildOfClass("Terrain")
            if not terrain then return end
            local clouds = terrain:FindFirstChildOfClass("Clouds")
            if not clouds then return end
            if cloudOriginal[clouds] == nil then
                local ok, original = pcall(function() return clouds.Enabled end)
                cloudOriginal[clouds] = ok and original or true
            end
            clouds.Enabled = false
        else
            for clouds, original in pairs(cloudOriginal) do
                pcall(function() clouds.Enabled = original end)
                cloudOriginal[clouds] = nil
            end
        end
    end

    local hiddenPartOriginal = setmetatable({}, { __mode = "k" })

    local function hideModel(model)
        for _, part in ipairs(model:GetDescendants()) do
            if part:IsA("BasePart") then
                if hiddenPartOriginal[part] == nil then
                    hiddenPartOriginal[part] = {
                        transparency = part.LocalTransparencyModifier,
                        collide      = part.CanCollide,
                    }
                end
                part.LocalTransparencyModifier = 1
                part.CanCollide                = false
            end
        end
    end

    local function restoreModel(model)
        for _, part in ipairs(model:GetDescendants()) do
            if part:IsA("BasePart") then
                local original = hiddenPartOriginal[part]
                if original ~= nil then
                    part.LocalTransparencyModifier = original.transparency
                    part.CanCollide                = original.collide
                    hiddenPartOriginal[part]       = nil
                end
            end
        end
    end

    local function setModelTransparency(model, value)
        if value and value > 0 then
            hideModel(model)
        else
            restoreModel(model)
        end
    end

    local function toggleHideModels(enabled, keywords, cacheKey)
        if enabled then
            for _, obj in ipairs(Workspace:GetDescendants()) do
                if obj:IsA("Model") then
                    local name = obj.Name:lower()
                    for _, kw in ipairs(keywords) do
                        if name:find(kw) then
                            State[cacheKey][obj] = true
                            setModelTransparency(obj, 1)
                            break
                        end
                    end
                end
            end
        else
            for obj in pairs(State[cacheKey]) do
                if obj and obj.Parent then
                    setModelTransparency(obj, 0)
                end
            end
            table.clear(State[cacheKey])
        end
    end

    local hiddenDoors = {}

    -- Continuous removal watcher: listens for new models added to Workspace and
    -- hides them if they match the removal keywords. Keeps trees/foliage gone
    -- even when they spawn in after the initial scan.
    local removalWatcherConn = nil
    local treesEnabled = false
    local foliageEnabled = false
    local function startRemovalWatcher()
        if removalWatcherConn then return end
        removalWatcherConn = Workspace.DescendantAdded:Connect(function(desc)
            if not treesEnabled and not foliageEnabled then return end
            if not desc:IsA("Model") then return end
            local name = desc.Name:lower()
            if treesEnabled and name:find("tree") then
                State.hiddenTrees[desc] = true
                setModelTransparency(desc, 1)
            elseif foliageEnabled and (name:find("bush") or name:find("shrub")
                or name:find("foliage") or name:find("plant") or name:find("fern")
                or name:find("leaves") or name:find("grass")) then
                State.hiddenFoliage[desc] = true
                setModelTransparency(desc, 1)
            end
        end)
    end

    local function stopRemovalWatcher()
        if removalWatcherConn then
            removalWatcherConn:Disconnect()
            removalWatcherConn = nil
        end
    end

    local function toggleRemoveDoors(enabled)
        if enabled then
            local elements = Workspace:FindFirstChild("Map")
            elements = elements and elements:FindFirstChild("Elements")
            if not elements then return end

            for _, building in ipairs(elements:GetDescendants()) do
                if building:IsA("Folder") and building.Name == "Doors" then
                    for _, doorWrapper in ipairs(building:GetChildren()) do
                        if doorWrapper:IsA("Model") then
                            local doorModel = doorWrapper:FindFirstChild("Door")
                            if doorModel then
                                hiddenDoors[doorModel] = true
                                setModelTransparency(doorModel, 1)
                            end
                        end
                    end
                end
            end
        else
            for doorModel in pairs(hiddenDoors) do
                if doorModel and doorModel.Parent then
                    setModelTransparency(doorModel, 0)
                end
            end
            table.clear(hiddenDoors)
        end
    end

    local function toggleRemoveTrees(enabled)
        toggleHideModels(enabled, { "tree" }, "hiddenTrees")
        treesEnabled = enabled
        if enabled then
            startRemovalWatcher()
        elseif not foliageEnabled then
            stopRemovalWatcher()
        end
    end

    local function toggleRemoveFoliage(enabled)
        toggleHideModels(enabled, { "bush", "shrub", "foliage", "plant", "fern", "leaves", "grass" }, "hiddenFoliage")
        foliageEnabled = enabled
        if enabled then
            startRemovalWatcher()
        elseif not treesEnabled then
            stopRemovalWatcher()
        end
    end

    local function restoreLighting()
        local s = State.lightingSnapshot
        if not s then return end
        setProp(Lighting, "Brightness",        s.Brightness)
        setProp(Lighting, "ClockTime",         s.ClockTime)
        setProp(Lighting, "FogEnd",            s.FogEnd)
        setProp(Lighting, "FogStart",          s.FogStart)
        setProp(Lighting, "GlobalShadows",     s.GlobalShadows)
        setProp(Lighting, "Ambient",           s.Ambient)
        setProp(Lighting, "OutdoorAmbient",    s.OutdoorAmbient)
        if s.EnvironmentDiffuseScale ~= nil then
            setProp(Lighting, "EnvironmentDiffuseScale", s.EnvironmentDiffuseScale)
        end
        if s.EnvironmentSpecularScale ~= nil then
            setProp(Lighting, "EnvironmentSpecularScale", s.EnvironmentSpecularScale)
        end

        local atmo = getAtmosphere()
        if atmo and atmosphereSnapshot then
            setProp(atmo, "Density", atmosphereSnapshot.Density)
            setProp(atmo, "Offset",  atmosphereSnapshot.Offset)
            setProp(atmo, "Haze",    atmosphereSnapshot.Haze)
            setProp(atmo, "Glare",   atmosphereSnapshot.Glare)
        end
    end

    applyLighting = function()
        local s = State.lightingSnapshot
        local l = globals.Lighting
        if not s or not l then return end

        local fullBright = l.FullBright
        local clearAtmo  = fullBright or l.NoFog or globals.SkyboxEnabled

        local brightness = s.Brightness
        local ambient    = s.Ambient
        local outdoor    = s.OutdoorAmbient
        local shadows    = s.GlobalShadows

        if fullBright then
            brightness = 2
            ambient    = WHITE
            outdoor    = WHITE
            shadows    = false
        elseif l.Ambient then
            ambient = l.AmbientColor
            outdoor = l.AmbientColor
        end

        setProp(Lighting, "Brightness",              brightness)
        setProp(Lighting, "Ambient",                 ambient)
        setProp(Lighting, "OutdoorAmbient",          outdoor)
        setProp(Lighting, "GlobalShadows",           shadows)
        setProp(Lighting, "FogStart",                l.NoFog and 0 or s.FogStart)
        setProp(Lighting, "FogEnd",                  l.NoFog and 100000 or s.FogEnd)
        setProp(Lighting, "ClockTime",               l.CustomTime and l.TimeValue or s.ClockTime)
        setProp(Lighting, "EnvironmentDiffuseScale", fullBright and 1 or s.EnvironmentDiffuseScale)
        setProp(Lighting, "EnvironmentSpecularScale", fullBright and 1 or s.EnvironmentSpecularScale)

        local atmo = getAtmosphere()
        if atmo and atmosphereSnapshot then
            setProp(atmo, "Density", clearAtmo and 0 or atmosphereSnapshot.Density)
            setProp(atmo, "Offset",  clearAtmo and 0 or atmosphereSnapshot.Offset)
            setProp(atmo, "Haze",    clearAtmo and 0 or atmosphereSnapshot.Haze)
            setProp(atmo, "Glare",   clearAtmo and 0 or atmosphereSnapshot.Glare)
        end
    end

    -- AR2's lighting controller rewrites Lighting/Atmosphere whenever it
    -- re-applies a mode, so simply setting the properties once is not enough.
    -- While any lighting option is active, keep re-asserting just that
    -- option every frame (Heartbeat runs after the game's own updates, so we
    -- win). Properties belonging to disabled options are never touched,
    -- which keeps AR2's normal day/night cycle running.
    local function enforceActiveLighting()
        local l = globals.Lighting
        if not l then return end

        -- One tick() sample shared by every setProp in this pass (runs twice
        -- per frame while any lighting option is active).
        local now = tick()

        if globals.SkyboxEnabled then
            enforceSkybox()
        end

        -- Haze lives on Atmosphere in AR2 (Lighting.Fog* alone is not enough).
        if globals.SkyboxEnabled or l.FullBright or l.NoFog then
            local atmo = getAtmosphere()
            if atmo and atmosphereSnapshot then
                setProp(atmo, "Density", 0, now)
                setProp(atmo, "Offset",  0, now)
                setProp(atmo, "Haze",    0, now)
                setProp(atmo, "Glare",   0, now)
            end
        end

        if l.FullBright then
            setProp(Lighting, "Brightness",              2, now)
            setProp(Lighting, "Ambient",                 WHITE, now)
            setProp(Lighting, "OutdoorAmbient",          WHITE, now)
            setProp(Lighting, "GlobalShadows",           false, now)
            setProp(Lighting, "EnvironmentDiffuseScale", 1, now)
            setProp(Lighting, "EnvironmentSpecularScale", 1, now)
        elseif l.Ambient then
            setProp(Lighting, "Ambient",        l.AmbientColor, now)
            setProp(Lighting, "OutdoorAmbient", l.AmbientColor, now)
        end

        if l.NoFog then
            setProp(Lighting, "FogStart", 0, now)
            setProp(Lighting, "FogEnd",   100000, now)
        end

        if l.CustomTime then
            setProp(Lighting, "ClockTime", l.TimeValue, now)
        end
    end

    local function tickLighting()
        local l = globals.Lighting
        if not l then return end
        if globals.SkyboxEnabled or l.FullBright or l.NoFog or l.Ambient or l.CustomTime then
            -- Re-assert every lighting property every frame so AR2's lighting
            -- controller can't overwrite them mid-frame. Runs on both
            -- RenderStepped and Heartbeat so we always win.
            applyLighting()
        end
    end

    -- Re-assert lighting once per frame. RenderStepped runs after AR2's
    -- controller writes and before the frame renders, so one phase is enough;
    -- the old duplicate Heartbeat connection re-ran the same work every frame.
    State.Connections.lightingConn = RunService.RenderStepped:Connect(tickLighting)

    local function getLightingModeValues()
        local values  = { "Main Menu" }
        local configs = ReplicatedStorage:FindFirstChild("Lighting")
        configs = configs and configs:FindFirstChild("Configs")
        if not configs then return values end
        for _, child in ipairs(configs:GetChildren()) do
            if child.Name ~= "Main Menu" then
                table.insert(values, child.Name)
            end
        end
        return values
    end

    local function findAR2Lighting()
        local lightingFolder = ReplicatedStorage:FindFirstChild("Lighting")
        if not lightingFolder then return nil end

        local candidates = {
            lightingFolder:FindFirstChild("Cycle"),
            lightingFolder:FindFirstChild("Mode Storage"),
        }

        local clientLibs = ReplicatedStorage:FindFirstChild("Client")
        clientLibs = clientLibs and clientLibs:FindFirstChild("Libraries")
        if clientLibs then
            for _, mod in ipairs(clientLibs:GetDescendants()) do
                if mod:IsA("ModuleScript") and mod.Name:lower():find("light", 1, true) then
                    table.insert(candidates, mod)
                end
            end
        end

        for _, mod in ipairs(lightingFolder:GetChildren()) do
            if mod:IsA("ModuleScript") then
                table.insert(candidates, mod)
            end
        end

        local function hasSetMode(lib)
            local ok, result = pcall(function() return type(lib.SetMode) == "function" end)
            return ok and result
        end

        for _, obj in ipairs(candidates) do
            if obj and obj:IsA("ModuleScript") then
                local ok, lib = pcall(require, obj)
                if ok and type(lib) == "table" and hasSetMode(lib) then
                    return lib
                end
            end
        end

        return nil
    end

    State.AR2Lighting = findAR2Lighting()

    local function setCustomLightingMode(mode)
        if not State.AR2Lighting or not State.originalLightingSetMode then return end
        pcall(State.originalLightingSetMode, State.AR2Lighting, mode or "Main Menu")
    end

    if State.AR2Lighting then
        local ok, isFunc = pcall(function() return type(State.AR2Lighting.SetMode) == "function" end)
        if ok and isFunc then
            State.originalLightingSetMode = State.AR2Lighting.SetMode
            pcall(function()
                State.AR2Lighting.SetMode = function(self, mode)
                    local isCaller = false
                    if checkcaller then pcall(function() isCaller = checkcaller() end) end
                    if not isCaller then State.actualLightingMode = mode end
                    if State.customLightMode then mode = State.lightingMode or "Main Menu" end
                    return State.originalLightingSetMode(self, mode)
                end
            end)
        end
    end

    World.applyNoDamageTint     = applyNoDamageTint
    World.applySkybox           = applySkybox
    World.setSkyboxEnabled      = setSkyboxEnabled
    World.setRemoveClouds       = setRemoveClouds
    World.toggleRemoveDoors     = toggleRemoveDoors
    World.toggleRemoveTrees     = toggleRemoveTrees
    World.toggleRemoveFoliage   = toggleRemoveFoliage
    World.restoreLighting       = restoreLighting
    World.applyLighting         = applyLighting
    World.getLightingModeValues = getLightingModeValues
    World.setCustomLightingMode = setCustomLightingMode
end

]=],
    ["modules/world/wallbang.lua"] = [=[
--!optimize 2
--!nocheck

return function(Ctx)
    local CollectionService = Ctx.Services.CollectionService
    local Workspace         = Ctx.Services.Workspace
    local State             = Ctx.State
    local World             = Ctx.World

    -- AR2 entity folders -- the same taxonomy the game's own Raycasting
    -- library uses (Workspace.Characters / .Zombies / .Corpses / .Vehicles).
    -- Everything under them is an entity, never cover. AR2 zombies carry NO
    -- Humanoid, so the isCharacterPart guard alone would tag every zombie
    -- part "Bullets Penetrate"; bulletCastLightFilter then ignores those
    -- parts and melee hit detection (a client-side BulletCastLight raycast)
    -- can never hit a zombie. Tagging vehicle parts likewise breaks
    -- VehicleCollisionRay, which skips tagged parts.
    local ENTITY_FOLDER_NAMES = { "Characters", "Zombies", "Corpses", "Vehicles" }
    local entityFolders = {}

    local function refreshEntityFolders()
        table.clear(entityFolders)
        for _, name in ipairs(ENTITY_FOLDER_NAMES) do
            local folder = Workspace:FindFirstChild(name)
            if folder then
                table.insert(entityFolders, folder)
            end
        end
    end

    local function isEntityPart(part)
        for _, folder in ipairs(entityFolders) do
            if part:IsDescendantOf(folder) then
                return true
            end
        end
        return false
    end

    local function isCharacterPart(part)
        -- Humanoids only ever live in Models; checking IsA("Model") first
        -- avoids a child-scan on every ancestor. Depth-capped: character
        -- models sit a few levels under workspace at most.
        local node = part.Parent
        local depth = 0
        while node and depth < 8 do
            if node:IsA("Model") and node:FindFirstChildOfClass("Humanoid") then
                return true
            end
            node = node.Parent
            depth = depth + 1
        end
        return false
    end

    local function removeCharacterWallbangTags(model)
        for _, part in ipairs(model:GetDescendants()) do
            -- Only strip tags this module applied; never touch the game's
            -- own "Bullets Penetrate" tags on character cosmetics, and keep
            -- the bookkeeping table from holding stale entries.
            if part:IsA("BasePart") and State.wallbangTagged[part] then
                CollectionService:RemoveTag(part, "Bullets Penetrate")
                State.wallbangTagged[part] = nil
            end
        end
    end

    local function tagWallbangPart(part)
        if not part:IsA("BasePart") then return end
        if isCharacterPart(part) or isEntityPart(part) then return end
        if CollectionService:HasTag(part, "Bullets Penetrate") then return end
        CollectionService:AddTag(part, "Bullets Penetrate")
        State.wallbangTagged[part] = true
    end

    local function startWallbangTagging()
        if State.wallbangTagConn then return end
        refreshEntityFolders()
        for _, part in ipairs(Workspace:GetDescendants()) do
            tagWallbangPart(part)
        end
        State.wallbangTagConn = Workspace.DescendantAdded:Connect(function(d)
            if d:IsA("BasePart") then
                -- The entity folders may not have existed when tagging started
                -- (a Zombies/Corpses/Vehicles folder created later). Re-resolve
                -- them once per uncaught part so late-arriving entities are
                -- still protected.
                if not isEntityPart(d) and not isCharacterPart(d) then
                    refreshEntityFolders()
                end
                tagWallbangPart(d)
            elseif d:IsA("Humanoid") then
                local model = d.Parent
                if model and model:IsA("Model") then
                    removeCharacterWallbangTags(model)
                end
            end
        end)
    end

    local function stopWallbangTagging()
        if State.wallbangTagConn then
            State.wallbangTagConn:Disconnect()
            State.wallbangTagConn = nil
        end
        for part in pairs(State.wallbangTagged) do
            pcall(function()
                if part and part.Parent then
                    CollectionService:RemoveTag(part, "Bullets Penetrate")
                end
            end)
        end
        table.clear(State.wallbangTagged)
    end

    World.startWallbangTagging = startWallbangTagging
    World.stopWallbangTagging  = stopWallbangTagging
end

]=],
    ["modules/visuals/drawings.lua"] = [=[
--!optimize 2
--!nocheck

return function(Ctx)
    local Services         = Ctx.Services
    local RunService       = Services.RunService
    local UserInputService = Services.UserInputService
    local V2               = Ctx.Math.V2
    local RGB              = Ctx.Math.RGB
    local State            = Ctx.State
    local globals          = Ctx.globals
    local applyProps       = Ctx.Utils.applyProps
    local Visuals          = Ctx.Visuals
    local setrenderproperty = type(setrenderproperty) == "function"
        and setrenderproperty
        or function(obj, prop, value) obj[prop] = value end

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
        local terrain = Services.Workspace:FindFirstChildOfClass("Terrain")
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
                pcall(function()
                    beam:Destroy()
                    a0:Destroy()
                    a1:Destroy()
                end)
            end)
        end)
    end

    -- Only touch a Drawing property when its value actually changed, so a
    -- static crosshair costs zero property writes per frame.
    -- Weak keys: destroyed Drawing objects can be GC'd instead of being pinned
-- forever by the cache (each Drawing held a strong reference otherwise).
local propCache = setmetatable({}, { __mode = "k" })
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

    -- Offsets depend on gap and length, rebuilt when either changes.
    local crossGeo = { g = nil, l = nil, ax = {}, ay = {}, bx = {}, by = {} }
    local function updateCrossGeo(g, length)
        local c = crossGeo
        if c.g == g and c.l == length then return end
        c.g, c.l = g, length
        local ax, ay, bx, by = c.ax, c.ay, c.bx, c.by
        ax[1], ay[1], bx[1], by[1] = -(length + g), 0, -g, 0
        ax[2], ay[2], bx[2], by[2] =  g, 0,  length + g, 0
        ax[3], ay[3], bx[3], by[3] =  0, -(length + g), 0, -g
        ax[4], ay[4], bx[4], by[4] =  0, g, 0, length + g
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

    -- Hoisted out of drawCrosshair so the per-frame RenderStepped path no
    -- longer allocates these two closures every frame. They are pure w.r.t.
    -- their arguments plus module-stable state (State, setProp, crossGeo,
    -- endpoint), so hoisting is behavior-identical.
    local function setLine(idx, from, to, color, thickness)
        local l = State.chLines[idx]
        setProp(l, "From",      from)
        setProp(l, "To",        to)
        setProp(l, "Color",     color)
        setProp(l, "Thickness", thickness)
        setProp(l, "Visible",   true)
    end

    local function drawPair(lineIdx, ai, color, thickness, cosA, sinA, cx, cy)
        local geo = crossGeo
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

    local function hideCrosshair()
        for i = 1, 8 do setProp(State.chLines[i], "Visible", false) end
        setProp(State.chDot,           "Visible", false)
        setProp(State.chDotOutline,    "Visible", false)
        setProp(State.chCircle,        "Visible", false)
        setProp(State.chCircleOutline, "Visible", false)
    end

    local function drawCrosshair()
        if not globals.Crosshair.Enabled then
            hideCrosshair()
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
        local length = cfg.Length or cfg.Size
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

        updateCrossGeo(g, length)

        if style == "Cross" or style == "TCross" then
            local pairsToDraw = style == "TCross" and 3 or 4
            if cfg.Outline then
                for i = 1, pairsToDraw do drawPair(i, i, ocol, thick + 2, cosA, sinA, cx, cy) end
            else
                for i = 1, 4 do setProp(State.chLines[i], "Visible", false) end
            end
            for i = 1, pairsToDraw do drawPair(i + 4, i, col, thick, cosA, sinA, cx, cy) end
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
    end

    Visuals.silentVisParams = silentVisParams
    Visuals.makeLine        = makeLine
    Visuals.makeQuad        = makeQuad
    Visuals.makeText        = makeText
    Visuals.tweenNumber     = tweenNumber
    Visuals.bulletTracer    = bulletTracer
    Visuals.drawCrosshair   = drawCrosshair
end

]=],
    ["modules/visuals/appearance.lua"] = [=[
--!optimize 2
--!nocheck

return function(Ctx)
    local LocalPlayer = Ctx.Services.LocalPlayer
    local State       = Ctx.State
    local Visuals     = Ctx.Visuals

    local function storeOriginal(cache, part)
        if not cache[part] then
            cache[part] = { Color = part.Color, Material = part.Material }
        end
    end

    local function revertAppearance(cache)
        for part, orig in pairs(cache) do
            if part and part.Parent then
                part.Color    = orig.Color
                part.Material = orig.Material
            end
        end
        table.clear(cache)
    end

    local function applyCharAppearance(char)
        if not State.charEnabled then
            revertAppearance(State.charOriginal)
            return
        end
        task.wait(0.5)
        if not State.charEnabled then return end
        for _, name in ipairs(State.CharacterTargets) do
            local part = char:FindFirstChild(name)
            if part and part:IsA("BasePart") then
                storeOriginal(State.charOriginal, part)
                part.Color    = State.charColor
                part.Material = State.charMaterial
            end
        end
    end

    local function applyGunAppearance()
        if not State.gunEnabled then
            revertAppearance(State.gunOriginal)
            return
        end
        local char     = LocalPlayer.Character
        local equipped = char and char:FindFirstChild("Equipped")
        if not equipped then return end

        for _, weapon in ipairs(equipped:GetChildren()) do
            if weapon:IsA("Model") then
                for _, part in ipairs(weapon:GetDescendants()) do
                    if part:IsA("BasePart") and part.Name ~= "Handle" then
                        storeOriginal(State.gunOriginal, part)
                        part.Color    = State.gunColor
                        part.Material = State.gunMaterial
                    end
                end
            end
        end
    end

    local function hookGunEquip()
        if State.gunEquipConn then
            State.gunEquipConn:Disconnect()
            State.gunEquipConn = nil
        end
        local char     = LocalPlayer.Character
        local equipped = char and char:FindFirstChild("Equipped")
        if not equipped then return end
        State.gunEquipConn = equipped.ChildAdded:Connect(function()
            revertAppearance(State.gunOriginal)
            if State.gunEnabled then applyGunAppearance() end
        end)
    end

    if LocalPlayer.Character then
        applyCharAppearance(LocalPlayer.Character)
    end
    if State.Connections.charAppearedConn then
        State.Connections.charAppearedConn:Disconnect()
    end
    State.Connections.charAppearedConn = LocalPlayer.CharacterAdded:Connect(applyCharAppearance)

    if State.Connections.charGunConn then
        State.Connections.charGunConn:Disconnect()
    end
    State.Connections.charGunConn = LocalPlayer.CharacterAdded:Connect(hookGunEquip)
    hookGunEquip()

    Visuals.revertAppearance    = revertAppearance
    Visuals.applyCharAppearance = applyCharAppearance
    Visuals.applyGunAppearance  = applyGunAppearance
    Visuals.hookGunEquip        = hookGunEquip
end

]=],
    ["modules/visuals/hitmarker.lua"] = [=[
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

]=],
    ["modules/misc.lua"] = [=[
--!optimize 2
--!nocheck

return function(Ctx)
    local Services    = Ctx.Services
    local RunService  = Services.RunService
    local Workspace   = Services.Workspace
    local LocalPlayer = Services.LocalPlayer
    local UserInputService = Services.UserInputService
    local ReplicatedStorage = Services.ReplicatedStorage
    local State       = Ctx.State
    local globals     = Ctx.globals
    local Reflection  = Ctx.Reflection
    local CFrame      = Ctx.Math.CFrame
    if type(Reflection) ~= "table" then
        error("[peripheral.wtf] core/reflection.lua must load before misc.lua")
    end

    local function resolvePlayerClass()
        local ok, pc = pcall(function()
            return Ctx.Require(ReplicatedStorage.Client.Classes.Players).get()
        end)
        if ok and pc then
            State.PlayerClass = pc
            State.playerClass = pc
        end
    end

    -- Resolve the player class during module load so features that depend on
    -- State.playerClass work immediately; re-resolves on CharacterAdded.
    resolvePlayerClass()
    if State.Connections.charClassConn then State.Connections.charClassConn:Disconnect() end
    State.Connections.charClassConn = LocalPlayer.CharacterAdded:Connect(function()
        task.defer(resolvePlayerClass)
    end)

    local function FetchPlayerClass()
        if not State.PlayerClass then
            local ok, pc = pcall(function()
                return Ctx.Require(ReplicatedStorage.Client.Classes.Players).get()
            end)
            if ok and pc then State.PlayerClass = pc end
        end
        return State.PlayerClass
    end

    local function getPlayerChar()
        local ok, pc = pcall(function()
            return Ctx.Require(ReplicatedStorage.Client.Classes.Players).get()
        end)
        if ok and pc and pc.Character then return pc.Character end

        if State.PlayerClass and State.PlayerClass.Character then
            return State.PlayerClass.Character
        end

        local uid = LocalPlayer.UserId
        if type(filtergc) == "function" then
            local okGc, objects = pcall(filtergc, "table", { Keys = { "UserId", "Health", "MoveState" } })
            if okGc and type(objects) == "table" then
                for _, v in next, objects do
                    local ok2, match = pcall(function()
                        return rawget(v, "UserId") == uid
                            and type(rawget(v, "Health")) == "table"
                            and type(rawget(v, "MoveState")) == "string"
                    end)
                    if ok2 and match then return v end
                end
            end
        end

        return nil
    end

    local function setSpoofedName(newName)
        State.spoofedUsername = newName
        pcall(function() LocalPlayer.Name = newName end)
        pcall(function() LocalPlayer.DisplayName = newName end)

        local plrGui = LocalPlayer.PlayerGui
        if plrGui then
            for _, gui in ipairs(plrGui:GetDescendants()) do
                if gui:IsA("TextLabel") and gui.Text == State.originalUsername then
                    gui.Text = newName
                end
            end
        end

        local leaderstats = LocalPlayer:FindFirstChild("leaderstats")
        local nameStat    = leaderstats and leaderstats:FindFirstChild("Name")
        if nameStat and nameStat:IsA("StringValue") then
            nameStat.Value = newName
        end
    end

    local zombieCircleTimer = 0
    local function zombieCircle()
        if not State.zombieList then State.zombieList = {} end

        if tick() - zombieCircleTimer < 0.15 then return end
        zombieCircleTimer = tick()

        local char = LocalPlayer.Character
        if not char then return end
        local hrp = char:FindFirstChild("HumanoidRootPart")
        if not hrp then return end
        local mobs = Workspace:FindFirstChild("Zombies")
        if not mobs then return end

        table.clear(State.zombieList)
        for _, zombie in ipairs(mobs:GetChildren()) do
            if zombie:FindFirstChild("HumanoidRootPart") then
                table.insert(State.zombieList, zombie)
            end
        end

        if #State.zombieList == 0 then return end

        local pos   = hrp.Position
        local step  = 360 / #State.zombieList
        local angle = (tick() * globals.ZombieCircle.Speed) % 360

        local circleSpeed = math.max(tonumber(globals.ZombieCircle.Speed) or 32, 8)
        for i, zombie in ipairs(State.zombieList) do
            local root = zombie and zombie:FindFirstChild("HumanoidRootPart")
            if root then
                local rot = math.rad((angle + i * step) % 360)
                local target = Vector3.new(
                    pos.X + math.cos(rot) * globals.ZombieCircle.Radius,
                    pos.Y,
                    pos.Z + math.sin(rot) * globals.ZombieCircle.Radius
                )
                -- Drive the root with velocity instead of snapping its CFrame
                -- every 0.15s: teleporting NPC roots flags movement heuristics.
                local offset = target - root.Position
                if offset.Magnitude > 0.05 then
                    root.AssemblyLinearVelocity = offset.Unit * math.min(offset.Magnitude, circleSpeed)
                else
                    root.AssemblyLinearVelocity = offset * 0
                end
            end
        end
    end

    -- AR2 "No Sprint Penalty" = no Hydration/Energy drain.
    --
    -- Proven live in AR2 (place v44, 2026-12-28): the game drains stats
    -- client-side -- a loop calls Stat:Set(current - rate) on the local
    -- character's Energy/Hydration Stat objects ~10-25x/second. The server
    -- never corrects these values (a 49 s remote capture showed zero
    -- messages while stats drained, and pinning them client-side drew no
    -- sync corrections), so suppressing negative deltas inside Stat:Set
    -- pins the stats completely. Item heals and regen (positive deltas)
    -- pass through untouched. Stat objects hang off the game-side
    -- Character object (filtergc: UserId + Health keys) which is replaced
    -- on respawn, so a 1 s heartbeat re-resolves them.
    local statDrainHook = nil
    -- Luau functions can't carry fields; track installed wrappers here
    -- (weak keys) so a stale wrapper is never stacked onto.
    local statDrainMarks = setmetatable({}, { __mode = "k" })

    local function resolveLocalStatPair(StatsClass)
        if type(filtergc) ~= "function" then return nil, nil end
        local okGc, objects = pcall(filtergc, "table", { Keys = { "UserId", "Health" } })
        if not okGc or type(objects) ~= "table" then return nil, nil end
        local uid = LocalPlayer.UserId
        for _, obj in next, objects do
            if type(obj) == "table" and rawget(obj, "UserId") == uid then
                local health    = rawget(obj, "Health")
                local energy    = rawget(obj, "Energy")
                local hydration = rawget(obj, "Hydration")
                if type(health) == "table" and getmetatable(health) == StatsClass
                    and type(energy) == "table" and getmetatable(energy) == StatsClass
                    and type(hydration) == "table" and getmetatable(hydration) == StatsClass then
                    return energy, hydration
                end
            end
        end
        return nil, nil
    end

    local function getStatsClass()
        local okF, Framework = pcall(function()
            return Ctx.Require(Services.ReplicatedFirst.Framework)
        end)
        if not okF or type(Framework) ~= "table" or type(Framework.require) ~= "function" then
            return nil
        end
        local okS, StatsClass = pcall(function()
            return Framework.require("Classes", "Stats")
        end)
        if not okS or type(StatsClass) ~= "table" or type(StatsClass.Set) ~= "function" then
            return nil
        end
        return StatsClass
    end

    local function applyNoSprintPenalty(enabled)
        if not enabled then
            local hook = statDrainHook
            if not hook then return true end
            statDrainHook = nil
            pcall(task.cancel, hook.thread)
            pcall(function()
                if hook.StatsClass.Set == hook.wrapper then
                    hook.StatsClass.Set = hook.origSet
                end
            end)
            return true
        end

        if statDrainHook then return true end

        local StatsClass = getStatsClass()
        if not StatsClass then return false end
        local current = StatsClass.Set
        if type(current) == "function" and statDrainMarks[current] then
            -- A wrapper from a previous load is still installed; leave it
            -- in place rather than stacking a second one.
            return true
        end

        local hook = { StatsClass = StatsClass, origSet = current }
        local wrapper = function(self, value, a3)
            if (self == hook.energy or self == hook.hydration) and value < self.Value then
                return
            end
            return current(self, value, a3)
        end
        statDrainMarks[wrapper] = true
        hook.wrapper = wrapper
        hook.energy, hook.hydration = resolveLocalStatPair(StatsClass)
        StatsClass.Set = wrapper
        statDrainHook = hook

        hook.thread = task.spawn(function()
            while statDrainHook == hook do
                local energy, hydration = resolveLocalStatPair(StatsClass)
                if energy then hook.energy = energy end
                if hydration then hook.hydration = hydration end
                task.wait(1)
            end
        end)
        return true
    end

    local originalFOV = nil

    local function readFOV(cam)
        return cam.FieldOfView
    end

    local function setFOV(cam, value)
        cam.FieldOfView = value
    end

    local function applyCustomFOV(enabled, fovValue)
        if State.fovTweenConn then
            State.fovTweenConn:Disconnect()
            State.fovTweenConn = nil
        end
        State.customFOVActive = enabled
        local Camera = Services.Camera
        if not enabled then
            if originalFOV ~= nil and Camera then
                pcall(function() Camera.FieldOfView = originalFOV end)
            end
            originalFOV = nil
            return
        end
        if Camera and originalFOV == nil then
            local ok, fov = pcall(function() return Camera.FieldOfView end)
            if ok and type(fov) == "number" then originalFOV = fov end
        end
        State.fovTweenConn = RunService.RenderStepped:Connect(function()
            -- Read the camera FOV directly (no per-frame pcall overhead) and
            -- skip the property write when the camera already holds the target
            -- FOV (something else set it).
            local cam = Services.Camera
            if not cam then return end
            local current = cam.FieldOfView
            if current == fovValue then return end
            cam.FieldOfView = fovValue
        end)
    end

    local footstepConns = {}
    local mutedSounds = {}
    local function setNoFootsteps(enabled)
        State.footstepsMuted = enabled and true or false

        for _, c in ipairs(footstepConns) do c:Disconnect() end
        table.clear(footstepConns)

        if not enabled then
            for sound, volume in pairs(mutedSounds) do
                if sound and sound.Parent then
                    pcall(function() sound.Volume = volume end)
                end
            end
            table.clear(mutedSounds)
            return
        end

        local function muteDesc(desc)
            if desc:IsA("Sound") then
                local name = desc.Name:lower()
                if name:find("step") or name:find("foot") or name:find("land")
                    or name:find("run") or name:find("walk") or name:find("jump") then
                    if mutedSounds[desc] == nil then
                        mutedSounds[desc] = desc.Volume
                    end
                    desc.Volume = 0
                end
            end
        end
        local function muteChar(char)
            if not char then return end
            for _, desc in ipairs(char:GetDescendants()) do muteDesc(desc) end
            table.insert(footstepConns, char.DescendantAdded:Connect(muteDesc))
        end

        if LocalPlayer.Character then muteChar(LocalPlayer.Character) end
        table.insert(footstepConns, LocalPlayer.CharacterAdded:Connect(function(char)
            task.wait(0.3)
            if not State.footstepsMuted then return end
            muteChar(char)
        end))
    end

    local function sendKillSay(chatLib, victimName)
        if not globals.KillSay.Enabled then return end
        local text = string.format(State.KillInsults[math.random(1, #State.KillInsults)], victimName)
        task.delay(0.2, function()
            if chatLib and chatLib.Send then
                pcall(chatLib.Send, chatLib, text)
            else
                local remote    = ReplicatedStorage:FindFirstChild("DefaultChatSystemChatEvents")
                local sayRemote = remote and remote:FindFirstChild("SayMessageRequest")
                if sayRemote then pcall(sayRemote.FireServer, sayRemote, text, "All") end
            end
        end)
    end

    if State.footstepsMuted == nil then State.footstepsMuted = false end
    -- NOTE: no respawn reset of State.equipAnywhereHooked here. The hooked
    -- Characters class table is a require-cache singleton that survives
    -- respawns and loader re-runs; resetting the flag on CharacterAdded made
    -- the retry in weapon_mods.lua stack a second wrapper over the first.

    -- ------------------------------------------------------------------
    -- Infinite jump. AR2's custom input system sinks the default jump
    -- (UserInputService.JumpRequest never fires), and the game's own
    -- attemptJump (Client.Classes.Characters) refuses mid-air jumps by
    -- design. So on Space/ButtonA while in Freefall we replicate
    -- attemptJump's body ourselves: JumpPower + ChangeState(Jumping) +
    -- the same "Character Jumped" packet a real ground jump sends, with
    -- attemptJump's InCombat charge bookkeeping so the client-side jump
    -- counter stays consistent with the packets the server sees.
    -- ------------------------------------------------------------------
    local jumpConfig = nil
    local function getJumpConfig()
        if jumpConfig ~= nil then return jumpConfig end
        local ok, cfg = pcall(function()
            local Framework = Ctx.Require(Services.ReplicatedFirst.Framework)
            return Framework and Framework.require("Configs", "Character").Jump or nil
        end)
        jumpConfig = (ok and type(cfg) == "table" and cfg) or false
        return jumpConfig
    end

    local lastInfJumpAt = 0
    local lastJumpVelY = 0
    if State.Connections.infJumpConn then State.Connections.infJumpConn:Disconnect() end
    State.Connections.infJumpConn = UserInputService.InputBegan:Connect(function(input, processed)
        if processed then return end
        if input.KeyCode ~= Enum.KeyCode.Space
            and input.KeyCode ~= Enum.KeyCode.ButtonA then return end
        if not globals.InfiniteJump then return end

        local char = getPlayerChar()
        if not char then return end
        local hum = char:FindFirstChildOfClass("Humanoid")
        if not hum or hum.Health <= 0 or char.Sitting then return end

        -- Work like a normal jump: allowed from ground or air. Also allows
        -- jumping at the apex (top) of a jump when vertical velocity is ~0.
        local state = hum:GetState()
        local isGrounded = state == Enum.HumanoidStateType.Running
            or state == Enum.HumanoidStateType.RunningNoPhysics
            or state == Enum.HumanoidStateType.Landed
        local atApex = not isGrounded and math.abs(hum.AssemblyLinearVelocity.Y) < 2
        if not (isGrounded or atApex or state == Enum.HumanoidStateType.Freefall) then return end
        if (char.JumpDebounce or 0) > 0 then return end
        if os.clock() - lastInfJumpAt < 0.15 then return end
        lastInfJumpAt = os.clock()
        lastJumpVelY = hum.AssemblyLinearVelocity and hum.AssemblyLinearVelocity.Y or 0

        local cfg = getJumpConfig()
        local jumpPower = (cfg and cfg.JumpPower) or hum.JumpPower
        local rateLimit = (cfg and cfg.RateLimit) or 0.35

        -- Mirror attemptJump's InCombat charge bookkeeping.
        if char.InCombat then
            char.JumpCharges = (char.JumpCharges or 0) + 1
            char.LastJumpAt = os.clock()
        end
        if char.JumpDebounce ~= nil then char.JumpDebounce = rateLimit end

        local okJump, errJump = pcall(function()
            hum.JumpPower = jumpPower
            hum.UseJumpPower = true
            hum:ChangeState(Enum.HumanoidStateType.Jumping)
        end)
        if not okJump then
            warn("[peripheral.wtf] InfiniteJump: " .. tostring(errJump))
        end
        pcall(function() char.Animator:RunAction("Jump", "Running") end)
        local network = Ctx.Network
        if network then
            pcall(function() network:Send("Character Jumped", "Running") end)
        end
        if char.Jumped then pcall(function() char.Jumped:Fire() end) end
    end)

    -- ------------------------------------------------------------------
    -- No Fall Damage: when the humanoid lands from a freefall, AR2 applies
    -- fall damage based on fall distance. We detect the Landed/Running state
    -- change after Freefall and instantly restore health to MaxHealth so the
    -- damage never sticks. Also hooks Network.Send to drop any fall-damage
    -- packets the server might send.
    -- ------------------------------------------------------------------
    local noFallDamageConn = nil
    local noFallLastState = nil
    local noFallWasFalling = false
    local noFallSendHooked = false
    local noFallOrigSend = nil
    local function applyNoFallDamage(enabled)
        if noFallDamageConn then
            noFallDamageConn:Disconnect()
            noFallDamageConn = nil
        end
        noFallLastState = nil
        noFallWasFalling = false
        -- Remove the fall-damage packet hook when the feature is disabled so
        -- network.Send stops filtering fall/damage packets after toggle-off.
        if noFallSendHooked then
            local network = Ctx.Network
            if network and type(network.RemoveSendLayer) == "function" then
                network.RemoveSendLayer("nofall")
            end
            noFallSendHooked = false
            noFallOrigSend = nil
        end
        if not enabled then return end

        local char = LocalPlayer.Character
        local function bindHumanoid(hum)
            if not hum then return end
            local c
            c = hum.StateChanged:Connect(function(old, new)
                if not globals.NoFallDamage then return end
                if old == Enum.HumanoidStateType.Freefall
                    and (new == Enum.HumanoidStateType.Landed
                        or new == Enum.HumanoidStateType.Running
                        or new == Enum.HumanoidStateType.RunningNoPhysics)
                then
                    -- Fall damage was just applied; heal it back instantly.
                    pcall(function()
                        if hum.Health > 0 and hum.Health < hum.MaxHealth then
                            hum.Health = hum.MaxHealth
                        end
                    end)
                end
                noFallLastState = new
            end)
            noFallWasFalling = (old == Enum.HumanoidStateType.Freefall)
        end

        if char then
            local hum = char:FindFirstChildOfClass("Humanoid")
            if hum then bindHumanoid(hum) end
        end
        noFallDamageConn = LocalPlayer.CharacterAdded:Connect(function(newChar)
            task.defer(function()
                local hum = newChar and newChar:FindFirstChildOfClass("Humanoid")
                if hum then bindHumanoid(hum) end
            end)
        end)

        -- Also drop fall-damage network packets via the central Send hook
        -- manager so the layer stacks with Melee backshot and the library
        -- layer instead of overwriting them.
        local network = Ctx.Network
        if network and type(network.AddSendLayer) == "function" then
            if noFallSendHooked then return end
            network.AddSendLayer("nofall", function(prevSend, packetName, ...)
                local lname = type(packetName) == "string" and packetName:lower() or ""
                if lname:find("fall", 1, true) then
                    return -- drop fall-damage packets entirely
                end
                return prevSend(packetName, ...)
            end)
            noFallSendHooked = true
        end
    end
    State.applyNoFallDamage = applyNoFallDamage

    -- ------------------------------------------------------------------
    -- Anti-AFK: answer Roblox's idle prompt so long farm sessions don't
    -- get kicked. Idled fires while the client considers the user idle;
    -- CaptureController + ClickButton2 resets the timer invisibly.
    -- ------------------------------------------------------------------
    local antiAFKConn = nil
    local function applyAntiAFK(enabled)
        if antiAFKConn then
            antiAFKConn:Disconnect()
            antiAFKConn = nil
        end
        if not enabled then return end
        local ok, VirtualUser = pcall(function()
            return (type(cloneref) == "function" and cloneref(Services.VirtualUser))
                or Services.VirtualUser
        end)
        if not ok or not VirtualUser then
            warn("[peripheral.wtf] Anti-AFK: VirtualUser unavailable")
            return
        end
        antiAFKConn = LocalPlayer.Idled:Connect(function()
            pcall(function()
                VirtualUser:CaptureController()
                VirtualUser:ClickButton2(Vector2.new())
            end)
        end)
    end

    Ctx.Misc = {
        resolvePlayerClass   = resolvePlayerClass,
        FetchPlayerClass     = FetchPlayerClass,
        getPlayerChar        = getPlayerChar,
        setSpoofedName       = setSpoofedName,
        zombieCircle         = zombieCircle,
        applyNoSprintPenalty = applyNoSprintPenalty,
        applyCustomFOV       = applyCustomFOV,
        setNoFootsteps       = setNoFootsteps,
        sendKillSay          = sendKillSay,
        applyAntiAFK         = function(enabled)
            globals.AntiAFK = enabled and true or false
            applyAntiAFK(enabled)
        end,
        setInfiniteJump      = function(enabled)
            globals.InfiniteJump = enabled and true or false
        end,
        applyNoFallDamage    = applyNoFallDamage,
    }

    -- Auto-enable from saved state
    if globals.NoFallDamage then
        task.defer(function() applyNoFallDamage(true) end)
    end
end

]=],
    ["modules/perks.lua"] = [=[
--!optimize 2
--!nocheck

-- AR2 perk forcing.
--
-- Game-side Character objects carry ActivePerks (plain string array, set at
-- spawn). Class:HasPerk(name) scans it; every effect fetches tuning BY NAME
-- from Client.Configs.PerkTuning. Injecting names into ActivePerks grants
-- the perks — no hookfunc needed, no tuning table to fight.

return function(Ctx)
    local Services    = Ctx.Services
    local LocalPlayer = Services.LocalPlayer

    local Perks = Ctx.Perks or {}
    Ctx.Perks = Perks

    local PERK_LIST = {
        -- Movement
        "Athletic Gear",
        "Climbing Gear",
        "Padded Soles",
        "EventNinja",
        -- Survival
        "Electrolytes",
        "Energy Supplement",
        "Trauma Kit",
        "Mess Kit",
        "Seasoning Kit",
        "Multivitamin Booster",
        "Transfusion Bag",
        "Blood Vial",
        "Water Purification",
        -- Combat / utility
        "Gun Cleaning Kit",
        "Sharpening Stone",
        "Blunt Griptape",
        "Scent Cover",
        "Mechanics Toolset",
        "Fuel Syphon",
    }

    local perkState = nil -- { charObj, injected = {}, thread }

    local function getFramework()
        local ok, Framework = pcall(function()
            return require(Services.ReplicatedFirst.Framework)
        end)
        if not ok or type(Framework) ~= "table" or type(Framework.require) ~= "function" then
            return nil
        end
        return Framework
    end

    local function getCharactersClass()
        local Framework = getFramework()
        if not Framework then return nil end
        local ok2, Characters = pcall(function()
            return Framework.require("Classes", "Characters")
        end)
        if not ok2 or type(Characters) ~= "table" or type(Characters.find) ~= "function" then
            return nil
        end
        return Characters
    end

    local function resolveCharObj(Characters)
        local char = LocalPlayer.Character
        if not char or not char.Parent then return nil end
        local ok, obj = pcall(function() return Characters.find(char) end)
        if not ok or type(obj) ~= "table" then return nil end
        if type(obj.ActivePerks) ~= "table" then return nil end
        return obj
    end

    local function removeInjected(charObj, injected)
        if not charObj or type(charObj.ActivePerks) ~= "table" then return end
        local list = charObj.ActivePerks
        for _, name in ipairs(injected) do
            for i = #list, 1, -1 do
                if list[i] == name then
                    table.remove(list, i)
                end
            end
        end
    end

    local function inject(Characters, state)
        local obj = resolveCharObj(Characters)
        if not obj then return end

        if state.charObj ~= obj then
            state.charObj = obj
            table.clear(state.injected)
        end

        local list = obj.ActivePerks
        local seen = {}
        for _, existing in ipairs(list) do
            seen[existing] = true
        end
        for _, name in ipairs(PERK_LIST) do
            if not seen[name] then
                list[#list + 1] = name
                seen[name] = true
                state.injected[#state.injected + 1] = name
            end
        end

        pcall(function()
            if obj.PerksChanged and obj.PerksChanged.Fire then
                obj.PerksChanged:Fire()
            end
        end)
    end

    function Perks.apply(enabled)
        if not enabled then
            if perkState then
                local state = perkState
                perkState = nil
                pcall(task.cancel, state.thread)
                removeInjected(state.charObj, state.injected)
                state.charObj = nil
            end
            return true
        end

        local Characters = getCharactersClass()
        if not Characters then return false end

        if not perkState then
            local state = { injected = {} }
            perkState = state
            inject(Characters, state)
            state.thread = task.spawn(function()
                while perkState == state do
                    inject(Characters, state)
                    task.wait(1)
                end
            end)
        end

        return true
    end

    function Perks.cleanup()
        Perks.apply(false)
    end
end

]=],
    ["modules/movement/fly.lua"] = [=[
--!optimize 2
--!nocheck

-- AR2 fly: drive HumanoidRootPart AssemblyLinearVelocity.
-- Replaces direct CFrame (teleports HRP, fights physics, gets detected)
-- and the ladder-climb approach (Stepped desync caused rubberbanding).
--
-- Driving hrp.AssemblyLinearVelocity lets the physics engine interpolate
-- smoothly without teleporting. PlatformStand stops the Humanoid from
-- applying its own movement/gravity forces so our velocity sticks.
--
-- Weapon preservation: never calls TryClimbing, so the game never
-- auto-unequips the equipped item. Gun, reload, shoot all work normally.
--
-- Anti-cheat (ReplicatedStorage.Client.Libraries.Telemetry):
--   Check() detects: function tampering -> note(10), unfrozen tables -> note(14),
--   config hash change -> note(12), executor env -> note(15)
--   note() dedup -> u19:Note(key) -> Packets notes item
--   setAudit caller check -> note(13) for non-game callers
--
-- Countermeasures:
--   * Stub Telemetry.Check() -> no-op, prevents note(10/12/14) from Check()
--   * Stub Telemetry.note() -> no-op, prevents notes from being registered
--   * Stub u19:Note() -> no-op, prevents note delivery to server
--   * All stubs wrapped in pcall; if a table is VM-frozen we skip it
--
-- NOTE: PacketsLib.Encode cannot be hooked because PacketsLib is VM-frozen
-- (table.freeze by the game) and rawset cannot modify it. Without hooking
-- Encode we cannot sanitize StateReport before encryption, but AssemblyLinearVelocity
-- at 25 studs/s max keeps RootVelocity in normal ranges, MoveVector is 0 with
-- PlatformStand=true, and LadderId is "" since we never climb — packets look
-- normal enough without sanitization.

return function(Ctx)
    local Services         = Ctx.Services
    local RunService       = Services.RunService
    local LocalPlayer      = Services.LocalPlayer
    local UserInputService = Services.UserInputService
    local globals          = Ctx.globals
    local V3               = Ctx.Math.V3

    local Fly = Ctx.Fly or {}
    Ctx.Fly = Fly

    local activeChar, activeHum, activeHrp
    local steppedConn
    local charAddedConn, charRemovingConn
    local isFlying = false
    local wasPlatformStand = false

    -- Fly speed is resolved per frame in updateFly so the Speed slider
    -- takes effect without re-injecting. Default is 25 studs/s.

    local KC_W     = Enum.KeyCode.W
    local KC_S     = Enum.KeyCode.S
    local KC_D     = Enum.KeyCode.D
    local KC_A     = Enum.KeyCode.A
    local KC_SPACE = Enum.KeyCode.Space
    local KC_LCTRL = Enum.KeyCode.LeftControl

    local msqrt = math.sqrt

    local function getCharacter()
        local char = LocalPlayer.Character
        if not char or not char.Parent then return nil end

        if char == activeChar and activeHum and activeHum.Parent
            and activeHrp and activeHrp.Parent and activeHum.Health > 0 then
            return char, activeHum, activeHrp
        end

        local hum = char:FindFirstChildOfClass("Humanoid")
        local hrp = char:FindFirstChild("HumanoidRootPart")
        if not hum or not hrp or hum.Health <= 0 then return nil end

        return char, hum, hrp
    end

    -- Stub Telemetry anti-cheat so PacketsLib hook / AssemblyLinearVelocity drive
    -- doesn't trigger audit notes (note 14 = unfrozen tables, note 10 = fn tamper,
    -- note 12 = config hash, note 13 = non-our caller, note 15 = executor env).
    -- Tries rawset on Telemetry.Check and Telemetry.note; falls back to stubbing
    -- u19:Note (the final note delivery path) if Telemetry is VM-frozen.
    local telemetryStubbed = false

    local function requireFramework()
        local Framework = Services.ReplicatedFirst.Framework
        if not Framework then return nil end
        local ok, req = pcall(function() return require(Framework) end)
        if not ok or not req then return nil end
        return req
    end

    local function stubTelemetry()
        if telemetryStubbed then return end

        local req = requireFramework()
        if not req then return end
        local requireFn = req.require
        if not requireFn then return end

        local ok, tel = pcall(function() return requireFn("Libraries", "Telemetry") end)
        if ok and tel then
            -- Stub Check() -> prevents note(10/12/14) from detection logic
            if tel.Check then
                pcall(function() rawset(tel, "Check", function() end) end)
            end
            -- Stub note() -> prevents notes from being registered at all
            if tel.note then
                pcall(function() rawset(tel, "note", function() end) end)
            end
            telemetryStubbed = true
            return
        end

        -- Fallback: stub u19:Note (final note delivery). u19 is the Packets
        -- notes item that Telemetry.note() calls. Try to find it via the
        -- Packets module.
        local ok2, pkt = pcall(function() return requireFn("Libraries", "Packets") end)
        if ok2 and pkt then
            -- u19 might be accessible as pkt.Note or similar
            if pkt.Note then
                pcall(function() rawset(pkt, "Note", function() end) end)
            end
            telemetryStubbed = true
        end
    end

    local function startFlying(hum)
        if isFlying then return end
        isFlying = true
        -- PlatformStand stops the Humanoid from applying its own physics
        -- (gravity, friction, movement) so our AssemblyLinearVelocity sticks.
        pcall(function()
            wasPlatformStand = hum.PlatformStand
            hum.PlatformStand = true
        end)
        stubTelemetry()
    end

    local function stopFlying(hum)
        if not isFlying then return end
        isFlying = false
        pcall(function()
            if hum then hum.PlatformStand = wasPlatformStand end
        end)
        wasPlatformStand = false
    end

    local function updateFly(dt)
        if not globals.Fly.Enabled then
            if isFlying and activeHum then
                stopFlying(activeHum)
            end
            return
        end

        local char, hum, hrp = getCharacter()
        if not char then
            if isFlying and activeHum then
                stopFlying(activeHum)
            end
            return
        end

        if hum.SeatPart then
            if isFlying and activeHum then
                stopFlying(activeHum)
            end
            return
        end

        if not isFlying then
            startFlying(hum)
        end

        -- Compute input direction (camera-relative horizontal, world vertical)
        local moveX, moveY, moveZ = 0, 0, 0
        local cam = Services.Camera
        local noTextBox = not UserInputService:GetFocusedTextBox()

        local fwdX, fwdZ, rgtX, rgtZ = 0, 0, 0, 0
        if cam and noTextBox then
            local camCF = cam.CFrame
            local look = camCF.LookVector
            local right = camCF.RightVector

            local fl = msqrt(look.X * look.X + look.Z * look.Z)
            if fl > 0 then
                fwdX = look.X / fl
                fwdZ = look.Z / fl
            end
            local rl = msqrt(right.X * right.X + right.Z * right.Z)
            if rl > 0 then
                rgtX = right.X / rl
                rgtZ = right.Z / rl
            end

            if UserInputService:IsKeyDown(KC_W) then moveX += fwdX; moveZ += fwd.Z end
            if UserInputService:IsKeyDown(KC_S) then moveX -= fwdX; moveZ -= fwd.Z end
            if UserInputService:IsKeyDown(KC_D) then moveX += rgtX; moveZ += rgt.Z end
            if UserInputService:IsKeyDown(KC_A) then moveX -= rgtX; moveZ -= rgt.Z end
        end

        if UserInputService:IsKeyDown(KC_SPACE) then moveY = 1 end
        if UserInputService:IsKeyDown(KC_LCTRL) then moveY = -1 end

        -- Normalize and scale to fly speed (read live so the slider works)
        local mag = msqrt(moveX * moveX + moveY * moveY + moveZ * moveZ)
        if mag > 0 then
            local speed = globals and type(globals.Fly) == "table" and globals.Fly.Speed or 25
            if type(speed) ~= "number" or speed <= 0 then speed = 25 end
            local s = speed / mag
            -- One Vector3 per Stepped frame while moving, zero when idle.
            local vel = V3(moveX * s, moveY * s, moveZ * s)
            hrp.AssemblyLinearVelocity = vel
            Fly.realVelocity = vel
        end
    end

    local function connectWatchers()
        steppedConn = RunService.Stepped:Connect(function(_, dt)
            updateFly(dt)
        end)
    end

    local function disconnectWatchers()
        if steppedConn then steppedConn:Disconnect() steppedConn = nil end
    end

    local function restore()
        disconnectWatchers()
        if activeHum then stopFlying(activeHum) end
        activeChar, activeHum, activeHrp = nil, nil, nil
    end

    local function enableOnChar(char)
        task.wait(0.1)
        local c, hum, hrp = getCharacter()
        if not c then return end
        if activeChar == c and activeHrp == hrp then return end
        restore()
        activeChar, activeHum, activeHrp = c, hum, hrp
        connectWatchers()
    end

    function Fly.disable()
        globals.Fly.Enabled = false
        disconnectWatchers()
        restore()
    end

    function Fly.cleanup()
        globals.Fly.Enabled = false
        disconnectWatchers()
        if charAddedConn then charAddedConn:Disconnect() charAddedConn = nil end
        if charRemovingConn then charRemovingConn:Disconnect() charRemovingConn = nil end
        restore()
    end

    function Fly.update()
        if not globals.Fly.Enabled then
            if activeChar then disconnectWatchers(); restore() end
            return
        end

        local char, hum, hrp = getCharacter()
        if not char then
            if activeChar then disconnectWatchers(); restore() end
            return
        end

        if hum.SeatPart then
            if activeChar then disconnectWatchers(); restore() end
            return
        end

        if activeChar ~= char or activeHrp ~= hrp then
            restore()
            activeChar, activeHum, activeHrp = char, hum, hrp
            connectWatchers()
        end
    end

    -- Wire up respawn
    charAddedConn = LocalPlayer.CharacterAdded:Connect(function()
        if globals.Fly.Enabled then
            enableOnChar(LocalPlayer.Character)
        end
    end)

    charRemovingConn = LocalPlayer.CharacterRemoving:Connect(function()
        disconnectWatchers()
        restore()
    end)
end

]=],
    ["modules/esp/visibility.lua"] = [=[
--!optimize 2
--!nocheck

return function(Ctx)
    local Services    = Ctx.Services
    local Workspace   = Services.Workspace
    local LocalPlayer = Services.LocalPlayer
    local clamp       = Ctx.Math.clamp
    local State       = Ctx.State
    local globals     = Ctx.globals
    local ESP         = Ctx.ESP
    local V3          = Ctx.Math.V3

    local function IsTeammate(player)
        return LocalPlayer.Team ~= nil and player.Team == LocalPlayer.Team
    end

    local function getMaterialCost(material)
        return State.wallbangMaterials[material] or 1.5
    end

    local _wallbangExitRp = RaycastParams.new()
    _wallbangExitRp.FilterType = Enum.RaycastFilterType.Whitelist

    local _wallbangPenetrateRP = RaycastParams.new()
    _wallbangPenetrateRP.FilterType = Enum.RaycastFilterType.Blacklist

    local _wallbangFilterList = { false, false }
    -- Reused instead of allocating a fresh { inst } per penetration layer.
    -- Assigning the filter list snapshots the array, so the same table can be
    -- rewritten and reassigned on every use.
    local _wallbangExitList = {}

    -- RaycastParams.FilterDescendantsInstances was renamed ExcludeInstances on
    -- newer clients; try both names so the filter applies under either API.
    local function applyFilter(rp, list)
        local ok = pcall(function() rp.FilterDescendantsInstances = list end)
        if not ok then pcall(function() rp.ExcludeInstances = list end) end
    end

    -- A wallbang resolve typically spends two raycasts per penetrated layer.
    -- IsVisible charges this flat cost against the frame's raycast budget so
    -- the penetration loop cannot flood the raycaster.
    local WALLBANG_CAST_COST = 2

    local function resolveThroughWall(origin, targetPos, targetChar)
        local depth     = State.wallbangDepth
        local direction = targetPos - origin
        local remaining = direction.Magnitude
        -- origin == targetPos gives a zero vector; Unit on it would throw.
        local deflect   = remaining > 0.0001 and direction.Unit or V3(0, 0, 1)
        local rayOrigin = origin
        local layers    = 0

        _wallbangFilterList[1] = LocalPlayer.Character
        _wallbangFilterList[2] = targetChar
        for i = 3, #_wallbangFilterList do _wallbangFilterList[i] = nil end

        local rp = _wallbangPenetrateRP
        applyFilter(rp, _wallbangFilterList)

        while remaining > 0.5 and depth > 0 and layers < 16 do
            local result = Workspace:Raycast(rayOrigin, deflect * math.min(remaining, 2000), rp)
            if not result then
                return true, rayOrigin + deflect * remaining, depth, deflect
            end

            local inst   = result.Instance
            local normal = result.Normal

            _wallbangExitList[1] = inst
            _wallbangExitList[2] = nil
            applyFilter(_wallbangExitRp, _wallbangExitList)
            local backHit = Workspace:Raycast(result.Position + deflect * 0.05, deflect * inst.Size.Magnitude, _wallbangExitRp)
            local thickness = backHit
                and (backHit.Position - result.Position).Magnitude
                or  inst.Size:Dot(normal:Abs())

            local cost = getMaterialCost(inst.Material) * thickness
            if cost > depth then
                return false, result.Position, 0, deflect
            end

            depth  -= cost
            layers += 1

            local drift = (1 - State.wallbangFalloff) * clamp(cost / State.wallbangDepth, 0, 0.15)
            deflect = (deflect + normal * drift).Unit

            local exitPoint = (backHit and backHit.Position or result.Position) + deflect * 0.15
            remaining = (targetPos - exitPoint).Magnitude
            rayOrigin = exitPoint

            _wallbangFilterList[#_wallbangFilterList + 1] = inst
        end

        table.clear(_wallbangFilterList)
        return depth > 0, rayOrigin, depth, deflect
    end

    local function IsVisible(targetPart, character, camPos, isAimbot)
        if not targetPart or not targetPart.Parent then
            if targetPart ~= nil then
                State.VisibilityCache[targetPart] = nil
            end
            return false
        end

        local pos = targetPart.Position

        local cached = State.VisibilityCache[targetPart]
        if cached and type(cached.result) == "boolean" then
            local threshSq = State.VisPosThreshold * State.VisPosThreshold
            local cdx, cdy, cdz = camPos.X - cached.camPos.X, camPos.Y - cached.camPos.Y, camPos.Z - cached.camPos.Z
            local pdx, pdy, pdz = pos.X - cached.partPos.X, pos.Y - cached.partPos.Y, pos.Z - cached.partPos.Z
            if (cdx * cdx + cdy * cdy + cdz * cdz) < threshSq
            and (pdx * pdx + pdy * pdy + pdz * pdz) < threshSq
            and (tick() - cached.time) < State.VisCacheTTL then
                return cached.result
            end
        end

        -- Wallbang resolves go through the same cache and budget as normal
        -- visibility; they only cost more per resolve (multi-raycast
        -- penetration loop), which WALLBANG_CAST_COST accounts for.
        -- Read the toggle once; it can't change between the two uses below
        -- (no yield in between), so this is behavior-identical.
        local wallbangOn = globals.Wallbang.Enabled
        local cost = wallbangOn and WALLBANG_CAST_COST or 1

        if isAimbot then
            State.AimbotRaycastCount += cost
            if State.AimbotRaycastCount > State.MaxAimbotRaycasts then
                return cached and cached.result or false
            end
        else
            State.RaycastCount += cost
            if State.RaycastCount > State.MaxRaycastsPerFrame then
                return cached and cached.result or false
            end
        end

        local visible
        if wallbangOn then
            local canHit, _, remainingDepth, _ = resolveThroughWall(camPos, pos, character)
            visible = canHit and remainingDepth > 0
        else
            -- RaycastParams filter list (FilterDescendantsInstances / ExcludeInstances
            -- depending on client API version); blacklist-style entity filter.
            State.IgnoreList[1] = LocalPlayer.Character
            State.IgnoreList[2] = character
            applyFilter(State.RayParams, State.IgnoreList)

            local result = Workspace:Raycast(camPos, pos - camPos, State.RayParams)
            visible = result == nil
        end

        local now = tick()

        if cached then
            cached.result  = visible
            cached.camPos  = camPos
            cached.partPos = pos
            cached.time    = now
        else
            State.VisibilityCache[targetPart] = {
                result  = visible,
                camPos  = camPos,
                partPos = pos,
                time    = now,
            }
        end

        return visible
    end

    ESP.IsTeammate         = IsTeammate
    ESP.resolveThroughWall = resolveThroughWall
    ESP.IsVisible          = IsVisible
end

]=],
    ["modules/esp/world_esp.lua"] = [=[
--!optimize 2
--!nocheck

return function(Ctx)
    local Services      = Ctx.Services
    local Players       = Services.Players
    local Workspace     = Services.Workspace
    local LocalPlayer   = Services.LocalPlayer
    local clamp         = Ctx.Math.clamp
    local V3            = Ctx.Math.V3
    local RGB           = Ctx.Math.RGB
    local mfloor        = Ctx.Math.mfloor
    local msqrt         = Ctx.Math.msqrt
    local State         = Ctx.State
    local globals       = Ctx.globals
    local WorldToScreen = Ctx.Utils.WorldToScreen
    local applyProps    = Ctx.Utils.applyProps
    local ESP           = Ctx.ESP
    local setrenderproperty = type(setrenderproperty) == "function"
        and setrenderproperty
        or function(obj, prop, value) obj[prop] = value end

    -- Immutable corpse-label offset; Vector3s are immutable so one shared
    -- instance replaces a fresh V3 on every corpse (re)resolve.
    local CORPSE_UP = V3(0, 1.5, 0)

    -- Reuse Drawing objects for world labels via the player_esp object pool so
    -- corpses / vehicles don't create and destroy a Drawing every spawn. Falls
    -- back to a fresh Drawing if the pool isn't wired up yet (player_esp loads
    -- after this module, so the very first corpse / vehicle use makeLabel).
    local function worldLabel(size, zindex)
        local fn = ESP.PoolAcquire
        local draw = fn and fn("Text") or makeLabel(size, zindex)
        if draw then
            if size and draw.Size ~= size then setrenderproperty(draw, "Size", size) end
            if zindex and draw.ZIndex ~= zindex then setrenderproperty(draw, "ZIndex", zindex) end
        end
        return draw
    end

    local function worldRelease(draw)
        if not draw then return end
        local fn = ESP.PoolRelease
        if fn then fn(draw) else pcall(function() draw:Remove() end) end
    end

    local worldESPStopped = false
    local corpseConns = {}
    local worldConns = {}

    local function makeLabel(size, zindex)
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

    local function setVis(data, vis)
        if data._vis ~= vis then
            data._vis = vis
            setrenderproperty(data.Draw, "Visible", vis)
        end
    end

    local function setTextCached(data, text)
        if data._text ~= text then
            data._text = text
            setrenderproperty(data.Draw, "Text", text)
        end
    end

    local function setColorCached(data, color)
        if data._color ~= color then
            data._color = color
            setrenderproperty(data.Draw, "Color", color)
        end
    end

    local function setPositionCached(data, pos)
        local last = data._pos
        if not last or last.X ~= pos.X or last.Y ~= pos.Y then
            data._pos = pos
            setrenderproperty(data.Draw, "Position", pos)
        end
    end

    local function addCorpseESP(corpse)
        if corpse.Name == "Zombie" or corpse.Name:sub(1, 8) == "Infected" then return end
        if State.CorpseESP[corpse] then return end
        if not State.ESPObjects[Players:FindFirstChild(corpse.Name)] then return end

        if not corpse.PrimaryPart then
            task.spawn(function()
                -- Bounded wait: don't spin a thread forever if the corpse
                -- never gets a PrimaryPart assigned.
                local waited = 0
                while not corpse.PrimaryPart and corpse.Parent and waited < 5 do
                    task.wait(0.1)
                    waited = waited + 0.1
                end
                if corpse.PrimaryPart and corpse.Parent then addCorpseESP(corpse) end
            end)
            return
        end

        local draw = worldLabel(13, 5)
        State.CorpseESP[corpse] = {
            Draw  = draw,
            Label = draw,
            Name  = corpse.Name,
            Part  = corpse.PrimaryPart,
            WorldPos = corpse.PrimaryPart.Position + CORPSE_UP,
            _vis  = false,
            _text = nil,
            _color = nil,
        }
    end

    local function RemoveCorpseESP(corpse)
        local data = State.CorpseESP[corpse]
        if not data then return end
        worldRelease(data.Draw)
        State.CorpseESP[corpse] = nil
    end

    local corpseListenerInstalled = false
    local function setupCorpseListener()
        if corpseListenerInstalled or worldESPStopped then return end
        local corps = Workspace:FindFirstChild("Corpses")
        if not corps then return end
        corpseListenerInstalled = true
        for _, corpse in ipairs(corps:GetChildren()) do addCorpseESP(corpse) end
        for _, conn in ipairs(corpseConns) do pcall(function() conn:Disconnect() end) end
        table.clear(corpseConns)
        corpseConns[#corpseConns + 1] = corps.ChildAdded:Connect(addCorpseESP)
        corpseConns[#corpseConns + 1] = corps.ChildRemoved:Connect(RemoveCorpseESP)
        corpseConns[#corpseConns + 1] = corps.AncestryChanged:Connect(function()
            if not corps.Parent then
                corpseListenerInstalled = false
                -- The folder is gone: drop every corpse entry and its
                -- Drawing, or they linger as hidden zombies until unload.
                for corpse in pairs(State.CorpseESP) do RemoveCorpseESP(corpse) end
                for _, conn in ipairs(corpseConns) do pcall(function() conn:Disconnect() end) end
                table.clear(corpseConns)
            end
        end)
    end

    worldConns[#worldConns + 1] = Workspace.ChildAdded:Connect(function(child)
        if worldESPStopped then return end
        if child.Name == "Corpses" then
            task.wait(0.1)
            if not worldESPStopped then setupCorpseListener() end
        end
    end)
    setupCorpseListener()

    local function resolveVehiclePart(vehicle)
        return vehicle:FindFirstChild("Base")
            or vehicle:FindFirstChild("Chassis")
            or vehicle:FindFirstChild("Body")
            or vehicle.PrimaryPart
            or vehicle:FindFirstChildOfClass("BasePart")
    end

    local function createVehicleESP(vehicle)
        if worldESPStopped then return end
        if State.VehicleESPObjects[vehicle] then return end
        local draw = worldLabel(14, 10)
        applyProps(draw, {
            Font         = 2,
            Center       = true,
            Outline      = true,
            OutlineColor = RGB(0, 0, 0),
        })
        local vPart = resolveVehiclePart(vehicle)
        State.VehicleESPObjects[vehicle] = {
            Draw  = draw,
            Part  = vPart,
            -- Instance classes are immutable, so the BasePart check for a
            -- resolved part never changes while that part is held; cache it
            -- instead of re-running IsA per frame per vehicle.
            _partOK = vPart ~= nil and vPart:IsA("BasePart"),
            _vis  = false,
            _text = nil,
            _color = nil,
            _transQ = nil,
        }
    end

    local function destroyVehicleESP(vehicle)
        local data = State.VehicleESPObjects[vehicle]
        if not data then return end
        worldRelease(data.Draw)
        State.VehicleESPObjects[vehicle] = nil
    end

    local function destroyAllVehicleESPs()
        for vehicle in next, State.VehicleESPObjects do
            destroyVehicleESP(vehicle)
        end
    end

    local function initVehicleESP()
        if worldESPStopped then return end
        local vehicles = Workspace:FindFirstChild("Vehicles")
        if not vehicles then return end

        for _, conn in ipairs(State.vehicleESPConns) do pcall(function() conn:Disconnect() end) end
        table.clear(State.vehicleESPConns)

        table.insert(State.vehicleESPConns, vehicles.ChildAdded:Connect(createVehicleESP))
        table.insert(State.vehicleESPConns, vehicles.ChildRemoved:Connect(function(vehicle)
            destroyVehicleESP(vehicle)
            if State.vehicleConfigCache then
                State.vehicleConfigCache[vehicle] = nil
            end
        end))

        for _, vehicle in ipairs(vehicles:GetChildren()) do createVehicleESP(vehicle) end
    end

    task.spawn(function()
        local attempts = 0
        repeat
            task.wait(1)
            if worldESPStopped then break end
            attempts += 1
            if Workspace:FindFirstChild("Vehicles") then initVehicleESP(); break end
        until attempts >= 30
    end)

    worldConns[#worldConns + 1] = Workspace.ChildAdded:Connect(function(child)
        if worldESPStopped then return end
        if child.Name == "Vehicles" then
            task.wait(0.1)
            if not worldESPStopped then initVehicleESP() end
        end
    end)

    worldConns[#worldConns + 1] = Workspace.ChildRemoved:Connect(function(child)
        if child.Name == "Vehicles" then
            destroyAllVehicleESPs()
            for _, conn in ipairs(State.vehicleESPConns) do pcall(function() conn:Disconnect() end) end
            table.clear(State.vehicleESPConns)
        end
    end)

    local function cleanupWorldESP()
        worldESPStopped = true
        destroyAllVehicleESPs()
        for _, conn in ipairs(State.vehicleESPConns) do pcall(function() conn:Disconnect() end) end
        table.clear(State.vehicleESPConns)
        for corpse in pairs(State.CorpseESP) do RemoveCorpseESP(corpse) end
        for _, conn in ipairs(corpseConns) do pcall(function() conn:Disconnect() end) end
        table.clear(corpseConns)
        corpseListenerInstalled = false
        for _, conn in ipairs(worldConns) do pcall(function() conn:Disconnect() end) end
        table.clear(worldConns)
        if State.CorpseContainer and State.CorpseContainer.Parent then
            pcall(function() State.CorpseContainer:Destroy() end)
        end
        State.CorpseContainer = nil
    end

    local vehicleHidden = false
    local corpseHidden  = false
    local function renderWorldESP()
        if worldESPStopped then return end
        if not globals.VehicleESP.Enabled and not globals.Corpse.Enabled
            and vehicleHidden and corpseHidden then
            return
        end

        local Camera = Services.Camera
        if not Camera then return end
        local camPos = Camera.CFrame.Position

        if not globals.VehicleESP.Enabled then
            if not vehicleHidden then
                vehicleHidden = true
                for _, data in next, State.VehicleESPObjects do
                    setVis(data, false)
                end
            end
        else
            vehicleHidden = false
            local vCfg        = globals.VehicleESP
            local vMaxDist    = vCfg.MaxDistance
            local vMaxDistSq  = vMaxDist * vMaxDist
            local vDiv        = math.max(vMaxDist, 1)
            for vehicle, data in next, State.VehicleESPObjects do
                if not vehicle.Parent then destroyVehicleESP(vehicle); continue end

                local base = data.Part
                if not base or not base.Parent or not data._partOK then
                    base = resolveVehiclePart(vehicle)
                    data.Part = base
                    data._partOK = base ~= nil and base:IsA("BasePart")
                end
                if not base then
                    setVis(data, false); continue
                end

                local bpos   = base.Position
                local dx     = bpos.X - camPos.X
                local dy     = bpos.Y - camPos.Y
                local dz     = bpos.Z - camPos.Z
                local distSq = dx * dx + dy * dy + dz * dz

                if vCfg.MaxDistEnabled and distSq > vMaxDistSq then
                    setVis(data, false); continue
                end

                local distance            = msqrt(distSq)
                local screenPos, onScreen = WorldToScreen(bpos)
                if not onScreen then
                    setVis(data, false); continue
                end

                local labelKey = mfloor(distance) * 4
                    + (vCfg.ShowNames and 2 or 0) + (vCfg.ShowDistance and 1 or 0)
                if labelKey ~= data._labelKey then
                    data._labelKey = labelKey
                    local parts = {}
                    if vCfg.ShowNames    then parts[#parts + 1] = vehicle.Name end
                    if vCfg.ShowDistance then parts[#parts + 1] = "[" .. mfloor(distance) .. " studs]" end
                    data._label = table.concat(parts, " ")
                end
                local label = data._label
                if label == "" then
                    setVis(data, false); continue
                end

                local transQ = mfloor(clamp(distance / vDiv, 0, 0.7) * 20) / 20

                setTextCached(data, label)
                setColorCached(data, vCfg.NameColor)
                if data._transQ ~= transQ then
                    data._transQ = transQ
                    setrenderproperty(data.Draw, "Transparency", transQ)
                end
                setPositionCached(data, screenPos)
                setVis(data, true)
            end
        end

        if not globals.Corpse.Enabled then
            if not corpseHidden then
                corpseHidden = true
                for _, data in pairs(State.CorpseESP) do
                    setVis(data, false)
                end
            end
            return
        end
        corpseHidden = false

        local cCfg = globals.Corpse
        local corpseMaxSq = cCfg.MaxDistance * cCfg.MaxDistance
        for corpse, data in pairs(State.CorpseESP) do
            local part = data.Part
            if not corpse.Parent or not part or part.Parent ~= corpse then
                part = corpse.PrimaryPart
                if not corpse.Parent or not part then
                    setVis(data, false); continue
                end
                data.Part = part
                data.WorldPos = part.Position + CORPSE_UP
            end

            local worldPos = data.WorldPos
            local dx = worldPos.X - camPos.X
            local dy = worldPos.Y - camPos.Y
            local dz = worldPos.Z - camPos.Z
            local distSq = dx * dx + dy * dy + dz * dz

            if cCfg.DistanceCheck and distSq > corpseMaxSq then
                setVis(data, false); continue
            end

            local sp, onScreen = WorldToScreen(worldPos)
            if not onScreen then
                setVis(data, false); continue
            end

            -- Floor the distance once per corpse per frame instead of twice
            -- (label key + label string); identical value, one sqrt/floor.
            local dInt = 0
            if cCfg.ShowDistance then
                dInt = mfloor(msqrt(distSq))
            end
            local labelKey = (cCfg.ShowName and 2 or 0) + (cCfg.ShowDistance and 1 or 0)
            if cCfg.ShowDistance then
                labelKey = labelKey * 100000 + dInt
            end
            if labelKey ~= data._labelKey then
                data._labelKey = labelKey
                local nameStr = cCfg.ShowName and data.Name or ""
                local distStr = ""
                if cCfg.ShowDistance then
                    distStr = " [" .. dInt .. "m]"
                end
                data._label = nameStr .. distStr
            end
            if data._label == "" then
                setVis(data, false); continue
            end

            setTextCached(data, data._label)
            setColorCached(data, cCfg.Color)
            setPositionCached(data, sp)
            setVis(data, true)
        end
    end

    ESP.RemoveCorpseESP       = RemoveCorpseESP
    ESP.initVehicleESP        = initVehicleESP
    ESP.destroyAllVehicleESPs = destroyAllVehicleESPs
    ESP.renderWorldESP        = renderWorldESP
    ESP.cleanupWorldESP       = cleanupWorldESP
end

]=],
    ["modules/esp/player_esp.lua"] = [=[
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

]=],
    ["modules/combat/prediction.lua"] = [=[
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

]=],
    ["modules/combat/silent_aim.lua"] = [=[
--!optimize 2
--!nocheck

return function(Ctx)
    local Services         = Ctx.Services
    local Players          = Services.Players
    local UserInputService = Services.UserInputService
    local Workspace        = Services.Workspace
    local ReplicatedStorage = Services.ReplicatedStorage
    local LocalPlayer      = Services.LocalPlayer
    local clamp            = Ctx.Math.clamp
    local huge             = math.huge
    local V2               = Ctx.Math.V2
    local V3               = Ctx.Math.V3
    local mfloor           = Ctx.Math.mfloor
    local mabs             = Ctx.Math.mabs
    local msqrt            = Ctx.Math.msqrt
    local Constants        = Ctx.Constants
    local State            = Ctx.State
    local globals          = Ctx.globals
    local getWeaponPhysics = Ctx.Utils.getWeaponPhysics
    local bulletTracer     = Ctx.Visuals.bulletTracer
    local IsTeammate       = Ctx.ESP.IsTeammate
    local sendKillSay      = Ctx.Misc.sendKillSay
    local Combat           = Ctx.Combat
    local Reflection       = Ctx.Reflection
    if type(Reflection) ~= "table" then
        error("[peripheral.wtf] core/reflection.lua must load before silent_aim.lua")
    end
    local readUpvalue      = Reflection.readUpvalue

    local MagicAim    = globals.MagicAim
    local MagicBullet = globals.MagicBullet

    local originRP = RaycastParams.new()
    local _rf      = Enum.RaycastFilterType
    -- Exclude is the newer API name; Blacklist exists on every client version.
    originRP.FilterType = _rf.Blacklist or _rf.Exclude
    local _originFilter = {}
    local ORIGIN_RADII  = { 3, 6 }
    local ORIGIN_STEPS  = 8
    local TAU           = math.pi * 2
    -- Shared immutable zero vector (Vector3 is a value type).
    local ZERO = V3(0, 0, 0)

    -- One pending KillSay connection per victim humanoid. Weak keys let
    -- destroyed humanoids (and their conns) garbage-collect.
    local pendingKillConns = setmetatable({}, { __mode = "k" })

    local function findClearOrigin(origin, targetPos, maxRadius, targetChar)
        local rp = originRP
        _originFilter[1] = LocalPlayer.Character
        _originFilter[2] = targetChar
        rp.FilterDescendantsInstances = _originFilter

        if not workspace:Raycast(origin, targetPos - origin, rp) then
            return origin, true
        end

        -- 8 yaw steps x 2 radii (17 casts worst case instead of 65).
        local best, bestD = origin, 0
        for i = 0, ORIGIN_STEPS - 1 do
            local yaw = (i / ORIGIN_STEPS) * TAU
            local cx, cz = math.cos(yaw), math.sin(yaw)
            for _, r in ipairs(ORIGIN_RADII) do
                local c   = origin + V3(cx * r, r * 0.15, cz * r)
                local hit = workspace:Raycast(c, targetPos - c, rp)
                if not hit then return c, true end
                if hit.Distance > bestD then bestD = hit.Distance; best = c end
            end
        end
        return best, false
    end

    local MAGIC_VIS_PARAMS = RaycastParams.new()
    MAGIC_VIS_PARAMS.FilterType = Enum.RaycastFilterType.Blacklist
    local _magicVisFilter = {}

    local function resolveMagicAim(origin, bulletSpeed)
        if not MagicAim.on then return nil, nil end

        local Camera   = Services.Camera
        local camPos   = Camera.CFrame.Position
        local mousePos = UserInputService:GetMouseLocation()
        local bestDist = huge
        local bestPart, bestModel

        local Characters = Workspace:FindFirstChild("Characters")
        if not Characters then return nil, nil end

        -- Settings are read once for the whole scan: the loop is synchronous,
        -- so they cannot change mid-iteration.
        local mp        = MagicAim.part
        local maxDist   = MagicAim.maxDist
        local visCheck  = MagicAim.visCheck
        local ignoreFov = MagicAim.ignoreFov
        local fov       = MagicAim.fov

        for _, model in ipairs(Characters:GetChildren()) do
            local plr = Players:GetPlayerFromCharacter(model)
            if plr == LocalPlayer then continue end
            local hum = model:FindFirstChildOfClass("Humanoid")
            if not hum or hum.Health <= 0 then continue end

            local part = model:FindFirstChild(mp)
                or model:FindFirstChild("Head")
                or model:FindFirstChild("HumanoidRootPart")
            if not part then continue end

            local dist3D = (part.Position - camPos).Magnitude
            if dist3D > maxDist then continue end

            if visCheck then
                _magicVisFilter[1] = LocalPlayer.Character
                _magicVisFilter[2] = model
                MAGIC_VIS_PARAMS.FilterDescendantsInstances = _magicVisFilter
                if Workspace:Raycast(camPos, part.Position - camPos, MAGIC_VIS_PARAMS) then continue end
            end

            if not ignoreFov then
                local sp, on = Camera:WorldToViewportPoint(part.Position)
                if not on then continue end
                local sd = (V2(sp.X, sp.Y) - mousePos).Magnitude
                if sd > fov or sd >= bestDist then continue end
                bestDist = sd; bestPart = part; bestModel = model
            else
                if dist3D >= bestDist then continue end
                bestDist = dist3D; bestPart = part; bestModel = model
            end
        end

        if not bestPart then return nil, nil end
        if math.random(1, 100) > MagicAim.redirectChance then return nil, nil end

        local speed    = MagicAim.bulletSpeed > 0 and MagicAim.bulletSpeed or bulletSpeed
        local absGrav  = mabs(Constants.projectile_grav)
        local finalPos = bestPart.Position

        if MagicAim.dropComp then
            local plr = Players:GetPlayerFromCharacter(bestModel)
            local vel = plr and Combat.getSmoothedVelocity(plr) or ZERO

            -- Invariants of the intercept loop, hoisted out of it. halfG
            -- preserves the exact left-associated product order of the
            -- original expression (bit-identical results).
            local useDrop = globals.BulletDropEnabled
            local halfG   = 0.5 * absGrav
            local tFlight = (finalPos - origin).Magnitude / speed
            for _ = 1, 64 do
                local predicted = finalPos + vel * tFlight
                local drop      = useDrop and (halfG * tFlight * tFlight) or 0
                local aimPoint  = V3(predicted.X, predicted.Y + drop, predicted.Z)
                local newT      = (aimPoint - origin).Magnitude / speed
                local delta     = mabs(newT - tFlight)
                tFlight = newT
                if delta < 0.000015 then break end
            end

            local f    = finalPos + vel * tFlight
            local drop = useDrop and (halfG * tFlight * tFlight) or 0
            finalPos   = V3(f.X, f.Y + drop, f.Z)
        end

        if MagicAim.killSpread then
            local sz = bestPart.Size and bestPart.Size * 0.3 or V3(0.3, 0.3, 0.3)
            finalPos = finalPos + V3(
                (math.random() - 0.5) * sz.X,
                (math.random() - 0.5) * sz.Y,
                (math.random() - 0.5) * sz.Z
            )
        end

        local newOrigin = origin
        if MagicAim.originShift then
            local shifted, found = findClearOrigin(origin, finalPos, mfloor(MagicAim.maxBend / 10), bestModel)
            if found then newOrigin = shifted end
        end

        local deltaVec = finalPos - newOrigin
        if deltaVec.Magnitude > 0.0001 then
            finalPos = finalPos + deltaVec.Unit * MagicBullet.forwardNudge
        end
        -- newOrigin == finalPos yields a zero vector; Unit on it would throw.
        return newOrigin, deltaVec.Magnitude > 0.0001 and deltaVec.Unit or V3(0, 0, 1)
    end

    local silentRP = RaycastParams.new()
    silentRP.FilterType = Enum.RaycastFilterType.Blacklist
    local _silentFilter = {}

    local function resolvePartCached(data, character, partName)
        if partName == "Head" and data.Head then return data.Head end
        if partName == "HumanoidRootPart" and data.Root then return data.Root end

        if character ~= data._saChar or not data._saParts then
            data._saChar = character
            data._saParts = {}
        end
        local cache = data._saParts

        local cached = cache[partName]
        if cached and cached.Parent then return cached end

        local part
        if partName == "Random" then
            local nm = State.RandomParts[math.random(1, #State.RandomParts)]
            part = character:FindFirstChild(nm)
            if part then cache[nm] = part end
        elseif partName == "HeadCollider" then
            part = character:FindFirstChild("HeadCollider") or data.Head
        else
            part = character:FindFirstChild(partName)
        end

        if part and part:IsA("BasePart") and part.Size.Magnitude > 0.1 then
            cache[partName] = part
            return part
        end
        return data.Head or data.Root
    end

    local function findSilentTarget(camPos, mousePos, fovSq, maxDistSq)
        local sa = globals.SilentAim
        local camera = Services.Camera
        local bestPart, bestModel, bestPlayer
        local bestSq = huge

        for player, data in next, State.ESPObjects do
            if player == LocalPlayer then continue end
            if sa.TeamCheck and IsTeammate(player) then continue end

            local character = data.Character
            if not character or not character.Parent then continue end

            local ar2 = State.AR2CharacterCache[player.UserId]
            if ar2 then
                local ht = rawget(ar2, "Health")
                if type(ht) == "table" and (tonumber(rawget(ht, "Value")) or 0) <= 0 then continue end
                if rawget(ar2, "IsDead") == true then continue end
            elseif not data.Humanoid or data.Humanoid.Health <= 0 then
                continue
            end

            local part = resolvePartCached(data, character, sa.TargetPart)
            if not part then continue end

            local p = part.Position
            local dx, dy, dz = p.X - camPos.X, p.Y - camPos.Y, p.Z - camPos.Z
            if dx * dx + dy * dy + dz * dz > maxDistSq then continue end

            local sp, onScreen = camera:WorldToViewportPoint(p)
            if not onScreen or sp.Z <= 0 then continue end

            local sdx, sdy = sp.X - mousePos.X, sp.Y - mousePos.Y
            local sdSq = sdx * sdx + sdy * sdy
            if sdSq > fovSq or sdSq >= bestSq then continue end

            if sa.VisibleCheck then
                _silentFilter[1] = LocalPlayer.Character
                _silentFilter[2] = character
                silentRP.FilterDescendantsInstances = _silentFilter
                if Workspace:Raycast(camPos, p - camPos, silentRP) then continue end
            end

            bestSq = sdSq
            bestPart = part
            bestModel = character
            bestPlayer = player
        end

        return bestPart, bestModel, bestPlayer
    end

    local function readAssemblyVelocity(part)
        return part.AssemblyLinearVelocity
    end

    local function resolveVelocity(player, part, origin, targetPos, bulletSpeed, usePrediction)
        if not usePrediction then return ZERO, ZERO end

        local tr = State.VelocityTracker[player.UserId]
        if not tr then return ZERO, ZERO end

        -- Choose velocity source by movement type:
        --  * Jumping: raw vertical velocity (smoothed lags behind gravity/jump force)
        --  * Jittering/strafing: raw instantaneous velocity (smoothed lags direction flips)
        --  * Grounded walking: smoothed velocity (stable, filters noise)
        local useRaw = tr.isJumping or tr.jitterScore > 0.3
        local vx, vy, vz
        if useRaw then
            vx, vy, vz = tr.rawVelX or 0, tr.rawVelY or 0, tr.rawVelZ or 0
        else
            local sm = tr.smoothed
            vx, vy, vz = sm.X, sm.Y, sm.Z
        end

        -- Fallback to direct AssemblyLinearVelocity when tracker is cold.
        if (vx == 0 and vy == 0 and vz == 0) then
            local root = (part.Parent and part.Parent.PrimaryPart) or part
            local okVelocity, direct = pcall(readAssemblyVelocity, root)
            if okVelocity and typeof(direct) == "Vector3" then
                vx, vy, vz = direct.X, direct.Y, direct.Z
            else
                return ZERO, ZERO
            end
        end

        local dx = targetPos.X - origin.X
        local dy = targetPos.Y - origin.Y
        local dz = targetPos.Z - origin.Z
        local dist = msqrt(dx * dx + dy * dy + dz * dz)

        -- Prediction scale: distance-based, boosted for jumpers/jitterers
        -- since erratic targets need more lead to compensate for solver lag.
        local predScale = clamp((dist - 3) / 60, 0.0, 1.0)
        if tr.isJumping then predScale = clamp(predScale + 0.25, 0, 1) end
        if tr.jitterScore > 0.5 then predScale = clamp(predScale + 0.15, 0, 1) end

        -- Higher velocity clamp for jumpers and fast strafers.
        local vCap = tr.isJumping and 220 or (tr.jitterScore > 0.3 and 160 or 140)
        local vel = V3(
            clamp(vx, -vCap, vCap),
            clamp(vy, -vCap, vCap),
            clamp(vz, -vCap, vCap)
        ) * predScale

        -- Acceleration: boosted when jittering (actively changing direction)
        -- and when jumping (gravity + jump impulse).
        local accel = tr.accel or ZERO
        local accScale = 0.45 * predScale
        if tr.jitterScore > 0.3 then accScale = accScale * 1.5 end
        if tr.isJumping then accScale = accScale * 1.25 end
        accel = V3(
            clamp(accel.X * accScale, -200, 200),
            clamp(accel.Y * accScale, -200, 200),
            clamp(accel.Z * accScale, -200, 200)
        )

        return vel, accel
    end

    local function solveIntercept(origin, targetPos, vel, accel, bulletSpeed, gravAbs, useDrop, delay)
        local speed = (bulletSpeed and bulletSpeed > 0) and bulletSpeed or 4700
        delay = delay or 0

        local ox, oy, oz = origin.X, origin.Y, origin.Z
        local px, py, pz = targetPos.X, targetPos.Y, targetPos.Z
        local vx, vy, vz = vel.X, vel.Y, vel.Z
        local ax, ay, az = accel.X, accel.Y, accel.Z

        local dx, dy, dz = px - ox, py - oy, pz - oz
        local dist = msqrt(dx * dx + dy * dy + dz * dz)
        local t = dist / speed

        -- Fixed-point iteration: more iterations (16 vs 8) converge tighter
        -- on the intercept point, critical for fast or erratic targets.
        for _ = 1, 16 do
            local tt = t + delay
            local h = 0.5 * tt * tt
            local drop = useDrop and (0.5 * gravAbs * tt * tt) or 0
            local mx = px + vx * tt + ax * h - ox
            local my = py + vy * tt + ay * h + drop - oy
            local mz = pz + vz * tt + az * h - oz
            local newT = msqrt(mx * mx + my * my + mz * mz) / speed
            local done = mabs(newT - t) < 0.00001
            t = newT
            if done then break end
        end

        local tt = t + delay
        local h = 0.5 * tt * tt
        local drop = useDrop and (0.5 * gravAbs * tt * tt) or 0
        return V3(
            px + vx * tt + ax * h,
            py + vy * tt + ay * h + drop,
            pz + vz * tt + az * h
        ), t
    end

    local surfaceRP = RaycastParams.new()
    -- Exclude is the newer API name; Blacklist exists on every client version.
    surfaceRP.FilterType = _rf.Blacklist or _rf.Exclude
    local _surfaceFilter = {}
    local _surfaceCands = {}

    local function resolveSurfacePoint(origin, predictedPos, part, model)
        _surfaceFilter[1] = LocalPlayer.Character
        _surfaceFilter[2] = model
        surfaceRP.FilterDescendantsInstances = _surfaceFilter

        if not Workspace:Raycast(origin, predictedPos - origin, surfaceRP) then
            return predictedPos, true
        end

        local cf = part.CFrame
        local right, up, look = cf.RightVector, cf.UpVector, cf.LookVector
        local sz = part.Size
        local hx, hy, hz = sz.X * 0.3, sz.Y * 0.4, sz.Z * 0.3
        _surfaceCands[1] = predictedPos + up * hy
        _surfaceCands[2] = predictedPos - up * hy
        _surfaceCands[3] = predictedPos + right * hx
        _surfaceCands[4] = predictedPos - right * hx
        _surfaceCands[5] = predictedPos + look * hz
        _surfaceCands[6] = predictedPos - look * hz
        for i = 1, 6 do
            local c = _surfaceCands[i]
            if not Workspace:Raycast(origin, c - origin, surfaceRP) then
                return c, true
            end
        end
        return predictedPos, false
    end

    local _physName = nil
    local _physSpeed = 4700
    local _physGravAbs = mabs(Constants.projectile_grav)

    local function rawIndex(tbl, key)
        return tbl[key]
    end

    local function readField(tbl, key)
        if type(tbl) ~= "table" then return nil end
        local ok, value = pcall(rawIndex, tbl, key)
        if ok and value ~= nil then return value end
        local inner = rawget(tbl, "__item")
        if type(inner) == "table" and inner ~= tbl then
            ok, value = pcall(rawIndex, inner, key)
            if ok then return value end
        end
        return nil
    end

    local function weaponStats(weaponData)
        local inner   = type(weaponData) == "table"
            and (rawget(weaponData, "__item") or weaponData) or nil
        local name    = inner and inner.Name or nil
        local speed   = nil
        local gravity = nil

        local fireConfig = readField(weaponData, "FireConfig")
        if type(fireConfig) == "table" then
            speed = tonumber(readField(fireConfig, "MuzzleVelocity"))
        end

        if name then
            local fallbackSpeed, fallbackGravity = getWeaponPhysics(name)
            speed   = speed or fallbackSpeed
            gravity = gravity or fallbackGravity
        end

        local configuredGrav = Constants.Globals and Constants.Globals.ProjectileGravity
        gravity = tonumber(configuredGrav) or tonumber(gravity) or Constants.projectile_grav

        _physName    = name or _physName
        _physSpeed   = (type(speed) == "number" and speed > 100) and speed or 4700
        _physGravAbs = mabs(gravity)
        State.bulletSpeed = _physSpeed
        return _physSpeed, _physGravAbs
    end

    local function initSilentAim()
        local ok, Bullets = pcall(require, ReplicatedStorage.Client.Libraries.Bullets)
        if not ok or not Bullets or type(Bullets.Fire) ~= "function" then return end

        local chatLib
        pcall(function()
            local chatMod = ReplicatedStorage.Client.Libraries:FindFirstChild("Chat")
            if chatMod then chatLib = require(chatMod) end
        end)

        -- Idempotency guard: re-requiring this chunk must not stack a new
        -- Bullets.Fire wrapper over an already-installed one. State persists
        -- across requires, so if State.originalFire is set, Bullets.Fire is
        -- already wrapped and we bail out instead of wrapping the wrapper.
        if State.originalFire then return end

        State.originalFire         = Bullets.Fire
        State.originalFireFunction = Bullets.Fire

        -- Current AR2: uv3=getSpredAngle, uv5=getSpreadVector,
        -- uv6=castLocalBullet, uv9=getFireImpulse. Metadata wins; the
        -- fallback slots keep executors without getinfo working.
        local spreadIdx, spreadFn, spreadName = Reflection.findUpvalue(
            State.originalFireFunction, { "spreadvector" }, 5, 64
        )
        State.spreadUpvalIndex    = spreadIdx
        State.spreadUpvalName     = spreadName
        State.originalSpreadUpval = type(spreadFn) == "function" and spreadFn or nil

        local recoilIdx, recoilFn, recoilName = Reflection.findUpvalue(
            State.originalFireFunction, { "fireimpulse" }, 9, 64
        )
        State.recoilUpvalIndex    = recoilIdx
        State.recoilUpvalName     = recoilName
        State.originalRecoilUpval = type(recoilFn) == "function" and recoilFn or nil

        -- Fire calls getSpreadVector(random, direction, spreadAngle).
        -- Returning direction removes the visual cone around the aim
        -- point; the server still receives the same direction argument.
        -- The wrapper is built once; `currentSpread` is swapped per shot.
        local currentSpread = nil
        local function noSpread(_, inDirection, ...)
            if typeof(inDirection) == "Vector3" and inDirection.Magnitude > 0.0001 then
                return inDirection.Unit
            end
            local cur = currentSpread
            if type(cur) ~= "function" then
                return inDirection
            end
            return cur(_, inDirection, ...)
        end

        local function fireWithSpreadBypass(...)
            local fireFn = State.originalFireFunction
            local index  = State.spreadUpvalIndex
            local originalSpread = State.originalSpreadUpval
            if type(fireFn) ~= "function" or type(index) ~= "number"
                or type(originalSpread) ~= "function"
                or type(Reflection.setUpvalue) ~= "function" then
                return fireFn(...)
            end

            local current = readUpvalue(fireFn, index)
            if type(current) ~= "function" then current = originalSpread end
            currentSpread = current

            local changed = pcall(Reflection.setUpvalue, fireFn, index, noSpread)
            local results = table.pack(pcall(fireFn, ...))
            if changed then
                pcall(Reflection.setUpvalue, fireFn, index, current)
            end

            if not results[1] then error(results[2], 0) end
            return table.unpack(results, 2, results.n)
        end

        Bullets.Fire = function(self, playerController, weaponInstance, weaponData, origin, direction, shotId)
            -- The wrapper body never yields, so the camera position is read
            -- once here and shared by the aim path and the tracer below.
            local camPos = Services.Camera.CFrame.Position

            if State.equipAnywhere and weaponData then
                weaponData.CanFire           = true
                weaponData.CanFireInVehicles = true
                weaponData.InVehicle         = false
                weaponData.VehicleFireLocked = false
                local __item = rawget(weaponData, "__item")
                if type(__item) == "table" then
                    __item.CanFire           = true
                    __item.CanFireInVehicles = true
                    __item.InVehicle         = false
                    __item.VehicleFireLocked = false
                end
            end

            if State.unlockFiremodes and weaponData and weaponData.FireMode then
                weaponData.FireMode = "Automatic"
            end

            local bs, gravAbs = weaponStats(weaponData)
            local aimed = false

            if MagicAim.on then
                local mOrigin, mDir = resolveMagicAim(origin, bs)
                if mOrigin and mDir then
                    origin, direction = mOrigin, mDir
                    aimed = true
                end
            end

            if globals.SilentAim.Enabled or globals.Wallbang.Enabled then
                local perfect = State.perfectSilentAim
                local usePred = perfect or globals.PredictionEnabled
                local useDrop = perfect or globals.BulletDropEnabled

                local mousePos = UserInputService:GetMouseLocation()
                local sa = globals.SilentAim

                -- Bypass spread only when a silent target was resolved: the
                -- spread upvalue is swapped to noSpread (returns direction.Unit)
                -- before the fire call and restored immediately after, so aimed
                -- shots fire dead-center. Shots with no target fire normally.
                local part, model, player = findSilentTarget(
                    camPos, mousePos, sa.FOV * sa.FOV, sa.TargetMaxDist * sa.TargetMaxDist
                )

                if part then
                    local vel, accel = resolveVelocity(player, part, origin, part.Position, bs, usePred)

                    local delay = 0
                    if usePred and (vel.Magnitude > 0.01 or accel.Magnitude > 0.01) then
                        local pingDelay = clamp(LocalPlayer:GetNetworkPing() * 0.5, 0, 0.25)
                        -- Erratic targets need slightly more lead compensation:
                        -- jitter makes the intercept point less certain, so we
                        -- add a small buffer on top of ping-based delay.
                        local jitter = Combat.getJitterScore and Combat.getJitterScore(player) or 0
                        delay = clamp(pingDelay + jitter * 0.08, 0, 0.3)
                    end

                    local finalPos = solveIntercept(origin, part.Position, vel, accel, bs, gravAbs, useDrop, delay)

                    if State.magicEnabled and (camPos - finalPos).Magnitude <= State.magicRange then
                        local newOrigin, found = findClearOrigin(origin, finalPos, mfloor(State.magicScanRadius), model)
                        if found then origin = newOrigin end
                    end

                    finalPos = resolveSurfacePoint(origin, finalPos, part, model)

                    local dirVec = finalPos - origin
                    if dirVec.Magnitude > 0.01 then
                        direction = dirVec.Unit
                        aimed = true
                    end

                    if globals.KillSay.Enabled and model then
                        local humanoid = model:FindFirstChildOfClass("Humanoid")
                        -- Arm at most one Died listener per victim, or N
                        -- pre-death shots fire N chat messages on death.
                        if humanoid and humanoid.Health > 0
                            and not pendingKillConns[humanoid] then
                            local victimName = model.Name
                            local conn
                            conn = humanoid.Died:Connect(function()
                                conn:Disconnect()
                                pendingKillConns[humanoid] = nil
                                sendKillSay(chatLib, victimName)
                            end)
                            pendingKillConns[humanoid] = conn
                        end
                    end
                end

            end

            if globals.Tracer.Enabled then
                bulletTracer(
                    camPos,
                    origin + direction * 1000,
                    globals.Tracer.Transparency,
                    globals.Tracer.Color,
                    globals.Tracer.Lifetime
                )
            end

            if aimed then
                return fireWithSpreadBypass(
                    self, playerController, weaponInstance, weaponData,
                    origin, direction, shotId
                )
            end

            return State.originalFire(
                self, playerController, weaponInstance, weaponData,
                origin, direction, shotId
            )
        end
    end

    initSilentAim()
end

]=],
    ["modules/combat/weapon_mods.lua"] = [=[
--!optimize 2
--!nocheck

return function(Ctx)
    local Services          = Ctx.Services
    local ReplicatedStorage = Services.ReplicatedStorage
    local LocalPlayer       = Services.LocalPlayer
    local Constants         = Ctx.Constants
    local State             = Ctx.State
    local getWeaponPhysics  = Ctx.Utils.getWeaponPhysics
    local getPlayerChar     = Ctx.Misc.getPlayerChar
    local network           = Ctx.Network
    local Combat            = Ctx.Combat
    local Reflection        = Ctx.Reflection
    if type(Reflection) ~= "table" then
        error("[peripheral.wtf] core/reflection.lua must load before weapon_mods.lua")
    end
    local readUpvalue       = Reflection.readUpvalue
    local setUpvalue        = Reflection.setUpvalue
    local findUpvalue       = Reflection.findUpvalue

    local function unwrapItem(item)
        if type(item) ~= "table" then return item end
        local ok, inner = pcall(rawget, item, "__item")
        if ok and type(inner) == "table" then return inner end
        local ok2, indexed = pcall(function() return item.__item end)
        if ok2 and type(indexed) == "table" then return indexed end
        return item
    end

    local function getEquippedInner()
        local char = getPlayerChar()
        if not char then return nil end
        local ok, item = pcall(function() return char.EquippedItem end)
        if not ok or not item then return nil end
        return unwrapItem(item)
    end

    local function sendReload(id, ammoId, isInternal, magSize)
        network:Send("Character Reload Firearm Initiated", id, ammoId)
        if isInternal then
            for _ = 1, magSize or 30 do
                network:Send("Character Reload Firearm Committed", id, ammoId)
            end
        else
            network:Send("Character Reload Firearm Committed", id, ammoId)
        end
        network:Send("Character Reload Firearm Clear", id, ammoId)
    end

    -- Remove OnReload's `if player.Sitting then return false` gate: wrap the
    -- equipped item's OnReload so it never sees Sitting. The flip is scoped
    -- to the synchronous call (the async reload callbacks never re-check).
    -- Installed on every equip, so the game's own R keybind reloads while
    -- seated too — not just our R handler below.
    local function stripReloadSitting(item)
        -- Guard against cyclic __item chains (A -> B -> A or self-references)
        -- which would otherwise loop forever and hang the executor.
        local seen, steps = {}, 0
        while type(item) == "table" and steps < 32 do
            if seen[item] then break end
            seen[item] = true
            steps += 1
            if not item.__psReloadStripped then
                local orig = item.OnReload
                if type(orig) == "function" then
                    item.__psReloadStripped = true
                    item.OnReload = function(gun, charClass, itemData, ...)
                        if not (charClass and charClass.Sitting) then
                            return orig(gun, charClass, itemData, ...)
                        end
                        charClass.Sitting = false
                        local r = table.pack(pcall(orig, gun, charClass, itemData, ...))
                        charClass.Sitting = true
                        return table.unpack(r, 1, r.n)
                    end
                end
            end
            item = item.__item -- wrapper tables delegate to the inner item
        end
    end

    local function hookReload()
        if not State.instantReloadEnabled then return end
        local inner = getEquippedInner()
        if not inner or type(inner.OnReload) ~= "function" then return end
        if inner.__reloadHooked then return end

        local _, findReloadAmmo = findUpvalue(inner.OnReload, { "reloadammo" }, nil, 20)
        if type(findReloadAmmo) ~= "function" then return end

        local originalOnReload = inner.OnReload
        local okHook = pcall(function()
            inner.OnReload = function(gun, charClass, itemData, ...)
                if State.instantReloadEnabled then
                    local ammo = findReloadAmmo(gun, charClass, itemData)
                    if ammo then
                        local cfg = gun and gun.FireConfig
                        sendReload(
                            gun and gun.Id,
                            ammo.Id,
                            cfg and cfg.InternalMag,
                            cfg and cfg.InternalMagSize
                        )
                    end
                    return true
                end
                return originalOnReload(gun, charClass, itemData, ...)
            end
            inner.__reloadHooked = true
        end)
        if okHook then State.reloadHooked = true end
    end

    local function hookReloadOnEquip()
        if State.reloadEquipConn then
            State.reloadEquipConn:Disconnect()
            State.reloadEquipConn = nil
        end
        local char = getPlayerChar()
        if not char then return end

        local function onEquip()
            task.wait(0.1)
            pcall(function()
                hookReload()
                local okRaw, rawItem = pcall(function()
                    local c = getPlayerChar()
                    return c and c.EquippedItem or nil
                end)
                if okRaw and rawItem then stripReloadSitting(rawItem) end
                local inner = getEquippedInner()
                if inner and inner.Name and type(getWeaponPhysics) == "function" then
                    -- NOTE: only bulletSpeed is stored on State. The gravity
                    -- constant (Constants.projectile_grav) is read-only and
                    -- consumed by aimbot/silent_aim, so per-weapon gravity
                    -- must never overwrite it.
                    State.bulletSpeed = getWeaponPhysics(inner.Name)
                end
                if State.allFireModesPending then
                    if type(applyAllFireModes) == "function" then
                        applyAllFireModes(true)
                    end
                end
            end)
        end

        if char.EquipmentChanged and type(char.EquipmentChanged.Connect) == "function" then
            State.reloadEquipConn = char.EquipmentChanged:Connect(onEquip)
        end

        -- FindFirstChild only works on Roblox Instances; char may be a table
        -- wrapper from filtergc when the character class hasn't loaded yet.
        if typeof(char) == "Instance" then
            local equippedFolder = char:FindFirstChild("Equipped")
            if equippedFolder then
                if State.reloadChildConn then
                    State.reloadChildConn:Disconnect()
                    State.reloadChildConn = nil
                end
                State.reloadChildConn = equippedFolder.ChildAdded:Connect(function()
                    task.defer(onEquip)
                end)
            end
        end
    end

    local function applyAllFireModes(enabled)
        State.allFireModes = enabled

        if State.allFireModesConn then
            State.allFireModesConn:Disconnect()
            State.allFireModesConn = nil
        end

        local originals = State.originalFireModes

        local function restoreTracked(exceptInner)
            for inner, original in pairs(originals) do
                if type(inner) == "table" and inner ~= exceptInner
                    and inner.FireModes == State.allFireModes_table and original ~= nil then
                    inner.FireModes = original
                end
            end
        end

        local ok, pc = pcall(function()
            return Ctx.Require(ReplicatedStorage.Client.Classes.Players).get()
        end)
        if not ok or not pc or not pc.Character then
            if not enabled then
                restoreTracked(nil)
                table.clear(originals)
            end
            if enabled then State.allFireModesPending = true else State.allFireModesPending = nil end
            return
        end

        local inner = unwrapItem(pc.Character.EquippedItem)
        if type(inner) ~= "table" then
            if not enabled then
                restoreTracked(nil)
                table.clear(originals)
            end
            if enabled then State.allFireModesPending = true else State.allFireModesPending = nil end
            return
        end

        State.allFireModesPending = nil

        if enabled then
            if inner.FireModes ~= State.allFireModes_table then
                originals[inner] = inner.FireModes
            end
            originals._item = inner
            originals._fireModes = originals[inner]
            inner.FireModes = State.allFireModes_table

            if pc.Character.EquipmentChanged then
                State.allFireModesConn = pc.Character.EquipmentChanged:Connect(function()
                    task.wait(0.05)
                    if not State.allFireModes then return end
                    local ok2, pc2 = pcall(function()
                        return Ctx.Require(ReplicatedStorage.Client.Classes.Players).get()
                    end)
                    if not ok2 or not pc2 or not pc2.Character then return end
                    local inner2 = unwrapItem(pc2.Character.EquippedItem)
                    if type(inner2) ~= "table" then return end

                    local previous = originals._item
                    if type(previous) == "table" and previous ~= inner2
                        and previous.FireModes == State.allFireModes_table then
                        local originalPrevious = originals[previous]
                        if originalPrevious ~= nil then
                            previous.FireModes = originalPrevious
                        end
                    end

                    if inner2.FireModes ~= State.allFireModes_table then
                        originals[inner2] = inner2.FireModes
                    end
                    originals._item = inner2
                    originals._fireModes = originals[inner2]
                    inner2.FireModes = State.allFireModes_table
                end)
            end
        else
            local original = originals[inner] or originals._fireModes
            if original ~= nil then
                inner.FireModes = original
            end
            restoreTracked(inner)
            table.clear(originals)
            State.allFireModesPending = nil
        end
    end

    local function hookFireModeOnEquip()
        if State.fireModeEquipConn then
            State.fireModeEquipConn:Disconnect()
            State.fireModeEquipConn = nil
        end
        local ok, pc = pcall(function()
            return Ctx.Require(ReplicatedStorage.Client.Classes.Players).get()
        end)
        if not ok or not pc or not pc.Character then return end

        local char = pc.Character
        local function onEquip()
            task.wait(0.1)
            if State.allFireModes then
                if type(applyAllFireModes) == "function" then
                    applyAllFireModes(true)
                end
            end
        end

        if char.EquipmentChanged and type(char.EquipmentChanged.Connect) == "function" then
            State.fireModeEquipConn = char.EquipmentChanged:Connect(onEquip)
        end

        if typeof(char) == "Instance" then
            local equippedFolder = char:FindFirstChild("Equipped")
            if equippedFolder then
                if State.fireModeChildConn then
                    State.fireModeChildConn:Disconnect()
                    State.fireModeChildConn = nil
                end
                State.fireModeChildConn = equippedFolder.ChildAdded:Connect(function()
                    task.defer(onEquip)
                end)
            end
        end
    end

    -- ------------------------------------------------------------------
    -- Equip anywhere: bypass the "can't be used while seated" vehicle gate
    -- in Classes.Characters:Equip. The only seated check in the whole game
    -- is `if self.Sitting and not equippedItem.CanEquipInVehicles` inside
    -- Class:Equip, and every equip path (hotbar keys, inventory UI, item
    -- initializers) funnels through it. We wrap the class method and briefly
    -- clear self.Sitting around the original call so the check passes, then
    -- restore it. The class module is a singleton, so the hook survives
    -- respawns; only the flag toggles at runtime.
    -- ------------------------------------------------------------------
    -- Luau functions can't carry fields; mark our wrapper here (weak keys) so
    -- a re-install after a respawn flag reset - or a loader re-run without a
    -- game restart - adopts the existing wrapper instead of stacking a second
    -- one around it (which would also corrupt State.originalEquip).
    local equipWrapperMarks = setmetatable({}, { __mode = "k" })

    local function installEquipAnywhereHook()
        if State.equipAnywhereHooked then return true end

        local ok, charClass = pcall(function()
            return require(ReplicatedStorage.Client.Classes.Characters)
        end)
        if not ok or type(charClass) ~= "table" then return false end

        local existing = charClass.Equip
        if type(existing) == "function" and equipWrapperMarks[existing] then
            -- Already wrapped; keep the true original captured on first
            -- install so restore still works.
            State.equipAnywhereHooked = true
            return true
        end

        local originalEquip = existing
        if type(originalEquip) ~= "function" then return false end

        State.originalEquip = originalEquip

        local wrapper
        local okSet = pcall(function()
            wrapper = function(self, item, ...)
                if State.equipAnywhere and self and self.Sitting then
                    local wasSitting = self.Sitting
                    self.Sitting = false
                    local okCall, result = pcall(originalEquip, self, item, ...)
                    self.Sitting = wasSitting
                    if okCall then
                        return result
                    end
                    error(result, 2)
                end
                return originalEquip(self, item, ...)
            end
            charClass.Equip = wrapper
        end)

        if okSet then
            equipWrapperMarks[wrapper] = true
            State.equipAnywhereHooked = true
            print("[peripheral.wtf] Equip anywhere: hooked Characters.Equip")
        else
            warn("[peripheral.wtf] Equip anywhere: failed to hook Characters.Equip")
        end
        return okSet
    end

    local function applyEquipAnywhere(enabled)
        State.equipAnywhere = enabled and true or false
        if enabled and not State.equipAnywhereHooked then
            installEquipAnywhereHook()
        end
    end

    local function restoreEquipAnywhere()
        State.equipAnywhere = false
        if State.equipAnywhereHooked and type(State.originalEquip) == "function" then
            local ok = pcall(function()
                require(ReplicatedStorage.Client.Classes.Characters).Equip = State.originalEquip
            end)
            if ok then
                State.equipAnywhereHooked = false
                State.originalEquip = nil
            end
        end
    end

    local noSpreadWrapper
    local noSpreadOriginal

    local function resolveSpreadUpvalue()
        local fn = State.originalFireFunction or State.originalFire
        if type(fn) ~= "function" then return nil end

        local index = tonumber(State.spreadUpvalIndex)
        if index and type(State.originalSpreadUpval) == "function" then
            local current = readUpvalue(fn, index)
            if current == State.originalSpreadUpval or current == noSpreadWrapper then
                return index, State.originalSpreadUpval, State.spreadUpvalName
            end
        end

        local foundIndex, foundFn, foundName =
            findUpvalue(fn, { "spreadvector", "spread_vector" }, nil, 64)
        if type(foundIndex) ~= "number" or type(foundFn) ~= "function" then
            return nil
        end
        State.spreadUpvalIndex    = foundIndex
        State.originalSpreadUpval = foundFn
        State.spreadUpvalName     = foundName
        return foundIndex, foundFn, foundName
    end

    local function buildNoSpreadWrapper(original)
        -- AR2 calls getSpreadVector(random, direction, spreadAngle) and uses
        -- the returned Vector3 as the bullet's direction. Returning the
        -- unspread direction is the whole cheat; never call the original
        -- here, so a missing/nil spread angle can never crash the shot.
        return function(random, direction, ...)
            if typeof(direction) == "Vector3" and direction.Magnitude > 0.0001 then
                return direction.Unit
            end
            -- Unexpected signature: leave the weapon completely untouched.
            return original(random, direction, ...)
        end
    end

    local function applyNoSpread(enabled)
        if not State.originalFireFunction then return end
        local index, original = resolveSpreadUpvalue()
        if type(index) ~= "number" or type(original) ~= "function" then return end

        if enabled then
            if noSpreadWrapper == nil or noSpreadOriginal ~= original then
                noSpreadOriginal = original
                noSpreadWrapper = buildNoSpreadWrapper(original)
            end
            if noSpreadWrapper then
                pcall(setUpvalue, State.originalFireFunction, index, noSpreadWrapper)
            end
        else
            pcall(setUpvalue, State.originalFireFunction, index, original)
        end
    end

    local muzzleOriginal = {}

    local function restoreMuzzleDesc(desc)
        local original = muzzleOriginal[desc]
        if original ~= nil then
            muzzleOriginal[desc] = nil
            pcall(function() desc.Enabled = original end)
        end
    end

    local function restoreAllMuzzle()
        for desc in pairs(muzzleOriginal) do
            restoreMuzzleDesc(desc)
        end
        table.clear(muzzleOriginal)
    end

    local function isMuzzleEmitter(desc)
        if not desc:IsA("ParticleEmitter") and not desc:IsA("Beam") then
            return false
        end
        local name = desc.Name:lower()
        return name:find("muzzle") ~= nil
            or name:find("flash") ~= nil
            or name:find("fire") ~= nil
            or name:find("smoke") ~= nil
    end

    local function muteMuzzleDesc(desc)
        if not isMuzzleEmitter(desc) then return end
        if muzzleOriginal[desc] == nil then
            local ok, current = pcall(function() return desc.Enabled end)
            muzzleOriginal[desc] = ok and current or (not ok)
        end
        pcall(function() desc.Enabled = false end)
    end

    local function applyNoMuzzleFlash(enabled)
        State.NoMuzzleFlash = enabled

        if State._muzzleDescConn then
            State._muzzleDescConn:Disconnect()
            State._muzzleDescConn = nil
        end
        if State._muzzleCharConn then
            State._muzzleCharConn:Disconnect()
            State._muzzleCharConn = nil
        end

        restoreAllMuzzle()
        if not enabled then return end

        local function muteFlash(char)
            if not char or not State.NoMuzzleFlash then return end
            if State._muzzleDescConn then
                State._muzzleDescConn:Disconnect()
                State._muzzleDescConn = nil
            end
            for _, desc in ipairs(char:GetDescendants()) do muteMuzzleDesc(desc) end
            State._muzzleDescConn = char.DescendantAdded:Connect(function(desc)
                if not State.NoMuzzleFlash then return end
                muteMuzzleDesc(desc)
            end)
        end

        if LocalPlayer.Character then muteFlash(LocalPlayer.Character) end
        State._muzzleCharConn = LocalPlayer.CharacterAdded:Connect(function(char)
            task.wait(0.5)
            if not State.NoMuzzleFlash then return end
            muteFlash(char)
        end)
    end

    hookReload()
    hookReloadOnEquip()
    hookFireModeOnEquip()
    installEquipAnywhereHook()

    State.Connections.weaponCharConn = LocalPlayer.CharacterAdded:Connect(function()
        task.wait(1)
        hookReload()
        hookReloadOnEquip()
        hookFireModeOnEquip()
        if not State.equipAnywhereHooked then installEquipAnywhereHook() end
        if State.allFireModes and type(applyAllFireModes) == "function" then applyAllFireModes(true) end
    end)

    -- ------------------------------------------------------------------
    -- Vehicle combat. The game's render step gates UseItem dispatch on
    -- `not humanoid.Sitting` (Client.Classes.Characters), so while seated
    -- EquippedItem.OnUse never runs no matter what the input flags say.
    -- While seated with a firearm equipped (Equip in Vehicle toggle) we
    -- run the game's own paths ourselves:
    --   MouseButton1 -> mirror networkedItemUsage: UsingItem = true then
    --                   item:OnUse(char) — automatic guns keep firing while
    --                   UseItemInput stays true, semis fire once per press
    --   R            -> OnReload directly (the Sitting gate is already
    --                   stripped by stripReloadSitting on equip; the flip
    --                   here is a belt-and-suspenders fallback)
    -- ------------------------------------------------------------------
    local function applyVehicleCombat(enabled)
        if State.Connections.vehicleCombat then
            for _, conn in ipairs(State.Connections.vehicleCombat) do
                pcall(function() conn:Disconnect() end)
            end
            State.Connections.vehicleCombat = nil
        end
        if not enabled then return end

        local UIS = Services.UserInputService
        local conns = {}
        State.Connections.vehicleCombat = conns

        local function getVehicleFirearm()
            if not State.equipAnywhere then return nil, nil end
            local char = getPlayerChar()
            if not char or not char.Sitting or not char.EquippedItem then return nil, nil end
            -- EquippedItem can be a wrapper whose Type only exists on the
            -- inner item table; check both levels. FireConfig is a firearm-
            -- only field, so it's a valid fallback identifier.
            local item = char.EquippedItem
            local inner = unwrapItem(item)
            local it  = type(item)  == "table" and item  or nil
            local inr = type(inner) == "table" and inner or nil
            local t = (inr and inr.Type) or (it and it.Type)
            if t ~= "Firearm"
                and not ((inr and inr.FireConfig) or (it and it.FireConfig)) then
                return nil, nil
            end
            -- Return the wrapper, not the inner: stripReloadSitting installs
            -- its Sitting-flip on the wrapper chain, so dispatch must go
            -- through it.
            return char, item
        end

        -- Fire
        table.insert(conns, UIS.InputBegan:Connect(function(input, processed)
            if processed then return end
            if input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
            local char, item = getVehicleFirearm()
            if not char then return end

            char.UseItemInput = true
            if char.UsingItem then return end -- an OnUse loop is already running
            char.UsingItem = true
            task.spawn(function()
                pcall(function() item:OnUse(char) end)
                char.UsingItem = false
            end)
        end))
        table.insert(conns, UIS.InputEnded:Connect(function(input)
            if input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
            local char = getPlayerChar()
            if char then char.UseItemInput = false end
        end))

        -- Reload
        table.insert(conns, UIS.InputBegan:Connect(function(input, processed)
            if processed then return end
            if input.KeyCode ~= Enum.KeyCode.R then return end
            local char, item = getVehicleFirearm()
            if not char or type(item.OnReload) ~= "function" then return end
            stripReloadSitting(item)
            -- OnReload's third arg is the item data the game's caller passes
            -- in; source it from the item table when it exposes one.
            local itemData
            local inner = unwrapItem(item)
            for _, src in ipairs({ item, inner }) do
                if type(src) == "table" then
                    itemData = src.Data or src.ItemData or src.itemData
                    if itemData ~= nil then break end
                end
            end
            local wasSitting = char.Sitting
            char.Sitting = false
            pcall(item.OnReload, item, char, itemData)
            char.Sitting = wasSitting
        end))
    end

    Combat.hookReload         = hookReload
    Combat.applyAllFireModes  = applyAllFireModes
    Combat.applyNoSpread      = applyNoSpread
    Combat.applyNoMuzzleFlash = applyNoMuzzleFlash
    Combat.applyEquipAnywhere = applyEquipAnywhere
    Combat.restoreEquipAnywhere = restoreEquipAnywhere
    Combat.applyVehicleCombat = applyVehicleCombat
end

]=],
    ["modules/combat/melee.lua"] = [=[
--!optimize 2
--!nocheck

-- AR2 Melee modifications: backshot, zombie health and zombie farm.
--
-- Backshot: intercepts the "Melee Hit Register" network packet and rewrites
-- RayOrigin so the hit always registers from behind the target, making every
-- melee swing count as a backstab.
--
-- Zombie health: pins zombie health to a configured value (default 100) by
-- scanning Workspace.Zombies and continuously re-applying it every second so
-- the game cannot reset it back down.
--
-- Zombie farm: auto-swings the equipped melee at the nearest zombie in
-- range, yaw-facing it first (melee hit detection is a client-side
-- BulletCastLight raycast, so facing matters).

return function(Ctx)
    local Services    = Ctx.Services
    local Workspace   = Services.Workspace
    local LocalPlayer = Services.LocalPlayer
    local ReplicatedStorage = Services.ReplicatedStorage
    local RunService  = Services.RunService
    local State       = Ctx.State
    local globals     = Ctx.globals
    local Network     = Ctx.Network
    local V3          = Ctx.Math.V3
    local CFrame      = Ctx.Math.CFrame

    local Melee = {}
    Ctx.Melee = Melee

    local meleeState = {
        sendOriginal   = nil,
        sendHooked     = false,
        zombieConn     = nil,
        zombiePinConn  = nil,
        zombieHealth   = 100,
    }

    -- Value-object names scanned per zombie; hoisted so the pin loop does
    -- not allocate a fresh list on every call.
    local ZOMBIE_HEALTH_FIELDS = { "Health", "MaxHealth", "HP", "ZombieHealth", "ZombieHP" }

    -- ------------------------------------------------------------------
    -- Zombie health pinning
    -- ------------------------------------------------------------------
    local function setZombieHealth(instance, value)
        if not instance or not instance.Parent then return end

        -- Humanoid (some zombies might carry one)
        local humanoid = instance:FindFirstChildOfClass("Humanoid")
        if humanoid then
            pcall(function() humanoid.MaxHealth = value end)
            pcall(function() humanoid.Health = value end)
        end

        -- Value objects (Health, MaxHealth, HP, etc.)
        for _, name in ipairs(ZOMBIE_HEALTH_FIELDS) do
            local v = instance:FindFirstChild(name, true)
            if v and v:IsA("ValueBase") then
                pcall(function() v.Value = value end)
            end
        end

        -- Attributes
        local ok, attrs = pcall(function() return instance:GetAttributes() end)
        if ok and type(attrs) == "table" then
            for k, _ in pairs(attrs) do
                local kl = k:lower()
                if kl:find("health") or kl:find("hp") then
                    pcall(function() instance:SetAttribute(k, value) end)
                end
            end
        end
    end

    local function pinAllZombies(value)
        -- Zombies always live in Workspace.Zombies (AR2's own resource lookup
        -- is "Workspace.Zombies"), so scanning that folder covers every case
        -- without walking the entire map's descendants every tick.
        local zombies = Workspace:FindFirstChild("Zombies")
        if not zombies then return end
        -- Zombies are direct children of Workspace.Zombies, so one pass over
        -- direct children pins every zombie model instead of walking every
        -- nested part/mesh of every zombie every second.
        for _, d in ipairs(zombies:GetChildren()) do
            if d:IsA("Model") then
                setZombieHealth(d, value)
            end
        end
    end

    local function pinZombieHealth(enabled)
        if not enabled then
            if meleeState.zombieConn then
                meleeState.zombieConn:Disconnect()
                meleeState.zombieConn = nil
            end
            if meleeState.zombiePinConn then
                meleeState.zombiePinConn:Disconnect()
                meleeState.zombiePinConn = nil
            end
            return
        end

        pinAllZombies(meleeState.zombieHealth)

        -- Watch for new zombies. Prefer a Zombies-folder listener (cheap,
        -- pre-filtered); the workspace-wide listener only runs while the
        -- folder does not exist yet, purely to bootstrap it.
        if meleeState.zombieConn then
            meleeState.zombieConn:Disconnect()
            meleeState.zombieConn = nil
        end
        local zombies = Workspace:FindFirstChild("Zombies")
        if zombies then
            meleeState.zombieConn = zombies.DescendantAdded:Connect(function(d)
                if d:IsA("Model") then
                    task.defer(function()
                        setZombieHealth(d, meleeState.zombieHealth)
                    end)
                end
            end)
        else
            meleeState.zombieConn = Workspace.ChildAdded:Connect(function(child)
                if child.Name == "Zombies" then
                    task.defer(function()
                        if meleeState.zombieConn then
                            meleeState.zombieConn:Disconnect()
                        end
                        pinZombieHealth(true)
                    end)
                end
            end)
        end

        -- Continuous re-pin: the game resets zombie health, so re-apply once
        -- per second to keep it pinned at the target value.
        if meleeState.zombiePinConn then
            meleeState.zombiePinConn:Disconnect()
            meleeState.zombiePinConn = nil
        end
        local lastPin = 0
        meleeState.zombiePinConn = RunService.Heartbeat:Connect(function()
            local now = tick()
            if now - lastPin >= 1 then
                lastPin = now
                pinAllZombies(meleeState.zombieHealth)
            end
        end)
    end

    -- ------------------------------------------------------------------
    -- Melee backshot: hook Network.Send to rewrite "Melee Hit Register"
    -- ------------------------------------------------------------------
    -- Melee backshot layer: rewrites RayOrigin on "Melee Hit Register" packets
    -- so the hit registers from behind the target. Registered with the central
    -- Network.Send hook manager in core/network.lua so it stacks with the
    -- NoFallDamage and library layers instead of overwriting them.
    local function meleeSendLayer(prevSend, name, ...)
        local lname = type(name) == "string" and name:lower() or ""
        if lname:find("melee", 1, true) and lname:find("hit", 1, true) then
            -- Packet shape: WeaponId, AttackId, RayOrigin, RayDirection, Position
            local sendArgs = { ... }
            if #sendArgs >= 5 then
                local position = sendArgs[5]
                local rayDirection = sendArgs[4]
                if typeof(position) == "Vector3" then
                    -- Rework: rewrite RayOrigin behind the hit position so
                    -- the server registers the hit as coming from the
                    -- target's back. Distance is configurable via
                    -- globals.MeleeBackshotDist (default 8 studs).
                    local dist = type(globals.MeleeBackshotDist) == "number"
                        and globals.MeleeBackshotDist or 8
                    if typeof(rayDirection) == "Vector3" and rayDirection.Magnitude > 0 then
                        sendArgs[3] = position - rayDirection.Unit * dist
                    end
                end
            end
            -- NOTE: sendArgs (not the raw varargs) is forwarded so the
            -- RayOrigin rewrite above actually reaches the server.
            return prevSend(name, table.unpack(sendArgs))
        end
        return prevSend(name, ...)
    end

    local function hookMeleeSend(enabled)
        if not enabled then
            if meleeState.sendHooked then
                local network = Ctx.Network
                if network and type(network.RemoveSendLayer) == "function" then
                    network.RemoveSendLayer("melee")
                end
                meleeState.sendHooked = false
            end
            return
        end

        if meleeState.sendHooked then return end

        local network = Ctx.Network
        if not network or type(network.AddSendLayer) ~= "function" then
            warn("[peripheral.wtf] Melee backshot: Network hook manager unavailable")
            return
        end

        network.AddSendLayer("melee", meleeSendLayer)
        meleeState.sendHooked = true
        print("[peripheral.wtf] Melee backshot: registered Network.Send layer")
    end

    -- ------------------------------------------------------------------
    -- Zombie farm: auto-swing the equipped melee at the nearest zombie.
    -- AR2's melee hit detection is a client-side BulletCastLight raycast
    -- (see modules/world/wallbang.lua), so each swing yaw-faces the target
    -- first so the cast actually connects. Only swings while a non-firearm
    -- is equipped (firearms carry FireConfig; melee items don't), so
    -- leaving a gun equipped just does nothing instead of spraying ammo.
    -- ------------------------------------------------------------------
    local farmConn = nil
    local nextSwingAt = 0

    local function getPlayerClass()
        local ok, pc = pcall(function()
            return Ctx.Require(ReplicatedStorage.Client.Classes.Players).get()
        end)
        if ok and pc then return pc end
        return nil
    end

    local function useItemAction(state)
        local pc = getPlayerClass()
        if not pc or not pc.Character then return end
        local actions = pc.Character.Actions
        if actions and type(actions.UseItem) == "function" then
            pcall(actions.UseItem, pc.Character, state)
        end
    end

    local function equippedIsMelee()
        local pc = getPlayerClass()
        if not pc or not pc.Character then return false end
        local ok, item = pcall(function() return pc.Character.EquippedItem end)
        if not ok or type(item) ~= "table" then return false end
        local ok2, inner = pcall(function() return item.__item or item end)
        if not ok2 or type(inner) ~= "table" then return false end
        return inner.FireConfig == nil
    end

    local function stopFarm()
        if farmConn then
            farmConn:Disconnect()
            farmConn = nil
        end
        -- Do NOT clear meleeState.farmSwinging or fire End here. The current
        -- swing's 0.08s-delayed closure owns the Begin/End pairing: it checks
        -- farmSwinging at run time and fires End exactly once. Clearing it first
        -- (or firing End synchronously) would either make the delayed closure
        -- skip End and leave the melee action stuck in Begin state, or double-End.
    end

    local function startFarm()
        if farmConn then return end
        farmConn = RunService.Heartbeat:Connect(function()
            if not globals.ZombieFarm.Enabled then return end

            local now = tick()
            if now < nextSwingAt then return end

            local char = LocalPlayer.Character
            local hrp  = char and char:FindFirstChild("HumanoidRootPart")
            local hum  = char and char:FindFirstChildOfClass("Humanoid")
            if not hrp or not hum or hum.Health <= 0 or hum.SeatPart then return end
            if not equippedIsMelee() then return end

            local zombies = Workspace:FindFirstChild("Zombies")
            if not zombies then return end

            local pos   = hrp.Position
            local range = globals.ZombieFarm.Range or 9
            local best, bestDist = nil, range
            for _, z in ipairs(zombies:GetChildren()) do
                local root = z and z:FindFirstChild("HumanoidRootPart")
                if root then
                    local d = (root.Position - pos).Magnitude
                    if d <= bestDist then
                        bestDist = d
                        best = root
                    end
                end
            end
            if not best then return end

            -- Begin/End pulse, same cadence pattern as the semi-auto
            -- triggerbot.
            meleeState.farmSwinging = true
            useItemAction("Begin")
            nextSwingAt = now + math.max(0.2, globals.ZombieFarm.Interval or 0.6)
            task.delay(0.08, function()
                if meleeState.farmSwinging then
                    meleeState.farmSwinging = false
                    useItemAction("End")
                end
            end)
        end)
    end

    -- ------------------------------------------------------------------
    -- Public API
    -- ------------------------------------------------------------------
    function Melee.applyBackshot(enabled)
        hookMeleeSend(enabled)
        globals.MeleeBackshot = enabled and true or false
    end

    function Melee.applyZombieHealth(enabled, value)
        meleeState.zombieHealth = value or 100
        pinZombieHealth(enabled)
        globals.ZombieHealth = enabled and true or false
    end

    function Melee.applyZombieFarm(enabled, range, interval)
        if range then globals.ZombieFarm.Range = range end
        if interval then globals.ZombieFarm.Interval = interval end
        globals.ZombieFarm.Enabled = enabled and true or false
        if enabled then
            startFarm()   -- drives the Begin/End pulse against the nearest zombie
        else
            stopFarm()
        end
    end

    function Melee.cleanup()
        hookMeleeSend(false)
        pinZombieHealth(false)
        stopFarm()
    end

    -- Auto-enable from saved state
    if globals.MeleeBackshot then
        task.defer(function() Melee.applyBackshot(true) end)
    end
    if globals.ZombieHealth then
        task.defer(function() Melee.applyZombieHealth(true, meleeState.zombieHealth) end)
    end

    return Melee
end

]=],
    ["modules/combat/no_recoil.lua"] = [=[
--!optimize 2
--!nocheck

-- AR2 No Recoil controller.
--
-- Grounded in the decompiled AR2 client:
--   * ReplicatedStorage.Client.Abstracts.Cameras.Character
--       local function firearmRecoilProcess(player)
--     mutates a shared Pitch/Yaw offset table and returns a CFrame offset
--     that step() applies to the camera every frame.
--   * ReplicatedStorage.Client.Libraries.Bullets
--       local function getFireImpulse(...)
--     builds the random impulse object fed to Animator:RunAction("FireImpulse").
--
-- The camera path hooks the recoil processor itself with Real's
-- hookfunction: the wrapper replaces the processor's behavior for every
-- caller (including the Step closure's own upvalue reference), so there is
-- no mouse-counter-queue and nothing to race the render step. Full strength
-- never runs the recoil math at all; partial strength runs it and scales the
-- Pitch/Yaw delta by the remaining fraction.
--
-- Fallbacks when the processor cannot be located: RecoilData proxy on the
-- equipped item, then scaling the getFireImpulse values on Bullets.Fire.
--
-- The 1 s watchdog reasserts the hook if the game rewrites it, handles
-- respawns (the Character camera -- and with it the processor -- is
-- rebuilt), and retries while the game is still loading.

return function(Ctx)
    local Reflection = Ctx.Reflection
    if type(Reflection) ~= "table" then
        error("[peripheral.wtf] core/reflection.lua must load before no_recoil.lua")
    end

    local Services          = Ctx.Services
    local ReplicatedStorage = Services.ReplicatedStorage
    local State             = Ctx.State
    local Combat            = Ctx.Combat
    local getPlayerChar     = Ctx.Misc.getPlayerChar
    local readUpvalue       = Reflection.readUpvalue
    local functionName      = Reflection.functionName
    local getConstants      = Reflection.getConstants
    local constantText      = Reflection.constantText

    if type(hookfunction) ~= "function" or type(isfunctionhooked) ~= "function"
        or type(restorefunction) ~= "function" then
        error("[peripheral.wtf] no_recoil requires hookfunction/isfunctionhooked/restorefunction")
    end

    ------------------------------------------------------------------
    -- Constants
    ------------------------------------------------------------------

    local MAX_UPVALUES       = 96
    local FIRE_FALLBACK_SLOT = 9

    -- Recoil stats actually read by the game. The camera path consumes
    -- RaiseInfluence / ShiftCameraInfluence / KickUpCameraInfluence; the
    -- springs consume the Kick* forces. Keys are matched case-insensitively
    -- after an exact-case fast path.
    local RECOIL_STAT_KEYS = {
        raiseinfluence        = true,
        shiftcamerainfluence  = true,
        kickupcamerainfluence = true,
        kickupspeed           = true,
        kickupforce           = true,
        kickupbounce          = true,
        kickupguninfluence    = true,
        shiftforce            = true,
        raiseforce            = true,
        slideforce            = true,
        rollbias              = true,
    }

    -- The full-strength camera hook returns a shared identity CFrame instead
    -- of allocating a fresh one on every camera step (CFrame is immutable).
    local IDENTITY_CFRAME = CFrame.new()

    ------------------------------------------------------------------
    -- Closure-free raw accessors (pcall(fn, ...) allocates nothing)
    ------------------------------------------------------------------

    local function getCamerasRaw()
        return require(ReplicatedStorage.Client.Libraries.Cameras)
    end

    local function getCharacterCameraRaw(cameras)
        return cameras:GetCamera("Character")
    end

    local function getFireModuleRaw()
        return require(ReplicatedStorage.Client.Libraries.Bullets)
    end

    local function getRecoilDataRaw(inner)
        return inner.RecoilData
    end

    local function setRecoilDataRaw(inner, value)
        inner.RecoilData = value
    end

    local function getEquippedItemRaw(char)
        return char.EquippedItem
    end

    -- Forward declaration: the watchdog below calls this to reassert hooks.
    local applyNoRecoilInternal

    ------------------------------------------------------------------
    -- Character access
    ------------------------------------------------------------------

    local function getCharacter()
        if type(getPlayerChar) == "function" then
            local ok, char = pcall(getPlayerChar)
            if ok and char then return char end
        end
        return Services.LocalPlayer and Services.LocalPlayer.Character or nil
    end

    ------------------------------------------------------------------
    -- Rotation table keys. The firearmRecoilProcess upvalue is a shared
    -- Pitch/Yaw table; its key names may be renamed by the obfuscator, so
    -- resolve them once per table identity and re-resolve only when the
    -- game swaps the table out.
    ------------------------------------------------------------------

    local rotDataCached
    local pitchKeyCached
    local yawKeyCached

    local function invalidateRotationKeys()
        rotDataCached  = nil
        pitchKeyCached = nil
        yawKeyCached   = nil
    end

    local function scanRotationKey(data, needle)
        for key, value in next, data do
            if type(value) == "number" and type(key) == "string"
                and key:lower():find(needle, 1, true) then
                return key
            end
        end
        return nil
    end

    local function resolveRotationKey(data, canonical, stateHint, needle)
        if type(data[canonical]) == "number" then return canonical end
        if type(stateHint) == "string" and type(data[stateHint]) == "number" then
            return stateHint
        end
        return scanRotationKey(data, needle)
    end

    local function ensureRotationKeys(data)
        if data == rotDataCached and pitchKeyCached
            and type(data[pitchKeyCached]) == "number" then
            return pitchKeyCached, yawKeyCached
        end

        rotDataCached = data
        if type(data) ~= "table" then
            pitchKeyCached, yawKeyCached = nil, nil
            return nil, nil
        end

        pitchKeyCached = resolveRotationKey(data, "Pitch", State.cameraPitchKey, "pitch")
        yawKeyCached   = resolveRotationKey(data, "Yaw",   State.cameraYawKey,   "yaw")

        State.cameraPitchKey = pitchKeyCached
        State.cameraYawKey   = yawKeyCached
        return pitchKeyCached, yawKeyCached
    end

    ------------------------------------------------------------------
    -- Camera processor discovery (cold path)
    ------------------------------------------------------------------

    local function isRotationField(key)
        if type(key) ~= "string" then return false end
        local lower = key:lower()
        return lower:find("pitch", 1, true) ~= nil
            or lower:find("yaw", 1, true) ~= nil
    end

    local function hasRotationFields(value)
        if type(value) ~= "table" then return false end
        for key, item in next, value do
            if type(item) == "number" and isRotationField(key) then
                return true
            end
        end
        return false
    end

    local function findRotationData(fn)
        if type(fn) ~= "function" then return nil end
        for i = 1, 24 do
            local value, name = readUpvalue(fn, i)
            if value == nil and name == nil then break end
            if hasRotationFields(value) then return value end
        end
        return nil
    end

    -- The live upvalue may be the processor itself or a thin forwarder
    -- holding it in its first slot; follow function chains a few levels.
    local function unwrapProcessor(fn)
        local current = fn
        for _ = 1, 8 do
            if hasRotationFields(findRotationData(current)) then return current end
            local first = readUpvalue(current, 1)
            if type(first) ~= "function" then return current end
            current = first
        end
        return current
    end

    local function processorScore(fn)
        local constants = getConstants(fn)
        if type(constants) ~= "table" then return 0 end
        local score = 0
        for _, constant in ipairs(constants) do
            if type(constant) == "string" then
                local lower = constant:lower()
                if lower:find("firearmrecoil", 1, true)
                    or lower:find("recoil", 1, true) then
                    score += 4
                elseif lower:find("kickup", 1, true)
                    or lower:find("impulse", 1, true)
                    or lower:find("kick", 1, true)
                    or lower:find("shake", 1, true) then
                    score += 2
                elseif lower:find("pitch", 1, true)
                    or lower:find("yaw", 1, true) then
                    score += 1
                end
            end
        end
        return score
    end

    local function uniqueBest(list)
        local best, bestScore, ties
        for _, candidate in ipairs(list) do
            if not best or candidate.score > bestScore then
                best, bestScore, ties = candidate, candidate.score, 1
            elseif candidate.score == bestScore then
                ties += 1
            end
        end
        if best and ties == 1 then return best end
        return nil
    end

    local function resolveLiveCamera()
        local ok, Cameras = pcall(getCamerasRaw)
        if not ok or type(Cameras) ~= "table" then return nil, nil end
        local ok2, camera = pcall(getCharacterCameraRaw, Cameras)
        if not ok2 or type(camera) ~= "table" or type(camera.Step) ~= "function" then
            return nil, nil
        end
        return camera, camera.Step
    end

    local function findCameraRecoil()
        local camera, step = resolveLiveCamera()
        if not step then return nil end

        local candidates = {}
        for i = 1, MAX_UPVALUES do
            local value, name = readUpvalue(step, i)
            if value == nil and name == nil then break end
            if type(value) == "function" then
                -- Already hooked: reuse the cached original instead of
                -- re-discovering the same processor.
                if value == State.cameraProcessorHooked then
                    return step, i, value, camera
                end

                local real     = unwrapProcessor(value)
                local metaName = functionName(real) or functionName(value)
                local upName   = type(name) == "string" and name:lower() or ""
                candidates[#candidates + 1] = {
                    index    = i,
                    real     = real,
                    upName   = upName,
                    fnName   = type(metaName) == "string" and metaName:lower() or "",
                    rotation = findRotationData(real),
                    score    = processorScore(real),
                }
            end
        end

        local chosen
        -- 1. Exact AR2 processor name.
        for _, candidate in ipairs(candidates) do
            if candidate.rotation
                and (candidate.fnName == "firearmrecoilprocess"
                    or candidate.upName == "firearmrecoilprocess") then
                chosen = candidate
                break
            end
        end
        -- 2. Renamed variants (firearmRecoilProcess2 etc.).
        if not chosen then
            for _, candidate in ipairs(candidates) do
                if candidate.rotation
                    and (candidate.fnName:find("firearmrecoil", 1, true)
                        or candidate.upName:find("firearmrecoil", 1, true)) then
                    chosen = candidate
                    break
                end
            end
        end
        -- 3. Any uniquely recoil-named function holding Pitch/Yaw state.
        if not chosen then
            local list = {}
            for _, candidate in ipairs(candidates) do
                if candidate.rotation
                    and (candidate.fnName:find("recoil", 1, true)
                        or candidate.upName:find("recoil", 1, true)) then
                    list[#list + 1] = candidate
                end
            end
            chosen = (#list == 1) and list[1] or uniqueBest(list)
        end
        -- 4. Stripped names: constants + Pitch/Yaw state, unique winner only.
        if not chosen then
            local list = {}
            for _, candidate in ipairs(candidates) do
                if candidate.rotation and candidate.score > 0 then
                    list[#list + 1] = candidate
                end
            end
            chosen = uniqueBest(list)
        end

        if chosen then
            State.cameraRecoilName = chosen.fnName ~= "" and chosen.fnName or chosen.upName
            return step, chosen.index, chosen.real, camera
        end
        return nil
    end

    ------------------------------------------------------------------
    -- Camera path: hookfunction the recoil processor itself
    ------------------------------------------------------------------

    local function clearCameraCache()
        State.cameraStep             = nil
        State.cameraRecoilUpvalIndex = nil
        State.originalCameraRecoil   = nil
        State.cameraRotationData     = nil
        State.cameraPitchKey         = nil
        State.cameraYawKey           = nil
        State.cameraProcessorHooked  = nil
        State.cameraRecoilOriginal   = nil
        invalidateRotationKeys()
    end

    local function cachedCameraValid()
        return type(State.cameraStep) == "function"
            and type(State.cameraRecoilUpvalIndex) == "number"
            and type(State.cameraProcessorHooked) == "function"
    end

    local function restoreCameraHook()
        local processor = State.cameraProcessorHooked
        State.cameraProcessorHooked = nil
        State.cameraRecoilOriginal  = nil
        if type(processor) ~= "function" then return true end
        if not isfunctionhooked(processor) then return true end
        return pcall(restorefunction, processor)
    end

    local function applyCameraNoRecoil(percent)
        if percent <= 0 then
            restoreCameraHook()
            return true
        end

        local liveCamera, liveStep = resolveLiveCamera()
        if liveCamera then State.cameraInstance = liveCamera end

        local step  = State.cameraStep
        local index = State.cameraRecoilUpvalIndex
        -- hookfunction patches the function object, not the upvalue slot,
        -- so the slot still names the processor -- re-reading it picks up a
        -- swap the game made under the same Step.
        local processor = (type(step) == "function" and type(index) == "number")
            and readUpvalue(step, index) or nil

        -- Camera rebuilt, or the slot no longer holds a function: rediscover.
        if type(processor) ~= "function" or (liveStep and step ~= liveStep) then
            restoreCameraHook()
            local foundStep, foundIndex, foundOriginal, foundCamera = findCameraRecoil()
            if not foundStep then
                clearCameraCache()
                return false
            end
            step, index, processor = foundStep, foundIndex, foundOriginal
            if foundCamera then State.cameraInstance = foundCamera end
            State.cameraStep             = step
            State.cameraRecoilUpvalIndex = index
            State.originalCameraRecoil   = processor
        end

        if type(processor) ~= "function" then return false end

        -- Already hooked this exact processor object.
        if State.cameraProcessorHooked == processor and isfunctionhooked(processor) then
            return true
        end

        local rot = findRotationData(processor)
        if type(rot) ~= "table" then return false end
        local pitchKey, yawKey = ensureRotationKeys(rot)
        if not pitchKey or not yawKey then return false end

        -- Install the hook on the processor object. The wrapper closes over
        -- `original` (the callable copy hookfunction returns) so it can run
        -- the real recoil math and scale its delta for partial strength;
        -- at full strength the math never runs at all.
        restoreCameraHook()
        local original
        local ok = pcall(function()
            original = hookfunction(processor, function(...)
                local keep = 1 - (State.noRecoilStrength or 0)
                if keep <= 0 then
                    return IDENTITY_CFRAME
                end
                local basePitch = rot[pitchKey]
                local baseYaw   = rot[yawKey]
                local result = original(...)
                if type(basePitch) == "number" and type(baseYaw) == "number" then
                    local newPitch = rot[pitchKey]
                    local newYaw   = rot[yawKey]
                    if type(newPitch) == "number" then
                        rot[pitchKey] = basePitch + (newPitch - basePitch) * keep
                    end
                    if type(newYaw) == "number" then
                        rot[yawKey] = baseYaw + (newYaw - baseYaw) * keep
                    end
                end
                return result
            end)
        end)
        if not ok or type(original) ~= "function" then return false end
        if not isfunctionhooked(processor) then return false end

        State.cameraProcessorHooked = processor
        State.cameraRecoilOriginal  = original
        State.cameraRotationData    = rot
        State.cameraPitchKey        = pitchKey
        State.cameraYawKey          = yawKey
        return true
    end

    ------------------------------------------------------------------
    -- Fire impulse path: scale the values returned by the getFireImpulse
    -- upvalue on Bullets.Fire (numbers, Vector2/3, nested tables).
    ------------------------------------------------------------------

    local fireWrapper
    local fireWrapperStrength

    local function getFireFunction()
        local fn = State.originalFireFunction or State.originalFire
        if type(fn) == "function" then return fn end
        local ok, Bullets = pcall(getFireModuleRaw)
        if ok and type(Bullets) == "table" and type(Bullets.Fire) == "function" then
            State.originalFireFunction = Bullets.Fire
            return Bullets.Fire
        end
        return nil
    end

    local function resolveRecoilUpvalue(fn)
        if type(fn) ~= "function" then return nil end

        local cachedIndex    = tonumber(State.recoilUpvalIndex)
        local cachedOriginal = State.originalRecoilUpval
        if cachedIndex and type(cachedOriginal) == "function" then
            local current = readUpvalue(fn, cachedIndex)
            if current == cachedOriginal or (fireWrapper and current == fireWrapper) then
                return cachedIndex, cachedOriginal, State.recoilUpvalName
            end
        end

        local best, bestScore, ties
        local fallbackValue, fallbackName
        for i = 1, MAX_UPVALUES do
            local value, name = readUpvalue(fn, i)
            if value == nil and name == nil then break end
            if i == FIRE_FALLBACK_SLOT then
                fallbackValue, fallbackName = value, name
            end

            if type(value) == "function" then
                local meta      = functionName(value)
                local metaLower = type(meta) == "string" and meta:lower() or ""
                local upLower   = type(name) == "string" and name:lower() or ""
                local combined  = metaLower .. " " .. upLower
                local constText = constantText(value)

                local score = 0
                if combined:find("fireimpulse", 1, true) then score += 10 end
                if combined:find("recoil", 1, true)      then score += 8 end
                if combined:find("kick", 1, true)        then score += 2 end
                if constText:find("fireimpulse", 1, true) then score += 4 end
                if constText:find("recoil", 1, true)      then score += 3 end
                if constText:find("impulse", 1, true)     then score += 2 end
                if constText:find("kick", 1, true)        then score += 1 end

                if score > 0 then
                    if not best or score > bestScore then
                        best = { index = i, value = value, name = name or meta, score = score }
                        bestScore, ties = score, 1
                    elseif score == bestScore then
                        ties += 1
                    end
                end
            end
        end

        local chosen
        if best and (ties == 1 or best.score >= 10) then
            chosen = best
        elseif type(fallbackValue) == "function" then
            -- Current AR2 Fire layout when the executor strips names and
            -- constants: getFireImpulse lives in slot 9.
            chosen = {
                index = FIRE_FALLBACK_SLOT,
                value = fallbackValue,
                name  = fallbackName,
                score = 0,
            }
        end
        if not chosen then return nil end

        State.recoilUpvalIndex    = chosen.index
        State.originalRecoilUpval = chosen.value
        State.recoilUpvalName     = chosen.name
        return chosen.index, chosen.value, chosen.name
    end

    local function scaleImpulseValue(value, keep, depth, seen)
        if type(value) == "number" then return value * keep end
        local kind = typeof(value)
        if kind == "Vector2" or kind == "Vector3" then return value * keep end
        if kind == "table" and depth < 4 and not seen[value] then
            seen[value] = true
            local copy = {}
            for key, item in next, value do
                copy[key] = scaleImpulseValue(item, keep, depth + 1, seen)
            end
            local mt = getmetatable(value)
            if mt then setmetatable(copy, mt) end
            return copy
        end
        return value
    end

    local function buildFireWrapper(original)
        if type(original) ~= "function" then return nil end
        local keep = math.clamp(1 - (State.noRecoilStrength or 0), 0, 1)
        if keep >= 1 then return nil end

        return function(...)
            -- Always scale from the ORIGINAL impulse function, so strength
            -- changes rebuild instead of compounding.
            local result = table.pack(original(...))
            local seen = {}
            for i = 1, result.n do
                result[i] = scaleImpulseValue(result[i], keep, 0, seen)
            end
            return table.unpack(result, 1, result.n)
        end
    end

    local function applyFireNoRecoil(percent)
        local fn = getFireFunction()
        if not fn then return false end
        local index, original = resolveRecoilUpvalue(fn)
        if type(index) ~= "number" or type(original) ~= "function" then return false end

        if percent <= 0 then
            local restored = true
            if type(fireWrapper) == "function" and readUpvalue(fn, index) == fireWrapper then
                restored = Reflection.setUpvalue(fn, index, original)
                    and readUpvalue(fn, index) == original
            end
            fireWrapper         = nil
            fireWrapperStrength = nil
            return restored
        end

        local strength = State.noRecoilStrength or 0
        if type(fireWrapper) == "function" and fireWrapperStrength == strength
            and readUpvalue(fn, index) == fireWrapper then
            return true
        end

        local wrapper = buildFireWrapper(original)
        if not wrapper then return false end
        if Reflection.setUpvalue(fn, index, wrapper) and readUpvalue(fn, index) == wrapper then
            fireWrapper         = wrapper
            fireWrapperStrength = strength
            State.noRecoilFireSlot = index
            return true
        end
        return false
    end

    ------------------------------------------------------------------
    -- RecoilData path: proxy the equipped item's RecoilData table so
    -- reads of recoil stats come out scaled while everything else passes
    -- through untouched.
    ------------------------------------------------------------------

    local function getRecoilDataHooks()
        local hooks = State.recoilDataHooks
        if type(hooks) ~= "table" then
            hooks = setmetatable({}, { __mode = "k" })
            State.recoilDataHooks = hooks
        end
        return hooks
    end

    local function restoreRecoilData()
        local hooks = State.recoilDataHooks
        if type(hooks) ~= "table" then return end
        for inner, info in pairs(hooks) do
            local ok, current = pcall(getRecoilDataRaw, inner)
            if ok and current == info.proxy then
                pcall(setRecoilDataRaw, inner, info.original)
            end
        end
        table.clear(hooks)
    end

    local function getEquippedInner()
        local char = getCharacter()
        if not char then return nil end
        local ok, item = pcall(getEquippedItemRaw, char)
        if not ok or item == nil then return nil end

        if type(item) == "table" then
            local okInner, inner = pcall(rawget, item, "__item")
            if okInner and type(inner) == "table" then return inner end
            return item
        end
        return item
    end

    local function makeRecoilProxy(current, keep)
        return setmetatable({}, {
            __index = function(_, key)
                local value = current[key]
                if type(value) == "number" and type(key) == "string"
                    and (RECOIL_STAT_KEYS[key] or RECOIL_STAT_KEYS[key:lower()]) then
                    return value * keep
                end
                return value
            end,
            __newindex = function(_, key, value)
                current[key] = value
            end,
        })
    end

    local function applyRecoilData(percent)
        if percent <= 0 then
            restoreRecoilData()
            return true
        end

        local inner = getEquippedInner()
        if not inner then return false end

        local ok, current = pcall(getRecoilDataRaw, inner)
        if not ok or type(current) ~= "table" then return false end

        local hooks    = getRecoilDataHooks()
        local strength = State.noRecoilStrength or 0
        local existing = hooks[inner]
        if existing then
            if current == existing.proxy then
                if existing.strength == strength then return true end
                pcall(setRecoilDataRaw, inner, existing.original)
                current = existing.original
            end
            -- If the game replaced RecoilData while the proxy was live,
            -- wrap the new table instead of reviving the stale one.
            hooks[inner] = nil
        end
        if type(current) ~= "table" then return false end

        if type(setreadonly) == "function" then
            pcall(setreadonly, current, false)
            pcall(setreadonly, inner, false)
        end

        local keep  = math.clamp(1 - strength, 0, 1)
        local proxy = makeRecoilProxy(current, keep)

        local assigned = pcall(setRecoilDataRaw, inner, proxy)
        if not assigned then return false end
        local readOk, check = pcall(getRecoilDataRaw, inner)
        if not readOk or check ~= proxy then return false end

        hooks[inner] = {
            proxy    = proxy,
            original = current,
            strength = strength,
        }
        return true
    end

    ------------------------------------------------------------------
    -- Watchdog: 1 s loop, cheap identity checks when healthy, full
    -- relookup only when a hook is gone, the camera was rebuilt, or a
    -- respawn marked the cache dirty.
    ------------------------------------------------------------------

    local watchdogToken = nil
    local respawnConn   = nil

    local function hookIntact()
        local mode = State.noRecoilMode
        if mode == "camera" then
            if not cachedCameraValid() then return false end
            if not isfunctionhooked(State.cameraProcessorHooked) then return false end
            -- The game can swap the processor under the same Step; the slot
            -- still names it, so compare against the hooked object.
            local current = readUpvalue(State.cameraStep, State.cameraRecoilUpvalIndex)
            return current == State.cameraProcessorHooked
        elseif mode == "recoildata" then
            local hooks = State.recoilDataHooks
            if type(hooks) ~= "table" then return false end
            for inner, info in pairs(hooks) do
                local ok, current = pcall(getRecoilDataRaw, inner)
                if ok and current == info.proxy then return true end
            end
            return false
        elseif mode == "fire" then
            local fn = getFireFunction()
            if type(fn) ~= "function" or type(fireWrapper) ~= "function"
                or type(State.recoilUpvalIndex) ~= "number" then
                return false
            end
            return readUpvalue(fn, State.recoilUpvalIndex) == fireWrapper
        end
        return false
    end

    local function watchdogTick()
        local strength = State.noRecoilStrength or 0
        if strength <= 0 then return end

        local mode = State.noRecoilMode
        if mode == "none" or mode == "off" or mode == nil then
            -- No path resolved yet (game still loading): retry the lookup.
            applyNoRecoilInternal(strength * 100)
            return
        end

        if not hookIntact() then
            applyNoRecoilInternal(strength * 100)
            return
        end

        if mode == "camera" then
            -- Respawn rebuilds the Character camera; the stale hook stays
            -- "intact" on the old processor, so compare against the live one.
            local _, liveStep = resolveLiveCamera()
            if State.noRecoilRespawnDirty
                or (liveStep and liveStep ~= State.cameraStep) then
                State.noRecoilRespawnDirty = false
                applyNoRecoilInternal(strength * 100)
            end
        end
    end

    local function ensureRespawnWatch()
        if respawnConn then return end
        local player = Services.LocalPlayer
        if type(player) ~= "table" then return end
        local sig = player.CharacterAdded
        if sig and type(sig.Connect) == "function" then
            local ok, conn = pcall(sig.Connect, sig, function()
                State.noRecoilRespawnDirty = true
            end)
            if ok and conn then respawnConn = conn end
        end
    end

    local function startWatchdog()
        if State.noRecoilWatchdog and watchdogToken ~= nil then return end
        local token = {}
        watchdogToken = token
        State.noRecoilWatchdog = true
        ensureRespawnWatch()

        task.spawn(function()
            while State.noRecoilWatchdog and watchdogToken == token do
                task.wait(1)
                if not State.noRecoilWatchdog or watchdogToken ~= token then break end
                local ok, err = pcall(watchdogTick)
                if not ok then
                    warn("[peripheral.wtf] No Recoil watchdog: " .. tostring(err))
                end
            end
            if watchdogToken == token then
                watchdogToken = nil
            end
        end)
    end

    local function stopWatchdog()
        State.noRecoilWatchdog = false
        watchdogToken = nil
    end

    ------------------------------------------------------------------
    -- Public API
    ------------------------------------------------------------------

    function applyNoRecoilInternal(percent)
        if percent <= 0 then
            restoreRecoilData()
            applyFireNoRecoil(0)
            applyCameraNoRecoil(0)
            State.noRecoilMode = "off"
            return true
        end

        if applyCameraNoRecoil(percent) then
            restoreRecoilData()
            applyFireNoRecoil(0)
            State.noRecoilMode = "camera"
            return true
        end

        restoreCameraHook()
        if applyRecoilData(percent) then
            applyFireNoRecoil(0)
            State.noRecoilMode = "recoildata"
            return true
        end

        restoreRecoilData()
        if applyFireNoRecoil(percent) then
            State.noRecoilMode = "fire"
            return true
        end

        State.noRecoilMode = "none"
        return false
    end

    -- value: 0-100 (0 = stock recoil, 50 = half recoil, 100 = none).
    local function applyNoRecoil(value)
        local percent = tonumber(value)
        if percent == nil then
            percent = value and 100 or 0
        end
        percent = math.clamp(percent, 0, 100)

        local previousMode     = State.noRecoilMode
        State.noRecoilStrength = percent / 100
        if percent > 0 then
            startWatchdog()
        else
            stopWatchdog()
        end

        local ok = applyNoRecoilInternal(percent)

        if percent <= 0 then
            State.noRecoilMode   = "off"
            State.noRecoilWarned = false
            return ok
        end

        if ok then
            State.noRecoilWarned = false
        elseif not State.noRecoilWarned then
            State.noRecoilWarned = true
            warn("[peripheral.wtf] No Recoil: could not locate an AR2 recoil path")
        end

        if State.noRecoilMode ~= previousMode then
            if State.noRecoilMode == "camera" then
                print(string.format(
                    "[peripheral.wtf] No Recoil: camera path (%s uv%s)",
                    tostring(State.cameraRecoilName or "firearmRecoilProcess"),
                    tostring(State.cameraRecoilUpvalIndex)
                ))
            elseif State.noRecoilMode == "recoildata" then
                print("[peripheral.wtf] No Recoil: RecoilData path")
            elseif State.noRecoilMode == "fire" then
                print("[peripheral.wtf] No Recoil: Fire impulse path")
            end
        end
        return ok
    end

    local function getNoRecoilStatus()
        local mode    = State.noRecoilMode or "off"
        local applied = false

        if mode == "camera" then
            applied = cachedCameraValid()
                and isfunctionhooked(State.cameraProcessorHooked)
                and readUpvalue(State.cameraStep, State.cameraRecoilUpvalIndex)
                    == State.cameraProcessorHooked
        elseif mode == "recoildata" then
            local hooks = State.recoilDataHooks
            if type(hooks) == "table" then
                for inner, info in pairs(hooks) do
                    local ok, current = pcall(getRecoilDataRaw, inner)
                    if ok and current == info.proxy then
                        applied = true
                        break
                    end
                end
            end
        elseif mode == "fire" then
            local fn = getFireFunction()
            applied = type(fn) == "function"
                and type(fireWrapper) == "function"
                and type(State.recoilUpvalIndex) == "number"
                and readUpvalue(fn, State.recoilUpvalIndex) == fireWrapper
        end

        return {
            strength      = math.floor((State.noRecoilStrength or 0) * 100 + 0.5),
            mode          = mode,
            processor     = State.cameraRecoilName,
            processorSlot = State.cameraRecoilUpvalIndex,
            rotation      = State.cameraRotationData ~= nil,
            hooked        = type(State.cameraProcessorHooked) == "function"
                and isfunctionhooked(State.cameraProcessorHooked),
            applied       = applied,
            fireSlot      = State.recoilUpvalIndex,
            watchdog      = State.noRecoilWatchdog == true,
        }
    end

    local function cleanupNoRecoil()
        stopWatchdog()
        if respawnConn then
            pcall(respawnConn.Disconnect, respawnConn)
            respawnConn = nil
        end
        State.noRecoilRespawnDirty = false
        State.noRecoilStrength = 0
        applyNoRecoilInternal(0)
        State.noRecoilWarned = false
        State.noRecoilMode   = "off"
    end

    Combat.applyNoRecoil     = applyNoRecoil
    Combat.getNoRecoilStatus = getNoRecoilStatus
    Combat.cleanupNoRecoil   = cleanupNoRecoil
end

]=],
    ["modules/combat/aimbot.lua"] = [=[
--!optimize 2
--!nocheck

return function(Ctx)
    local Services         = Ctx.Services
    local ReplicatedStorage = Services.ReplicatedStorage
    local LocalPlayer      = Services.LocalPlayer
    local clamp            = Ctx.Math.clamp
    local huge             = Ctx.Math.huge
    local V2               = Ctx.Math.V2
    local V3               = Ctx.Math.V3
    local mabs             = Ctx.Math.mabs
    local msqrt            = Ctx.Math.msqrt
    local Constants        = Ctx.Constants
    local State            = Ctx.State
    local globals          = Ctx.globals
    local WorldToScreen    = Ctx.Utils.WorldToScreen
    local IsTeammate       = Ctx.ESP.IsTeammate
    local IsVisible        = Ctx.ESP.IsVisible
    local FetchPlayerClass = Ctx.Misc.FetchPlayerClass
    local getPlayerChar    = Ctx.Misc.getPlayerChar
    local Combat           = Ctx.Combat

    local _resolveTargetRP = RaycastParams.new()
    local _rf              = Enum.RaycastFilterType
    -- Exclude is the newer API name; Blacklist exists on every client version.
    _resolveTargetRP.FilterType = _rf.Blacklist or _rf.Exclude

    local _resolveFilter = { false, false }
    local ABS_GRAV = mabs(Constants.projectile_grav)

    -- Per-player target-part cache keyed by aim priority. Avoids FindFirstChild
    -- on every player every frame; invalidated when the part is no longer parented.
    local _aimPartCache = setmetatable({}, { __mode = "k" })
    -- math.rad(0.2) is a pure constant: compute once, not per mouse move.
    local RAD_PER_PX = math.rad(0.2)
    -- Shared immutable zero vector (Vector3 is a value type).
    local ZERO = V3(0, 0, 0)

    -- Hoisted, closure-free accessors: these run per frame while aiming, so
    -- pcall never wraps a freshly built closure. Sensitivity/zoom/ADS speed
    -- change at human timescales and are cached with a short TTL; the zoom
    -- and aim-speed caches are keyed to the zooming state so ADS transitions
    -- always read fresh.
    local function readSensitivityRaw()
        return UserSettings().GameSettings.MouseSensitivity
    end

    local cachedSensitivity
    local sensitivityReadAt = 0

    local function getMouseSensitivity()
        local now = tick()
        if cachedSensitivity and now - sensitivityReadAt < 1 then
            return cachedSensitivity
        end
        local ok, value = pcall(readSensitivityRaw)
        if ok and type(value) == "number" and value > 0 then
            cachedSensitivity = value
        else
            cachedSensitivity = nil
        end
        sensitivityReadAt = now
        return cachedSensitivity
    end

    local function getCurrentChar()
        local pc = State.PlayerClass
        if pc and pc.Character then return pc.Character end
        if type(getPlayerChar) == "function" then
            local ok, char = pcall(getPlayerChar)
            if ok then return char end
        end
        return nil
    end

    local function getCharCameraRaw(cameras)
        return cameras:GetCamera("Character")
    end

    local function getCameraInstance()
        local cam = State.cameraInstance
        if cam and cam.Instance then return cam.Instance end
        local ok, Cameras = pcall(require, ReplicatedStorage.Client.Libraries.Cameras)
        if ok and Cameras then
            local ok2, charCam = pcall(getCharCameraRaw, Cameras)
            if ok2 and charCam and charCam.Instance then
                State.cameraInstance = charCam
                return charCam.Instance
            end
        end
        return Services.Camera
    end

    local function readFOVRaw(camera)
        return camera.FieldOfView
    end

    local cachedZoom = 1
    local zoomReadAt = 0

    local function getZoomMultiplier()
        local char = getCurrentChar()
        if not char or not char.Zooming then return 1 end
        local now = tick()
        if now - zoomReadAt < 0.25 then return cachedZoom end
        zoomReadAt = now

        local camera = getCameraInstance()
        if not camera then
            cachedZoom = 1
            return 1
        end
        local ok, fov = pcall(readFOVRaw, camera)
        if ok and type(fov) == "number" then
            cachedZoom = math.clamp(math.tan(math.rad(fov)) / 2.7474774194546216, 0.2, 1)
        else
            cachedZoom = 1
        end
        return cachedZoom
    end

    local keybindsModule
    local cachedAimSpeed = 1
    local aimSpeedReadAt = 0

    local function readAimBindRaw()
        return keybindsModule:GetBind("Aim Down Sights")
    end

    local function getAimSpeedFraction()
        local char = getCurrentChar()
        if not char or not char.Zooming then return 1 end
        local now = tick()
        if now - aimSpeedReadAt < 0.25 then return cachedAimSpeed end
        aimSpeedReadAt = now

        if keybindsModule == nil then
            local ok, mod = pcall(require, ReplicatedStorage.Client.Configs.Keybinds)
            keybindsModule = (ok and mod) or false
        end
        if not keybindsModule then
            cachedAimSpeed = 1
            return 1
        end

        local ok, bind = pcall(readAimBindRaw)
        local speed = 1
        if ok and type(bind) == "table" then
            local setting = bind["First Person Aim Speed"]
            local value = type(setting) == "table" and setting.Value or setting
            if type(value) == "number" and value > 0 then
                speed = math.clamp(value / 100, 0.05, 1)
            end
        end
        cachedAimSpeed = speed
        return speed
    end

    -- AR2 rotates the camera by 0.2 degrees per mouse pixel scaled by the
    -- user's sensitivity, aimed zoom and ADS aim speed. Convert an angular
    -- delta into the raw mousemoverel value that produces it (same formula
    -- ARS.RED's working aimbot uses).
    local function mouseMoveRad(x, y)
        if type(mousemoverel) ~= "function" then return false end
        local sensitivity = getMouseSensitivity()
        if not sensitivity then
            -- Some environments deny the UserSettings read; aim with unit
            -- sensitivity rather than silently never moving the mouse.
            sensitivity = 1
        end
        local zoom      = getZoomMultiplier()
        local aimSpeed  = getAimSpeedFraction()
        local fracX     = (x / RAD_PER_PX) / zoom / aimSpeed
        local fracY     = (y / RAD_PER_PX) / zoom / aimSpeed
        pcall(mousemoverel, -fracX / sensitivity, -fracY / sensitivity)
        return true
    end

    local function ResolveTargetPart(data, origin)
        if not data.Character then return data.Head end

        local priority = globals.Aimbot.Priority
        local preferred = priority and priority[1]

        -- Cache resolved part per (data, priority) to avoid FindFirstChild every frame.
        local cache = _aimPartCache[data]
        if not cache then
            cache = {}
            _aimPartCache[data] = cache
        end
        local cachedKey = preferred or "Head"
        local cached = cache[cachedKey]
        if cached and cached.Parent then return cached end

        if preferred == "Head" and data.Head then
            cache[cachedKey] = data.Head
            return data.Head
        end
        if preferred == "HumanoidRootPart" and data.Root then
            cache[cachedKey] = data.Root
            return data.Root
        end
        if type(preferred) == "string" then
            local chosen = data.Character:FindFirstChild(preferred)
            if chosen and chosen:IsA("BasePart") then
                cache[cachedKey] = chosen
                return chosen
            end
        end

        origin = origin or Services.Camera.CFrame.Position
        local rp = _resolveTargetRP
        _resolveFilter[1] = LocalPlayer.Character
        _resolveFilter[2] = data.Character
        rp.FilterDescendantsInstances = _resolveFilter

        local best, bestD = nil, -huge
        for _, name in ipairs(State.CharacterTargets) do
            local part = data.Character:FindFirstChild(name)
            if part and part:IsA("BasePart") then
                local hit = workspace:Raycast(origin, part.Position - origin, rp)
                if not hit then
                    cache[cachedKey] = part
                    return part
                end
                if hit.Distance > bestD then bestD = hit.Distance; best = part end
            end
        end
        local result = best or data.Head or data.Root
        cache[cachedKey] = result
        return result
    end

    local function IsValidESPTarget(player, data)
        if not player or player == LocalPlayer then return false end
        if not data or not data.Character or not data.Character.Parent then return false end
        if not data.Root or not data.Head then return false end
        if globals.Aimbot.TeamCheck and IsTeammate(player) then return false end

        local ar2Char = State.AR2CharacterCache[player.UserId]
        if ar2Char then
            local healthObj = rawget(ar2Char, "Health")
            if type(healthObj) == "table" then
                local realHealth = tonumber(rawget(healthObj, "Value")) or 0
                if realHealth <= 0 then return false end
            end
            if rawget(ar2Char, "IsDead") == true then return false end
        else
            local humanoid = data.Humanoid
            if not humanoid or humanoid.Health <= 0 then return false end
        end

        return true
    end

    local function FindNewTarget(mousePos, camPos)
        local bestTarget, bestPart, bestMetric, bestScreenPos = nil, nil, huge, nil
        local aim       = globals.Aimbot
        local modeFOV   = aim.Mode == "FOV"
        local fovSq     = aim.FOV * aim.FOV
        local maxDistSq = globals.ESP.MaxDistance * globals.ESP.MaxDistance
        local mx, my    = mousePos.X, mousePos.Y
        -- Loop-invariant: the scan is synchronous, so this cannot flip
        -- mid-iteration.
        local wallbangEnabled = globals.Wallbang.Enabled

        for player, data in pairs(State.ESPObjects) do
            if not IsValidESPTarget(player, data) then continue end

            -- Distance-mode pre-cull on the character root (cheap and cached):
            -- an aim part is never more than a few studs from its root, so a
            -- root already past max distance cannot yield an in-range part.
            -- Skips ResolveTargetPart (up to 18 FindFirstChild + raycasts per
            -- player on a cold part cache) before any screen/visibility work.
            -- FOV mode deliberately skips this: it applies no max distance.
            if not modeFOV then
                local root = data.Root
                if not root or not root.Parent then continue end
                local rdx = root.Position.X - camPos.X
                local rdy = root.Position.Y - camPos.Y
                local rdz = root.Position.Z - camPos.Z
                if rdx * rdx + rdy * rdy + rdz * rdz > maxDistSq then continue end
            end

            local part = ResolveTargetPart(data, camPos)
            if not part then continue end

            local pos = part.Position
            local screenPos, onScreen = WorldToScreen(pos)
            if not onScreen then continue end

            if not wallbangEnabled and aim.VisibleOnly
                and not IsVisible(part, data.Character, camPos, true) then
                continue
            end

            local metric
            if modeFOV then
                local dx, dy = screenPos.X - mx, screenPos.Y - my
                metric = dx * dx + dy * dy
                if metric > fovSq then continue end
            else
                local dx, dy, dz = pos.X - camPos.X, pos.Y - camPos.Y, pos.Z - camPos.Z
                metric = dx * dx + dy * dy + dz * dz
                if metric > maxDistSq then continue end
            end

            if metric < bestMetric then
                bestMetric    = metric
                bestTarget    = player
                bestPart      = part
                bestScreenPos = screenPos
            end
        end

        return bestTarget, bestPart, bestMetric, bestScreenPos
    end

    local function GetClosestPlayer(mousePos)
        local camPos = Services.Camera.CFrame.Position

        if State.CurrentTarget and State.CurrentTargetPart then
            local data = State.ESPObjects[State.CurrentTarget]
            if IsValidESPTarget(State.CurrentTarget, data) then
                local aim = globals.Aimbot
                local preferred = aim.Priority and aim.Priority[1]
                local modeFOV   = aim.Mode == "FOV"
                local fovSq     = aim.FOV * aim.FOV
                local maxDistSq = globals.ESP.MaxDistance * globals.ESP.MaxDistance
                local needResolve = not State.CurrentTargetPart:IsDescendantOf(data.Character)
                if not needResolve and preferred == "Head" and data.Head
                    and State.CurrentTargetPart ~= data.Head then
                    needResolve = true
                elseif not needResolve and preferred == "HumanoidRootPart" and data.Root
                    and State.CurrentTargetPart ~= data.Root then
                    needResolve = true
                end
                if needResolve then
                    State.CurrentTargetPart = ResolveTargetPart(data, camPos)
                end
                local part = State.CurrentTargetPart
                if part and part.Parent then
                    local pos = part.Position
                    local screenPos, onScreen = WorldToScreen(pos)
                    if onScreen then
                        local dx, dy = screenPos.X - mousePos.X, screenPos.Y - mousePos.Y
                        local inFOV = modeFOV and (dx * dx + dy * dy) <= fovSq
                        local ddx, ddy, ddz = pos.X - camPos.X, pos.Y - camPos.Y, pos.Z - camPos.Z
                        local inDist = not modeFOV
                            and (ddx * ddx + ddy * ddy + ddz * ddz) <= maxDistSq
                        local visible = globals.Wallbang.Enabled or not aim.VisibleOnly
                            or IsVisible(part, data.Character, camPos, true)
                        if (inFOV or inDist) and visible then
                            State.CurrentTargetScreenPos = screenPos
                            return State.CurrentTarget, part
                        end
                    end
                end
            end
        end

        State.CurrentTarget, State.CurrentTargetPart, _, State.CurrentTargetScreenPos = FindNewTarget(mousePos, camPos)
        return State.CurrentTarget, State.CurrentTargetPart
    end

    local function AimAt(targetPosition, mousePos)
        local target = State.CurrentTarget
        if not target or not targetPosition then return end

        local Camera = Services.Camera
        if not Camera then return end
        local camCFrame = Camera.CFrame
        local origin    = camCFrame.Position
        local aim       = globals.Aimbot

        local finalPos = targetPosition
        local usePred  = aim.Prediction
        local useDrop  = globals.BulletDropEnabled

        if usePred or useDrop then
            local vel = usePred and Combat.getSmoothedVelocity(target) or ZERO
            if usePred and Combat.isStrafing(target) then vel = V3(0, vel.Y, 0) end

            local ox, oy, oz = origin.X, origin.Y, origin.Z
            local tx, ty, tz = finalPos.X, finalPos.Y, finalPos.Z
            local vx, vy, vz = vel.X, vel.Y, vel.Z
            local speed      = (State.bulletSpeed and State.bulletSpeed > 100) and State.bulletSpeed or 4700
            local halfG      = useDrop and (0.5 * ABS_GRAV) or 0

            local dx, dy, dz = tx - ox, ty - oy, tz - oz
            local t = msqrt(dx * dx + dy * dy + dz * dz) / speed
            for _ = 1, 12 do
                -- Scalar math avoids allocating a Vector3 on every iteration.
                local px = tx + vx * t
                local py = ty + vy * t + halfG * t * t
                local pz = tz + vz * t
                local ddx, ddy, ddz = px - ox, py - oy, pz - oz
                local newT = msqrt(ddx * ddx + ddy * ddy + ddz * ddz) / speed
                if mabs(newT - t) < 0.000015 then t = newT; break end
                t = newT
            end

            finalPos = V3(
                tx + vx * t,
                ty + vy * t + halfG * t * t,
                tz + vz * t
            )
        end

        -- Keep the snap-line endpoint in sync with the predicted aim point.
        local screenPos, onScreen = WorldToScreen(finalPos)
        State.CurrentTargetScreenPos = onScreen and screenPos or nil

        local dx, dy, dz = finalPos.X - origin.X, finalPos.Y - origin.Y, finalPos.Z - origin.Z
        local distSq = dx * dx + dy * dy + dz * dz
        if distSq < 0.01 then return end

        local goalCFrame = CFrame.lookAt(origin, finalPos)
        local goalPitch, goalYaw = goalCFrame:ToOrientation()
        local currPitch, currYaw = camCFrame:ToOrientation()

        local deltaYaw = goalYaw - currYaw
        deltaYaw = (deltaYaw + math.pi) % (math.pi * 2) - math.pi
        local deltaPitch = goalPitch - currPitch

        local sensitivity = clamp((tonumber(aim.Sensitivity) or 50) / 100, 0, 1)
        local ease        = 1 - math.pow(1 - clamp(sensitivity, 0.01, 1), 3)
        local stepYaw     = deltaYaw * ease
        local stepPitch   = deltaPitch * ease

        local stepMag = msqrt(stepYaw * stepYaw + stepPitch * stepPitch)
        if stepMag < 0.00005 then return end

        local maxStep = math.rad(3 + sensitivity * 15)
        if stepMag > maxStep then
            local scale = maxStep / stepMag
            stepYaw   *= scale
            stepPitch *= scale
        end

        mouseMoveRad(stepYaw, stepPitch)
    end

    local function getTriggerClass()
        local cls = FetchPlayerClass()
        if cls and cls.Character and cls.Character.Actions then return cls end

        local ok, pc = pcall(function()
            return Ctx.Require(ReplicatedStorage.Client.Classes.Players).get()
        end)
        if ok and pc and pc.Character and pc.Character.Actions then
            State.PlayerClass = pc
            State.playerClass = pc
            return pc
        end
        return nil
    end

    local function TriggerAction(state, cls)
        cls = cls or getTriggerClass()
        if not cls or not cls.Character or not cls.Character.Actions then return false end
        local ok = pcall(function()
            cls.Character.Actions.UseItem(cls.Character, state)
        end)
        return ok
    end

    -- Fire mode is read per frame by the triggerbot while firing; cache it
    -- per equipped item with a short TTL so fire-mode unlocks (all fire
    -- modes) still land within half a second.
    local fireModeCache = setmetatable({}, { __mode = "k" })
    local FIRE_MODE_TTL = 0.5

    local function getFireMode(cls)
        local item = cls and cls.Character and cls.Character.EquippedItem
        if type(item) ~= "table" then return nil end

        local now = tick()
        local entry = fireModeCache[item]
        if entry and (now - entry.at) < FIRE_MODE_TTL then
            return entry.mode
        end

        local okInner, inner = pcall(rawget, item, "__item")
        if not okInner or type(inner) ~= "table" then
            local okIndex, indexed = pcall(function() return item.__item end)
            inner = (okIndex and type(indexed) == "table") and indexed or item
        end

        local mode
        local okMode, rawMode = pcall(rawget, item, "FireMode")
        if (not okMode or rawMode == nil) and type(inner) == "table" and inner ~= item then
            local okInnerMode, innerMode = pcall(rawget, inner, "FireMode")
            if okInnerMode then
                mode = innerMode
            else
                local okIndexMode, indexedMode = pcall(function() return inner.FireMode end)
                if okIndexMode then mode = indexedMode end
            end
        elseif not okMode or rawMode == nil then
            local okIndexMode, indexedMode = pcall(function() return item.FireMode end)
            if okIndexMode then mode = indexedMode end
        else
            mode = rawMode
        end

        mode = type(mode) == "string" and mode or nil
        if not entry then
            entry = { mode = nil, at = 0 }
            fireModeCache[item] = entry
        end
        entry.mode = mode
        entry.at = now
        return mode
    end

    local function isAutomatic(cls)
        local mode = getFireMode(cls)
        if not mode then return false end
        local lower = mode:lower()
        -- "Semiautomatic" also contains "auto", so exclude it explicitly.
        return lower:find("auto", 1, true) ~= nil and lower:find("semi", 1, true) == nil
    end

    local function RunTriggerbot(mousePos, camPos)
        local tb = globals.Triggerbot
        if not tb.Enabled then
            if State.triggerbotShooting then
                State.triggerbotShooting = false
                TriggerAction("End", State.triggerbotClass)
            end
            State.triggerbotClass      = nil
            State.triggerbotItem       = nil
            State.triggerbotPulseToken = nil
            return
        end

        local cls = getTriggerClass()
        if not cls then return end
        State.triggerbotClass = cls

        local item = cls.Character and cls.Character.EquippedItem
        if not item then
            State.triggerbotPulseToken = nil
            State.triggerbotItem = nil
            if State.triggerbotShooting then
                State.triggerbotShooting = false
                TriggerAction("End", cls)
            end
            return
        end

        local bestPart, bestDist = nil, huge
        local fovSq     = tb.FOV * tb.FOV
        local maxDistSq = tb.MaxDistance * tb.MaxDistance
        local mx, my    = mousePos.X, mousePos.Y
        -- Loop-invariant triggerbot settings, read once per frame instead
        -- of per player (the scan is synchronous).
        local targetPart = tb.TargetPart
        local teamCheck  = tb.TeamCheck
        local distCheck  = tb.DistanceCheck
        local visCheck   = tb.VisibleCheck

        for player, data in pairs(State.ESPObjects) do
            if player == LocalPlayer then continue end

            local hum = data.Humanoid
            if not (data.Character and data.Character.Parent and hum and hum.Health > 0) then continue end
            if teamCheck and IsTeammate(player) then continue end

            -- The common TargetParts are cached on the ESP data entry; only
            -- exotic part names pay a FindFirstChild per frame.
            local part
            if targetPart == "Head" then
                part = data.Head
            elseif targetPart == "HumanoidRootPart" then
                part = data.Root
            else
                part = data.Character:FindFirstChild(targetPart)
            end
            if not part then
                part = data.Root
                if not part then continue end
            end

            local pos = part.Position
            local screenPos, onScreen = WorldToScreen(pos)
            if not onScreen then continue end
            local sdx, sdy = screenPos.X - mx, screenPos.Y - my
            if sdx * sdx + sdy * sdy > fovSq then continue end

            local ddx, ddy, ddz = pos.X - camPos.X, pos.Y - camPos.Y, pos.Z - camPos.Z
            local distSq = ddx * ddx + ddy * ddy + ddz * ddz
            if distCheck and distSq > maxDistSq then continue end
            if visCheck and not IsVisible(part, data.Character, camPos, false) then continue end

            if distSq < bestDist then
                bestDist = distSq
                bestPart = part
            end
        end

        if not bestPart then
            State.triggerbotPulseToken = nil
            if State.triggerbotShooting then
                State.triggerbotShooting = false
                TriggerAction("End", cls)
            end
            State.triggerbotItem = nil
            return
        end

        local now = tick()

        -- New target/weapon: press the trigger and remember what we're using.
        if not State.triggerbotShooting or State.triggerbotItem ~= item then
            if State.triggerbotShooting then TriggerAction("End", cls) end
            State.triggerbotShooting   = true
            State.triggerbotItem       = item
            State.triggerbotLastShot   = now
            State.triggerbotPulseToken = nil
            TriggerAction("Begin", cls)
            return
        end

        -- Automatic weapons keep firing while Begin is held.
        if isAutomatic(cls) then return end

        -- Semi-auto / burst: release and press again at a fixed cadence.
        local interval = (tb.FireRate and tb.FireRate > 0) and (tb.FireRate / 1000) or 0.085
        if now - State.triggerbotLastShot < interval then return end

        State.triggerbotLastShot = now
        TriggerAction("End", cls)

        local token = {}
        State.triggerbotPulseToken = token
        task.delay(0.02, function()
            if not State.triggerbotShooting then return end
            if State.triggerbotPulseToken ~= token then return end
            State.triggerbotPulseToken = nil
            TriggerAction("Begin", State.triggerbotClass)
        end)
    end

    local function MatchesKey(input)
        local key = globals.Aimbot.Key
        return input.UserInputType == key or input.KeyCode == key
    end

    Combat.GetClosestPlayer = GetClosestPlayer
    Combat.AimAt            = AimAt
    Combat.RunTriggerbot    = RunTriggerbot
    Combat.MatchesKey       = MatchesKey
end

]=],
    ["ui/setup.lua"] = [=[
--!optimize 2
--!nocheck

return function(Ctx)
    local Services          = Ctx.Services
    local UserInputService  = Services.UserInputService
    local LocalPlayer       = Services.LocalPlayer
    local State             = Ctx.State
    local globals           = Ctx.globals
    local Library           = Ctx.Library
    local World             = Ctx.World
    local Visuals           = Ctx.Visuals
    local ESPMod            = Ctx.ESP
    local Combat            = Ctx.Combat
    local Misc              = Ctx.Misc

    local MATERIALS = {
        "Plastic", "SmoothPlastic", "Neon", "Metal", "DiamondPlate",
        "Foil", "Fabric", "ForceField", "Wood", "Marble",
        "Granite", "Slate", "Concrete", "Glass",
    }

    local SKYBOX_VALUES = {
        "Purple Nebula", "Neptune", "Redshift", "Aesthetic Night",
        "Pink Daylight", "Setting Sun", "Fade Blue", "Elegant Morning",
    }

    local function keyStringToEnum(str)
        if type(str) ~= "string" or str == "" or str == "none" then
            return Enum.UserInputType.MouseButton2
        end
        local ok, mouse = pcall(function() return Enum.UserInputType[str] end)
        if ok and mouse then return mouse end
        local ok2, code = pcall(function() return Enum.KeyCode[str] end)
        return ok2 and code or Enum.UserInputType.MouseButton2
    end

    local syncBindings
    local applyCombatPalette

    local function flipOption(flag)
        local option = Library.options[flag]
        if option and option.SetState then
            option:SetState(not option.state)
        end
    end

    -- Config loading updates the bind display but does not fire its callback,
    -- so push the stored key into the live aimbot setting after a load.
    syncBindings = function()
        local aim = Library.options.AimKeyPicker
        if aim and aim.key and aim.key ~= "none" then
            globals.Aimbot.Key = keyStringToEnum(aim.key)
        end
    end
    Ctx.UI.SyncBindings = syncBindings

    -- Old configs saved the original blue defaults. Move the combat visuals
    -- to the purple palette once, without touching any ESP color.
    applyCombatPalette = function()
        local purple  = Color3.fromRGB(170, 85, 255)
        local oldBlue = Color3.fromRGB(0, 0, 255)
        for _, flag in ipairs({ "CrosshairColor", "FOVColor", "SnapLineColor" }) do
            local option = Library.options[flag]
            if option and option.color and option.color == oldBlue then
                option:SetColor(purple)
            end
        end
    end

    local function applyAccent(v)
        Library.flags["Menu Accent Color"] = v
        for _, inst in next, Library.theme or {} do
            pcall(function()
                if inst:IsA("TextLabel") then
                    inst.TextColor3 = v
                elseif inst:IsA("ImageLabel") then
                    inst.ImageColor3 = v
                elseif inst:IsA("Frame") then
                    inst.BackgroundColor3 = v
                end
            end)
        end
    end

    local function buildWatermark()
        if State.WatermarkGui then return end

        local accent = Library.flags["Menu Accent Color"] or Color3.fromRGB(170, 85, 255)

        local gui = Library:Create("ScreenGui", {
            Name = "peripheral_watermark",
            IgnoreGuiInset = true,
            ResetOnSpawn = false,
            DisplayOrder = 50,
            Enabled = State.watermarkEnabled ~= false,
            Parent = LocalPlayer:WaitForChild("PlayerGui"),
        })
        State.WatermarkGui = gui

        local frame = Library:Create("Frame", {
            Name = "Watermark",
            Position = UDim2.new(0, 12, 0, 12),
            Size = UDim2.new(0, 334, 0, 28),
            BackgroundColor3 = Color3.fromRGB(20, 20, 20),
            BorderSizePixel = 0,
            Active = true,
            ClipsDescendants = true,
            Parent = gui,
        })
        Library:Create("UICorner", {
            CornerRadius = UDim.new(0, 6),
            Parent = frame,
        })
        State.WatermarkFrame = frame

        -- Mini version of the main window's header: same 30,30,30 strip,
        -- same texture overlay, same white Code title, and the same thin
        -- accent line the menu draws under its title.
        local header = Library:Create("Frame", {
            Size = UDim2.new(1, 0, 1, 0),
            BackgroundColor3 = Color3.fromRGB(30, 30, 30),
            BorderSizePixel = 0,
            Parent = frame,
        })

        Library:Create("ImageLabel", {
            Size = UDim2.new(1, 0, 1, 0),
            BackgroundTransparency = 1,
            Image = "rbxassetid://2454009026",
            ImageColor3 = Color3.new(),
            ImageTransparency = 0.4,
            Parent = header,
        })

        local label = Library:Create("TextLabel", {
            Position = UDim2.new(0, 8, 0, 0),
            Size = UDim2.new(1, -16, 1, -1),
            BackgroundTransparency = 1,
            Text = "peripheral.wtf",
            Font = Enum.Font.Code,
            TextSize = 14,
            TextColor3 = Color3.new(1, 1, 1),
            TextXAlignment = Enum.TextXAlignment.Left,
            TextTruncate = Enum.TextTruncate.AtEnd,
            Parent = header,
        })
        State.WatermarkInfo = label

        local accentLine = Library:Create("Frame", {
            Position = UDim2.new(0, 0, 1, -1),
            Size = UDim2.new(1, 0, 0, 1),
            BackgroundColor3 = accent,
            BorderSizePixel = 0,
            Parent = frame,
        })
        table.insert(Library.theme, accentLine)

        -- The same 9-slice border pair the main window uses.
        Library:Create("ImageLabel", {
            Size = UDim2.new(1, 0, 1, 0),
            BackgroundTransparency = 1,
            Image = "rbxassetid://2592362371",
            ImageColor3 = Color3.fromRGB(60, 60, 60),
            ScaleType = Enum.ScaleType.Slice,
            SliceCenter = Rect.new(2, 2, 62, 62),
            Parent = frame,
        })
        Library:Create("ImageLabel", {
            Position = UDim2.new(0, 1, 0, 1),
            Size = UDim2.new(1, -2, 1, -2),
            BackgroundTransparency = 1,
            Image = "rbxassetid://2592362371",
            ImageColor3 = Color3.new(),
            ScaleType = Enum.ScaleType.Slice,
            SliceCenter = Rect.new(2, 2, 62, 62),
            Parent = frame,
        })

        local function refresh()
            local ping = math.floor(LocalPlayer:GetNetworkPing() * 1000 + 0.5)
            label.Text = string.format(
                "peripheral.wtf | %dms | %d fps",
                ping, math.floor(State.FPS or 0)
            )
        end
        State.UpdateWatermark = refresh
        refresh()

        local dragging = false
        local dragStart, startAbs

        frame.InputBegan:Connect(function(input)
            if input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
            dragging  = true
            dragStart = input.Position
            startAbs  = frame.AbsolutePosition
        end)

        Library:AddConnection(UserInputService.InputEnded, function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 then
                dragging = false
            end
        end)

        Library:AddConnection(UserInputService.InputChanged, function(input)
            if not dragging or input.UserInputType ~= Enum.UserInputType.MouseMovement then return end
            local delta = input.Position - dragStart

            local size = frame.AbsoluteSize
            local camera = Services.Camera
            local viewport = (camera and camera.ViewportSize) or Vector2.new(1280, 720)
            local x = math.clamp(startAbs.X + delta.X, 0, math.max(0, viewport.X - size.X))
            local y = math.clamp(startAbs.Y + delta.Y, 0, math.max(0, viewport.Y - size.Y))
            frame.Position = UDim2.fromOffset(math.floor(x), math.floor(y))
        end)

        task.spawn(function()
            while State.WatermarkGui and State.WatermarkGui.Parent do
                task.wait(0.5)
                if State.watermarkEnabled ~= false then refresh() end
            end
        end)
    end

    Ctx.UI.SetWatermarkEnabled = function(enabled)
        State.watermarkEnabled = enabled and true or false
        if State.WatermarkGui and State.WatermarkGui.Parent then
            State.WatermarkGui.Enabled = State.watermarkEnabled
        end
    end

    Ctx.UI.UpdateWatermark = function()
        if State.UpdateWatermark then State.UpdateWatermark() end
    end

    local function buildKeybindsTab(tab)
        local col1, col2 = tab:AddColumn(), tab:AddColumn()

        local CombatSec = col1:AddSection("Combat")
        local aimBind
        aimBind = CombatSec:AddBind({
            flag = "AimKeyPicker", text = "Aim Key",
            key = Enum.UserInputType.MouseButton2, mode = "hold",
            callback = function()
                if aimBind and aimBind.key then
                    globals.Aimbot.Key = keyStringToEnum(aimBind.key)
                end
            end,
        })
        CombatSec:AddBind({
            flag = "AimbotToggleKey", text = "Aimbot Toggle",
            callback = function() flipOption("AimEnabled") end,
        })
        CombatSec:AddBind({
            flag = "SilentAimToggleKey", text = "Silent Aim Toggle",
            callback = function() flipOption("SilentAimEnabled") end,
        })
        CombatSec:AddBind({
            flag = "TriggerToggleKey", text = "Triggerbot Toggle",
            callback = function() flipOption("TriggerEnabled") end,
        })
        CombatSec:AddBind({
            flag = "WallbangToggleKey", text = "Magic Bullet / Wallbang",
            callback = function() flipOption("MagicWallbang") end,
        })

        local VisualSec = col2:AddSection("Visuals")
        VisualSec:AddBind({
            flag = "ESPToggleKey", text = "ESP Toggle",
            callback = function() flipOption("ESPEnabled") end,
        })
        VisualSec:AddBind({
            flag = "CorpseESPToggleKey", text = "Corpse ESP Toggle",
            callback = function() flipOption("CorpseESPEnabled") end,
        })
        VisualSec:AddBind({
            flag = "ChamsToggleKey", text = "Chams Toggle",
            callback = function() flipOption("ChamsEnabled") end,
        })
        VisualSec:AddBind({
            flag = "VehicleESPToggleKey", text = "Vehicle ESP Toggle",
            callback = function() flipOption("VehicleESPEnabled") end,
        })
        VisualSec:AddBind({
            flag = "CrosshairToggleKey", text = "Crosshair Toggle",
            callback = function() flipOption("CrosshairEnabled") end,
        })

        local WorldSec = col2:AddSection("World")
        WorldSec:AddBind({
            flag = "FullBrightToggleKey", text = "Full Bright Toggle",
            callback = function() flipOption("FullBright") end,
        })
        WorldSec:AddBind({
            flag = "NoFogToggleKey", text = "No Fog Toggle",
            callback = function() flipOption("NoFog") end,
        })
        WorldSec:AddBind({
            flag = "CustomAmbientToggleKey", text = "Custom Ambient Toggle",
            callback = function() flipOption("AmbientEnabled") end,
        })
        WorldSec:AddBind({
            flag = "ZombieCircleToggleKey", text = "Zombie Circle Toggle",
            callback = function() flipOption("ZombieCircleEnabled") end,
        })

        local MoveSec = col1:AddSection("Movement")
        MoveSec:AddBind({
            flag = "FlyToggleKey", text = "Fly Toggle",
            callback = function() flipOption("FlyEnabled") end,
        })

        local MenuSec = col1:AddSection("Menu")
        MenuSec:AddBind({
            flag = "WatermarkToggleKey", text = "Toggle Watermark",
            callback = function()
                flipOption("WatermarkEnabled")
            end,
        })
    end

    local function addToggle(section, flag, text, state, callback)
        return section:AddToggle({ flag = flag, text = text, state = state, callback = callback })
    end

    local function addSlider(section, flag, text, min, max, value, callback, float, suffix)
        return section:AddSlider({
            flag = flag, text = text, min = min, max = max, value = value,
            float = float or 1, suffix = suffix, callback = callback,
        })
    end

    local function addList(section, flag, text, values, value, callback)
        return section:AddList({ flag = flag, text = text, values = values, value = value, callback = callback })
    end

    local function addColor(section, flag, text, color, callback)
        return section:AddColor({ flag = flag, text = text, color = color, callback = callback })
    end

    local function buildESPTab(tab)
        local col1, col2 = tab:AddColumn(), tab:AddColumn()

        local ESP = col1:AddSection("ESP")
        addToggle(ESP, "ESPEnabled",      "Enabled",      globals.ESP.Enabled,      function(v) globals.ESP.Enabled      = v end)
        addToggle(ESP, "ESPBox",          "Box",          globals.ESP.Box,          function(v) globals.ESP.Box          = v end)
        addToggle(ESP, "ESPBoxFilled",    "Box Filled",   globals.ESP.BoxFilled,    function(v) globals.ESP.BoxFilled    = v end)
        addToggle(ESP, "ESPCornerBox",    "Corner Box",   globals.ESP.CornerBox,    function(v) globals.ESP.CornerBox    = v end)
        addToggle(ESP, "ESPShowName",     "Name",         globals.ESP.ShowName,     function(v) globals.ESP.ShowName     = v end)
        addToggle(ESP, "ESPShowDistance", "Distance",     globals.ESP.ShowDistance, function(v) globals.ESP.ShowDistance = v end)
        addToggle(ESP, "ESPHealthBar",    "Health Bar",   globals.ESP.HealthBar,    function(v) globals.ESP.HealthBar    = v end)
        addToggle(ESP, "ESPHealthText",   "Health Text",  globals.ESP.HealthText,   function(v) globals.ESP.HealthText   = v end)
        addToggle(ESP, "ESPEquippedItem", "Equipped Item", globals.ESP.EquippedItem, function(v) globals.ESP.EquippedItem = v end)
        addToggle(ESP, "ESPTracers",      "Tracers",      globals.ESP.Tracers,      function(v) globals.ESP.Tracers      = v end)
        addList(ESP, "TracerOrigin", "Tracer Origin", { "Bottom", "Center", "Mouse", "Top" }, globals.ESP.TracerOrigin,
            function(v) globals.ESP.TracerOrigin = v end)
        addSlider(ESP, "ESPMaxDistance", "Max Distance", 100, 10000, globals.ESP.MaxDistance,
            function(v) globals.ESP.MaxDistance = v end)

        local Chams = col1:AddSection("Chams")
        addToggle(Chams, "ChamsEnabled",   "Enabled",     globals.Chams.Enabled,     function(v) globals.Chams.Enabled     = v end)
        addToggle(Chams, "ChamsVisibleOnly", "Visible Only", globals.Chams.VisibleOnly, function(v) globals.Chams.VisibleOnly = v end)
        addToggle(Chams, "ChamsTeamCheck", "Team Check",  globals.Chams.TeamCheck,   function(v) globals.Chams.TeamCheck   = v end)
        addSlider(Chams, "ChamsFillTrans", "Fill Transparency", 0, 100, globals.Chams.FillTransparency * 100, function(v)
            local val = v / 100
            globals.Chams.FillTransparency = val
        end)
        addSlider(Chams, "ChamsOutlineTrans", "Outline Transparency", 0, 100, globals.Chams.OutlineTransparency * 100, function(v)
            local val = v / 100
            globals.Chams.OutlineTransparency = val
        end)
        addColor(Chams, "ChamsColor", "Fill Color", globals.Chams.Color, function(v)
            globals.Chams.Color = v
        end)
        addColor(Chams, "ChamsOutlineColor", "Outline Color", globals.Chams.OutlineColor, function(v)
            globals.Chams.OutlineColor = v
        end)

        local ESPC = col2:AddSection("ESP Colors")
        addColor(ESPC, "BoxColor",          "Box Color",          globals.ESP.BoxColor,          function(v) globals.ESP.BoxColor          = v end)
        addColor(ESPC, "CornerColor",       "Corner Color",       globals.ESP.CornerColor,       function(v) globals.ESP.CornerColor       = v end)
        addColor(ESPC, "NameColor",         "Name Color",         globals.ESP.NameColor,         function(v) globals.ESP.NameColor         = v end)
        addColor(ESPC, "TracerColor",       "Tracer Color",       globals.ESP.TracerColor,       function(v) globals.ESP.TracerColor       = v end)
        addColor(ESPC, "LowHealthColor",    "Low Health Color",   globals.ESP.HealthLowColor,    function(v) globals.ESP.HealthLowColor    = v end)
        addColor(ESPC, "NormalHealthColor", "Normal Health Color", globals.ESP.HealthNormalColor, function(v) globals.ESP.HealthNormalColor = v end)

        local Corpse = col2:AddSection("Corpse ESP")
        addToggle(Corpse, "CorpseESPEnabled",  "Enabled",        globals.Corpse.Enabled,       function(v) globals.Corpse.Enabled       = v end)
        addToggle(Corpse, "CorpseESPName",     "Show Name",      globals.Corpse.ShowName,      function(v) globals.Corpse.ShowName      = v end)
        addToggle(Corpse, "CorpseESPDistance", "Show Distance",  globals.Corpse.ShowDistance,  function(v) globals.Corpse.ShowDistance  = v end)
        addToggle(Corpse, "CorpseDistCheck",   "Distance Limit", globals.Corpse.DistanceCheck, function(v) globals.Corpse.DistanceCheck = v end)
        addSlider(Corpse, "CorpseMaxDist", "Max Distance", 100, 5000, globals.Corpse.MaxDistance,
            function(v) globals.Corpse.MaxDistance = v end)
        addColor(Corpse, "CorpseColor", "Color", globals.Corpse.Color, function(v)
            globals.Corpse.Color = v
        end)

        local VehESP = col2:AddSection("Vehicle ESP")
        addToggle(VehESP, "VehicleESPEnabled", "Enabled",            globals.VehicleESP.Enabled,        function(v) globals.VehicleESP.Enabled = v; if v then ESPMod.initVehicleESP() else ESPMod.destroyAllVehicleESPs() end end)
        addToggle(VehESP, "VehicleESPMaxDist", "Max Distance Limit", globals.VehicleESP.MaxDistEnabled, function(v) globals.VehicleESP.MaxDistEnabled = v end)
        addToggle(VehESP, "VehicleESPNames",   "Show Names",         globals.VehicleESP.ShowNames,      function(v) globals.VehicleESP.ShowNames      = v end)
        addToggle(VehESP, "VehicleESPDistance2", "Show Distance",    globals.VehicleESP.ShowDistance,   function(v) globals.VehicleESP.ShowDistance   = v end)
        addSlider(VehESP, "VehicleESPDistance", "Max Distance", 100, 5000, globals.VehicleESP.MaxDistance,
            function(v) globals.VehicleESP.MaxDistance = v end)
        addColor(VehESP, "VehicleESPColor", "Name Color", globals.VehicleESP.NameColor,
            function(v) globals.VehicleESP.NameColor = v end)
    end

    local function buildCombatTab(tab)
        local col1, col2 = tab:AddColumn(), tab:AddColumn()

        local Aim = col1:AddSection("Aimbot")
        addToggle(Aim, "AimEnabled", "Enabled", globals.Aimbot.Enabled, function(v)
            globals.Aimbot.Enabled = v
            if not v then
                State.CurrentTarget = nil
                State.CurrentTargetPart = nil
                State.CurrentTargetScreenPos = nil
            end
        end)
        addList(Aim, "AimMode", "Target Mode", { "FOV", "Distance" }, globals.Aimbot.Mode,
            function(v) globals.Aimbot.Mode = v end)
        addList(Aim, "AimTargetPart", "Target Part", { "Head", "HumanoidRootPart" }, globals.Aimbot.Priority[1] or "Head",
            function(v) globals.Aimbot.Priority = { v } end)
        addSlider(Aim, "AimFOV", "FOV", 10, 800, globals.Aimbot.FOV, function(v) globals.Aimbot.FOV = v end)
        addSlider(Aim, "AimSensitivity", "Sensitivity", 0, 100, globals.Aimbot.Sensitivity, function(v) globals.Aimbot.Sensitivity = v end)
        addToggle(Aim, "AimTeamCheck",    "Team Check",          globals.Aimbot.TeamCheck,    function(v) globals.Aimbot.TeamCheck    = v end)
        addToggle(Aim, "AimVisibleOnly",  "Visible Only",        globals.Aimbot.VisibleOnly,  function(v) globals.Aimbot.VisibleOnly  = v end)
        addToggle(Aim, "AimPrediction",   "Movement Prediction", globals.Aimbot.Prediction,   function(v) globals.Aimbot.Prediction   = v end)

        local AimV = col2:AddSection("Aimbot Visuals")
        addToggle(AimV, "ShowFOV",       "Show FOV Circle", globals.Aimbot.ShowFOV,       function(v) globals.Aimbot.ShowFOV       = v end)
        addToggle(AimV, "ShowSnapLines", "Show Snap Lines", globals.Aimbot.ShowSnapLines, function(v) globals.Aimbot.ShowSnapLines = v end)
        addToggle(AimV, "BulletTracers", "Bullet Tracers",  globals.Tracer.Enabled,       function(v) globals.Tracer.Enabled       = v end)
        addColor(AimV, "FOVColor", "FOV Color", globals.Aimbot.FOVColor, function(v)
            globals.Aimbot.FOVColor = v
            pcall(function() State.FOVCircle.Color = v end)
        end)
        addColor(AimV, "SnapLineColor", "Snap Line Color", globals.Aimbot.SnapLineColor,
            function(v) globals.Aimbot.SnapLineColor = v end)
        addColor(AimV, "TracerColor2", "Tracer Color", globals.Tracer.Color,
            function(v) globals.Tracer.Color = v end)

        local Silent = col1:AddSection("Silent Aim")
        addToggle(Silent, "SilentAimEnabled",        "Enabled",                  globals.SilentAim.Enabled, function(v) globals.SilentAim.Enabled        = v end)
        addToggle(Silent, "SilentAimTeamCheck",      "Team Check",               globals.SilentAim.TeamCheck, function(v) globals.SilentAim.TeamCheck      = v end)
        addToggle(Silent, "SilentAimVisibleCheck",   "Visible Check",            globals.SilentAim.VisibleCheck, function(v) globals.SilentAim.VisibleCheck = v end)
        addToggle(Silent, "SilentAimPredictionOnly", "Velocity Prediction",      globals.PredictionEnabled,   function(v) globals.PredictionEnabled        = v end)
        addToggle(Silent, "SilentAimDropOnly",       "Bullet Drop Compensation", globals.BulletDropEnabled,   function(v) globals.BulletDropEnabled        = v end)
        addToggle(Silent, "PerfectSilentAim", "Perfect Silent Aim", State.perfectSilentAim, function(v)
            State.perfectSilentAim = v
            if v then globals.SilentAim.Prediction = true end
        end)
        addList(Silent, "SilentAimPart", "Target Part",
            { "HumanoidRootPart", "Head", "UpperTorso", "LeftUpperArm", "RightUpperArm", "Random" },
            globals.SilentAim.TargetPart, function(v) globals.SilentAim.TargetPart = v end)
        addSlider(Silent, "SilentAimFOV", "FOV", 1, 1000, globals.SilentAim.FOV, function(v) globals.SilentAim.FOV = v end)
        addSlider(Silent, "SilentAimDist", "Max Distance", 50, 5000, globals.SilentAim.TargetMaxDist, function(v) globals.SilentAim.TargetMaxDist = v end)

        local Trigger = col1:AddSection("Triggerbot")
        addToggle(Trigger, "TriggerEnabled",   "Enabled",        globals.Triggerbot.Enabled,       function(v) globals.Triggerbot.Enabled       = v end)
        addToggle(Trigger, "TriggerVisCheck",  "Visible Check",  globals.Triggerbot.VisibleCheck,  function(v) globals.Triggerbot.VisibleCheck  = v end)
        addToggle(Trigger, "TriggerTeamCheck", "Team Check",     globals.Triggerbot.TeamCheck,     function(v) globals.Triggerbot.TeamCheck     = v end)
        addToggle(Trigger, "TriggerDistCheck", "Distance Limit", globals.Triggerbot.DistanceCheck, function(v) globals.Triggerbot.DistanceCheck = v end)
        addList(Trigger, "TriggerPart", "Target Part", { "Head", "HumanoidRootPart", "UpperTorso" }, globals.Triggerbot.TargetPart,
            function(v) globals.Triggerbot.TargetPart = v end)
        addSlider(Trigger, "TriggerFOV", "FOV", 1, 1000, globals.Triggerbot.FOV, function(v) globals.Triggerbot.FOV = v end)
        addSlider(Trigger, "TriggerMaxDist", "Max Distance", 50, 5000, globals.Triggerbot.MaxDistance, function(v) globals.Triggerbot.MaxDistance = v end)

        local Magic = col2:AddSection("Magic Bullet & Wallbang")
        addToggle(Magic, "MagicWallbang", "Magic Bullet / Wallbang", State.magicEnabled or globals.Wallbang.Enabled, function(v)
            State.magicEnabled = v
            globals.Wallbang.Enabled = v
            if v then World.startWallbangTagging() else World.stopWallbangTagging() end
        end)
        addSlider(Magic, "MagicRange", "Max Range", 100, 3000, State.magicRange, function(v) State.magicRange = v end)

        local WepMods = col2:AddSection("Weapon Mods")
        addSlider(WepMods, "NoRecoilStrength", "No Recoil", 0, 100, math.floor((State.noRecoilStrength or 0) * 100 + 0.5),
            function(v) Combat.applyNoRecoil(v) end, 1, "%")
        addToggle(WepMods, "NoSpread",      "No Spread",      false, function(v) Combat.applyNoSpread(v) end)
        addToggle(WepMods, "AllFireModes",  "All Fire Modes", false, function(v) Combat.applyAllFireModes(v) end)
        addToggle(WepMods, "InstantReload", "Instant Reload", false, function(v)
            State.instantReloadEnabled = v
            if v and not State.reloadHooked then Combat.hookReload() end
        end)
        addToggle(WepMods, "EquipAnywhere", "Equip in Vehicle", State.equipAnywhere, function(v)
            if Combat.applyEquipAnywhere then Combat.applyEquipAnywhere(v) end
            if Combat.applyVehicleCombat then Combat.applyVehicleCombat(v) end
        end)

        local MeleeSec = col2:AddSection("Melee")
        addToggle(MeleeSec, "MeleeBackshot", "Melee Backshot", globals.MeleeBackshot, function(v)
            if Ctx.Melee then Ctx.Melee.applyBackshot(v) end
        end)
        addToggle(MeleeSec, "ZombieHealth", "Zombie Health", globals.ZombieHealth, function(v)
            if Ctx.Melee then Ctx.Melee.applyZombieHealth(v, (zombieHealthSlider and zombieHealthSlider.value) or 100) end
        end)
        zombieHealthSlider = addSlider(MeleeSec, "ZombieHealthValue", "Zombie Health", 1, 500, 100, function(v)
            if Ctx.Melee and globals.ZombieHealth then Ctx.Melee.applyZombieHealth(true, v) end
        end)

        local farmRangeSlider, farmIntervalSlider
        addToggle(MeleeSec, "ZombieFarmEnabled", "Zombie Farm (Auto-Swing)", globals.ZombieFarm.Enabled, function(v)
            if Ctx.Melee then
                Ctx.Melee.applyZombieFarm(v, nil, (farmIntervalSlider and farmIntervalSlider.value) and (farmIntervalSlider.value / 100) or nil)
            end
        end)
        farmRangeSlider = addSlider(MeleeSec, "ZombieFarmRange", "Farm Range", 4, 30, globals.ZombieFarm.Range, function(v)
            if Ctx.Melee and globals.ZombieFarm.Enabled then Ctx.Melee.applyZombieFarm(true, v, nil) end
        end)
        farmIntervalSlider = addSlider(MeleeSec, "ZombieFarmInterval", "Swing Interval", 20, 200, 60, function(v)
            if Ctx.Melee and globals.ZombieFarm.Enabled then Ctx.Melee.applyZombieFarm(true, nil, v / 100) end
        end)
    end

    local function buildWorldTab(tab)
        local col1, col2 = tab:AddColumn(), tab:AddColumn()
        local lightingModes = World.getLightingModeValues()

        local LightingBox = col1:AddSection("Lighting")
        addToggle(LightingBox, "FullBright",     "Full Bright",    globals.Lighting.FullBright,  function(v) globals.Lighting.FullBright  = v; World.applyLighting() end)
        addToggle(LightingBox, "NoFog",          "No Fog",         globals.Lighting.NoFog,       function(v) globals.Lighting.NoFog       = v; World.applyLighting() end)
        addToggle(LightingBox, "AmbientEnabled", "Custom Ambient", globals.Lighting.Ambient,     function(v) globals.Lighting.Ambient     = v; World.applyLighting() end)
        addToggle(LightingBox, "CustomTime",     "Custom Time",    globals.Lighting.CustomTime,  function(v) globals.Lighting.CustomTime  = v; World.applyLighting() end)
        addColor(LightingBox, "AmbientColor", "Ambient Color", globals.Lighting.AmbientColor, function(v)
            globals.Lighting.AmbientColor = v
            if globals.Lighting.Ambient or globals.Lighting.FullBright then World.applyLighting() end
        end)
        addSlider(LightingBox, "TimeValue", "Time of Day", 0, 24, globals.Lighting.TimeValue, function(v)
            globals.Lighting.TimeValue = v
            if globals.Lighting.CustomTime then World.applyLighting() end
        end, 0.25)
        addToggle(LightingBox, "CustomLightMode", "Custom Lighting Mode", State.customLightMode, function(v)
            local wasCustom = State.customLightMode
            State.customLightMode = v
            if v then
                World.setCustomLightingMode(State.lightingMode or "Main Menu")
            elseif wasCustom then
                World.setCustomLightingMode(State.actualLightingMode or "Main Menu")
            end
        end)
        addList(LightingBox, "LightingMode", "Lighting Mode", lightingModes, lightingModes[1], function(v)
            State.lightingMode = v
            if State.customLightMode then World.setCustomLightingMode(v) end
        end)

        local Env = col2:AddSection("Environment")
        addToggle(Env, "NoDamageTint",  "No Damage Tint", globals.NoDamageTint.Enabled, function(v) globals.NoDamageTint.Enabled = v; World.applyNoDamageTint(v) end)
        addToggle(Env, "SkyboxEnabled", "Skybox",         globals.SkyboxEnabled,        function(v) globals.SkyboxEnabled = v; World.setSkyboxEnabled(v, globals.CurrentSkybox) end)
        addList(Env, "SkyboxPicker", "Skybox Style", SKYBOX_VALUES, globals.CurrentSkybox, function(v)
            globals.CurrentSkybox = v
            if globals.SkyboxEnabled then World.applySkybox(v) end
        end)
        addToggle(Env, "RemoveClouds",  "Remove Clouds",  false, function(v) World.setRemoveClouds(v) end)
        addToggle(Env, "RemoveTrees",   "Remove Trees",   false, function(v) World.toggleRemoveTrees(v) end)
        addToggle(Env, "RemoveFoliage", "Remove Foliage", false, function(v) World.toggleRemoveFoliage(v) end)
        addToggle(Env, "RemoveDoors",   "Remove Doors",   false, function(v) World.toggleRemoveDoors(v) end)
    end

    local function buildVisualsTab(tab)
        local col1, col2 = tab:AddColumn(), tab:AddColumn()

        local Char = col1:AddSection("Character")
        addToggle(Char, "CharEnabled", "Custom Appearance", State.charEnabled, function(v)
            State.charEnabled = v
            if v then
                if LocalPlayer.Character then Visuals.applyCharAppearance(LocalPlayer.Character) end
            else
                Visuals.revertAppearance(State.charOriginal)
            end
        end)
        addColor(Char, "CharColor", "Color", State.charColor, function(v)
            State.charColor = v
            if State.charEnabled and LocalPlayer.Character then Visuals.applyCharAppearance(LocalPlayer.Character) end
        end)
        addList(Char, "CharMaterial", "Material", MATERIALS, "ForceField", function(v)
            State.charMaterial = Enum.Material[v]
            if State.charEnabled and LocalPlayer.Character then Visuals.applyCharAppearance(LocalPlayer.Character) end
        end)

        local Cross = col1:AddSection("Crosshair")
        addToggle(Cross, "CrosshairEnabled", "Crosshair", globals.Crosshair.Enabled, function(v) globals.Crosshair.Enabled = v end)
        addColor(Cross, "CrosshairColor", "Crosshair Color", globals.Crosshair.Color, function(v) globals.Crosshair.Color = v end)
        addToggle(Cross, "CrosshairDot", "Center Dot", globals.Crosshair.Dot, function(v) globals.Crosshair.Dot = v end)
        addToggle(Cross, "CrosshairOutline", "Outline", globals.Crosshair.Outline, function(v) globals.Crosshair.Outline = v end)
        addToggle(Cross, "CrosshairSpin", "Spin", globals.Crosshair.Spin, function(v) globals.Crosshair.Spin = v end)
        addToggle(Cross, "CrosshairFollowMouse", "Follow Mouse", globals.Crosshair.FollowMouse, function(v) globals.Crosshair.FollowMouse = v end)
        addList(Cross, "CrosshairStyle", "Style", { "Cross", "Circle", "Dot", "TCross" }, globals.Crosshair.Style,
            function(v) globals.Crosshair.Style = v end)
        addSlider(Cross, "CrosshairSize", "Size", 2, 30, globals.Crosshair.Size, function(v) globals.Crosshair.Size = v end)
        addSlider(Cross, "CrosshairLength", "Length", 2, 30, globals.Crosshair.Length, function(v) globals.Crosshair.Length = v end)
        addSlider(Cross, "CrosshairGap", "Gap", 0, 20, globals.Crosshair.Gap, function(v) globals.Crosshair.Gap = v end)
        addSlider(Cross, "CrosshairThickness", "Thickness", 1, 5, globals.Crosshair.Thickness, function(v) globals.Crosshair.Thickness = v end, 0.25)

        local Gun = col2:AddSection("Gun")
        addToggle(Gun, "GunEnabled", "Custom Gun Appearance", State.gunEnabled, function(v)
            State.gunEnabled = v
            if v then Visuals.applyGunAppearance() else Visuals.revertAppearance(State.gunOriginal) end
        end)
        addColor(Gun, "GunColor", "Color", State.gunColor, function(v)
            State.gunColor = v
            if State.gunEnabled then Visuals.applyGunAppearance() end
        end)
        addList(Gun, "GunMaterial", "Material", MATERIALS, "Plastic", function(v)
            State.gunMaterial = Enum.Material[v]
            if State.gunEnabled then Visuals.applyGunAppearance() end
        end)

        local HM = col2:AddSection("Hitmarker")
        addToggle(HM, "HitmarkerEnabled", "Hitmarker",  globals.Hitmarker.Enabled, function(v) globals.Hitmarker.Enabled = v end)
        addToggle(HM, "HitmarkerOutline", "HM Outline", globals.Hitmarker.Outline, function(v) globals.Hitmarker.Outline = v end)
        addToggle(HM, "HitmarkerSound",   "Sound",      globals.Hitmarker.Sound,   function(v) globals.Hitmarker.Sound   = v end)
        addSlider(HM, "HitmarkerSize", "HM Size", 2, 30, globals.Hitmarker.Size, function(v) globals.Hitmarker.Size = v end)
        addSlider(HM, "HitmarkerDuration", "Duration (ms)", 50, 800, 250, function(v) globals.Hitmarker.Duration = v / 1000 end)
        addColor(HM, "HitmarkerColor", "Hit Color", globals.Hitmarker.Color, function(v) globals.Hitmarker.Color = v end)
        addToggle(HM, "ShotLogEnabled", "Shot Log", globals.ShotLogEnabled, function(v) globals.ShotLogEnabled = v end)
    end

    local function buildMiscTab(tab)
        local col1, col2 = tab:AddColumn(), tab:AddColumn()

        local Move = col1:AddSection("Movement")
        addToggle(Move, "FlyEnabled", "Fly", globals.Fly.Enabled, function(v)
            globals.Fly.Enabled = v
            if not v and Ctx.Fly and Ctx.Fly.disable then Ctx.Fly.disable() end
        end)
        addSlider(Move, "FlySpeed", "Fly Speed", 10, 300, globals.Fly.Speed, function(v) globals.Fly.Speed = v end)

        local MiscBox = col1:AddSection("Misc")
        addToggle(MiscBox, "ZombieCircleEnabled", "Zombie Circle", globals.ZombieCircle.Enabled, function(v) globals.ZombieCircle.Enabled = v end)
        addSlider(MiscBox, "ZombieCircleRadius", "Circle Radius", 2, 50, globals.ZombieCircle.Radius, function(v) globals.ZombieCircle.Radius = v end)
        addSlider(MiscBox, "ZombieCircleSpeed", "Circle Speed", 10, 720, globals.ZombieCircle.Speed, function(v) globals.ZombieCircle.Speed = v end)

        addToggle(MiscBox, "InfiniteJump", "Infinite Jump", globals.InfiniteJump, function(v)
            if Misc.setInfiniteJump then Misc.setInfiniteJump(v) end
        end)
        addToggle(MiscBox, "NoFallDamage", "No Fall Damage", globals.NoFallDamage, function(v)
            globals.NoFallDamage = v and true or false
            if Misc.applyNoFallDamage then Misc.applyNoFallDamage(v) end
        end)
        addToggle(MiscBox, "AntiAFK", "Anti-AFK", globals.AntiAFK, function(v)
            if Misc.applyAntiAFK then Misc.applyAntiAFK(v) end
        end)

        local streamerToggle, spoofBox, customFovToggle, customFovSlider

        streamerToggle = addToggle(MiscBox, "StreamerMode", "Streamer Mode", false, function(v)
            if v then
                Misc.setSpoofedName((spoofBox and spoofBox.value ~= "" and spoofBox.value) or "fun.xyz on top")
            else
                Misc.setSpoofedName(State.originalUsername)
            end
        end)
        spoofBox = MiscBox:AddBox({
            flag = "StreamerName", text = "Spoof Name", value = "fun.xyz on top",
            callback = function(v)
                if streamerToggle and streamerToggle.state then
                    Misc.setSpoofedName((v ~= "" and v) or State.originalUsername)
                end
            end,
        })
        addToggle(MiscBox, "KillSayEnabled", "Kill Say", globals.KillSay.Enabled, function(v) globals.KillSay.Enabled = v end)
        addToggle(MiscBox, "ApplyPerksMisc", "Apply All Perks", false, function(v)
            if Ctx.Perks then Ctx.Perks.apply(v) end
        end)

        local PlayerBox = col2:AddSection("Player")
        addToggle(PlayerBox, "NoMuzzleFlash", "No Muzzle Flash", false, function(v)
            State.NoMuzzleFlash = v
            Combat.applyNoMuzzleFlash(v)
        end)
        addToggle(PlayerBox, "NoFootsteps", "No Footstep Sounds", false, function(v) Misc.setNoFootsteps(v) end)
        customFovToggle = addToggle(PlayerBox, "CustomFOVEnabled", "Custom FOV", false, function(v)
            Misc.applyCustomFOV(v, (customFovSlider and customFovSlider.value) or 90)
        end)
        customFovSlider = addSlider(PlayerBox, "CustomFOVValue", "FOV Value", 50, 120, 90, function(v)
            if customFovToggle and customFovToggle.state then Misc.applyCustomFOV(true, v) end
        end)
        addToggle(PlayerBox, "NoSprintPenalty", "No Sprint Penalty", false, function(v) Misc.applyNoSprintPenalty(v) end)
    end

    local function buildSettingsTab(tab)
        local col1, col2 = tab:AddColumn(), tab:AddColumn()

        local Cfg = col1:AddSection("Config")
        local configName = "default"
        local listSelection = ""

        local savedConfigs = {}
        local okConfigs, configs = pcall(function() return Library:GetConfigs() end)
        if okConfigs and type(configs) == "table" then savedConfigs = configs end

        addList(Cfg, "Config List", "Config List", savedConfigs, savedConfigs[1] or "", function(v)
            listSelection = v
        end)
        Cfg:AddBox({
            flag = "ConfigName", text = "Config Name", value = configName,
            callback = function(v) configName = (type(v) == "string" and v ~= "" and v) or "default" end,
        })
        Cfg:AddButton({
            flag = "ConfigSave", text = "Save Config",
            callback = function() pcall(function() Library:SaveConfig(configName) end) end,
        })
        Cfg:AddButton({
            flag = "ConfigLoad", text = "Load Config",
            callback = function()
                local name = configName
                if (not name or name == "default") and type(listSelection) == "string"
                    and listSelection ~= "" and listSelection ~= "nil" then
                    name = listSelection
                end
                if name and name ~= "" then
                    pcall(function() Library:LoadConfig(name) end)
                    syncBindings()
                    task.delay(0.5, applyCombatPalette)
                end
            end,
        })

        local MenuSec = col2:AddSection("Menu")
        MenuSec:AddBind({
            flag = "MenuKeybind", text = "Menu Keybind",
            key = Enum.KeyCode.End,
            -- Mouse binds on the menu fight with aim/trigger clicks; the
            -- picker keeps the previous key instead of accepting one.
            nomouse = true,
            callback = function()
                Library:Close()
            end,
        })
        addToggle(MenuSec, "WatermarkEnabled", "Watermark", State.watermarkEnabled ~= false, function(v)
            Ctx.UI.SetWatermarkEnabled(v)
        end)
        addColor(MenuSec, "Menu Accent Color", "Menu Accent Color",
            Library.flags["Menu Accent Color"] or Color3.fromRGB(170, 85, 255),
            function(v) applyAccent(v) end)

        local ScriptSec = col2:AddSection("Script")
        local unloading = false
        ScriptSec:AddButton({
            flag = "UnloadScript", text = "Unload Script",
            callback = function()
                if unloading then return end
                unloading = true
                if type(Library.Unload) == "function" then
                    pcall(function() Library:Unload() end)
                end
            end,
        })
    end

    local function SetupUI()
        Library.title = "peripheral.wtf"
        Library.foldername = "peripheral_cnfgs"
        if not Library.flags["Menu Accent Color"] then
            Library.flags["Menu Accent Color"] = Color3.fromRGB(170, 85, 255)
        end

        buildESPTab(Library:AddTab("ESP"))
        buildCombatTab(Library:AddTab("Combat"))
        buildWorldTab(Library:AddTab("World"))
        buildVisualsTab(Library:AddTab("Visuals"))
        buildMiscTab(Library:AddTab("Misc"))
        buildKeybindsTab(Library:AddTab("Keybinds"))
        buildSettingsTab(Library:AddTab("Settings"))

        local ok, err = pcall(function() Library:Init() end)
        if not ok then
            warn("[peripheral.wtf] UI Init failed: " .. tostring(err))
            pcall(function()
                if Library.main and not Library.open then Library:Close() end
            end)
        end

        if Library.base and not Library.base.Parent then
            Library.base.Parent = LocalPlayer.PlayerGui
        end

        buildWatermark()
    end

    Ctx.UI.SetupUI = SetupUI
end

]=],
}
local function loadInline(name)
    local source = INLINE[name]
    if type(source) ~= "string" then
        error(string.format("[peripheral.wtf] Missing inlined module: %s", name))
    end
    local chunk, compileErr = loadstring(source, "@" .. name)
    if not chunk then
        error(string.format("[peripheral.wtf] Failed to compile %s: %s", name, tostring(compileErr)))
    end
    return chunk()
end

-- ui/library.lua is a raw script (it exports getgenv().library); load it first.
local libOk, libErr = pcall(loadInline, "ui/library.lua")
if not libOk then
    error(string.format("[peripheral.wtf] Failed to load ui/library.lua: %s", tostring(libErr)))
end

local Library = getgenv().library or library
if not Library then
    error("[peripheral.wtf] ui/library.lua executed but did not set getgenv().library.")
end

local Ctx = {
    Library = Library,
    Options = Library.flags,
}

-- Remaining modules, loaded in dependency order (ui/library.lua already loaded).
local MODULES = {
    "core/services.lua",
    "core/constants.lua",
    "core/state.lua",
    "core/network.lua",
    "core/reflection.lua",
    "modules/world/environment.lua",
    "modules/world/wallbang.lua",
    "modules/visuals/drawings.lua",
    "modules/visuals/appearance.lua",
    "modules/visuals/hitmarker.lua",
    "modules/misc.lua",
    "modules/perks.lua",
    "modules/movement/fly.lua",
    "modules/esp/visibility.lua",
    "modules/esp/world_esp.lua",
    "modules/esp/player_esp.lua",
    "modules/combat/prediction.lua",
    "modules/combat/silent_aim.lua",
    "modules/combat/weapon_mods.lua",
    "modules/combat/melee.lua",
    "modules/combat/no_recoil.lua",
    "modules/combat/aimbot.lua",
    "ui/setup.lua",
}

for _, path in ipairs(MODULES) do
    local ok, runErr = pcall(function()
        local modInit = loadInline(path)
        if type(modInit) == "function" then
            modInit(Ctx)
        end
    end)
    if not ok then
        error(string.format("[peripheral.wtf] Error initializing %s: %s", path, tostring(runErr)))
    end
end

local Services         = Ctx.Services
local RunService       = Services.RunService
local UserInputService = Services.UserInputService
local LocalPlayer      = Services.LocalPlayer
local V2               = Ctx.Math.V2
local V3               = Ctx.Math.V3
local State            = Ctx.State
local globals          = Ctx.globals
local WorldToScreen    = Ctx.Utils.WorldToScreen
local setRenderProperty = type(setrenderproperty) == "function"
    and setrenderproperty
    or function(obj, prop, value) obj[prop] = value end

local fovVisible  = false
local fovRadius   = nil
local fovColor    = nil
local snapVisible = false
local snapColor   = nil
local snapScanNext = 0

local function MainLoop()
    State.Connections.inputBeganConn = UserInputService.InputBegan:Connect(function(input, gpe)
        if gpe then return end
        if Ctx.Combat.MatchesKey(input) then State.AimbotActive = true end
    end)

    State.Connections.inputEndedConn = UserInputService.InputEnded:Connect(function(input)
        if Ctx.Combat.MatchesKey(input) then
            State.AimbotActive = false
            if not globals.Aimbot.ShowSnapLines then
                State.CurrentTarget          = nil
                State.CurrentTargetPart      = nil
                State.CurrentTargetScreenPos = nil
            end
        end
    end)

    State.Connections.renderConn = RunService.RenderStepped:Connect(function()
        local Camera   = Services.Camera
        local mousePos = UserInputService:GetMouseLocation()
        local vp       = Camera.ViewportSize
        local vpX, vpY = vp.X, vp.Y

        if Ctx.Fly and Ctx.Fly.update then Ctx.Fly.update() end

        Ctx.Visuals.drawCrosshair()
        Ctx.ESP.UpdateESP(mousePos, vpX, vpY)
        Ctx.ESP.renderWorldESP()

        if globals.Aimbot.ShowFOV then
            local radius = globals.SilentAim.Enabled and globals.SilentAim.FOV or globals.Aimbot.FOV
            setRenderProperty(State.FOVCircle, "Position", mousePos)
            if fovRadius ~= radius then
                fovRadius = radius
                setRenderProperty(State.FOVCircle, "Radius", radius)
            end
            if fovColor ~= globals.Aimbot.FOVColor then
                fovColor = globals.Aimbot.FOVColor
                setRenderProperty(State.FOVCircle, "Color", fovColor)
            end
            if not fovVisible then
                fovVisible = true
                setRenderProperty(State.FOVCircle, "Visible", true)
            end
        elseif fovVisible then
            fovVisible = false
            setRenderProperty(State.FOVCircle, "Visible", false)
        end

        if globals.ZombieCircle.Enabled and LocalPlayer.Character then
            Ctx.Misc.zombieCircle()
        end

        local aimActive = globals.Aimbot.Enabled and State.AimbotActive
        local snapLines = globals.Aimbot.ShowSnapLines

        -- Snap lines follow the first player acquired inside the FOV and keep
        -- that target until it leaves/dead. No aim key required. While not
        -- aiming, rescan at 10 Hz — acquisition does not need 30 Hz — so
        -- always-on lines do not re-raycast the whole lobby every frame; the
        -- latched target's screen position is still refreshed cheaply each
        -- frame.
        local scanTargets = aimActive
        if snapLines and not aimActive then
            local now = tick()
            if now >= snapScanNext then
                scanTargets = true
                snapScanNext = now + 0.1
            end
        end

        if aimActive or snapLines then
            if scanTargets then
                State.AimbotRaycastCount = 0

                local target, targetPart = Ctx.Combat.GetClosestPlayer(mousePos)

                if aimActive and target and targetPart then
                    Ctx.Combat.AimAt(targetPart.Position, mousePos)
                end
            elseif snapLines and State.CurrentTargetPart and State.CurrentTargetPart.Parent then
                local screenPos, onScreen = WorldToScreen(State.CurrentTargetPart.Position)
                State.CurrentTargetScreenPos = onScreen and screenPos or nil
            end

            if snapLines and State.CurrentTarget and State.CurrentTargetPart and State.CurrentTargetScreenPos then
                setRenderProperty(State.SnapLine, "From",  mousePos)
                setRenderProperty(State.SnapLine, "To",    State.CurrentTargetScreenPos)
                if snapColor ~= globals.Aimbot.SnapLineColor then
                    snapColor = globals.Aimbot.SnapLineColor
                    setRenderProperty(State.SnapLine, "Color", snapColor)
                end
                if not snapVisible then
                    snapVisible = true
                    setRenderProperty(State.SnapLine, "Visible", true)
                end
            elseif snapVisible then
                snapVisible = false
                setRenderProperty(State.SnapLine, "Visible", false)
            end
        elseif snapVisible then
            snapVisible = false
            setRenderProperty(State.SnapLine, "Visible", false)
        end

        -- camPos is only consumed by the scan; skip the CFrame read when the
        -- triggerbot is off (the call itself must still run so a mid-fire
        -- disable releases the trigger).
        Ctx.Combat.RunTriggerbot(
            mousePos,
            globals.Triggerbot.Enabled and Camera.CFrame.Position or nil
        )

        State.FrameCounter += 1
        if (tick() - State.FrameTimer) >= 1 then
            State.FPS          = State.FrameCounter
            State.FrameTimer   = tick()
            State.FrameCounter = 0
        end

    end)
end

local function Cleanup()
    State.noRecoilWatchdog = false

    if Ctx.Fly and Ctx.Fly.cleanup then pcall(Ctx.Fly.cleanup) end
    if Ctx.Visuals and Ctx.Visuals.cleanupHitmarker then pcall(Ctx.Visuals.cleanupHitmarker) end
    if Ctx.ESP and Ctx.ESP.cleanupWorldESP then pcall(Ctx.ESP.cleanupWorldESP) end
    if type(Ctx.NetworkRestore) == "function" then pcall(Ctx.NetworkRestore) end

    if Ctx.Combat.cleanupPrediction then pcall(Ctx.Combat.cleanupPrediction) end

    if State.WatermarkGui then
        pcall(function() State.WatermarkGui:Destroy() end)
        State.WatermarkGui = nil
    end

    for player in next, State.ESPObjects do Ctx.ESP.RemoveESP(player) end
    for corpse  in pairs(State.CorpseESP) do Ctx.ESP.RemoveCorpseESP(corpse) end
    if Ctx.ESP.CorpseContainer and Ctx.ESP.CorpseContainer.Parent then
        Ctx.ESP.CorpseContainer:Destroy()
    end
    if Ctx.ESP and Ctx.ESP.clearDrawPool then pcall(Ctx.ESP.clearDrawPool) end

    if State.Connections.renderConn         then State.Connections.renderConn:Disconnect() end
    if State.Connections.inputBeganConn     then State.Connections.inputBeganConn:Disconnect() end
    if State.Connections.inputEndedConn     then State.Connections.inputEndedConn:Disconnect() end
    if State.Connections.cameraConn         then State.Connections.cameraConn:Disconnect() end
    if State.Connections.lightingConn       then State.Connections.lightingConn:Disconnect() end
    if State.Connections.lightingConn2      then State.Connections.lightingConn2:Disconnect() end
    if State.Connections.playerAddedConn    then State.Connections.playerAddedConn:Disconnect() end
    if State.Connections.playerRemovingConn then State.Connections.playerRemovingConn:Disconnect() end
    if Ctx.World and Ctx.World.stopWallbangTagging then
        pcall(Ctx.World.stopWallbangTagging)
    end
    if State.Connections.charAppearedConn   then State.Connections.charAppearedConn:Disconnect() end
    if State.Connections.charGunConn        then State.Connections.charGunConn:Disconnect() end
    if State.Connections.charClassConn      then State.Connections.charClassConn:Disconnect() end
    if State.Connections.charEquipResetConn then State.Connections.charEquipResetConn:Disconnect() end
    if State.Connections.fireModeEquipConn  then State.Connections.fireModeEquipConn:Disconnect() end
    if State.fireModeEquipConn              then State.fireModeEquipConn:Disconnect() end
    if State.fireModeChildConn              then State.fireModeChildConn:Disconnect() end
    if State.allFireModesConn               then State.allFireModesConn:Disconnect() end
    if State.Connections.allFireModesConn   then State.Connections.allFireModesConn:Disconnect() end
    if State.reloadEquipConn                then State.reloadEquipConn:Disconnect() end
    if State.reloadChildConn                then State.reloadChildConn:Disconnect() end
    if State.Connections.reloadEquipConn    then State.Connections.reloadEquipConn:Disconnect() end
    if State.gunEquipConn                   then State.gunEquipConn:Disconnect() end
    if State.Connections.predConn           then State.Connections.predConn:Disconnect() end
    if State.Connections.weaponCharConn     then State.Connections.weaponCharConn:Disconnect() end
    if State.Connections.infJumpConn        then State.Connections.infJumpConn:Disconnect() end
    if State.wallbangTagConn                then State.wallbangTagConn:Disconnect() end
    if State._muzzleCharConn                then State._muzzleCharConn:Disconnect() end
    if State._muzzleDescConn                then State._muzzleDescConn:Disconnect() end
    if State.fovTweenConn                   then State.fovTweenConn:Disconnect() end
    if Ctx.Combat.velTrackerConn            then Ctx.Combat.velTrackerConn:Disconnect() end
    if Ctx.Combat.recoilRenderConn          then Ctx.Combat.recoilRenderConn:Disconnect() end
    pcall(function() RunService:UnbindFromRenderStep("peripheral_no_recoil") end)

    local char = LocalPlayer.Character
    if char then
        local hrp = char:FindFirstChild("HumanoidRootPart")
        if hrp then hrp.AssemblyLinearVelocity = V3(0, 0, 0) end
    end

    table.clear(State.VisibilityCache)
    table.clear(State.HealthCache)
    table.clear(State.WeaponCache)
    table.clear(State.VelocityTracker)
    table.clear(State.AR2CharacterCache)

    do
        local ok, B = pcall(require, Services.ReplicatedStorage.Client.Libraries.Bullets)
        if ok and B and type(State.originalFire) == "function" then
            if type(isfunctionhooked) == "function" and type(restorefunction) == "function"
                and isfunctionhooked(B.Fire) then
                pcall(restorefunction, B.Fire)
            end
            if B.Fire ~= State.originalFire then
                pcall(function() B.Fire = State.originalFire end)
            end
        end
    end

    if State.triggerbotShooting then
        local ok, pc = pcall(function()
            return require(Services.ReplicatedStorage.Client.Classes.Players).get()
        end)
        if ok and pc then
            pcall(function() pc.Character.Actions.UseItem(pc.Character, "End") end)
        end
    end

    if type(cleardrawcache) == "function" then pcall(cleardrawcache) end

    State.equipAnywhere          = false
    State.triggerbotShooting     = false
    globals.NoFallDamage         = false
    State.AimbotActive           = false
    if Ctx.Combat.applyAllFireModes then
        pcall(Ctx.Combat.applyAllFireModes, false)
    end
    State.allFireModes           = false
    State.NoMuzzleFlash          = false
    State.GlobalFlinchMod        = 1
    State.vehicleModsEnabled     = false
    State.instantReloadEnabled   = false
    State.reloadHooked           = false
    State.originalOnReload       = nil
    State.allFireModesPending    = nil
    State.customLightMode        = false
    State.CurrentTarget          = nil
    State.CurrentTargetPart      = nil
    State.CurrentTargetScreenPos = nil

    Ctx.Combat.applyNoMuzzleFlash(false)
    if Ctx.Combat.cleanupNoRecoil then
        pcall(Ctx.Combat.cleanupNoRecoil)
    else
        pcall(Ctx.Combat.applyNoRecoil, 0)
    end
    Ctx.Combat.applyNoSpread(false)
    if Ctx.Combat.restoreEquipAnywhere then pcall(Ctx.Combat.restoreEquipAnywhere) end
    Ctx.Misc.setNoFootsteps(false)
    Ctx.Misc.applyNoSprintPenalty(false)
    if Ctx.Misc.applyNoFallDamage then pcall(Ctx.Misc.applyNoFallDamage, false) end
    if Ctx.Misc.applyAntiAFK then pcall(Ctx.Misc.applyAntiAFK, false) end
    if Ctx.Perks and Ctx.Perks.cleanup then pcall(Ctx.Perks.cleanup) end
    if Ctx.Melee and Ctx.Melee.cleanup then pcall(Ctx.Melee.cleanup) end
    if Ctx.Misc.applyCustomFOV then pcall(Ctx.Misc.applyCustomFOV, false) end
    Ctx.World.setSkyboxEnabled(false)
    Ctx.World.setRemoveClouds(false)
    Ctx.World.applyNoDamageTint(false)
    if Ctx.World.toggleRemoveTrees   then pcall(Ctx.World.toggleRemoveTrees, false) end
    if Ctx.World.toggleRemoveFoliage then pcall(Ctx.World.toggleRemoveFoliage, false) end
    if Ctx.World.toggleRemoveDoors   then pcall(Ctx.World.toggleRemoveDoors, false) end
    if Ctx.Visuals and Ctx.Visuals.revertAppearance then
        pcall(Ctx.Visuals.revertAppearance, State.charOriginal)
        pcall(Ctx.Visuals.revertAppearance, State.gunOriginal)
    end
    State.charEnabled = false
    State.gunEnabled  = false

    if State.AR2Lighting and State.originalLightingSetMode then
        pcall(function()
            if type(isfunctionhooked) == "function" and type(restorefunction) == "function"
                and isfunctionhooked(State.AR2Lighting.SetMode) then
                restorefunction(State.AR2Lighting.SetMode)
            end
            State.AR2Lighting.SetMode = State.originalLightingSetMode
        end)
    end

    Ctx.World.restoreLighting()
    Ctx.ESP.destroyAllVehicleESPs()

    for _, conn in ipairs(State.vehicleESPConns) do conn:Disconnect() end
    table.clear(State.vehicleESPConns)

    getgenv().CheatLoaded = nil
    getgenv().PERIPHERAL_CTX = nil
end

getgenv().CheatLoaded = true
-- Console/debug handle: live-probe modules from the executor
-- (e.g. getgenv().PERIPHERAL_CTX.Combat.getNoRecoilStatus()).
getgenv().PERIPHERAL_CTX = Ctx
Ctx.UI.SetupUI()
MainLoop()

if type(Library.OnUnload) == "function" then
    pcall(function() Library:OnUnload(Cleanup) end)
elseif type(Library.Unload) == "function" then
    local _origUnload = Library.Unload
    Library.Unload = function(...) Cleanup(); return _origUnload(Library) end
end
