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
        -- The Atmosphere was destroyed or re-parented (AR2 controller mode swap).
        -- Drop the stale snapshot so the new object gets fresh-original values.
        atmosphereSnapshot = nil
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
            -- controller can't overwrite them. Runs on both RenderStepped and
            -- Heartbeat so we always win against mode swaps.
            enforceActiveLighting()
        end
    end

    -- Re-assert lighting every frame. RenderStepped runs after AR2's controller
    -- writes and before the frame renders; Heartbeat runs after the game's
    -- physics/lighting step. Both together mean AR2 can't overwrite between
    -- frames.
    State.Connections.lightingConn  = RunService.RenderStepped:Connect(tickLighting)
    State.Connections.lightingConn2 = RunService.Heartbeat:Connect(tickLighting)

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
