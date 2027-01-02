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
