--!optimize 2
--!nocheck

return function(Ctx)
    local Services          = Ctx.Services
    local Lighting          = Services.Lighting
    local ReplicatedStorage = Services.ReplicatedStorage
    local RGB               = Ctx.Math.RGB
    local State             = Ctx.State
    local globals           = Ctx.globals
    local World             = Ctx.World

    local function applyNoDamageTint(enabled)
        local damageFade = Lighting:FindFirstChild("DamageFade")
        if damageFade then damageFade.Enabled = not enabled end
    end

    local Skybox = Instance.new("Sky")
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
        if clouds then clouds.Enabled = not enabled end
    end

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
    end

    local function toggleRemoveFoliage(enabled)
        toggleHideModels(enabled, { "bush", "shrub", "foliage", "plant", "fern", "leaves", "grass" }, "hiddenFoliage")
    end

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

        Lighting.FogStart  = l.NoFog and 0      or s.FogStart
        Lighting.FogEnd    = l.NoFog and 100000 or s.FogEnd
        Lighting.ClockTime = l.CustomTime and l.TimeValue or s.ClockTime
    end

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
