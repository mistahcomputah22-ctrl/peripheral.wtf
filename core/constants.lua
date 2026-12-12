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
