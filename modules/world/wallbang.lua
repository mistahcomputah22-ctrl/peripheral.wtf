--!optimize 2
--!nocheck

return function(Ctx)
    local CollectionService = Ctx.Services.CollectionService
    local State             = Ctx.State
    local World             = Ctx.World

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

    World.startWallbangTagging = startWallbangTagging
    World.stopWallbangTagging  = stopWallbangTagging
end
