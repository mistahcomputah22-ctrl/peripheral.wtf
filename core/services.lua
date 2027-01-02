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
