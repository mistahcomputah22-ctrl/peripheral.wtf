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

    ESP.CorpseContainer       = nil
    ESP.RemoveCorpseESP       = RemoveCorpseESP
    ESP.initVehicleESP        = initVehicleESP
    ESP.destroyAllVehicleESPs = destroyAllVehicleESPs
    ESP.renderWorldESP        = renderWorldESP
    ESP.cleanupWorldESP       = cleanupWorldESP
end
