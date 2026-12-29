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

local function resolveBaseDir()
    if type(getgenv().PERIPHERAL_DIR) == "string" then
        return getgenv().PERIPHERAL_DIR
    end
    local candidates = { "my-project/", "peripheral/", "peripheral.wtf/", "" }
    if type(isfile) == "function" then
        for _, dir in ipairs(candidates) do
            if isfile(dir .. "core/services.lua") then
                return dir
            end
        end
    end
    if type(isfolder) == "function" then
        for _, dir in ipairs(candidates) do
            local folder = dir:gsub("/$", "")
            if folder ~= "" and isfolder(folder) then
                return dir
            end
        end
    end
    return ""
end

local BASE_DIR = resolveBaseDir()

local function import(relPath)
    local content, readErr

    -- Try multiple path candidates directly with readfile. Some executors
    -- resolve isfile/readfile under different roots, so don't trust a single
    -- BASE_DIR prefix; attempt each plausible path until one reads.
    local candidates = {
        BASE_DIR .. relPath,
        relPath,
        "peripheral.wtf/" .. relPath,
        "peripheral/" .. relPath,
        "my-project/" .. relPath,
        -- Absolute Windows path: executors sometimes sandbox readfile to their
        -- own workspace but still allow absolute paths within it.
        "C:/Users/mistah conputahsigma/Desktop/peripheral.wtf/" .. relPath,
    }

    if type(readfile) == "function" then
        for _, path in ipairs(candidates) do
            local ok, res = pcall(readfile, path)
            if ok and type(res) == "string" then
                content = res
                break
            end
            readErr = tostring(res)
        end
    end

    if type(content) ~= "string" then
        error(string.format(
            "[peripheral.wtf] Module file not found: %s (%s)",
            relPath, tostring(readErr)
        ))
    end

    local chunk, compileErr = loadstring(content, "@" .. relPath)
    if not chunk then
        error(string.format("[peripheral.wtf] Failed to compile %s: %s", relPath, tostring(compileErr)))
    end
    return chunk()
end
local libOk, libErr = pcall(import, "ui/library.lua")
if not libOk then
    error(string.format(
        "[peripheral.wtf] Failed to load ui/library.lua (save your UI library source there): %s",
        tostring(libErr)
    ))
end

local Library = getgenv().library or library
if not Library then
    error("[peripheral.wtf] ui/library.lua executed but did not set getgenv().library.")
end

local Ctx = {
    Library = Library,
    Options = Library.flags,
}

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
    local modInit = import(path)
    if type(modInit) == "function" then
        local ok, runErr = pcall(modInit, Ctx)
        if not ok then
            error(string.format("[peripheral.wtf] Error initializing %s: %s", path, tostring(runErr)))
        end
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

    if Ctx.Fly and Ctx.Fly.disable then pcall(Ctx.Fly.disable) end
    if Ctx.Visuals and Ctx.Visuals.cleanupHitmarker then pcall(Ctx.Visuals.cleanupHitmarker) end
    if Ctx.ESP and Ctx.ESP.cleanupWorldESP then pcall(Ctx.ESP.cleanupWorldESP) end
    if type(Ctx.NetworkRestore) == "function" then pcall(Ctx.NetworkRestore) end

    State.Prediction:setEnabled(false)
    if Ctx.Combat.cleanupPrediction then pcall(Ctx.Combat.cleanupPrediction) end
    table.clear(State.Prediction.Players)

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
    Ctx.Misc.setNoFootsteps(false)
    Ctx.Misc.applyNoSprintPenalty(false)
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
