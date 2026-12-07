--!optimize 2
--!nocheck

return function(Ctx)
    local LocalPlayer = Ctx.Services.LocalPlayer
    local State       = Ctx.State
    local Visuals     = Ctx.Visuals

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
        if not State.gunEnabled then
            revertAppearance(State.gunOriginal)
            return
        end
        local char     = LocalPlayer.Character
        local equipped = char and char:FindFirstChild("Equipped")
        if not equipped then return end

        for _, weapon in ipairs(equipped:GetChildren()) do
            if weapon:IsA("Model") then
                for _, part in ipairs(weapon:GetDescendants()) do
                    if part:IsA("BasePart") and part.Name ~= "Handle" then
                        storeOriginal(State.gunOriginal, part)
                        part.Color    = State.gunColor
                        part.Material = State.gunMaterial
                    end
                end
            end
        end
    end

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

    if LocalPlayer.Character then
        applyCharAppearance(LocalPlayer.Character)
    end
    if State.Connections.charAppearedConn then
        State.Connections.charAppearedConn:Disconnect()
    end
    State.Connections.charAppearedConn = LocalPlayer.CharacterAdded:Connect(applyCharAppearance)

    if State.Connections.charGunConn then
        State.Connections.charGunConn:Disconnect()
    end
    State.Connections.charGunConn = LocalPlayer.CharacterAdded:Connect(hookGunEquip)
    hookGunEquip()

    Visuals.revertAppearance    = revertAppearance
    Visuals.applyCharAppearance = applyCharAppearance
    Visuals.applyGunAppearance  = applyGunAppearance
    Visuals.hookGunEquip        = hookGunEquip
end
