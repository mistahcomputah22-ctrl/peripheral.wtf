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
