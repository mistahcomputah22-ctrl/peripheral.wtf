--!optimize 2
--!nocheck

if getgenv().CheatLoaded then
    return print('Already Loaded!')
end
getgenv().CheatLoaded = true

for _, connection in next, getconnections(game:GetService('ScriptContext').Error) do
    connection:Disable()
end

-- ui 
local JANLIB_URL = "https://garfieldscripts.xyz/ui-libs/janlib.lua"
local source = game:HttpGet(JANLIB_URL)

-- Check if HttpGet returned a valid Lua chunk
local func, loadErr = loadstring(source)
if not func then
    -- Print a preview of what the URL actually returned to help you debug
    local preview = string.sub(tostring(source), 1, 300)
    error(string.format(
        "[peripheral.wtf] janlib failed to load.\n" ..
        "URL: %s\n" ..
        "Load Error: %s\n" ..
        "Response Preview: %s",
        JANLIB_URL, tostring(loadErr), preview
    ))
end

-- Execute the library
func()

-- Grab the global it created
local Library = library or getgenv().library or _G.library
if not Library then
    error("[peripheral.wtf] janlib executed but did not create a 'library' global.")
end

local Options = Library.flags

-- [Services]
local Players           = game:GetService("Players")
local RunService        = game:GetService("RunService")
local UserInputService  = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local Lighting          = game:GetService("Lighting")
local Workspace         = game:GetService("Workspace")
local LocalPlayer       = Players.LocalPlayer

-- Camera via signal — not updated every RenderStepped frame
local Camera = Workspace.CurrentCamera
Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
    Camera = Workspace.CurrentCamera
end)

-- Math locals
local clamp  = math.clamp
local huge   = math.huge
local V2     = Vector2.new
local V3     = Vector3.new
local RGB    = Color3.fromRGB
local mfloor = math.floor
local mabs   = math.abs
local msqrt  = math.sqrt

-- Game specific
local Configs = game:GetService("ReplicatedStorage"):WaitForChild("Client"):WaitForChild("Configs")
local projectile_grav = -31.392

local function resolveModule(name: string): any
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

local function WorldToScreen(pos)
    local p, vis = Camera:WorldToViewportPoint(pos)
    local z = p.Z
    return V2(p.X, p.Y), vis and z > 0, z
end

-- ============================================================
-- PERFORMANCE CONSTANTS
-- ============================================================

-- LOD tier distances (studs)
local LOD_NEAR   = 200   -- full detail: box + HP + name + weapon + distance
local LOD_MEDIUM = 700   -- reduced: box + HP + name + distance (no weapon label)
-- beyond LOD_MEDIUM: name + HP only (box still drawn)

-- Cache TTLs
local HEALTH_TTL = 0.09  -- 90 ms between health reads (was: filtergc every frame)
local WEAPON_TTL = 0.25  -- 250 ms between equipped-weapon reads

-- Screen-space culling margin (px) — skip players fully outside viewport + margin
local CULL_MARGIN = 32

-- Pre-built draw key array — defined once, reused every frame, never GC'd
local ESP_DRAW_KEYS = {
    "BoxTop","BoxBottom","BoxLeft","BoxRight","BoxFilled",
    "CornerTLH","CornerTLV","CornerTRH","CornerTRV",
    "CornerBLH","CornerBLV","CornerBRH","CornerBRV",
    "HPBarBG","HPBar","NameDraw","WeapDraw","DistDraw","Tracer","HPLabel",
}
local ESP_KEY_COUNT = #ESP_DRAW_KEYS

