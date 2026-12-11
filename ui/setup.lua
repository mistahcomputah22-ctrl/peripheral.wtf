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

    local AUTOSAVE_NAME = "autosave"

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

    -- Lightweight autosave: compare a compact signature of the live flags
    -- and only rewrite the (small) config file when something changed.
    local function flagSignature()
        local parts = {}
        for flag, value in next, Library.flags or {} do
            local kind = typeof(value)
            if kind == "boolean" then
                parts[#parts + 1] = flag .. ":" .. (value and "1" or "0")
            elseif kind == "number" then
                parts[#parts + 1] = flag .. ":" .. tostring(value)
            elseif kind == "string" then
                parts[#parts + 1] = flag .. ":" .. value
            elseif kind == "Color3" then
                parts[#parts + 1] = string.format(
                    "%s:%d,%d,%d", flag,
                    math.floor(value.R * 255 + 0.5),
                    math.floor(value.G * 255 + 0.5),
                    math.floor(value.B * 255 + 0.5)
                )
            end
        end
        -- Bind keys live on the option, not in Library.flags, so add them
        -- explicitly or a rebind alone would never trigger a save.
        for flag, option in next, Library.options or {} do
            if option.type == "bind" then
                parts[#parts + 1] = "bind:" .. flag .. ":" .. tostring(option.key)
            end
        end
        table.sort(parts)
        return table.concat(parts, "|")
    end

    local function saveAutosave()
        if State.autosaveLoading then return end
        if type(writefile) ~= "function" then return end
        if type(isfolder) == "function" and type(makefolder) == "function"
            and not isfolder(Library.foldername) then
            pcall(makefolder, Library.foldername)
        end
        pcall(function() Library:SaveConfig(AUTOSAVE_NAME) end)
    end
    Ctx.UI.SaveAutosave = saveAutosave

    local syncBindings
    local applyCombatPalette

    local function configExists(name)
        local ok, configs = pcall(function() return Library:GetConfigs() end)
        if not ok or type(configs) ~= "table" then return false end
        for _, value in ipairs(configs) do
            if value == name then return true end
        end
        return false
    end

    local function loadAutosave()
        if not configExists(AUTOSAVE_NAME) then return end
        State.autosaveLoading = true
        pcall(function() Library:LoadConfig(AUTOSAVE_NAME) end)
        syncBindings()
        task.delay(0.5, applyCombatPalette)
        task.delay(1, function()
            State.autosaveLoading = false
            syncBindings()
        end)
    end

    local function startAutosave()
        if State.autosaveStarted then return end
        if type(writefile) ~= "function" then return end
        State.autosaveStarted = true

        task.spawn(function()
            task.wait(2)
            local last = flagSignature()
            while getgenv().library == Library and getgenv().CheatLoaded do
                task.wait(2)
                local current = flagSignature()
                if current == last then
                    -- nothing changed since the last save
                elseif State.autosaveEnabled then
                    last = current
                    saveAutosave()
                else
                    last = current
                end
            end
        end)
    end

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
            Parent = gui,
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
            for _, d in next, State.ESPObjects do if d.Highlight then d.Highlight.FillTransparency = val end end
        end)
        addSlider(Chams, "ChamsOutlineTrans", "Outline Transparency", 0, 100, globals.Chams.OutlineTransparency * 100, function(v)
            local val = v / 100
            globals.Chams.OutlineTransparency = val
            for _, d in next, State.ESPObjects do if d.Highlight then d.Highlight.OutlineTransparency = val end end
        end)
        addColor(Chams, "ChamsColor", "Fill Color", globals.Chams.Color, function(v)
            globals.Chams.Color = v
            for _, d in next, State.ESPObjects do if d.Highlight then d.Highlight.FillColor = v end end
        end)
        addColor(Chams, "ChamsOutlineColor", "Outline Color", globals.Chams.OutlineColor, function(v)
            globals.Chams.OutlineColor = v
            for _, d in next, State.ESPObjects do if d.Highlight then d.Highlight.OutlineColor = v end end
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
            for _, d in pairs(State.CorpseESP) do if d.Draw then pcall(function() setrenderproperty(d.Draw, "Color", v) end) end end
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
        local crossAdvanced = {}
        local function refreshCrosshairAdvanced()
            local toggle = Library.options.CrosshairCustomize
            local show = toggle and toggle.state or false
            for _, option in ipairs(crossAdvanced) do
                if option.main then option.main.Visible = show end
            end
        end
        local function advancedCrosshair(option)
            crossAdvanced[#crossAdvanced + 1] = option
            return option
        end
        Ctx.UI.ApplyCrosshairAdvanced = refreshCrosshairAdvanced

        addToggle(Cross, "CrosshairEnabled", "Crosshair", globals.Crosshair.Enabled, function(v) globals.Crosshair.Enabled = v end)
        addColor(Cross, "CrosshairColor", "Crosshair Color", globals.Crosshair.Color, function(v) globals.Crosshair.Color = v end)
        addToggle(Cross, "CrosshairCustomize", "Customize", false, function() refreshCrosshairAdvanced() end)

        advancedCrosshair(addToggle(Cross, "CrosshairDot", "Center Dot", globals.Crosshair.Dot, function(v) globals.Crosshair.Dot = v end))
        advancedCrosshair(addToggle(Cross, "CrosshairOutline", "Outline", globals.Crosshair.Outline, function(v) globals.Crosshair.Outline = v end))
        advancedCrosshair(addToggle(Cross, "CrosshairSpin", "Spin", globals.Crosshair.Spin, function(v) globals.Crosshair.Spin = v end))
        advancedCrosshair(addToggle(Cross, "CrosshairFollowMouse", "Follow Mouse", globals.Crosshair.FollowMouse, function(v) globals.Crosshair.FollowMouse = v end))
        advancedCrosshair(addList(Cross, "CrosshairStyle", "Style", { "Cross", "Circle", "Dot", "TCross" }, globals.Crosshair.Style,
            function(v) globals.Crosshair.Style = v end))
        advancedCrosshair(addSlider(Cross, "CrosshairSize", "Size", 2, 30, globals.Crosshair.Size, function(v) globals.Crosshair.Size = v end))
        advancedCrosshair(addSlider(Cross, "CrosshairGap", "Gap", 0, 20, globals.Crosshair.Gap, function(v) globals.Crosshair.Gap = v end))
        advancedCrosshair(addSlider(Cross, "CrosshairThickness", "Thickness", 1, 5, globals.Crosshair.Thickness, function(v) globals.Crosshair.Thickness = v end, 0.25))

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

        local Quick = col1:AddSection("Autosave")
        addToggle(Quick, "AutoSaveEnabled", "Auto Save", State.autosaveEnabled ~= false, function(v)
            State.autosaveEnabled = v
            saveAutosave()
        end)
        Quick:AddButton({
            flag = "AutoSaveNow", text = "Quick Save",
            callback = function() saveAutosave() end,
        })
        Quick:AddButton({
            flag = "AutoLoadNow", text = "Quick Load",
            callback = function() loadAutosave() end,
        })

        local MenuSec = col2:AddSection("Menu")
        MenuSec:AddBind({
            flag = "MenuKeybind", text = "Menu Keybind",
            key = Enum.KeyCode.End,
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

        if Ctx.UI.ApplyCrosshairAdvanced then Ctx.UI.ApplyCrosshairAdvanced() end

        buildWatermark()
        loadAutosave()
        startAutosave()
    end

    Ctx.UI.SetupUI = SetupUI
end