-- ============================================================
-- STATE
-- ============================================================
local State = {
    FrameTimer          = tick(),
    FrameCounter        = 0,
    FPS                 = 60,
    lastWatermarkString = "",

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
    },

    RayParams           = RaycastParams.new(),
    IgnoreList          = {},
    VisibilityCache     = {},
    VisPosThreshold     = 1.0,     -- increased: 0.5 → 1.0 (fewer re-raycasts for slow targets)
    VisCacheTTL         = 0.20,    -- replaces hardcoded 0.15 everywhere
    MaxRaycastsPerFrame = 5,
    MaxAimbotRaycasts   = 5,
    RaycastCount        = 0,
    AimbotRaycastCount  = 0,
    VisibilityFrame     = 0,

    -- [NEW] Health cache — eliminates filtergc per player per frame
    HealthCache = {},  -- [userId] → {hp, mhp, t}

    -- [NEW] Weapon cache — eliminates folder read per player per frame
    WeaponCache = {},  -- [player] → {nm, eq, t}

    lightingSnapshot = {
        Brightness     = Lighting.Brightness,
        ClockTime      = Lighting.ClockTime,
        FogEnd         = Lighting.FogEnd,
        FogStart       = Lighting.FogStart,
        GlobalShadows  = Lighting.GlobalShadows,
        Ambient        = Lighting.Ambient,
        OutdoorAmbient = Lighting.OutdoorAmbient,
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
    Prediction             = { Players = {} },
    PlayerClass            = nil,
    playerClass            = nil,

    originalFire         = nil,
    originalFireFunction = nil,
    originalRecoilUpval  = nil,
    originalSpreadUpval  = nil,
    originalFireModes    = {},
    unlockFiremodes      = false,
    bulletSpeed          = 4700,
    triggerbotShooting   = false,
    perfectSilentAim     = true,

    originalPenaltyFunc  = nil,
    originalPenaltyUpval = nil,
    originalPenaltyIdx   = nil,

    instantReloadEnabled = false,
    originalOnReload     = nil,
    reloadHooked         = false,

    allFireModes       = false,
    allFireModes_table = { 'Automatic', 'Semiautomatic', 'Burst' },
    allFireModesConn   = nil,
    gunEquipConn       = nil,
    reloadEquipConn    = nil,
    fireModeEquipConn  = nil,

    equipAnywhere         = false,
    equipAnywhereHooked   = false,

    magicEnabled      = false,
    magicRange        = 1500,
    magicScanRadius   = 8,

    originalUsername = LocalPlayer.Name,
    spoofedUsername  = LocalPlayer.Name,

    charEnabled  = false,
    charColor    = Color3.fromRGB(255, 0, 0),
    charMaterial = Enum.Material.ForceField,
    charOriginal = {},

    gunEnabled   = false,
    gunColor     = Color3.fromRGB(255, 255, 255),
    gunMaterial  = Enum.Material.Plastic,
    gunOriginal  = {},

    hitSoundEnabled = false,
    hitSoundVolume  = 0.7,
    hitSound        = nil,

    hiddenTrees   = {},
    hiddenFoliage = {},

    wallbangTagConn = nil,
    wallbangTagged  = {},

    FOVCircle       = Drawing.new("Circle"),
    SnapLine        = Drawing.new("Line"),
    chLines         = {},
    hmLines         = {},
    chDot           = Drawing.new("Circle"),
    chDotOutline    = Drawing.new("Circle"),
    chCircle        = Drawing.new("Circle"),
    chCircleOutline = Drawing.new("Circle"),
    visText         = Drawing.new("Text"),
    spinAngle       = 0,
    customFOVActive = false,
    fovTweenConn    = nil,

    ESPObjects    = {},
    CorpseESP     = {},
    corpseListenerInstalled = false,
    AR2CharacterCache = {},
    VelocityTracker   = {},

    VehicleESPObjects  = {},
    vehicleESPConns    = {},

    wallbangDepth   = 80,
    wallbangFalloff = 0.6,
    wallbangMaterials = {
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

    NoDamageTint = { Enabled = false },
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
        FOVColor      = RGB(0, 0, 255),
        ShowSnapLines = false,
        SnapLineColor = RGB(0, 0, 255),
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

    Wallbang  = { Enabled = false },

    Crosshair = {
        Enabled        = true,
        Style          = "Cross",
        Size           = 8,
        Thickness      = 1.5,
        Gap            = 4,
        Color          = RGB(0, 0, 255),
        OutlineColor   = RGB(0, 0, 0),
        Outline        = true,
        Dot            = false,
        DotSize        = 2,
        Spin           = false,
        FollowMouse    = false,
        ShowVisibility = true,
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

    KillSay      = { Enabled = false },
    ZombieCircle = { Enabled = false, Radius = 8, Speed = 90 },
    zombieList      = {},
    GlobalFlinchMod = 1,
    PredictionEnabled  = false,
    BulletDropEnabled  = false,
}

local function applyProps(obj, props)
    local isRender = isrenderobj(obj)
    for k, v in pairs(props) do
        if isRender then
            setrenderproperty(obj, k, v)
        else
            obj[k] = v
        end
    end
    return obj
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

    applyProps(State.chDot, {
        Visible  = false,
        Filled   = true,
        ZIndex   = 5,
        NumSides = 16,
    })

    applyProps(State.chDotOutline, {
        Visible  = false,
        Filled   = false,
        ZIndex   = 4,
        NumSides = 16,
    })

    applyProps(State.chCircle, {
        Visible  = false,
        Filled   = false,
        ZIndex   = 5,
        NumSides = 64,
    })

    applyProps(State.chCircleOutline, {
        Visible  = false,
        Filled   = false,
        ZIndex   = 4,
        NumSides = 64,
    })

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

local hitSound = Instance.new("Sound")
hitSound.SoundId = "rbxassetid://4764109000"
hitSound.Volume  = State.hitSoundVolume
hitSound.Parent  = workspace

local function playHitSound()
    hitSound.Volume = State.hitSoundVolume
    hitSound:Play()
end

local function applyNoDamageTint(enabled)
    local damageFade = Lighting:FindFirstChild('DamageFade')
    if damageFade then damageFade.Enabled = not enabled end
end

local Skybox = Instance.new('Sky')
local Skyboxes = {
    ["Purple Nebula"]   = { SkyboxBk="rbxassetid://159454299", SkyboxDn="rbxassetid://159454296", SkyboxFt="rbxassetid://159454293", SkyboxLf="rbxassetid://159454286", SkyboxRt="rbxassetid://159454300", SkyboxUp="rbxassetid://159454288" },
    ["Neptune"]         = { SkyboxBk="rbxassetid://218955819", SkyboxDn="rbxassetid://218953419", SkyboxFt="rbxassetid://218954524", SkyboxLf="rbxassetid://218958493", SkyboxRt="rbxassetid://218957134", SkyboxUp="rbxassetid://218950090" },
    ["Redshift"]        = { SkyboxBk="rbxassetid://401664839", SkyboxDn="rbxassetid://401664862", SkyboxFt="rbxassetid://401664960", SkyboxLf="rbxassetid://401664881", SkyboxRt="rbxassetid://401664901", SkyboxUp="rbxassetid://401664936" },
    ["Aesthetic Night"] = { SkyboxBk="rbxassetid://1045964490",SkyboxDn="rbxassetid://1045964368",SkyboxFt="rbxassetid://1045964655",SkyboxLf="rbxassetid://1045964655",SkyboxRt="rbxassetid://1045964655",SkyboxUp="rbxassetid://1045962969" },
    ["Pink Daylight"]   = { SkyboxBk="rbxassetid://271042516", SkyboxDn="rbxassetid://271077243", SkyboxFt="rbxassetid://271042556", SkyboxLf="rbxassetid://271042310", SkyboxRt="rbxassetid://271042467", SkyboxUp="rbxassetid://271077958" },
    ["Setting Sun"]     = { SkyboxBk="rbxassetid://626460377", SkyboxDn="rbxassetid://626460216", SkyboxFt="rbxassetid://626460513", SkyboxLf="rbxassetid://626473032", SkyboxRt="rbxassetid://626458639", SkyboxUp="rbxassetid://626460625" },
    ["Fade Blue"]       = { SkyboxBk="rbxassetid://153695414", SkyboxDn="rbxassetid://153695352", SkyboxFt="rbxassetid://153695452", SkyboxLf="rbxassetid://153695320", SkyboxRt="rbxassetid://153695383", SkyboxUp="rbxassetid://153695471" },
    ["Elegant Morning"] = { SkyboxBk="rbxassetid://153767241", SkyboxDn="rbxassetid://153767216", SkyboxFt="rbxassetid://153767266", SkyboxLf="rbxassetid://153767200", SkyboxRt="rbxassetid://153767231", SkyboxUp="rbxassetid://153767288" },
}

local function applySkybox(name)
    local s = Skyboxes[name]
    if not s then return end
    for k, v in pairs(s) do Skybox[k] = v end
end

local _savedAtmosphere = nil
local function setSkyboxEnabled(enabled, name)
    if enabled then
        for _, child in ipairs(Lighting:GetChildren()) do
            if child:IsA("Sky") and child ~= Skybox then child:Destroy() end
        end
        local atmo = Lighting:FindFirstChildOfClass("Atmosphere")
        if atmo then
            _savedAtmosphere = { Density = atmo.Density, Offset = atmo.Offset }
            atmo.Density = 0
            atmo.Offset  = 0
        end
        applySkybox(name or "Purple Nebula")
        Skybox.Parent = Lighting
    else
        Skybox.Parent = nil
        local atmo = Lighting:FindFirstChildOfClass("Atmosphere")
        if atmo and _savedAtmosphere then
            atmo.Density = _savedAtmosphere.Density
            atmo.Offset  = _savedAtmosphere.Offset
            _savedAtmosphere = nil
        end
    end
end

local function setRemoveClouds(enabled)
    local terrain = workspace:FindFirstChildOfClass("Terrain")
    if not terrain then return end
    local clouds = terrain:FindFirstChildOfClass("Clouds")
    if enabled then
        if clouds then clouds.Enabled = false end
    else
        if clouds then clouds.Enabled = true end
    end
end

local MagicAim    = globals.MagicAim
local MagicBullet = globals.MagicBullet

local function setModelTransparency(model, value)
    for _, part in ipairs(model:GetDescendants()) do
        if part:IsA("BasePart") then
            part.LocalTransparencyModifier = value
            part.CanCollide = value < 1
        end
    end
end

local function toggleHideModels(enabled, keywords, cacheKey)
    if enabled then
        for _, obj in ipairs(workspace:GetDescendants()) do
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

local function toggleRemoveDoors(enabled)
    if enabled then
        local elements = workspace:FindFirstChild("Map")
        elements = elements and elements:FindFirstChild("Elements")
        if not elements then return end

        for _, building in ipairs(elements:GetDescendants()) do
            if building:IsA("Folder") and building.Name == "Doors" then
                for _, doorWrapper in ipairs(building:GetChildren()) do
                    if doorWrapper:IsA("Model") then
                        local doorModel = doorWrapper:FindFirstChild("Door")
                        if doorModel then
                            hiddenDoors[doorModel] = true
                            for _, part in ipairs(doorModel:GetDescendants()) do
                                if part:IsA("BasePart") then
                                    part.LocalTransparencyModifier = 1
                                    part.CanCollide = false
                                end
                            end
                        end
                    end
                end
            end
        end
    else
        for doorModel in pairs(hiddenDoors) do
            if doorModel and doorModel.Parent then
                for _, part in ipairs(doorModel:GetDescendants()) do
                    if part:IsA("BasePart") then
                        part.LocalTransparencyModifier = 0
                        part.CanCollide = true
                    end
                end
            end
        end
        table.clear(hiddenDoors)
    end
end

local function toggleRemoveTrees(enabled)
    toggleHideModels(enabled, { "tree" }, "hiddenTrees")
end

local function toggleRemoveFoliage(enabled)
    toggleHideModels(enabled, { "bush", "shrub", "foliage", "plant", "fern", "leaves", "grass" }, "hiddenFoliage")
end

local function isCharacterPart(part)
    local node = part.Parent
    while node do
        if node:FindFirstChildOfClass("Humanoid") then return true end
        node = node.Parent
    end
    return false
end

local function removeCharacterWallbangTags(model)
    for _, part in ipairs(model:GetDescendants()) do
        if part:IsA("BasePart") and CollectionService:HasTag(part, "Bullets Penetrate") then
            CollectionService:RemoveTag(part, "Bullets Penetrate")
        end
    end
end

local function tagWallbangPart(part)
    if not part:IsA("BasePart") then return end
    if isCharacterPart(part) then return end
    if CollectionService:HasTag(part, "Bullets Penetrate") then return end
    CollectionService:AddTag(part, "Bullets Penetrate")
    State.wallbangTagged[part] = true
end

local function startWallbangTagging()
    if State.wallbangTagConn then return end
    for _, part in ipairs(workspace:GetDescendants()) do
        tagWallbangPart(part)
    end
    State.wallbangTagConn = workspace.DescendantAdded:Connect(function(d)
        if d:IsA("BasePart") then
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

local function tweenNumber(from, to, duration, callback)
    local startTime = tick()
    local conn
    conn = RunService.Heartbeat:Connect(function()
        local alpha = math.clamp((tick() - startTime) / duration, 0, 1)
        callback(from + (to - from) * alpha)
        if alpha >= 1 then conn:Disconnect() end
    end)
end

local function findClearOrigin(origin, targetPos, maxRadius, targetChar)
    local rp = RaycastParams.new()
    rp.FilterType = Enum.RaycastFilterType.Exclude
    rp.FilterDescendantsInstances = { LocalPlayer.Character, targetChar }

    if not workspace:Raycast(origin, targetPos - origin, rp) then
        return origin, true
    end

    local best, bestD = origin, 0
    for i = 0, 15 do
        local yaw = (i / 16) * math.pi * 2
        for _, r in ipairs({ 2, 4, 6, 8 }) do
            local c = origin + V3(math.cos(yaw) * r, r * 0.15, math.sin(yaw) * r)
            local hit = workspace:Raycast(c, targetPos - c, rp)
            if not hit then return c, true end
            if hit.Distance > bestD then bestD = hit.Distance; best = c end
        end
    end
    return best, false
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

function State.Prediction:setEnabled(enabled)
    if State.Connections.predConn then
        State.Connections.predConn:Disconnect()
        State.Connections.predConn = nil
    end
    if not enabled then return end

    State.Connections.predConn = RunService.Heartbeat:Connect(function(dt)
        for obj, data in next, State.Prediction.Players do
            local charFolder = workspace:FindFirstChild("Characters")
            local char = (charFolder and charFolder:FindFirstChild(obj.Name)) or obj.Character
            if not char or not char.PrimaryPart then
                data.Velocity     = Vector3.zero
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
    State.Prediction.Players[obj] = { Velocity = Vector3.zero }
end

function State.Prediction:remove(obj)
    State.Prediction.Players[obj] = nil
end

function State.Prediction:velocity(obj)
    local d = State.Prediction.Players[obj]
    return d and d.Velocity or Vector3.zero
end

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
    if not State.gunEnabled then revertAppearance(State.gunOriginal); return end
    local char = LocalPlayer.Character
    if not char then return end
    local equipped = char:FindFirstChild("Equipped")
    if not equipped then return end
    for _, weapon in ipairs(equipped:GetChildren()) do
        if not weapon:IsA("Model") then continue end
        for _, part in ipairs(weapon:GetDescendants()) do
            if part:IsA("BasePart") and part.Name ~= "Handle" then
                storeOriginal(State.gunOriginal, part)
                part.Color    = State.gunColor
                part.Material = State.gunMaterial
            end
        end
    end
end

if LocalPlayer.Character then
    applyCharAppearance(LocalPlayer.Character)
end
if State.Connections.charAppearedConn then
    State.Connections.charAppearedConn:Disconnect()
end
State.Connections.charAppearedConn = LocalPlayer.CharacterAdded:Connect(applyCharAppearance)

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

if State.Connections.charGunConn then
    State.Connections.charGunConn:Disconnect()
end
State.Connections.charGunConn = LocalPlayer.CharacterAdded:Connect(hookGunEquip)
hookGunEquip()

local function restoreLighting()
    local s = State.lightingSnapshot
    if not s then return end
    Lighting.Brightness     = s.Brightness
    Lighting.ClockTime      = s.ClockTime
    Lighting.FogEnd         = s.FogEnd
    Lighting.FogStart       = s.FogStart
    Lighting.GlobalShadows  = s.GlobalShadows
    Lighting.Ambient        = s.Ambient
    Lighting.OutdoorAmbient = s.OutdoorAmbient
end

local function applyLighting()
    local s = State.lightingSnapshot
    local l = globals.Lighting
    if not s or not l then return end

    if l.FullBright then
        Lighting.Brightness     = 2
        Lighting.Ambient        = RGB(255, 255, 255)
        Lighting.OutdoorAmbient = RGB(255, 255, 255)
        Lighting.GlobalShadows  = false
    elseif l.Ambient then
        Lighting.Brightness     = s.Brightness
        Lighting.Ambient        = l.AmbientColor
        Lighting.OutdoorAmbient = l.AmbientColor
        Lighting.GlobalShadows  = s.GlobalShadows
    else
        Lighting.Brightness     = s.Brightness
        Lighting.Ambient        = s.Ambient
        Lighting.OutdoorAmbient = s.OutdoorAmbient
        Lighting.GlobalShadows  = s.GlobalShadows
    end

    Lighting.FogStart  = l.NoFog and 0       or s.FogStart
    Lighting.FogEnd    = l.NoFog and 100000  or s.FogEnd
    Lighting.ClockTime = l.CustomTime and l.TimeValue or s.ClockTime
end

local function getLightingModeValues()
    local values  = { "Main Menu" }
    local configs = game:GetService("ReplicatedStorage"):FindFirstChild("Lighting")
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
    local replicated     = game:GetService("ReplicatedStorage")
    local lightingFolder = replicated:FindFirstChild("Lighting")
    if not lightingFolder then return nil end

    local candidates = {
        lightingFolder:FindFirstChild("Cycle"),
        lightingFolder:FindFirstChild("Mode Storage"),
    }

    local clientLibs = replicated:FindFirstChild("Client")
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

if not State.AR2Lighting then
    pcall(function()
        game:GetService("StarterGui"):SetCore("SendNotification", {
            Title    = "peripheral.wtf",
            Text     = "Custom Lighting module not found",
            Duration = 5,
        })
    end)
end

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

local network = require(game:GetService("ReplicatedStorage").Client.Libraries.Network)
local oldSend = network.Send

local networkMT = getrawmetatable(network)
if networkMT and rawget(networkMT, "__namecall") then
    local oldNamecall = rawget(networkMT, "__namecall")
    setreadonly(networkMT, false)
    networkMT.__namecall = function(self, ...)
        local method = getnamecallmethod()
        if method == "Send" then
            local name = select(1, ...)
            local args  = { select(2, ...) }
            return network.Send(self, name, table.unpack(args))
        end
        return oldNamecall(self, ...)
    end
    setreadonly(networkMT, true)
end

setreadonly(network, false)
network.Send = function(self, name, ...)
    for _, banned in next, State.CrashBanPackets do if name == banned then return end end
    for _, banned in next, State.BanPackets      do if name == banned then return end end

    if name == "Camera Report" or name == "Camera CFrame Report" then
        local data = { ... }
        if data[2] == "FreeCam" or data[2] == "Default" then data[2] = "Character" end
        return oldSend(self, name, table.unpack(data))
    end

    return oldSend(self, name, ...)
end
setreadonly(network, true)

local function resolvePlayerClass()
    local ok, pc = pcall(function()
        return require(game:GetService("ReplicatedStorage").Client.Classes.Players).get()
    end)
    if ok and pc then
        State.PlayerClass = pc
        State.playerClass = pc
    end
end

resolvePlayerClass()
if State.Connections.charClassConn then State.Connections.charClassConn:Disconnect() end
State.Connections.charClassConn = LocalPlayer.CharacterAdded:Connect(resolvePlayerClass)

local function setSpoofedName(newName)
    State.spoofedUsername   = newName
    LocalPlayer.Name        = newName
    LocalPlayer.DisplayName = newName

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

local function getPlayerChar()
    local ok, pc = pcall(function()
        return require(game:GetService("ReplicatedStorage").Client.Classes.Players).get()
    end)
    if ok and pc and pc.Character then return pc.Character end

    if State.PlayerClass and State.PlayerClass.Character then
        return State.PlayerClass.Character
    end

    local uid = LocalPlayer.UserId
    for _, v in next, filtergc("table", { Keys = { "UserId", "Health", "MoveState" } }) do
        do
            local ok2, match = pcall(function()
                return rawget(v, "UserId") == uid
                    and type(rawget(v, "Health")) == "table"
                    and type(rawget(v, "MoveState")) == "string"
            end)
            if ok2 and match then return v end
        end
    end

    return nil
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

    local pos  = hrp.Position
    local step = 360 / #State.zombieList
    local angle = (tick() * globals.ZombieCircle.Speed) % 360

    for i, zombie in ipairs(State.zombieList) do
        local rot = math.rad((angle + i * step) % 360)
        zombie.HumanoidRootPart.CFrame = CFrame.new(
            pos.X + math.cos(rot) * globals.ZombieCircle.Radius,
            pos.Y,
            pos.Z + math.sin(rot) * globals.ZombieCircle.Radius
        )
    end
end

local function sendReload(id, ammoId, isInternal, magSize)
    network:Send("Character Reload Firearm Initiated",  id, ammoId)
    if isInternal then
        for _ = 1, magSize or 30 do
            network:Send("Character Reload Firearm Committed", id, ammoId)
        end
    else
        network:Send("Character Reload Firearm Committed", id, ammoId)
    end
    network:Send("Character Reload Firearm Clear", id, ammoId)
end

local function getEquippedInner()
    local char = getPlayerChar()
    if not char then return nil end
    local item = char.EquippedItem
    if not item then return nil end
    return rawget(item, "__item") or item
end

local function hookReload()
    if not State.instantReloadEnabled then return end
    local inner = getEquippedInner()
    if not inner or type(inner.OnReload) ~= "function" then return end
    if inner.__reloadHooked then return end

    local findReloadAmmo
    for i = 1, 20 do
        local ok, val = pcall(debug.getupvalue, inner.OnReload, i)
        if not ok then break end
        if type(val) == "function" then
            local ok2, info = pcall(debug.getinfo, val)
            if ok2 and info and info.name == "findReloadAmmo" then
                findReloadAmmo = val
                break
            end
        end
    end

    if not findReloadAmmo then return end

    local originalOnReload = inner.OnReload
    inner.OnReload = function(gun, charClass, itemData, ...)
        if State.instantReloadEnabled then
            local ammo = findReloadAmmo(gun, charClass, itemData)
            if ammo then
                sendReload(gun.Id, ammo.Id, gun.FireConfig and gun.FireConfig.InternalMag, gun.FireConfig and gun.FireConfig.InternalMagSize)
            end
            return true
        end
        return originalOnReload(gun, charClass, itemData, ...)
    end

    inner.__reloadHooked = true
end

local function hookReloadOnEquip()
    if State.reloadEquipConn then
        State.reloadEquipConn:Disconnect()
        State.reloadEquipConn = nil
    end
    local char = getPlayerChar()
    if not char or not char.EquipmentChanged then return end

    State.reloadEquipConn = char.EquipmentChanged:Connect(function()
        task.wait(0.1)
        hookReload()
        local inner = getEquippedInner()
        if inner and inner.Name then
            State.bulletSpeed, projectile_grav = getWeaponPhysics(inner.Name)
        end
    end)
end

hookReload()
hookReloadOnEquip()

local function applyNoSprintPenalty(enabled)
    if not enabled then
        if State.originalPenaltyFunc and State.originalPenaltyIdx then
            pcall(debug.setupvalue, State.originalPenaltyFunc, State.originalPenaltyIdx, State.originalPenaltyUpval)
        end
        State.originalPenaltyFunc  = nil
        State.originalPenaltyIdx   = nil
        State.originalPenaltyUpval = nil
        return
    end

    local found = false
    for _, v in next, filtergc("function", { IgnoreExecutor = true }) do
        if found then break end
        if not islclosure(v) then continue end
        local ok, info = pcall(getinfo, v)
        if not ok or not info then continue end

        for i = 1, 20 do
            local ok2, upval = pcall(debug.getupvalue, v, i)
            if not ok2 then break end
            if type(upval) == "number" and upval > 0.1 and upval < 1.0 then
                local ok3, name = pcall(debug.getupvaluename or function() return "" end, v, i)
                local nm = (ok3 and name or ""):lower()
                if nm:find("penalty") or nm:find("sprint") or nm:find("stamina") or nm:find("speed") then
                    State.originalPenaltyFunc  = v
                    State.originalPenaltyIdx   = i
                    State.originalPenaltyUpval = upval
                    pcall(debug.setupvalue, v, i, 0)
                    found = true
                    break
                end
            end
        end
    end

    if not found then
        local ok, pc = pcall(function()
            return require(game:GetService("ReplicatedStorage").Client.Classes.Players).get()
        end)
        if ok and pc and pc.Character then
            local char = pc.Character
            pcall(function()
                if type(rawget(char, "SprintPenalty")) == "number" then
                    rawset(char, "SprintPenalty", 0)
                end
                if type(rawget(char, "AimPenalty")) == "number" then
                    rawset(char, "AimPenalty", 0)
                end
            end)
        end
    end
end

local function applyCustomFOV(enabled, fovValue)
    if State.fovTweenConn then
        State.fovTweenConn:Disconnect()
        State.fovTweenConn = nil
    end
    State.customFOVActive = enabled
    if not enabled then return end
    State.fovTweenConn = RunService.RenderStepped:Connect(function()
        Camera.FieldOfView = fovValue
    end)
end

local function applyNoMuzzleFlash(enabled)
    local function muteFlash(char)
        if not char then return end
        for _, desc in ipairs(char:GetDescendants()) do
            if desc:IsA("ParticleEmitter") or desc:IsA("Beam") or desc:IsA("SpecialMesh") then
                local name = desc.Name:lower()
                if name:find("muzzle") or name:find("flash") or name:find("fire") or name:find("smoke") then
                    desc.Enabled = not enabled
                end
            end
        end
        char.DescendantAdded:Connect(function(desc)
            if not State.NoMuzzleFlash then return end
            if desc:IsA("ParticleEmitter") or desc:IsA("Beam") then
                local name = desc.Name:lower()
                if name:find("muzzle") or name:find("flash") or name:find("fire") or name:find("smoke") then
                    desc.Enabled = false
                end
            end
        end)
    end
    State.NoMuzzleFlash = enabled
    if LocalPlayer.Character then muteFlash(LocalPlayer.Character) end
    if State._muzzleCharConn then State._muzzleCharConn:Disconnect() end
    State._muzzleCharConn = LocalPlayer.CharacterAdded:Connect(function(char)
        task.wait(0.5)
        muteFlash(char)
    end)
end

local footstepConns = {}
local function setNoFootsteps(enabled)
    for _, c in ipairs(footstepConns) do c:Disconnect() end
    table.clear(footstepConns)
    if not enabled then return end

    local function muteChar(char)
        if not char then return end
        local function muteDesc(desc)
            if desc:IsA("Sound") then
                local name = desc.Name:lower()
                if name:find("step") or name:find("foot") or name:find("land")
                    or name:find("run") or name:find("walk") or name:find("jump") then
                    desc.Volume = 0
                end
            end
        end
        for _, desc in ipairs(char:GetDescendants()) do muteDesc(desc) end
        table.insert(footstepConns, char.DescendantAdded:Connect(muteDesc))
    end

    if LocalPlayer.Character then muteChar(LocalPlayer.Character) end
    table.insert(footstepConns, LocalPlayer.CharacterAdded:Connect(function(char)
        task.wait(0.3)
        muteChar(char)
    end))
end

LocalPlayer.CharacterAdded:Connect(function()
    State.equipAnywhereHooked = false
end)

local function IsTeammate(player)
    return LocalPlayer.Team ~= nil and player.Team == LocalPlayer.Team
end

local function getMaterialCost(material)
    return State.wallbangMaterials[material] or 1.5
end

local _wallbangExitRp = RaycastParams.new()
_wallbangExitRp.FilterType = Enum.RaycastFilterType.Whitelist

local _crosshairVisRP = RaycastParams.new()
_crosshairVisRP.FilterType = Enum.RaycastFilterType.Blacklist

local _wallbangPenetrateRP = RaycastParams.new()
_wallbangPenetrateRP.FilterType = Enum.RaycastFilterType.Blacklist

local _wallbangFilterList = { false, false }  -- [1] = LocalPlayer.Character, [2] = targetChar, [3+] = penetrated instances

local function resolveThroughWall(origin, targetPos, targetChar)
    local depth     = State.wallbangDepth
    local direction = (targetPos - origin)
    local remaining = direction.Magnitude
    local deflect   = direction.Unit
    local rayOrigin = origin
    local layers    = 0

    _wallbangFilterList[1] = LocalPlayer.Character
    _wallbangFilterList[2] = targetChar
    -- clear any previously accumulated instances beyond slot 2
    for i = 3, #_wallbangFilterList do _wallbangFilterList[i] = nil end

    local rp = _wallbangPenetrateRP
    rp.FilterDescendantsInstances = _wallbangFilterList

    while remaining > 0.5 and depth > 0 and layers < 16 do
        local result = workspace:Raycast(rayOrigin, deflect * math.min(remaining, 2000), rp)
        if not result then return true, rayOrigin + deflect * remaining, depth, deflect end

        local inst   = result.Instance
        local normal = result.Normal

        _wallbangExitRp.FilterDescendantsInstances = { inst }
        local backHit = workspace:Raycast(result.Position + deflect * 0.05, deflect * inst.Size.Magnitude, _wallbangExitRp)
        local thickness = backHit
            and (backHit.Position - result.Position).Magnitude
            or  inst.Size:Dot(normal:Abs())

        local cost = getMaterialCost(inst.Material) * thickness
        if cost > depth then return false, result.Position, 0, deflect end

        depth   -= cost
        layers  += 1

        local drift = (1 - State.wallbangFalloff) * clamp(cost / State.wallbangDepth, 0, 0.15)
        deflect = (deflect + normal * drift).Unit

        local exitPoint = (backHit and backHit.Position or result.Position) + deflect * 0.15
        remaining = (targetPos - exitPoint).Magnitude
        rayOrigin = exitPoint
        
        _wallbangFilterList[#_wallbangFilterList + 1] = inst
        -- rp already points to _wallbangFilterList; no reassignment needed
    end

    table.clear(_wallbangFilterList)   -- prevent unbounded growth across calls
    return depth > 0, rayOrigin, depth, deflect
end

local function IsVisible(targetPart, character, camPos, isAimbot)
    if not targetPart or not targetPart.Parent then
        if targetPart ~= nil then
            State.VisibilityCache[targetPart] = nil
        end
        return false
    end

    local rayPart = cloneref(targetPart)

    if globals.Wallbang.Enabled then
        local canHit, _, remainingDepth, _ = resolveThroughWall(camPos, targetPart.Position, character)
        return canHit and remainingDepth > 0
    end

    local cached = State.VisibilityCache[targetPart]

    if cached and type(cached.result) == "boolean" then
        local camMoved  = (camPos - cached.camPos).Magnitude
        local partMoved = (targetPart.Position - cached.partPos).Magnitude
        if camMoved  < State.VisPosThreshold
        and partMoved < State.VisPosThreshold
        and (tick() - cached.time) < State.VisCacheTTL then
            return cached.result
        end
    end

    if isAimbot then
        State.AimbotRaycastCount = State.AimbotRaycastCount + 1
        if State.AimbotRaycastCount > State.MaxAimbotRaycasts then
            return cached and cached.result or false
        end
    else
        State.RaycastCount = State.RaycastCount + 1
        if State.RaycastCount > State.MaxRaycastsPerFrame then
            return cached and cached.result or false
        end
    end

    State.IgnoreList[1] = LocalPlayer.Character
    State.IgnoreList[2] = character
    State.RayParams.FilterDescendantsInstances = State.IgnoreList

    local result  = Workspace:Raycast(camPos, rayPart.Position - camPos, State.RayParams)
    local visible = result == nil

    State.VisibilityCache[targetPart] = {
        result  = visible,
        camPos  = camPos,
        partPos = targetPart.Position,
        time    = tick(),
    }

    return visible
end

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

local function CreateESP(player)
    if player == LocalPlayer then return end

    local highlight = Instance.new("Highlight")
    highlight.FillColor           = globals.Chams.Color
    highlight.FillTransparency    = globals.Chams.FillTransparency
    highlight.OutlineColor        = globals.Chams.OutlineColor
    highlight.OutlineTransparency = globals.Chams.OutlineTransparency
    highlight.Enabled             = false
    highlight.Parent              = nil

    local hpBarBG = Drawing.new("Line")
    hpBarBG.Thickness = 4
    hpBarBG.Visible   = false

    local hpBar = Drawing.new("Line")
    hpBar.Thickness = 2
    hpBar.Visible   = false

    local tracer = Drawing.new("Line")
    tracer.Visible   = false
    tracer.Color     = globals.ESP.TracerColor
    tracer.Thickness = 1.5
    tracer.ZIndex    = 1

    State.ESPObjects[player] = {
        BoxTop    = makeLine(),   BoxBottom = makeLine(),
        BoxLeft   = makeLine(),   BoxRight  = makeLine(),
        BoxFilled = makeQuad(),

        CornerTLH = makeLine(2),  CornerTLV = makeLine(2),
        CornerTRH = makeLine(2),  CornerTRV = makeLine(2),
        CornerBLH = makeLine(2),  CornerBLV = makeLine(2),
        CornerBRH = makeLine(2),  CornerBRV = makeLine(2),

        HPBarBG  = hpBarBG,
        HPBar    = hpBar,

        NameDraw = makeText(13, 5),
        WeapDraw = makeText(12, 5),
        DistDraw = makeText(12, 5),

        Tracer    = tracer,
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
    }
end

local CorpseContainer = Instance.new("ScreenGui")
CorpseContainer.Name             = "CorpseESP"
CorpseContainer.ResetOnSpawn     = false
CorpseContainer.ZIndexBehavior   = Enum.ZIndexBehavior.Sibling
CorpseContainer.Parent           = LocalPlayer.PlayerGui

local function createTextLabel(color)
    local label = Instance.new("TextLabel")
    label.BackgroundTransparency = 1
    label.TextColor3             = color
    label.TextStrokeTransparency = 0.5
    label.TextSize               = 13
    label.Font                   = Enum.Font.Gotham
    label.Visible                = false
    label.TextXAlignment         = Enum.TextXAlignment.Center
    label.TextYAlignment         = Enum.TextYAlignment.Center
    label.Size                   = UDim2.new(0, 200, 0, 20)
    return label
end

local function addCorpseESP(corpse)
    if corpse.Name == "Zombie" or corpse.Name:sub(1, 8) == "Infected" then return end
    if State.CorpseESP[corpse] then return end

    if not State.ESPObjects[Players:FindFirstChild(corpse.Name)] then return end

    if not corpse.PrimaryPart then
        task.spawn(function()
            repeat task.wait() until corpse.PrimaryPart or not corpse.Parent
            if corpse.Parent then addCorpseESP(corpse) end
        end)
        return
    end

    local label = createTextLabel(RGB(255, 60, 60))
    label.Parent = CorpseContainer

    State.CorpseESP[corpse] = { Label = label, Name = corpse.Name }
end

local function RemoveCorpseESP(corpse)
    local data = State.CorpseESP[corpse]
    if not data then return end
    if data.Label and data.Label.Parent then data.Label:Destroy() end
    State.CorpseESP[corpse] = nil
end

local corpseListenerInstalled = false
local function setupCorpseListener()
    if corpseListenerInstalled then return end
    local corps = Workspace:FindFirstChild("Corpses")
    if not corps then return end
    corpseListenerInstalled = true
    for _, corpse in ipairs(corps:GetChildren()) do addCorpseESP(corpse) end
    corps.ChildAdded:Connect(addCorpseESP)
    corps.ChildRemoved:Connect(RemoveCorpseESP)
    corps.AncestryChanged:Connect(function()
        if not corps.Parent then corpseListenerInstalled = false end
    end)
end

Workspace.ChildAdded:Connect(function(child)
    if child.Name == "Corpses" then
        task.wait(0.1)
        setupCorpseListener()
    end
end)

setupCorpseListener()

local function createVehicleESP(vehicle)
    if State.VehicleESPObjects[vehicle] then return end
    State.VehicleESPObjects[vehicle] = applyProps(Drawing.new("Text"), {
        Size         = 14,
        Font         = 2,
        Center       = true,
        Outline      = true,
        OutlineColor = RGB(0, 0, 0),
        ZIndex       = 10,
        Visible      = false,
    })
end

local function destroyVehicleESP(vehicle)
    local text = State.VehicleESPObjects[vehicle]
    if not text then return end
    pcall(function() text:Remove() end)
    State.VehicleESPObjects[vehicle] = nil
end

local function destroyAllVehicleESPs()
    for vehicle in next, State.VehicleESPObjects do
        destroyVehicleESP(vehicle)
    end
end

local function initVehicleESP()
    local vehicles = Workspace:FindFirstChild("Vehicles")
    if not vehicles then return end

    for _, conn in ipairs(State.vehicleESPConns) do pcall(function() conn:Disconnect() end) end
    table.clear(State.vehicleESPConns)

    table.insert(State.vehicleESPConns, vehicles.ChildAdded:Connect(createVehicleESP))
    table.insert(State.vehicleESPConns, vehicles.ChildRemoved:Connect(function(vehicle)
        destroyVehicleESP(vehicle)
        State.vehicleConfigCache[vehicle] = nil
    end))

    for _, vehicle in ipairs(vehicles:GetChildren()) do createVehicleESP(vehicle) end
end

task.spawn(function()
    local attempts = 0
    repeat
        task.wait(1)
        attempts += 1
        if Workspace:FindFirstChild("Vehicles") then initVehicleESP(); break end
    until attempts >= 30
end)

Workspace.ChildAdded:Connect(function(child)
    if child.Name == "Vehicles" then task.wait(0.1); initVehicleESP() end
end)

Workspace.ChildRemoved:Connect(function(child)
    if child.Name == "Vehicles" then
        destroyAllVehicleESPs()
        for _, conn in ipairs(State.vehicleESPConns) do pcall(function() conn:Disconnect() end) end
        table.clear(State.vehicleESPConns)
    end
end)

local function RemoveESP(player)
    local data = State.ESPObjects[player]
    if not data then return end

    if data.CharacterAddedConn    then data.CharacterAddedConn:Disconnect() end
    if data.CharacterRemovingConn then data.CharacterRemovingConn:Disconnect() end
    if data.ChildAddedConn        then data.ChildAddedConn:Disconnect() end
    if data.FolderRemovedConn     then data.FolderRemovedConn:Disconnect() end

    if data.Root      then pcall(cache.invalidate, data.Root) end
    if data.Head      then pcall(cache.invalidate, data.Head) end
    if data.Highlight then data.Highlight:Destroy() end

    for _, key in ipairs(ESP_DRAW_KEYS) do
        if data[key] and isrenderobj(data[key]) then
            setrenderproperty(data[key], "Visible", false)
            data[key]:Remove()
        end
    end

    State.ESPObjects[player] = nil

    -- Clean up caches for this player
    State.HealthCache[player.UserId] = nil
    State.WeaponCache[player]        = nil
end

local function SetupChams(player)
    if player == LocalPlayer then return end

    local function findCharModel(playerRef)
        local charFolder = Workspace:FindFirstChild("Characters")
        if charFolder then
            local byName = charFolder:FindFirstChild(playerRef.Name)
            if byName and byName:IsA("Model") then return cloneref(byName) end
            for _, model in ipairs(charFolder:GetChildren()) do
                if model:IsA("Model") then
                    local plr = Players:GetPlayerFromCharacter(model)
                    if plr == playerRef then return cloneref(model) end
                end
            end
        end
        return playerRef.Character and cloneref(playerRef.Character) or nil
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
        if data.Root and data.Root.Parent and newRoot then pcall(cache.replace, data.Root, newRoot) end
        if data.Head and data.Head.Parent and newHead then pcall(cache.replace, data.Head, newHead) end
        data.Character = character
        data.Humanoid  = character:FindFirstChildOfClass("Humanoid")
        data.Root      = newRoot
        data.Head      = newHead
        if data.Highlight then
            data.Highlight.Parent  = character
            data.Highlight.Enabled = globals.Chams.Enabled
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
            data.Highlight.Enabled = false
            data.Highlight.Parent  = nil
        end
        -- Invalidate caches on character removal so health reads fresh on respawn
        State.HealthCache[player.UserId] = nil
        State.WeaponCache[player]        = nil
    end

    local data = State.ESPObjects[player]
    if not data then return end

    if data.CharacterAddedConn    then data.CharacterAddedConn:Disconnect() end
    if data.CharacterRemovingConn then data.CharacterRemovingConn:Disconnect() end

    data.CharacterAddedConn    = player.CharacterAdded:Connect(function(char)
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
                if not child:IsA("Model") then return end
                if Players:GetPlayerFromCharacter(child) == player then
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
    CreateESP(player)
    SetupChams(player)
end

for _, player in ipairs(Players:GetPlayers()) do setupPlayerESP(player) end

Players.PlayerAdded:Connect(function(player)
    Library:Notify(player.Name .. " joined the server", 4)
    task.wait(0.5)
    setupPlayerESP(player)
end)

Players.PlayerRemoving:Connect(function(player)
    Library:Notify(player.Name .. " left the server", 4)
    RemoveESP(player)
    -- Caches already cleared in RemoveESP, but guard here too
    State.HealthCache[player.UserId] = nil
    State.WeaponCache[player]        = nil
end)

local function rebuildAR2CharacterCache()
    table.clear(State.AR2CharacterCache)
    for _, obj in next, filtergc("table", { Keys = { "UserId", "Health", "IsDead" } }) do
        do
            local uid    = rawget(obj, "UserId")
            local health = rawget(obj, "Health")
            local isDead = rawget(obj, "IsDead")
            local rootRef = rawget(obj, "RootPart") or rawget(obj, "HumanoidRootPart")
            if typeof(rootRef) == "Instance" and not cache.iscached(rootRef) then continue end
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
    end
    -- Rebuild also invalidates stale health cache entries so they re-read from new AR2 data
    table.clear(State.HealthCache)
end

-- Defer initial build so it doesn't block the main thread at load time
task.defer(rebuildAR2CharacterCache)

local cacheRebuildPending = false
local function scheduleRebuildCache(delay)
    if cacheRebuildPending then return end
    cacheRebuildPending = true
    task.delay(delay, function()
        rebuildAR2CharacterCache()
        cacheRebuildPending = false
    end)
end

Players.PlayerAdded:Connect(function()   scheduleRebuildCache(1.0) end)
Players.PlayerRemoving:Connect(function() scheduleRebuildCache(0.1) end)

-- ============================================================
-- HEALTH CACHE  — eliminates filtergc per player per frame
-- ============================================================
local function getCachedHealth(player, data, ar2Char)
    local uid = player.UserId
    local now = tick()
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

    -- Fallback: Roblox Humanoid (no filtergc)
    if hp == 0 and data.Humanoid then
        hp  = data.Humanoid.Health
        mhp = data.Humanoid.MaxHealth
    end

    mhp = math.max(mhp, 1)
    hp  = clamp(hp, 0, mhp)
    State.HealthCache[uid] = { hp = hp, mhp = mhp, t = now }
    return hp, mhp
end

-- ============================================================
-- WEAPON CACHE  — eliminates folder read per player per frame
-- ============================================================
local function getCachedWeapon(player, character)
    local now = tick()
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
    State.WeaponCache[player] = { nm = nm, eq = eq, t = now }
    return nm, eq
end

-- ============================================================
-- UPDATE ESP  — full rewrite
-- Changes vs original:
--   • Per-frame config vars cached at top (boxColor, etc.)
--   • Component-wise vector math in hot path (no Vector3 alloc)
--   • Screen-space culling with CULL_MARGIN before any drawing
--   • LOD system: LOD 1 (≤200) full / LOD 2 (≤700) no weapon / LOD 3 far = name+HP
--   • getCachedHealth replaces per-frame filtergc O(n*m) scan
--   • getCachedWeapon replaces per-frame folder read
--   • ESP_DRAW_KEYS used in hideAll (pre-built, no per-call alloc)
--   • VisCacheTTL from State instead of hardcoded literal
--   • Periodic cache cleanup every 300 frames (was 600)
--   • Distance-based text alpha fade
-- ============================================================
local function UpdateESP(mousePos, vpX, vpY)
    local maxDist   = globals.ESP.MaxDistance
    local maxDistSq = maxDist * maxDist
    local camCF     = Camera.CFrame
    local camPos    = camCF.Position
    local lx        = camCF.LookVector.X
    local ly        = camCF.LookVector.Y
    local lz        = camCF.LookVector.Z

    -- Pre-cache frequently read config values — avoids table lookup per player
    local showBox     = globals.ESP.Box
    local showFilled  = globals.ESP.BoxFilled
    local showCorner  = globals.ESP.CornerBox
    local showHPBar   = globals.ESP.HealthBar
    local showHPText  = globals.ESP.HealthText
    local showName    = globals.ESP.ShowName
    local showWeapon  = globals.ESP.EquippedItem
    local showDist    = globals.ESP.ShowDistance
    local showTracers = globals.ESP.Tracers
    local showChams   = globals.Chams.Enabled
    local boxColor    = globals.ESP.BoxColor
    local cornerColor = globals.ESP.CornerColor
    local nameColor   = globals.ESP.NameColor
    local tracerColor = globals.ESP.TracerColor
    local tracerOrig  = globals.ESP.TracerOrigin
    local hpLow       = globals.ESP.HealthLowColor
    local hpNorm      = globals.ESP.HealthNormalColor
    local chamsFill   = globals.Chams.FillTransparency
    local chamsColor  = globals.Chams.Color
    local chamsOutC   = globals.Chams.OutlineColor
    local chamsOutT   = globals.Chams.OutlineTransparency
    local chamsVis    = globals.Chams.VisibleOnly
    local chamsTeam   = globals.Chams.TeamCheck

    local function hideAll(data)
        for i = 1, ESP_KEY_COUNT do
            local obj = data[ESP_DRAW_KEYS[i]]
            if obj and isrenderobj(obj) then
                setrenderproperty(obj, "Visible", false)
            end
        end
        if data.Highlight then data.Highlight.Enabled = false end
    end

    if not globals.ESP.Enabled then
        for _, data in next, State.ESPObjects do hideAll(data) end
        return
    end

    State.RaycastCount       = 0
    State.AimbotRaycastCount = 0
    State.VisibilityFrame   += 1

    -- Periodic maintenance: clean stale visibility and cache entries
    if State.VisibilityFrame % 300 == 0 then
        local now = tick()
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

    for player, data in next, State.ESPObjects do
        if not (data.Character and data.Character.Parent
            and data.Humanoid  and data.Humanoid.Health > 0
            and data.Root      and data.Root.Parent
            and data.Head      and data.Head.Parent) then
            hideAll(data); continue
        end

        local root      = data.Root
        local humanoid  = data.Humanoid
        local character = data.Character
        local head      = data.Head

        -- Component-wise delta — avoids one Vector3 allocation per player
        local ok, rootPos = pcall(function() return root.Position end)
        if not ok or not rootPos then hideAll(data); continue end

        local dx = rootPos.X - camPos.X
        local dy = rootPos.Y - camPos.Y
        local dz = rootPos.Z - camPos.Z

        local distSq = dx*dx + dy*dy + dz*dz
        local dotFwd = dx*lx  + dy*ly  + dz*lz

        -- Frustum cull: behind camera or beyond max distance
        if distSq > maxDistSq or humanoid.Health <= 0 or dotFwd < 0 then
            hideAll(data); continue
        end

        local distance = msqrt(distSq)

        -- LOD tier
        local lod = (distance < LOD_NEAR) and 1
                 or (distance < LOD_MEDIUM) and 2
                 or 3

        -- Distance-based alpha fade for text (further = more transparent)
        local textAlpha = (lod == 1) and 1.0 or (lod == 2) and 0.88 or 0.72

        -- Chams
        if showChams then
            local useChams = true
            if chamsTeam and IsTeammate(player)                              then useChams = false end
            if chamsVis  and not IsVisible(head, character, camPos, false)   then useChams = false end
            data.Highlight.FillColor           = chamsColor
            data.Highlight.FillTransparency    = chamsFill
            data.Highlight.OutlineColor        = chamsOutC
            data.Highlight.OutlineTransparency = chamsOutT
            data.Highlight.Enabled             = useChams
        else
            data.Highlight.Enabled = false
        end

        -- Project bounding box — single call pair per player
        local topRaw    = Camera:WorldToViewportPoint(rootPos + V3(0,  3.00, 0))
        local botRaw    = Camera:WorldToViewportPoint(rootPos - V3(0,  2.36, 0))

        if topRaw.Z <= 0 or botRaw.Z <= 0 then hideAll(data); continue end

        local topX, topY = topRaw.X, topRaw.Y
        local botX, botY = botRaw.X, botRaw.Y

        -- Screen-space culling: entirely outside viewport + margin
        local height = mabs(botY - topY)
        local width  = height * 0.5
        local left   = topX - width * 0.5
        local right  = topX + width * 0.5

        if right < -CULL_MARGIN or left  > vpX + CULL_MARGIN
        or botY  < -CULL_MARGIN or topY  > vpY + CULL_MARGIN then
            hideAll(data); continue
        end

        local cx  = topX
        local top = topY
        local bot = botY

        -- BOX
        if showBox then
            setrenderproperty(data.BoxTop,    "From", V2(left, top));  setrenderproperty(data.BoxTop,    "To", V2(right, top)); setrenderproperty(data.BoxTop,    "Color", boxColor); setrenderproperty(data.BoxTop,    "Visible", true)
            setrenderproperty(data.BoxBottom, "From", V2(left, bot));  setrenderproperty(data.BoxBottom, "To", V2(right, bot)); setrenderproperty(data.BoxBottom, "Color", boxColor); setrenderproperty(data.BoxBottom, "Visible", true)
            setrenderproperty(data.BoxLeft,   "From", V2(left, top));  setrenderproperty(data.BoxLeft,   "To", V2(left,  bot)); setrenderproperty(data.BoxLeft,   "Color", boxColor); setrenderproperty(data.BoxLeft,   "Visible", true)
            setrenderproperty(data.BoxRight,  "From", V2(right, top)); setrenderproperty(data.BoxRight,  "To", V2(right, bot)); setrenderproperty(data.BoxRight,  "Color", boxColor); setrenderproperty(data.BoxRight,  "Visible", true)
        else
            setrenderproperty(data.BoxTop,    "Visible", false)
            setrenderproperty(data.BoxBottom, "Visible", false)
            setrenderproperty(data.BoxLeft,   "Visible", false)
            setrenderproperty(data.BoxRight,  "Visible", false)
        end

        -- BOX FILLED
        if showFilled then
            setrenderproperty(data.BoxFilled, "PointA",  V2(left,  top))
            setrenderproperty(data.BoxFilled, "PointB",  V2(right, top))
            setrenderproperty(data.BoxFilled, "PointC",  V2(right, bot))
            setrenderproperty(data.BoxFilled, "PointD",  V2(left,  bot))
            setrenderproperty(data.BoxFilled, "Color",   boxColor)
            setrenderproperty(data.BoxFilled, "Visible", true)
        else
            setrenderproperty(data.BoxFilled, "Visible", false)
        end

        -- CORNER BOX
        if showCorner then
            local cw = math.max(height * 0.07, (right - left) * 0.25)
            local ch = math.max(height * 0.07, (bot   - top)  * 0.25)
            local function corner(obj, fx, fy, tx, ty)
                setrenderproperty(obj, "From",    V2(fx, fy))
                setrenderproperty(obj, "To",      V2(tx, ty))
                setrenderproperty(obj, "Color",   cornerColor)
                setrenderproperty(obj, "Visible", true)
            end
            corner(data.CornerTLH, left,  top,     left+cw,  top)
            corner(data.CornerTLV, left,  top,     left,     top+ch)
            corner(data.CornerTRH, right, top,     right-cw, top)
            corner(data.CornerTRV, right, top,     right,    top+ch)
            corner(data.CornerBLH, left,  bot,     left+cw,  bot)
            corner(data.CornerBLV, left,  bot,     left,     bot-ch)
            corner(data.CornerBRH, right, bot,     right-cw, bot)
            corner(data.CornerBRV, right, bot,     right,    bot-ch)
        else
            setrenderproperty(data.CornerTLH, "Visible", false); setrenderproperty(data.CornerTLV, "Visible", false)
            setrenderproperty(data.CornerTRH, "Visible", false); setrenderproperty(data.CornerTRV, "Visible", false)
            setrenderproperty(data.CornerBLH, "Visible", false); setrenderproperty(data.CornerBLV, "Visible", false)
            setrenderproperty(data.CornerBRH, "Visible", false); setrenderproperty(data.CornerBRV, "Visible", false)
        end

        -- HEALTH (uses cache — no filtergc per frame)
        if showHPBar or showHPText then
            local ar2Char  = State.AR2CharacterCache[player.UserId]
            local hp, mhp  = getCachedHealth(player, data, ar2Char)
            local ratio    = hp / mhp
            local hpCol    = hpLow:Lerp(hpNorm, ratio)

            if showHPBar then
                local barX   = left - 6
                local barH   = bot - top
                local fillH  = barH * ratio
                local fillTop = bot - fillH

                setrenderproperty(data.HPBarBG, "From",      V2(barX, top))
                setrenderproperty(data.HPBarBG, "To",        V2(barX, bot))
                setrenderproperty(data.HPBarBG, "Color",     RGB(0, 0, 0))
                setrenderproperty(data.HPBarBG, "Thickness", 5)
                setrenderproperty(data.HPBarBG, "Visible",   true)

                setrenderproperty(data.HPBar, "From",      V2(barX, fillTop))
                setrenderproperty(data.HPBar, "To",        V2(barX, bot))
                setrenderproperty(data.HPBar, "Color",     hpCol)
                setrenderproperty(data.HPBar, "Thickness", 3)
                setrenderproperty(data.HPBar, "Visible",   true)
            else
                setrenderproperty(data.HPBarBG, "Visible", false)
                setrenderproperty(data.HPBar,   "Visible", false)
            end

            if showHPText then
                if not data.HPLabel then
                    data.HPLabel = applyProps(Drawing.new("Text"), {
                        Size = 11, Font = 2, Center = true, Outline = true,
                        OutlineColor = RGB(0, 0, 0), ZIndex = 5,
                    })
                end
                setrenderproperty(data.HPLabel, "Text",         mfloor(hp) .. "/" .. mfloor(mhp))
                setrenderproperty(data.HPLabel, "Color",        RGB(255, 255, 255))
                setrenderproperty(data.HPLabel, "Transparency", 1 - textAlpha)
                setrenderproperty(data.HPLabel, "Position",     V2(left - 18, top + (bot - top) * 0.5 - 5))
                setrenderproperty(data.HPLabel, "Visible",      true)
            elseif data.HPLabel then
                setrenderproperty(data.HPLabel, "Visible", false)
            end
        else
            setrenderproperty(data.HPBarBG, "Visible", false)
            setrenderproperty(data.HPBar,   "Visible", false)
            if data.HPLabel then setrenderproperty(data.HPLabel, "Visible", false) end
        end

        -- NAME
        if showName then
            setrenderproperty(data.NameDraw, "Text",         player.Name)
            setrenderproperty(data.NameDraw, "Color",        RGB(255, 255, 255))
            setrenderproperty(data.NameDraw, "Transparency", 1 - textAlpha)
            setrenderproperty(data.NameDraw, "Position",     V2(cx, top - 16))
            setrenderproperty(data.NameDraw, "Visible",      true)
        else
            setrenderproperty(data.NameDraw, "Visible", false)
        end

        -- WEAPON + DISTANCE  (weapon hidden at LOD 3 to reduce draw calls on distant targets)
        local labelY       = bot + 2
        local showWeapHere = showWeapon and lod <= 2

        if showWeapHere then
            local nm, eq = getCachedWeapon(player, character)
            setrenderproperty(data.WeapDraw, "Text",         nm)
            setrenderproperty(data.WeapDraw, "Color",        RGB(255, 255, 255))
            setrenderproperty(data.WeapDraw, "Transparency", 1 - textAlpha)
            setrenderproperty(data.WeapDraw, "Position",     V2(cx, labelY))
            setrenderproperty(data.WeapDraw, "Visible",      true)
            labelY = labelY + 13
        else
            setrenderproperty(data.WeapDraw, "Visible", false)
        end

        if showDist then
            setrenderproperty(data.DistDraw, "Text",         mfloor(distance) .. "m")
            setrenderproperty(data.DistDraw, "Color",        RGB(255, 255, 255))
            setrenderproperty(data.DistDraw, "Transparency", 1 - textAlpha)
            setrenderproperty(data.DistDraw, "Position",     V2(cx, labelY))
            setrenderproperty(data.DistDraw, "Visible",      true)
        else
            setrenderproperty(data.DistDraw, "Visible", false)
        end

        -- TRACERS
        if showTracers then
            local rootSP, rootOn = WorldToScreen(rootPos)
            if rootOn then
                local ox, oy = vpX * 0.5, vpY
                if     tracerOrig == "Center" then ox = vpX * 0.5; oy = vpY * 0.5
                elseif tracerOrig == "Mouse"  then ox = mousePos.X; oy = mousePos.Y
                elseif tracerOrig == "Top"    then ox = vpX * 0.5; oy = 0 end
                setrenderproperty(data.Tracer, "From",    V2(ox, oy))
                setrenderproperty(data.Tracer, "To",      V2(rootSP.X, rootSP.Y))
                setrenderproperty(data.Tracer, "Color",   tracerColor)
                setrenderproperty(data.Tracer, "Visible", true)
            else
                setrenderproperty(data.Tracer, "Visible", false)
            end
        else
            setrenderproperty(data.Tracer, "Visible", false)
        end
    end
end

-- ============================================================
-- CROSSHAIR  — duplicate enabled-check removed
-- ============================================================
local function drawCrosshair()
    if not globals.Crosshair.Enabled then
        for _, l in ipairs(State.chLines) do setrenderproperty(l, "Visible", false) end
        setrenderproperty(State.chDot,           "Visible", false)
        setrenderproperty(State.chDotOutline,    "Visible", false)
        setrenderproperty(State.chCircle,        "Visible", false)
        setrenderproperty(State.chCircleOutline, "Visible", false)
        setrenderproperty(State.visText,         "Visible", false)
        return
    end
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

    for _, l in ipairs(State.chLines) do setrenderproperty(l, "Visible", false) end
    setrenderproperty(State.chDot,           "Visible", false)
    setrenderproperty(State.chDotOutline,    "Visible", false)
    setrenderproperty(State.chCircle,        "Visible", false)
    setrenderproperty(State.chCircleOutline, "Visible", false)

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
            { V2(-s-g, 0), V2(-g, 0) },
            { V2(g, 0),    V2(s+g, 0) },
            { V2(0, -s-g), V2(0, -g) },
            { V2(0, g),    V2(0, s+g) },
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
        local data     = State.CurrentTarget and State.ESPObjects[State.CurrentTarget]
        local char     = data and data.Character
        local checkPart = (data and data.Head) or State.CurrentTargetPart

        local filterList = { LocalPlayer.Character }
        if char then filterList[#filterList + 1] = char end
        _crosshairVisRP.FilterDescendantsInstances = filterList
        local rp = _crosshairVisRP

        local camPos = Camera.CFrame.Position
        local result = workspace:Raycast(camPos, checkPart.Position - camPos, rp)
        local visible = result == nil

        setrenderproperty(State.visText, "Position", V2(center.X, center.Y + s + g + 25))
        setrenderproperty(State.visText, "Text",     visible and "Visible" or "Not visible")
        setrenderproperty(State.visText, "Color",    visible and RGB(0,255,0) or RGB(255,0,0))
        setrenderproperty(State.visText, "Visible",  true)
    else
        setrenderproperty(State.visText, "Visible", false)
    end
end

local function sendKillSay(chatLib, victimName)
    if not globals.KillSay.Enabled then return end
    local text = string.format(State.KillInsults[math.random(1, #State.KillInsults)], victimName)
    task.delay(0.2, function()
        if chatLib and chatLib.Send then
            pcall(chatLib.Send, chatLib, text)
        else
            local remote    = game:GetService("ReplicatedStorage"):FindFirstChild("DefaultChatSystemChatEvents")
            local sayRemote = remote and remote:FindFirstChild("SayMessageRequest")
            if sayRemote then pcall(sayRemote.FireServer, sayRemote, text, "All") end
        end
    end)
end

local charToPlayer = {}
Players.PlayerAdded:Connect(function(p)
    p.CharacterAdded:Connect(function(c) charToPlayer[c] = p end)
end)
Players.PlayerRemoving:Connect(function(p)
    if p.Character then charToPlayer[p.Character] = nil end
end)

local function updateVelocityTracker()
    local chars = Workspace:FindFirstChild("Characters")
    if not chars then return end

    for _, model in ipairs(chars:GetChildren()) do
        local player = charToPlayer[model]
        if not player or player == LocalPlayer then continue end
        local hrp = model:FindFirstChild("HumanoidRootPart")
        if not hrp then continue end

        local uid = player.UserId
        local now = tick()

        if not State.VelocityTracker[uid] then
            State.VelocityTracker[uid] = {
                lastPos        = hrp.Position,
                lastTick       = now,
                smoothed       = V3(0,0,0),
                prevSmoothed   = V3(0,0,0),
                strafeDetected = false,
            }
            continue
        end

        local dt = now - State.VelocityTracker[uid].lastTick
        if dt < 0.01 then continue end

        local rawVel = (hrp.Position - State.VelocityTracker[uid].lastPos) / dt
        State.VelocityTracker[uid].lastPos  = hrp.Position
        State.VelocityTracker[uid].lastTick = now

        local prev        = State.VelocityTracker[uid].smoothed
        local newSmoothed = prev * 0.55 + rawVel * 0.45

        local horizVel = V3(newSmoothed.X, 0, newSmoothed.Z)
        if horizVel.Magnitude > 23 then
            horizVel    = horizVel.Unit * 23
            newSmoothed = V3(horizVel.X, newSmoothed.Y, horizVel.Z)
        end
        newSmoothed = V3(newSmoothed.X, clamp(newSmoothed.Y, -80, 80), newSmoothed.Z)

        local strafeX = prev.X ~= 0 and (newSmoothed.X / prev.X) < -0.3
        local strafeZ = prev.Z ~= 0 and (newSmoothed.Z / prev.Z) < -0.3
        State.VelocityTracker[uid].strafeDetected = strafeX or strafeZ

        local finalVel = newSmoothed
        if strafeX then finalVel = V3(finalVel.X * 0.3, finalVel.Y, finalVel.Z) end
        if strafeZ then finalVel = V3(finalVel.X, finalVel.Y, finalVel.Z * 0.3) end

        State.VelocityTracker[uid].prevSmoothed = prev
        State.VelocityTracker[uid].smoothed     = finalVel
    end
end

local velTrackerConn = RunService.Heartbeat:Connect(updateVelocityTracker)

local function getSmoothedVelocity(player)
    local t = State.VelocityTracker[player.UserId]
    return t and t.smoothed or V3(0,0,0)
end

local function isStrafing(player)
    local t = State.VelocityTracker[player.UserId]
    return t and t.strafeDetected or false
end

local MAGIC_VIS_PARAMS = RaycastParams.new()
MAGIC_VIS_PARAMS.FilterType = Enum.RaycastFilterType.Blacklist

local function resolveMagicAim(origin, bulletSpeed)
    if not MagicAim.on then return nil, nil end

    local camPos   = Camera.CFrame.Position
    local mousePos = UserInputService:GetMouseLocation()
    local bestDist = huge
    local bestPart, bestModel

    local Characters = Workspace:FindFirstChild("Characters")
    if not Characters then return nil, nil end

    for _, model in ipairs(Characters:GetChildren()) do
        local plr = Players:GetPlayerFromCharacter(model)
        if plr == LocalPlayer then continue end
        local hum = model:FindFirstChildOfClass("Humanoid")
        if not hum or hum.Health <= 0 then continue end

        local part = model:FindFirstChild(MagicAim.part)
            or model:FindFirstChild("Head")
            or model:FindFirstChild("HumanoidRootPart")
        if not part then continue end

        local dist3D = (part.Position - camPos).Magnitude
        if dist3D > MagicAim.maxDist then continue end

        if MagicAim.visCheck then
            MAGIC_VIS_PARAMS.FilterDescendantsInstances = { LocalPlayer.Character, model }
            if Workspace:Raycast(camPos, part.Position - camPos, MAGIC_VIS_PARAMS) then continue end
        end

        if not MagicAim.ignoreFov then
            local sp, on = Camera:WorldToViewportPoint(part.Position)
            if not on then continue end
            local sd = (V2(sp.X, sp.Y) - mousePos).Magnitude
            if sd > MagicAim.fov or sd >= bestDist then continue end
            bestDist = sd; bestPart = part; bestModel = model
        else
            if dist3D >= bestDist then continue end
            bestDist = dist3D; bestPart = part; bestModel = model
        end
    end

    if not bestPart then return nil, nil end
    if math.random(1, 100) > MagicAim.redirectChance then return nil, nil end

    local speed   = MagicAim.bulletSpeed > 0 and MagicAim.bulletSpeed or bulletSpeed
    local absGrav = mabs(projectile_grav)
    local finalPos = bestPart.Position

    if MagicAim.dropComp then
        local plr = Players:GetPlayerFromCharacter(bestModel)
        local vel = V3(0, 0, 0)
        if plr then
            local tr = State.VelocityTracker[plr.UserId]
            if tr then vel = tr.smoothed end
        end

        local tFlight = (finalPos - origin).Magnitude / speed
        for _ = 1, 64 do
            local predicted = finalPos + vel * tFlight
            local drop      = globals.BulletDropEnabled and (0.5 * absGrav * tFlight * tFlight) or 0
            local aimPoint  = V3(predicted.X, predicted.Y + drop, predicted.Z)
            local newT      = (aimPoint - origin).Magnitude / speed
            local delta     = mabs(newT - tFlight)
            tFlight = newT
            if delta < 0.000015 then break end
        end

        local f    = finalPos + vel * tFlight
        local drop = globals.BulletDropEnabled and (0.5 * absGrav * tFlight * tFlight) or 0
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

    finalPos = finalPos + (finalPos - newOrigin).Unit * MagicBullet.forwardNudge
    return newOrigin, (finalPos - newOrigin).Unit
end

local function initSilentAim()
    local ok, Bullets = pcall(require, game:GetService("ReplicatedStorage").Client.Libraries.Bullets)
    if not ok or not Bullets then return end

    local chatLib
    pcall(function()
        local chatMod = game:GetService("ReplicatedStorage").Client.Libraries:FindFirstChild("Chat")
        if chatMod then chatLib = require(chatMod) end
    end)

    State.originalFire         = Bullets.Fire
    State.originalFireFunction = Bullets.Fire

    if debug and debug.getupvalue then
        State.originalRecoilUpval = debug.getupvalue(State.originalFireFunction, 6)
        State.originalSpreadUpval = debug.getupvalue(State.originalFireFunction, 3)
    end

    local function solveIntercept(origin, targetPos, targetVel, targetAccel, bulletSpeed)
        bulletSpeed = (bulletSpeed and bulletSpeed > 0) and bulletSpeed or 4700
        targetAccel = targetAccel or V3(0, 0, 0)
        local absGrav = mabs(projectile_grav)

        local t = (targetPos - origin).Magnitude / bulletSpeed

        for _ = 1, 128 do
            local half_t2   = 0.5 * t * t
            local predicted = targetPos
                + targetVel  * t
                + targetAccel * half_t2
            local drop     = globals.BulletDropEnabled and (0.5 * absGrav * t * t) or 0
            local aimPoint = V3(predicted.X, predicted.Y + drop, predicted.Z)
            local newT     = (aimPoint - origin).Magnitude / bulletSpeed
            local delta    = mabs(newT - t)
            t = newT
            if delta < 0.000010 then break end
        end

        local half_t2  = 0.5 * t * t
        local finalPos = targetPos
            + targetVel  * t
            + targetAccel * half_t2
        local drop = globals.BulletDropEnabled and (0.5 * absGrav * t * t) or 0
        return V3(finalPos.X, finalPos.Y + drop, finalPos.Z), t
    end

    local function applyDrop(aimPoint, flightT)
        if not globals.BulletDropEnabled then return aimPoint end
        local drop = 0.5 * mabs(projectile_grav) * flightT * flightT
        return V3(aimPoint.X, aimPoint.Y + drop, aimPoint.Z)
    end

    local function resolveVelocity(player, origin, targetPos, bulletSpeed)
        local zero = V3(0, 0, 0)
        local tr   = State.VelocityTracker[player.UserId]
        if not tr or not tr.smoothed then return zero, zero end
        if not globals.PredictionEnabled then return zero, zero end

        local dist      = (targetPos - origin).Magnitude
        local flightT   = dist / (bulletSpeed or 4700)
        local predScale = clamp((dist - 5) / 70, 0.0, 1.0)
        local vel       = tr.smoothed * predScale

        local accel = zero
        if tr.prevSmoothed then
            local rawAccel = (tr.smoothed - tr.prevSmoothed) * 60
            if rawAccel.Magnitude < 140 then
                local accelScale  = clamp(flightT * 0.22, 0, 0.14)
                local startingMove = tr.prevSmoothed.Magnitude < 2 and tr.smoothed.Magnitude > 4
                if startingMove then accelScale = accelScale * 0.3 end
                accel = rawAccel * predScale * accelScale
            end
        end

        if tr.strafeDetected then
            vel   = V3(vel.X * 0.42, vel.Y, vel.Z * 0.42)
            accel = V3(accel.X * 0.18, accel.Y, accel.Z * 0.18)
        end

        local horizVel = V3(vel.X, 0, vel.Z)
        if horizVel.Magnitude > 22 then
            horizVel = horizVel.Unit * 22
            vel      = V3(horizVel.X, vel.Y, horizVel.Z)
        end

        vel   = V3(vel.X,   clamp(vel.Y,   -80, 80), vel.Z)
        accel = V3(accel.X, clamp(accel.Y, -35, 35), accel.Z)

        return vel, accel
    end

    local function resolvePart(model, partName)
        local function valid(p)
            return p and p:IsA("BasePart") and p.Size.Magnitude > 0.1
        end

        if partName == "HeadCollider" then
            local hc = model:FindFirstChild("HeadCollider")
            if valid(hc) then return hc end
            return model:FindFirstChild("Head")
        elseif partName == "Random" then
            local idx  = math.random(1, #State.RandomParts)
            local part = model:FindFirstChild(State.RandomParts[idx])
            if valid(part) then return part end
        end

        local primary = model:FindFirstChild(partName)
        if valid(primary) then return primary end

        local head = model:FindFirstChild("Head")
        if valid(head) then return head end

        return model:FindFirstChild("HumanoidRootPart")
    end

    local surfaceRP = RaycastParams.new()
    surfaceRP.FilterType = Enum.RaycastFilterType.Exclude

    local _surfaceCandidates = {}  -- reused buffer; safe, non-reentrant

    local function resolvePartSurface(part, vel, model, origin)
        surfaceRP.FilterDescendantsInstances = { LocalPlayer.Character, model }

        local pos  = part.Position
        local sz   = part.Size
        local hy   = sz.Y * 0.4
        local hx   = sz.X * 0.3
        local hz   = sz.Z * 0.3
        local vn   = vel.Magnitude > 0.1 and vel.Unit or V3(0, 0, 0)

        _surfaceCandidates[1]  = pos
        _surfaceCandidates[2]  = pos + V3(0,  hy, 0)
        _surfaceCandidates[3]  = pos + V3(0, -hy, 0)
        _surfaceCandidates[4]  = pos + V3(0,  hy * 0.5, 0)
        _surfaceCandidates[5]  = pos + V3(0, -hy * 0.5, 0)
        _surfaceCandidates[6]  = pos + V3( hx, 0, 0)
        _surfaceCandidates[7]  = pos + V3(-hx, 0, 0)
        _surfaceCandidates[8]  = pos + V3(0, 0,  hz)
        _surfaceCandidates[9]  = pos + V3(0, 0, -hz)
        _surfaceCandidates[10] = pos + vn * (1/60)
        _surfaceCandidates[11] = pos + vn * (1/30)
        _surfaceCandidates[12] = pos + V3( hx,  hy, 0)
        _surfaceCandidates[13] = pos + V3(-hx,  hy, 0)
        _surfaceCandidates[14] = pos + V3( hx, -hy, 0)
        _surfaceCandidates[15] = pos + V3(-hx, -hy, 0)

        for _, c in ipairs(_surfaceCandidates) do
            if not Workspace:Raycast(origin, c - origin, surfaceRP) then
                return c, true
            end
        end

        return pos, false
    end

    local silentRP = RaycastParams.new()
    silentRP.FilterType = Enum.RaycastFilterType.Blacklist

    local function checkSilentTarget(model, origin, camPos, mousePos, closestDist, closestPart, closestModel)
        local player = Players:GetPlayerFromCharacter(model)
        if not player or player == LocalPlayer then return closestDist, closestPart, closestModel end
        if globals.SilentAim.TeamCheck and IsTeammate(player) then return closestDist, closestPart, closestModel end

        local hum = model:FindFirstChildOfClass("Humanoid")
        if not hum or hum.Health <= 0 then return closestDist, closestPart, closestModel end

        local hrp = model:FindFirstChild("HumanoidRootPart")
        if not hrp or (hrp.Position - camPos).Magnitude > globals.SilentAim.TargetMaxDist then
            return closestDist, closestPart, closestModel
        end

        local part = resolvePart(model, globals.SilentAim.TargetPart)
        if not part then return closestDist, closestPart, closestModel end

        if globals.SilentAim.VisibleCheck then
            silentRP.FilterDescendantsInstances = { LocalPlayer.Character, model }
            if Workspace:Raycast(camPos, part.Position - camPos, silentRP) then
                return closestDist, closestPart, closestModel
            end
        end

        local screenPos, onScreen = Camera:WorldToViewportPoint(part.Position)
        if not onScreen then return closestDist, closestPart, closestModel end

        local screenDist = (V2(screenPos.X, screenPos.Y) - mousePos).Magnitude
        if screenDist > globals.SilentAim.FOV or screenDist >= closestDist then
            return closestDist, closestPart, closestModel
        end

        return screenDist, part, model
    end

    Bullets.Fire = function(self, playerController, weaponInstance, weaponData, origin, direction, shotId)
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

        pcall(function()
            local inner = rawget(weaponData, "__item") or weaponData
            if inner and inner.Name then
                State.bulletSpeed, projectile_grav = getWeaponPhysics(inner.Name)
            end
        end)

        local bs = State.bulletSpeed or 4700

        if MagicAim.on then
            local mOrigin, mDir = resolveMagicAim(origin, bs)
            if mOrigin and mDir then origin = mOrigin; direction = mDir end
        end

        if globals.SilentAim.Enabled or globals.Wallbang.Enabled then
            local mousePos    = UserInputService:GetMouseLocation()
            local camPos      = Camera.CFrame.Position
            local closestDist = huge
            local closestPart, closestModel

            local Characters = Workspace:FindFirstChild("Characters")
            if Characters then
                for _, model in ipairs(Characters:GetChildren()) do
                    closestDist, closestPart, closestModel = checkSilentTarget(
                        model, origin, camPos, mousePos,
                        closestDist, closestPart, closestModel
                    )
                end
            end

            if closestPart then
                local player     = Players:GetPlayerFromCharacter(closestPart.Parent)
                local vel, accel = player
                    and resolveVelocity(player, origin, closestPart.Position, bs)
                    or  V3(0, 0, 0), V3(0, 0, 0)

                local finalPos

                if State.perfectSilentAim then
                    finalPos = solveIntercept(origin, closestPart.Position, vel, accel, bs)
                    local partHalfY = (closestPart.Size and closestPart.Size.Y or 0.6) * 0.45
                    finalPos = V3(finalPos.X, finalPos.Y + partHalfY, finalPos.Z)
                else
                    local pos     = closestPart.Position
                    local dist    = (pos - origin).Magnitude
                    local flightT = dist / bs

                    local predPos = pos
                    if globals.PredictionEnabled and vel.Magnitude > 0.05 then
                        for _ = 1, 12 do
                            predPos    = pos + vel * flightT + accel * (0.5 * flightT * flightT)
                            local newT = (predPos - origin).Magnitude / bs
                            if mabs(newT - flightT) < 0.000015 then flightT = newT; break end
                            flightT = newT
                        end
                    end

                    finalPos = applyDrop(predPos, flightT)
                end

                if State.magicEnabled and (camPos - finalPos).Magnitude <= State.magicRange then
                    local newOrigin, found = findClearOrigin(origin, finalPos, mfloor(State.magicScanRadius), closestModel)
                    if found then origin = newOrigin end
                end

                if closestPart and closestPart.Parent then
                    local smoothVel = player and getSmoothedVelocity(player) or V3(0, 0, 0)
                    local surfacePos, clear = resolvePartSurface(closestPart, smoothVel, closestModel, origin)
                    if clear then finalPos = surfacePos end
                end

                direction = (finalPos - origin).Unit

                if globals.KillSay.Enabled and closestModel then
                    local humanoid = closestModel:FindFirstChildOfClass("Humanoid")
                    if humanoid and humanoid.Health > 0 then
                        local victimName = closestModel.Name
                        local conn
                        conn = humanoid.Died:Connect(function()
                            conn:Disconnect()
                            sendKillSay(chatLib, victimName)
                        end)
                    end
                end
            end
        end

        if globals.Tracer.Enabled then
            bulletTracer(
                Camera.CFrame.Position,
                origin + direction * 1000,
                globals.Tracer.Transparency,
                globals.Tracer.Color,
                globals.Tracer.Lifetime
            )
        end

        return State.originalFire(self, playerController, weaponInstance, weaponData, origin, direction, shotId)
    end
end

initSilentAim()

local function fireHitmarker(isKill)
    if not globals.Hitmarker.Enabled then return end
    if not Camera or not Camera.ViewportSize then return end
    local col   = isKill and globals.Hitmarker.KillColor or globals.Hitmarker.Color
    local size  = globals.Hitmarker.Size
    local thick = globals.Hitmarker.Outline and 2 or 1
    local cx    = Camera.ViewportSize.X / 2
    local cy    = Camera.ViewportSize.Y / 2

    for i = 1, 4 do
        if not State.hmLines[i] then
            State.hmLines[i] = makeLine(6)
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
        local hum = char:WaitForChild("Humanoid", 5)
        if not hum then return end
        local lastHP = hum.Health
        hum:GetPropertyChangedSignal("Health"):Connect(function()
            local newHP = hum.Health
            if newHP < lastHP then
                fireHitmarker(newHP <= 0)
            end
            lastHP = newHP
        end)
    end
    if player.Character then task.spawn(watchChar, player.Character) end
    player.CharacterAdded:Connect(function(char) task.spawn(watchChar, char) end)
end

for _, p in ipairs(Players:GetPlayers()) do hookHitmarkerForPlayer(p) end
Players.PlayerAdded:Connect(hookHitmarkerForPlayer)

local function applyAllFireModes(enabled)
    State.allFireModes = enabled

    if State.allFireModesConn then
        State.allFireModesConn:Disconnect()
        State.allFireModesConn = nil
    end

    local ok, pc = pcall(function()
        return require(game:GetService("ReplicatedStorage").Client.Classes.Players).get()
    end)
    if not ok or not pc or not pc.Character then return end

    local item  = pc.Character.EquippedItem
    if not item then return end
    local inner = rawget(item, "__item") or item
    if not inner then return end

    if not State.originalFireModes._fireModes then
        State.originalFireModes._fireModes = inner.FireModes
    end

    inner.FireModes = enabled and State.allFireModes_table or State.originalFireModes._fireModes

    if enabled and pc.Character.EquipmentChanged then
        State.allFireModesConn = pc.Character.EquipmentChanged:Connect(function()
            task.wait(0.05)
            local ok2, pc2 = pcall(function()
                return require(game:GetService("ReplicatedStorage").Client.Classes.Players).get()
            end)
            if not ok2 or not pc2 or not pc2.Character then return end
            local item2  = pc2.Character.EquippedItem
            if not item2 then return end
            local inner2 = rawget(item2, "__item") or item2
            if not inner2 then return end
            State.originalFireModes._fireModes = inner2.FireModes
            inner2.FireModes = State.allFireModes_table
        end)
    end
end

local function hookFireModeOnEquip()
    if State.fireModeEquipConn then State.fireModeEquipConn:Disconnect() end
    local ok, pc = pcall(function()
        return require(game:GetService("ReplicatedStorage").Client.Classes.Players).get()
    end)
    if not ok or not pc or not pc.Character then return end

    State.fireModeEquipConn = pc.Character.EquipmentChanged:Connect(function()
        task.wait(0.1)
        if State.allFireModes then applyAllFireModes(true) end
    end)
end

hookFireModeOnEquip()

LocalPlayer.CharacterAdded:Connect(function()
    task.wait(1)
    hookReload()
    hookReloadOnEquip()
    hookFireModeOnEquip()
    if State.allFireModes then applyAllFireModes(true) end
end)

local function applyNoRecoil(enabled)
    if not State.originalFireFunction then return end
    pcall(debug.setupvalue, State.originalFireFunction, 6,
        enabled and function() return V2(0,0), 0, 0, 0, 0 end or State.originalRecoilUpval)
end

local function applyNoSpread(enabled)
    if not State.originalFireFunction then return end
    pcall(debug.setupvalue, State.originalFireFunction, 3,
        enabled and function(_, dir) return dir.Unit end or State.originalSpreadUpval)
end

local _resolveTargetRP = RaycastParams.new()
_resolveTargetRP.FilterType = Enum.RaycastFilterType.Exclude

local function ResolveTargetPart(data)
    if not data.Character then return data.Head end
    local origin = Camera.CFrame.Position
    local rp = _resolveTargetRP
    rp.FilterDescendantsInstances = { LocalPlayer.Character, data.Character }

    local best, bestD = nil, -huge
    for _, name in ipairs(State.CharacterTargets) do
        local part = data.Character:FindFirstChild(name)
        if part and part:IsA("BasePart") then
            local hit = workspace:Raycast(origin, part.Position - origin, rp)
            if not hit then return part end
            if hit.Distance > bestD then bestD = hit.Distance; best = part end
        end
    end
    return best or data.Head or data.Root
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

    for player, data in pairs(State.ESPObjects) do
        if not IsValidESPTarget(player, data) then continue end
        local part = ResolveTargetPart(data)
        if not part then continue end

        local screenPos, onScreen = WorldToScreen(part.Position)
        if not onScreen then continue end

        if not globals.Wallbang.Enabled and globals.Aimbot.VisibleOnly
            and not IsVisible(part, data.Character, camPos, true) then continue end

        local screenV2 = V2(screenPos.X, screenPos.Y)
        local metric

        if globals.Aimbot.Mode == "FOV" then
            metric = (screenV2 - mousePos).Magnitude
            if metric > globals.Aimbot.FOV then continue end
        else
            metric = (camPos - part.Position):Dot(camPos - part.Position)
            if metric > globals.ESP.MaxDistance * globals.ESP.MaxDistance then continue end
        end

        if metric < bestMetric then
            bestMetric    = metric
            bestTarget    = player
            bestPart      = part
            bestScreenPos = screenV2
        end
    end

    return bestTarget, bestPart, bestMetric, bestScreenPos
end

local function GetClosestPlayer(mousePos)
    local camPos = Camera.CFrame.Position

    if State.CurrentTarget and State.CurrentTargetPart then
        local data = State.ESPObjects[State.CurrentTarget]
        if data and data.Character and data.Character.Parent
            and compareinstances(data.Character, data.Character) then
            if not State.CurrentTargetPart:IsDescendantOf(data.Character) then
                State.CurrentTargetPart = ResolveTargetPart(data)
            end
            local part = State.CurrentTargetPart
            if part and data.Humanoid and data.Humanoid.Health > 0
                and (not globals.Aimbot.TeamCheck or not IsTeammate(State.CurrentTarget)) then
                local screenPos, onScreen = WorldToScreen(part.Position)
                if onScreen then
                    local screenV2  = V2(screenPos.X, screenPos.Y)
                    local distMouse = (screenV2 - mousePos).Magnitude
                    local inFOV     = globals.Aimbot.Mode == "FOV" and distMouse <= globals.Aimbot.FOV
                    local inDist    = globals.Aimbot.Mode ~= "FOV" and (camPos - part.Position).Magnitude <= globals.ESP.MaxDistance
                    local visible   = globals.Wallbang.Enabled or not globals.Aimbot.VisibleOnly or IsVisible(part, data.Character, camPos)
                    if (inFOV or inDist) and visible then
                        State.CurrentTargetScreenPos = screenV2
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
    if not State.CurrentTargetScreenPos then return end

    if globals.Aimbot.Prediction and State.CurrentTarget then
        local vel    = getSmoothedVelocity(State.CurrentTarget)
        if isStrafing(State.CurrentTarget) then vel = V3(0, vel.Y, 0) end
        local origin = Camera.CFrame.Position
        local absG   = mabs(projectile_grav)
        local t      = (targetPosition - origin).Magnitude / State.bulletSpeed
        for _ = 1, 12 do
            local predicted = targetPosition + vel * t
            predicted       = V3(predicted.X, predicted.Y + 0.5 * absG * t * t, predicted.Z)
            local newT      = (predicted - origin).Magnitude / State.bulletSpeed
            if mabs(newT - t) < 0.000015 then t = newT; break end
            t = newT
        end
        local finalPos = targetPosition + vel * t
        finalPos       = V3(finalPos.X, finalPos.Y + 0.5 * absG * t * t, finalPos.Z)
        local screenPos, onScreen = WorldToScreen(finalPos)
        if onScreen then State.CurrentTargetScreenPos = V2(screenPos.X, screenPos.Y) end
    end

    local delta = State.CurrentTargetScreenPos - mousePos
    if delta.Magnitude < 1 then return end

    local t          = clamp(globals.Aimbot.Sensitivity / 100, 0.01, 1.0)
    local ease       = 1 - math.pow(1 - t, 3)
    local maxStep    = t * 22
    local moveAmount = delta * ease
    if moveAmount.Magnitude > maxStep then moveAmount = moveAmount.Unit * maxStep end
end

local function FetchPlayerClass()
    local ok, cls = pcall(function()
        return require(game:GetService("ReplicatedStorage").Client.Classes.Players).get()
    end)
    State.playerClass = ok and cls or nil
    return State.playerClass
end

local function TriggerAction(state)
    local cls = State.playerClass or FetchPlayerClass()
    if not cls then return end
    pcall(function()
        cls.Character.Actions.UseItem(cls.Character, state)
    end)
end

local function RunTriggerbot(mousePos, camPos)
    if not globals.Triggerbot.Enabled then
        if State.triggerbotShooting then
            State.triggerbotShooting = false
            TriggerAction("End")
        end
        State.playerClass = nil
        return
    end

    if not State.playerClass then FetchPlayerClass() end

    local bestPart, bestDist = nil, huge

    for player, data in pairs(State.ESPObjects) do
        if player == LocalPlayer then continue end

        local hum = data.Humanoid
        if not (data.Character and data.Character.Parent and hum and hum.Health > 0) then continue end
        if globals.Triggerbot.TeamCheck and IsTeammate(player) then continue end

        local part = data.Character:FindFirstChild(globals.Triggerbot.TargetPart)
            or data.Character:FindFirstChild("HumanoidRootPart")
        if not part then continue end

        local screenPos, onScreen = WorldToScreen(part.Position)
        if not onScreen then continue end
        if (V2(screenPos.X, screenPos.Y) - mousePos).Magnitude > globals.Triggerbot.FOV then continue end

        local dist3D = (part.Position - camPos).Magnitude
        if globals.Triggerbot.DistanceCheck and dist3D > globals.Triggerbot.MaxDistance then continue end
        if globals.Triggerbot.VisibleCheck and not IsVisible(part, data.Character, camPos, false) then continue end

        if dist3D < bestDist then
            bestDist = dist3D
            bestPart = part
        end
    end

    if bestPart then
        if not State.triggerbotShooting then
            State.triggerbotShooting = true
            TriggerAction("Begin")
        end
    else
        if State.triggerbotShooting then
            State.triggerbotShooting = false
            TriggerAction("End")
        end
    end
end

local function MatchesKey(input)
    return input.UserInputType == globals.Aimbot.Key or input.KeyCode == globals.Aimbot.Key
end

-- ============================================================
-- RENDER WORLD ESP  — vehicle + corpse
-- ============================================================
local function renderWorldESP()
    local camPos = Camera.CFrame.Position

    if not globals.VehicleESP.Enabled then
        for _, text in next, State.VehicleESPObjects do
            setrenderproperty(text, "Visible", false)
        end
    else
        local vMaxDist   = globals.VehicleESP.MaxDistance
        local vMaxDistSq = vMaxDist * vMaxDist
        for vehicle, text in next, State.VehicleESPObjects do
            if not vehicle.Parent then destroyVehicleESP(vehicle); continue end

            local base = vehicle:FindFirstChild("Base")
                or vehicle:FindFirstChild("Chassis")
                or vehicle:FindFirstChild("Body")
                or vehicle.PrimaryPart
                or vehicle:FindFirstChildOfClass("BasePart")

            if not base or not base:IsA("BasePart") then
                setrenderproperty(text, "Visible", false); continue
            end

            local bpos = base.Position
            local dx   = bpos.X - camPos.X
            local dy   = bpos.Y - camPos.Y
            local dz   = bpos.Z - camPos.Z
            local distSq = dx*dx + dy*dy + dz*dz

            if globals.VehicleESP.MaxDistEnabled and distSq > vMaxDistSq then
                setrenderproperty(text, "Visible", false); continue
            end

            local distance    = msqrt(distSq)
            local screenPos, onScreen = WorldToScreen(bpos)
            if not onScreen then setrenderproperty(text, "Visible", false); continue end

            local parts = {}
            if globals.VehicleESP.ShowNames    then table.insert(parts, vehicle.Name) end
            if globals.VehicleESP.ShowDistance then table.insert(parts, "[" .. mfloor(distance) .. " studs]") end

            local label = table.concat(parts, " ")
            if label == "" then setrenderproperty(text, "Visible", false); continue end

            setrenderproperty(text, "Text",         label)
            setrenderproperty(text, "Color",        globals.VehicleESP.NameColor)
            setrenderproperty(text, "Transparency", clamp(distance / math.max(vMaxDist, 1), 0, 0.7))
            setrenderproperty(text, "Position",     screenPos)
            setrenderproperty(text, "Visible",      true)
        end
    end

    if not globals.Corpse.Enabled then
        for _, data in pairs(State.CorpseESP) do
            if data.Label then data.Label.Visible = false end
        end
        return
    end

    for corpse, data in pairs(State.CorpseESP) do
        local label = data.Label
        if not label then continue end

        if not corpse.Parent or not corpse.PrimaryPart then
            label.Visible = false; continue
        end

        local worldPos = corpse.PrimaryPart.Position + V3(0, 1.5, 0)
        local dx = worldPos.X - camPos.X
        local dy = worldPos.Y - camPos.Y
        local dz = worldPos.Z - camPos.Z
        local dist = msqrt(dx*dx + dy*dy + dz*dz)

        if globals.Corpse.DistanceCheck and dist > globals.Corpse.MaxDistance then
            label.Visible = false; continue
        end

        local sp, onScreen = WorldToScreen(worldPos)
        if not onScreen then label.Visible = false; continue end

        local distStr = globals.Corpse.ShowDistance and (" [" .. mfloor(dist) .. "m]") or ""
        local nameStr = globals.Corpse.ShowName and data.Name or ""
        label.Text       = nameStr .. distStr
        label.TextColor3 = globals.Corpse.Color
        label.Position   = UDim2.new(0, sp.X - label.Size.X.Offset / 2, 0, sp.Y - label.Size.Y.Offset / 2)
        label.Visible    = label.Text ~= ""
    end
end

local _cachedPing     = 0
local _lastPingUpdate = 0
local function MainLoop()
    State.Connections.inputBeganConn = UserInputService.InputBegan:Connect(function(input, gpe)
        if gpe then return end
        if MatchesKey(input) then State.AimbotActive = true end
    end)

    State.Connections.inputEndedConn = UserInputService.InputEnded:Connect(function(input)
        if MatchesKey(input) then
            State.AimbotActive           = false
            State.CurrentTarget          = nil
            State.CurrentTargetPart      = nil
            State.CurrentTargetScreenPos = nil
        end
    end)

    State.Connections.renderConn = RunService.RenderStepped:Connect(function(dt)
        local mousePos = UserInputService:GetMouseLocation()
        local vp       = Camera.ViewportSize
        local vpX, vpY = vp.X, vp.Y

        -- Crosshair (every frame, lightweight)
        drawCrosshair()

        -- ESP + World (every frame; caching makes this cheap)
        UpdateESP(mousePos, vpX, vpY)
        renderWorldESP()

        -- FOV circle
        if globals.Aimbot.ShowFOV then
            setrenderproperty(State.FOVCircle, "Position", mousePos)
            setrenderproperty(State.FOVCircle, "Radius",   globals.SilentAim.Enabled and globals.SilentAim.FOV or globals.Aimbot.FOV)
            setrenderproperty(State.FOVCircle, "Color",    globals.Aimbot.FOVColor)
            setrenderproperty(State.FOVCircle, "Visible",  true)
        else
            setrenderproperty(State.FOVCircle, "Visible", false)
        end

        -- Zombie circle (folded into the main loop — no separate connection)
        if globals.ZombieCircle.Enabled and LocalPlayer.Character then
            zombieCircle()
        end

        -- Aimbot
        if globals.Aimbot.Enabled and State.AimbotActive then
            State.AimbotRaycastCount = 0

            local target, targetPart = GetClosestPlayer(mousePos)

            if target and targetPart then
                local aimPosition = targetPart.Position

                if globals.Aimbot.Prediction then
                    local velocity = State.Prediction:velocity(State.CurrentTarget)
                    local dist     = (aimPosition - Camera.CFrame.Position).Magnitude
                    aimPosition    = aimPosition + velocity * (dist / State.bulletSpeed)
                end

                local screenPos, onScreen = WorldToScreen(aimPosition)
                State.CurrentTargetScreenPos = onScreen and V2(screenPos.X, screenPos.Y) or nil

                AimAt(aimPosition, mousePos)
            end

            if globals.Aimbot.ShowSnapLines and target and targetPart and State.CurrentTargetScreenPos then
                setrenderproperty(State.SnapLine, "From",    mousePos)
                setrenderproperty(State.SnapLine, "To",      State.CurrentTargetScreenPos)
                setrenderproperty(State.SnapLine, "Color",   globals.Aimbot.SnapLineColor)
                setrenderproperty(State.SnapLine, "Visible", true)
            else
                setrenderproperty(State.SnapLine, "Visible", false)
            end
        else
            setrenderproperty(State.SnapLine, "Visible", false)
        end

        -- Triggerbot
        RunTriggerbot(mousePos, Camera.CFrame.Position)

        -- FPS / watermark
        State.FrameCounter += 1
        if (tick() - State.FrameTimer) >= 1 then
            State.FPS          = State.FrameCounter
            State.FrameTimer   = tick()
            State.FrameCounter = 0
        end
        
        local now2 = tick()
        if now2 - _lastPingUpdate >= 1 then
            _cachedPing     = mfloor(LocalPlayer:GetNetworkPing() * 1000)
            _lastPingUpdate = now2
        end
        local ping = _cachedPing
        local watermark = string.format("peripheral.wtf | %d fps | %d ms", State.FPS, ping)
        if watermark ~= State.lastWatermarkString then
            State.lastWatermarkString = watermark
        -- uwuware has no watermark API; display via a Drawing label instead
        if not _wmText then
            _wmText = Drawing.new("Text")
            _wmText.Size = 14; _wmText.Font = 2; _wmText.Outline = true
            _wmText.Color = Color3.new(1,1,1); _wmText.Visible = true
            _wmText.Position = Vector2.new(10, 13)
        end
        _wmText.Text = watermark
        end
    end)
end

local function keyStringToEnum(str)
    if not str then return Enum.UserInputType.MouseButton2 end
    if str == "MB1" then return Enum.UserInputType.MouseButton1
    elseif str == "MB2" then return Enum.UserInputType.MouseButton2
    elseif str == "MB3" then return Enum.UserInputType.MouseButton3 end
    local ok, code = pcall(function() return Enum.KeyCode[str] end)
    return ok and code or Enum.UserInputType.MouseButton2
end

local function SetupUI()
    local TabESP     = Window:AddTab("ESP", "box")
    local TabCombat  = Window:AddTab("Combat", "crosshair")
    local TabWorld   = Window:AddTab("World", "globe")
    local TabVisuals = Window:AddTab("Visuals", "eye")
    local TabMisc    = Window:AddTab("Misc", "settings")

    -- ESP
    local ESP  = TabESP:AddLeftGroupbox("ESP")
    local ESPC = TabESP:AddRightGroupbox("ESP Colors")

    ESP:AddToggle("ESPEnabled",      {Text="Enabled",       Default=globals.ESP.Enabled,      Callback=function(v) globals.ESP.Enabled      = v end})
    ESP:AddToggle("ESPBox",          {Text="Box",           Default=globals.ESP.Box,          Callback=function(v) globals.ESP.Box          = v end})
    ESP:AddToggle("ESPBoxFilled",    {Text="Box Filled",    Default=globals.ESP.BoxFilled,    Callback=function(v) globals.ESP.BoxFilled    = v end})
    ESP:AddToggle("ESPCornerBox",    {Text="Corner Box",    Default=globals.ESP.CornerBox,    Callback=function(v) globals.ESP.CornerBox    = v end})
    ESP:AddToggle("ESPShowName",     {Text="Name",          Default=globals.ESP.ShowName,     Callback=function(v) globals.ESP.ShowName     = v end})
    ESP:AddToggle("ESPShowDistance", {Text="Distance",      Default=globals.ESP.ShowDistance, Callback=function(v) globals.ESP.ShowDistance = v end})
    ESP:AddToggle("ESPHealthBar",    {Text="Health Bar",    Default=globals.ESP.HealthBar,    Callback=function(v) globals.ESP.HealthBar    = v end})
    ESP:AddToggle("ESPHealthText",   {Text="Health Text",   Default=globals.ESP.HealthText,   Callback=function(v) globals.ESP.HealthText   = v end})
    ESP:AddToggle("ESPEquippedItem", {Text="Equipped Item", Default=globals.ESP.EquippedItem, Callback=function(v) globals.ESP.EquippedItem = v end})
    ESP:AddToggle("ESPTracers",      {Text="Tracers",       Default=globals.ESP.Tracers,      Callback=function(v) globals.ESP.Tracers      = v end})
    ESP:AddDropdown("TracerOrigin",  {Text="Tracer Origin", Values={"Bottom","Center","Mouse","Top"}, Default="Bottom", Multi=false, Callback=function(v) globals.ESP.TracerOrigin = v end})
    ESP:AddSlider("ESPMaxDistance",  {Text="Max Distance",  Default=globals.ESP.MaxDistance,  Min=100, Max=5000, Rounding=0, Callback=function(v) globals.ESP.MaxDistance = v end})

    ESPC:AddColorPicker("BoxColor",          {Text="Box Color",           Default=globals.ESP.BoxColor,          Callback=function(v) globals.ESP.BoxColor          = v end})
    ESPC:AddColorPicker("CornerColor",       {Text="Corner Color",        Default=globals.ESP.CornerColor,       Callback=function(v) globals.ESP.CornerColor       = v end})
    ESPC:AddColorPicker("NameColor",         {Text="Name Color",          Default=globals.ESP.NameColor,         Callback=function(v) globals.ESP.NameColor         = v end})
    ESPC:AddColorPicker("TracerColor",       {Text="Tracer Color",        Default=globals.ESP.TracerColor,       Callback=function(v) globals.ESP.TracerColor       = v end})
    ESPC:AddColorPicker("LowHealthColor",    {Text="Low Health Color",    Default=globals.ESP.HealthLowColor,    Callback=function(v) globals.ESP.HealthLowColor    = v end})
    ESPC:AddColorPicker("NormalHealthColor", {Text="Normal Health Color", Default=globals.ESP.HealthNormalColor, Callback=function(v) globals.ESP.HealthNormalColor = v end})

    local Chams = TabESP:AddLeftGroupbox("Chams")
    Chams:AddToggle("ChamsEnabled",     {Text="Enabled",      Default=globals.Chams.Enabled,     Callback=function(v) globals.Chams.Enabled     = v end})
    Chams:AddToggle("ChamsVisibleOnly", {Text="Visible Only", Default=globals.Chams.VisibleOnly, Callback=function(v) globals.Chams.VisibleOnly = v end})
    Chams:AddToggle("ChamsTeamCheck",   {Text="Team Check",   Default=globals.Chams.TeamCheck,   Callback=function(v) globals.Chams.TeamCheck   = v end})
    Chams:AddColorPicker("ChamsColor",  {Text="Fill Color",   Default=globals.Chams.Color,       Callback=function(v) globals.Chams.Color = v; for _,d in next,State.ESPObjects do if d.Highlight then d.Highlight.FillColor=v end end end})
    Chams:AddSlider("ChamsFillTrans",   {Text="Fill Transparency",    Default=globals.Chams.FillTransparency*100,    Min=0, Max=100, Rounding=0, Callback=function(v) local val=v/100; globals.Chams.FillTransparency=val; for _,d in next,State.ESPObjects do if d.Highlight then d.Highlight.FillTransparency=val end end end})
    Chams:AddColorPicker("ChamsOutlineColor", {Text="Outline Color",  Default=globals.Chams.OutlineColor,            Callback=function(v) globals.Chams.OutlineColor = v; for _,d in next,State.ESPObjects do if d.Highlight then d.Highlight.OutlineColor=v end end end})
    Chams:AddSlider("ChamsOutlineTrans",{Text="Outline Transparency", Default=globals.Chams.OutlineTransparency*100, Min=0, Max=100, Rounding=0, Callback=function(v) local val=v/100; globals.Chams.OutlineTransparency=val; for _,d in next,State.ESPObjects do if d.Highlight then d.Highlight.OutlineTransparency=val end end end})

    local Corpse = TabESP:AddRightGroupbox("Corpse ESP")
    Corpse:AddToggle("CorpseESPEnabled",  {Text="Enabled",        Default=globals.Corpse.Enabled,       Callback=function(v) globals.Corpse.Enabled       = v end})
    Corpse:AddToggle("CorpseESPName",     {Text="Show Name",      Default=globals.Corpse.ShowName,      Callback=function(v) globals.Corpse.ShowName      = v end})
    Corpse:AddToggle("CorpseESPDistance", {Text="Show Distance",  Default=globals.Corpse.ShowDistance,  Callback=function(v) globals.Corpse.ShowDistance  = v end})
    Corpse:AddToggle("CorpseDistCheck",   {Text="Distance Limit", Default=globals.Corpse.DistanceCheck, Callback=function(v) globals.Corpse.DistanceCheck = v end})
    Corpse:AddSlider("CorpseMaxDist",     {Text="Max Distance",   Default=globals.Corpse.MaxDistance,   Min=100, Max=5000, Rounding=0, Callback=function(v) globals.Corpse.MaxDistance = v end})
    Corpse:AddColorPicker("CorpseColor",  {Text="Color",          Default=globals.Corpse.Color,         Callback=function(v) globals.Corpse.Color = v; for _,d in pairs(State.CorpseESP) do d.Label.TextColor3 = v end end})

    local VehESP = TabESP:AddRightGroupbox("Vehicle ESP")
    VehESP:AddToggle("VehicleESPEnabled",   {Text="Enabled",            Default=globals.VehicleESP.Enabled,        Callback=function(v) globals.VehicleESP.Enabled = v; if v then initVehicleESP() else destroyAllVehicleESPs() end end})
    VehESP:AddToggle("VehicleESPMaxDist",   {Text="Max Distance Limit", Default=globals.VehicleESP.MaxDistEnabled, Callback=function(v) globals.VehicleESP.MaxDistEnabled = v end})
    VehESP:AddToggle("VehicleESPNames",     {Text="Show Names",         Default=globals.VehicleESP.ShowNames,      Callback=function(v) globals.VehicleESP.ShowNames      = v end})
    VehESP:AddToggle("VehicleESPDistance2", {Text="Show Distance",      Default=globals.VehicleESP.ShowDistance,   Callback=function(v) globals.VehicleESP.ShowDistance   = v end})
    VehESP:AddSlider("VehicleESPDistance",  {Text="Max Distance",       Default=globals.VehicleESP.MaxDistance,    Min=100, Max=5000, Rounding=0, Callback=function(v) globals.VehicleESP.MaxDistance = v end})
    VehESP:AddColorPicker("VehicleESPColor",{Text="Name Color",         Default=globals.VehicleESP.NameColor,      Callback=function(v) globals.VehicleESP.NameColor = v end})

    -- COMBAT
    local Aim  = TabCombat:AddLeftGroupbox("Aimbot")
    local AimV = TabCombat:AddRightGroupbox("Aimbot Visuals")

    Aim:AddToggle("AimEnabled", {Text="Enabled", Default=globals.Aimbot.Enabled, Callback=function(v) globals.Aimbot.Enabled = v; if not v then State.CurrentTarget=nil; State.CurrentTargetPart=nil; State.CurrentTargetScreenPos=nil end end})
    Aim:AddDropdown("AimMode",  {Text="Target Mode", Values={"FOV","Distance"}, Default="FOV", Multi=false, Callback=function(v) globals.Aimbot.Mode = v end})
    Aim:AddDropdown("AimTargetPart", {Text="Target Part", Values={"Head","HumanoidRootPart"}, Default="Head", Multi=false, Callback=function(v) globals.Aimbot.Priority = {v} end})
    Aim:AddSlider("AimFOV",         {Text="FOV",         Default=globals.Aimbot.FOV,         Min=10, Max=800, Rounding=0, Callback=function(v) globals.Aimbot.FOV         = v end})
    Aim:AddSlider("AimSensitivity", {Text="Sensitivity", Default=globals.Aimbot.Sensitivity, Min=0,  Max=100, Rounding=0, Callback=function(v) globals.Aimbot.Sensitivity = v end})
    Aim:AddToggle("AimTeamCheck",   {Text="Team Check",        Default=globals.Aimbot.TeamCheck,   Callback=function(v) globals.Aimbot.TeamCheck   = v end})
    Aim:AddToggle("AimVisibleOnly", {Text="Visible Only",      Default=globals.Aimbot.VisibleOnly, Callback=function(v) globals.Aimbot.VisibleOnly = v end})
    Aim:AddToggle("AimPrediction",  {Text="Movement Prediction", Default=globals.Aimbot.Prediction, Callback=function(v) globals.Aimbot.Prediction = v end})
    Aim:AddKeyPicker("AimKeyPicker",{Text="Aim Key", Default="MB2", Mode="Hold", Callback=function(v) globals.Aimbot.Key = keyStringToEnum(v) end})

    AimV:AddToggle("ShowFOV",       {Text="Show FOV Circle", Default=globals.Aimbot.ShowFOV,       Callback=function(v) globals.Aimbot.ShowFOV       = v end})
    AimV:AddToggle("ShowSnapLines", {Text="Show Snap Lines", Default=globals.Aimbot.ShowSnapLines, Callback=function(v) globals.Aimbot.ShowSnapLines = v end})
    AimV:AddToggle("BulletTracers", {Text="Bullet Tracers",  Default=globals.Tracer.Enabled,       Callback=function(v) globals.Tracer.Enabled       = v end})
    AimV:AddColorPicker("FOVColor",      {Text="FOV Color",        Default=globals.Aimbot.FOVColor,      Callback=function(v) globals.Aimbot.FOVColor = v; State.FOVCircle.Color = v end})
    AimV:AddColorPicker("SnapLineColor", {Text="Snap Line Color",  Default=globals.Aimbot.SnapLineColor, Callback=function(v) globals.Aimbot.SnapLineColor = v end})
    AimV:AddColorPicker("TracerColor2",  {Text="Tracer Color",     Default=globals.Tracer.Color,         Callback=function(v) globals.Tracer.Color         = v end})

    local Silent = TabCombat:AddLeftGroupbox("Silent Aim")
    Silent:AddToggle("SilentAimEnabled",         {Text="Enabled",                  Default=globals.SilentAim.Enabled,       Callback=function(v) globals.SilentAim.Enabled      = v end})
    Silent:AddToggle("SilentAimTeamCheck",       {Text="Team Check",               Default=globals.SilentAim.TeamCheck,     Callback=function(v) globals.SilentAim.TeamCheck    = v end})
    Silent:AddToggle("SilentAimVisibleCheck",    {Text="Visible Check",            Default=globals.SilentAim.VisibleCheck,  Callback=function(v) globals.SilentAim.VisibleCheck = v end})
    Silent:AddToggle("SilentAimPredictionOnly",  {Text="Velocity Prediction",      Default=false,                           Callback=function(v) globals.PredictionEnabled      = v end})
    Silent:AddToggle("SilentAimDropOnly",        {Text="Bullet Drop Compensation", Default=false,                           Callback=function(v) globals.BulletDropEnabled      = v end})
    Silent:AddToggle("PerfectSilentAim",         {Text="Perfect Silent Aim",       Default=false,                           Callback=function(v) State.perfectSilentAim = v; if v then globals.SilentAim.Prediction = true end end})
    Silent:AddDropdown("SilentAimPart",          {Text="Target Part", Values={"HumanoidRootPart","Head","UpperTorso","LeftUpperArm","RightUpperArm","Random"}, Default="Head", Multi=false, Callback=function(v) globals.SilentAim.TargetPart = v end})
    Silent:AddSlider("SilentAimFOV",  {Text="FOV",          Default=globals.SilentAim.FOV,           Min=1,  Max=1000, Rounding=0, Callback=function(v) globals.SilentAim.FOV           = v end})
    Silent:AddSlider("SilentAimDist", {Text="Max Distance", Default=globals.SilentAim.TargetMaxDist, Min=50, Max=5000, Rounding=0, Callback=function(v) globals.SilentAim.TargetMaxDist = v end})

    local Trigger = TabCombat:AddLeftGroupbox("Triggerbot")
    Trigger:AddToggle("TriggerEnabled",   {Text="Enabled",        Default=globals.Triggerbot.Enabled,       Callback=function(v) globals.Triggerbot.Enabled       = v end})
    Trigger:AddToggle("TriggerVisCheck",  {Text="Visible Check",  Default=globals.Triggerbot.VisibleCheck,  Callback=function(v) globals.Triggerbot.VisibleCheck  = v end})
    Trigger:AddToggle("TriggerTeamCheck", {Text="Team Check",     Default=globals.Triggerbot.TeamCheck,     Callback=function(v) globals.Triggerbot.TeamCheck     = v end})
    Trigger:AddToggle("TriggerDistCheck", {Text="Distance Limit", Default=globals.Triggerbot.DistanceCheck, Callback=function(v) globals.Triggerbot.DistanceCheck = v end})
    Trigger:AddDropdown("TriggerPart",    {Text="Target Part", Values={"Head","HumanoidRootPart","UpperTorso"}, Default="Head", Multi=false, Callback=function(v) globals.Triggerbot.TargetPart = v end})
    Trigger:AddSlider("TriggerFOV",     {Text="FOV",          Default=globals.Triggerbot.FOV,         Min=1,  Max=1000, Rounding=0, Callback=function(v) globals.Triggerbot.FOV         = v end})
    Trigger:AddSlider("TriggerMaxDist", {Text="Max Distance", Default=globals.Triggerbot.MaxDistance, Min=50, Max=5000, Rounding=0, Callback=function(v) globals.Triggerbot.MaxDistance = v end})

    local Magic = TabCombat:AddRightGroupbox("Magic Bullet & Wallbang")
    Magic:AddToggle("MagicBulletEnabled", {Text="Magic Bullet", Default=State.magicEnabled, Callback=function(v) State.magicEnabled = v end})
    Magic:AddSlider("MagicRange",         {Text="Max Range",    Default=State.magicRange,   Min=100, Max=3000, Rounding=0, Callback=function(v) State.magicRange = v end})
    Magic:AddSlider("MagicScanRadius",    {Text="Scan Radius",  Default=State.magicScanRadius, Min=2, Max=20, Rounding=0, Callback=function(v) State.magicScanRadius = v end})
    Magic:AddToggle("Wallbang", {Text="Wallbang", Default=globals.Wallbang.Enabled, Callback=function(v) globals.Wallbang.Enabled = v; if v then startWallbangTagging() else stopWallbangTagging() end end})
    Magic:AddSlider("WallbangDepth",   {Text="Penetration Depth", Default=State.wallbangDepth,       Min=10, Max=300, Rounding=0, Callback=function(v) State.wallbangDepth   = v end})
    Magic:AddSlider("WallbangFalloff", {Text="Direction Falloff", Default=State.wallbangFalloff*100, Min=0,  Max=100, Rounding=0, Callback=function(v) State.wallbangFalloff = v/100 end})

    local WepMods = TabCombat:AddRightGroupbox("Weapon Mods")
    WepMods:AddToggle("NoRecoil",      {Text="No Recoil",      Default=false, Callback=function(v) applyNoRecoil(v) end})
    WepMods:AddToggle("NoSpread",      {Text="No Spread",      Default=false, Callback=function(v) applyNoSpread(v) end})
    WepMods:AddToggle("AllFireModes",  {Text="All Fire Modes", Default=false, Callback=function(v) applyAllFireModes(v) end})
    WepMods:AddToggle("InstantReload", {Text="Instant Reload", Default=false, Callback=function(v) State.instantReloadEnabled = v; if v and not State.reloadHooked then hookReload() end end})

    -- WORLD
    local Lighting = TabWorld:AddLeftGroupbox("Lighting")
    Lighting:AddToggle("FullBright",     {Text="Full Bright",     Default=globals.Lighting.FullBright, Callback=function(v) globals.Lighting.FullBright = v; applyLighting() end})
    Lighting:AddToggle("NoFog",          {Text="No Fog",          Default=globals.Lighting.NoFog,      Callback=function(v) globals.Lighting.NoFog      = v; applyLighting() end})
    Lighting:AddToggle("AmbientEnabled", {Text="Custom Ambient",  Default=globals.Lighting.Ambient,    Callback=function(v) globals.Lighting.Ambient    = v; applyLighting() end})
    Lighting:AddToggle("CustomTime",     {Text="Custom Time",     Default=globals.Lighting.CustomTime, Callback=function(v) globals.Lighting.CustomTime = v; applyLighting() end})
    Lighting:AddColorPicker("AmbientColor", {Text="Ambient Color", Default=globals.Lighting.AmbientColor, Callback=function(v) globals.Lighting.AmbientColor = v end})
    Lighting:AddSlider("TimeValue", {Text="Time of Day", Default=globals.Lighting.TimeValue, Min=0, Max=24, Rounding=1, Callback=function(v) globals.Lighting.TimeValue = v; if globals.Lighting.CustomTime then applyLighting() end end})
    Lighting:AddToggle("CustomLightMode", {Text="Custom Lighting Mode", Default=false, Callback=function(v) State.customLightMode = v; if v then setCustomLightingMode(State.lightingMode or "Main Menu") else setCustomLightingMode(State.actualLightingMode or "Main Menu") end end})
    Lighting:AddDropdown("LightingMode",  {Text="Lighting Mode", Values=getLightingModeValues(), Default=getLightingModeValues()[1], Multi=false, Callback=function(v) State.lightingMode = v; if State.customLightMode then setCustomLightingMode(v) end end})
    Lighting:AddToggle("NoDamageTint",   {Text="No Damage Tint",  Default=false, Callback=function(v) globals.NoDamageTint.Enabled = v; applyNoDamageTint(v) end})
    Lighting:AddToggle("SkyboxEnabled",  {Text="Skybox",          Default=false, Callback=function(v) globals.SkyboxEnabled = v; setSkyboxEnabled(v, globals.CurrentSkybox) end})
    Lighting:AddDropdown("SkyboxPicker", {Text="Skybox Style", Values={"Purple Nebula","Neptune","Redshift","Aesthetic Night","Pink Daylight","Setting Sun","Fade Blue","Elegant Morning"}, Default="Purple Nebula", Multi=false, Callback=function(v) globals.CurrentSkybox = v; if globals.SkyboxEnabled then applySkybox(v) end end})
    Lighting:AddToggle("RemoveClouds",  {Text="Remove Clouds",  Default=false, Callback=function(v) setRemoveClouds(v) end})
    Lighting:AddToggle("RemoveTrees",   {Text="Remove Trees",   Default=false, Callback=function(v) toggleRemoveTrees(v) end})
    Lighting:AddToggle("RemoveFoliage", {Text="Remove Foliage", Default=false, Callback=function(v) toggleRemoveFoliage(v) end})
    Lighting:AddToggle("RemoveDoors",   {Text="Remove Doors",   Default=false, Callback=function(v) toggleRemoveDoors(v) end})

    -- MISC
    local Misc = TabMisc:AddLeftGroupbox("Misc")
    Misc:AddToggle("ZombieCircleEnabled", {Text="Zombie Circle", Default=false, Callback=function(v) globals.ZombieCircle.Enabled = v end})
    Misc:AddSlider("ZombieCircleRadius",  {Text="Circle Radius", Default=globals.ZombieCircle.Radius, Min=2, Max=50,  Rounding=0, Callback=function(v) globals.ZombieCircle.Radius = v end})
    Misc:AddSlider("ZombieCircleSpeed",   {Text="Circle Speed",  Default=globals.ZombieCircle.Speed,  Min=10, Max=720, Rounding=0, Callback=function(v) globals.ZombieCircle.Speed  = v end})
    Misc:AddToggle("StreamerMode", {Text="Streamer Mode", Default=false, Callback=function(v) if v then setSpoofedName(Library.Options.StreamerName.Value or "fun.xyz on top") else setSpoofedName(State.originalUsername) end end})
    Misc:AddInput("StreamerName",  {Text="Spoof Name", Default="fun.xyz on top", Placeholder="Enter name", Callback=function(v) if Library.Options.StreamerMode.Value then setSpoofedName(v ~= "" and v or State.originalUsername) end end})
    Misc:AddToggle("NoMuzzleFlash",   {Text="No Muzzle Flash",     Default=false, Callback=function(v) State.NoMuzzleFlash = v; applyNoMuzzleFlash(v) end})
    Misc:AddToggle("NoFootsteps",     {Text="No Footstep Sounds",  Default=false, Callback=function(v) setNoFootsteps(v) end})
    Misc:AddToggle("CustomFOVEnabled",{Text="Custom FOV",          Default=false, Callback=function(v) applyCustomFOV(v, Library.Options.CustomFOVValue.Value or 90) end})
    Misc:AddSlider("CustomFOVValue",  {Text="FOV Value",           Default=90, Min=50, Max=120, Rounding=0, Callback=function(v) if Library.Options.CustomFOVEnabled.Value then applyCustomFOV(true, v) end end})
    Misc:AddToggle("KillSayEnabled",  {Text="Kill Say",            Default=globals.KillSay.Enabled, Callback=function(v) globals.KillSay.Enabled = v end})
    Misc:AddToggle("NoSprintPenalty", {Text="No Sprint Penalty",   Default=false, Callback=function(v) applyNoSprintPenalty(v) end})

    -- VISUALS
    local Char  = TabVisuals:AddLeftGroupbox("Character")
    local Gun   = TabVisuals:AddRightGroupbox("Gun")
    local Cross = TabVisuals:AddLeftGroupbox("Crosshair")
    local HM    = TabVisuals:AddRightGroupbox("Hitmarker")

    Char:AddToggle("CharEnabled", {Text="Custom Appearance", Default=false, Callback=function(v) State.charEnabled = v; if v then if LocalPlayer.Character then applyCharAppearance(LocalPlayer.Character) end else revertAppearance(State.charOriginal) end end})
    Char:AddColorPicker("CharColor", {Text="Color", Default=State.charColor, Callback=function(v) State.charColor = v; if State.charEnabled and LocalPlayer.Character then applyCharAppearance(LocalPlayer.Character) end end})
    Char:AddDropdown("CharMaterial", {Text="Material", Values={'Plastic','SmoothPlastic','Neon','Metal','DiamondPlate','Foil','Fabric','ForceField','Wood','Marble','Granite','Slate','Concrete','Glass'}, Default='ForceField', Multi=false, Callback=function(v) State.charMaterial = Enum.Material[v]; if State.charEnabled and LocalPlayer.Character then applyCharAppearance(LocalPlayer.Character) end end})

    Gun:AddToggle("GunEnabled", {Text="Custom Gun Appearance", Default=false, Callback=function(v) State.gunEnabled = v; if v then applyGunAppearance() else revertAppearance(State.gunOriginal) end end})
    Gun:AddColorPicker("GunColor", {Text="Color", Default=State.gunColor, Callback=function(v) State.gunColor = v; if State.gunEnabled then applyGunAppearance() end end})
    Gun:AddDropdown("GunMaterial", {Text="Material", Values={'Plastic','SmoothPlastic','Neon','Metal','DiamondPlate','Foil','Fabric','ForceField','Wood','Marble','Granite','Slate','Concrete','Glass'}, Default='Plastic', Multi=false, Callback=function(v) State.gunMaterial = Enum.Material[v]; if State.gunEnabled then applyGunAppearance() end end})

    Cross:AddToggle("CrosshairEnabled",        {Text="Crosshair",        Default=globals.Crosshair.Enabled,        Callback=function(v) globals.Crosshair.Enabled        = v end})
    Cross:AddToggle("CrosshairDot",            {Text="Center Dot",       Default=globals.Crosshair.Dot,            Callback=function(v) globals.Crosshair.Dot            = v end})
    Cross:AddToggle("CrosshairOutline",        {Text="Outline",          Default=globals.Crosshair.Outline,        Callback=function(v) globals.Crosshair.Outline        = v end})
    Cross:AddToggle("CrosshairSpin",           {Text="Spin",             Default=globals.Crosshair.Spin,           Callback=function(v) globals.Crosshair.Spin           = v end})
    Cross:AddToggle("CrosshairFollowMouse",    {Text="Follow Mouse",     Default=globals.Crosshair.FollowMouse,    Callback=function(v) globals.Crosshair.FollowMouse    = v end})
    Cross:AddToggle("CrosshairShowVisibility", {Text="Show Visibility",  Default=globals.Crosshair.ShowVisibility, Callback=function(v) globals.Crosshair.ShowVisibility = v; if not v then setrenderproperty(State.visText, "Visible", false) end end})
    Cross:AddDropdown("CrosshairStyle",        {Text="Style", Values={'Cross','Circle','Dot','TCross'}, Default='Cross', Multi=false, Callback=function(v) globals.Crosshair.Style = v end})
    Cross:AddSlider("CrosshairSize",      {Text="Size",      Default=globals.Crosshair.Size,      Min=2, Max=30, Rounding=0, Callback=function(v) globals.Crosshair.Size      = v end})
    Cross:AddSlider("CrosshairGap",       {Text="Gap",       Default=globals.Crosshair.Gap,       Min=0, Max=20, Rounding=0, Callback=function(v) globals.Crosshair.Gap       = v end})
    Cross:AddSlider("CrosshairThickness", {Text="Thickness", Default=globals.Crosshair.Thickness, Min=1, Max=5,  Rounding=1, Callback=function(v) globals.Crosshair.Thickness = v end})
    Cross:AddColorPicker("CrosshairColor",{Text="Crosshair Color", Default=globals.Crosshair.Color, Callback=function(v) globals.Crosshair.Color = v end})

    HM:AddToggle("HitmarkerEnabled", {Text="Hitmarker",   Default=globals.Hitmarker.Enabled, Callback=function(v) globals.Hitmarker.Enabled = v end})
    HM:AddToggle("HitmarkerOutline", {Text="HM Outline",  Default=globals.Hitmarker.Outline, Callback=function(v) globals.Hitmarker.Outline = v end})
    HM:AddToggle("HitmarkerSound",   {Text="Sound",       Default=globals.Hitmarker.Sound,   Callback=function(v) globals.Hitmarker.Sound   = v end})
    HM:AddSlider("HitmarkerSize",     {Text="HM Size",       Default=globals.Hitmarker.Size, Min=2,  Max=30,  Rounding=0, Callback=function(v) globals.Hitmarker.Size = v end})
    HM:AddSlider("HitmarkerDuration", {Text="Duration (ms)", Default=250,                     Min=50, Max=800, Rounding=0, Callback=function(v) globals.Hitmarker.Duration = v/1000 end})
    HM:AddColorPicker("HitmarkerColor",     {Text="Hit Color",  Default=globals.Hitmarker.Color,     Callback=function(v) globals.Hitmarker.Color     = v end})
    HM:AddColorPicker("HitmarkerKillColor", {Text="Kill Color", Default=globals.Hitmarker.KillColor, Callback=function(v) globals.Hitmarker.KillColor = v end})
end

SetupUI()
MainLoop()

local function Cleanup()
    -- your cleanup below
    State.Prediction:setEnabled(false)
    table.clear(State.Prediction.Players)

    for player in next, State.ESPObjects do RemoveESP(player) end
    for corpse  in pairs(State.CorpseESP) do RemoveCorpseESP(corpse) end
    if CorpseContainer and CorpseContainer.Parent then CorpseContainer:Destroy() end

    if State.Connections.renderConn         then State.Connections.renderConn:Disconnect() end
    if State.Connections.inputBeganConn     then State.Connections.inputBeganConn:Disconnect() end
    if State.Connections.inputEndedConn     then State.Connections.inputEndedConn:Disconnect() end
    if State.Connections.cameraConn         then State.Connections.cameraConn:Disconnect() end
    if State.Connections.playerAddedConn    then State.Connections.playerAddedConn:Disconnect() end
    if State.Connections.playerRemovingConn then State.Connections.playerRemovingConn:Disconnect() end
    if State.fireModeEquipConn              then State.fireModeEquipConn:Disconnect() end
    if velTrackerConn                       then velTrackerConn:Disconnect() end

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
        local ok, B = pcall(require, game:GetService("ReplicatedStorage").Client.Libraries.Bullets)
        if ok and B and State.originalFire and isfunctionhooked(B.Fire) then
            restorefunction(B.Fire)
        end
    end

    if State.triggerbotShooting then
        local ok, pc = pcall(function()
            return require(game:GetService("ReplicatedStorage").Client.Classes.Players).get()
        end)
        if ok and pc then
            pcall(function() pc.Character.Actions.UseItem(pc.Character, "End") end)
        end
    end

    cleardrawcache()

    State.equipAnywhere          = false
    State.triggerbotShooting     = false
    State.AimbotActive           = false
    State.allFireModes           = false
    State.GlobalFlinchMod        = 1
    State.vehicleModsEnabled     = false
    State.instantReloadEnabled   = false
    State.reloadHooked           = false
    State.originalOnReload       = nil
    State.customLightMode        = false
    State.CurrentTarget          = nil
    State.CurrentTargetPart      = nil
    State.CurrentTargetScreenPos = nil

    applyNoMuzzleFlash(false)
    setNoFootsteps(false)
    applyNoSprintPenalty(false)
    setSkyboxEnabled(false)
    setRemoveClouds(false)
    applyNoDamageTint(false)

    if State.AR2Lighting and State.originalLightingSetMode then
        pcall(function()
            if isfunctionhooked(State.AR2Lighting.SetMode) then
                restorefunction(State.AR2Lighting.SetMode)
            end
        end)
    end

    restoreLighting()
    destroyAllVehicleESPs()

    for _, conn in ipairs(State.vehicleESPConns) do conn:Disconnect() end
    table.clear(State.vehicleESPConns)

    getgenv().CheatLoaded = nil
end

-- Register unload hook with uwuware if available
if type(Library.OnUnload) == "function" then
    pcall(function() Library:OnUnload(Cleanup) end)
elseif type(Library.Unload) == "function" then
    local _origUnload = Library.Unload
    Library.Unload = function(...) Cleanup(); return _origUnload(...) end
end