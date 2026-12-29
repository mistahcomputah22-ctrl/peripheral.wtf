--!optimize 2
--!nocheck

-- AR2 Melee modifications: backshot and zombie health.
--
-- Backshot: intercepts the "Melee Hit Register" network packet and rewrites
-- RayOrigin so the hit always registers from behind the target, making every
-- melee swing count as a backstab.
--
-- Zombie health: pins zombie health to a configured value by scanning
-- Workspace.Zombies and setting health-bearing attributes/values.

return function(Ctx)
    local Services    = Ctx.Services
    local Workspace   = Services.Workspace
    local LocalPlayer = Services.LocalPlayer
    local ReplicatedStorage = Services.ReplicatedStorage
    local State       = Ctx.State
    local globals     = Ctx.globals
    local Network     = Ctx.Network

    local Melee = {}
    Ctx.Melee = Melee

    local meleeState = {
        sendOriginal   = nil,
        sendHooked     = false,
        zombieConn     = nil,
        zombieHealth   = 100,
    }

    -- ------------------------------------------------------------------
    -- Zombie health pinning
    -- ------------------------------------------------------------------
    local function setZombieHealth(instance, value)
        if not instance or not instance.Parent then return end

        -- Humanoid (some zombies might carry one)
        local humanoid = instance:FindFirstChildOfClass("Humanoid")
        if humanoid then
            pcall(function() humanoid.MaxHealth = value end)
            pcall(function() humanoid.Health = value end)
        end

        -- Value objects (Health, MaxHealth, HP, etc.)
        for _, name in ipairs({ "Health", "MaxHealth", "HP", "ZombieHealth", "ZombieHP" }) do
            local v = instance:FindFirstChild(name, true)
            if v and v:IsA("ValueBase") then
                pcall(function() v.Value = value end)
            end
        end

        -- Attributes
        local ok, attrs = pcall(function() return instance:GetAttributes() end)
        if ok and type(attrs) == "table" then
            for k, _ in pairs(attrs) do
                local kl = k:lower()
                if kl:find("health") or kl:find("hp") then
                    pcall(function() instance:SetAttribute(k, value) end)
                end
            end
        end
    end

    local function isZombieModel(d)
        if not d or not d.Parent or not d:IsA("Model") then return false end
        local ancestor = d
        for i = 1, 6 do
            if not ancestor.Parent then break end
            ancestor = ancestor.Parent
            if ancestor.Name == "Zombies" then
                return true
            end
        end
        return false
    end

    local function pinZombieHealth(enabled)
        if not enabled then
            if meleeState.zombieConn then
                meleeState.zombieConn:Disconnect()
                meleeState.zombieConn = nil
            end
            return
        end

        local zombies = Workspace:FindFirstChild("Zombies")
        if zombies then
            for _, z in ipairs(zombies:GetChildren()) do
                setZombieHealth(z, meleeState.zombieHealth)
            end
        end

        meleeState.zombieConn = Workspace.DescendantAdded:Connect(function(d)
            if isZombieModel(d) then
                task.defer(function()
                    setZombieHealth(d, meleeState.zombieHealth)
                end)
            end
        end)
    end

    -- ------------------------------------------------------------------
    -- Melee backshot: hook Network.Send to rewrite "Melee Hit Register"
    -- ------------------------------------------------------------------
    local function hookMeleeSend(enabled)
        if not enabled then
            if meleeState.sendHooked and meleeState.sendOriginal then
                pcall(function()
                    if type(Network.Send) == "function" then
                        Network.Send = meleeState.sendOriginal
                    end
                end)
                meleeState.sendHooked = false
                meleeState.sendOriginal = nil
            end
            return
        end

        if meleeState.sendHooked then return end

        local ok, origSend = pcall(function() return Network.Send end)
        if not ok or type(origSend) ~= "function" then return end

        meleeState.sendOriginal = origSend

        local function wrappedSend(self, name, ...)
            if name == "Melee Hit Register" then
                local args = { ... }
                -- Packet shape: WeaponId, AttackId, RayOrigin, RayDirection, Position
                if #args >= 5 then
                    local position = args[5]
                    local rayDirection = args[4]
                    if typeof(position) == "Vector3" then
                        -- Place RayOrigin behind the hit position so the server
                        -- registers the hit as coming from the target's back.
                        local dist = 8
                        if typeof(rayDirection) == "Vector3" and rayDirection.Magnitude > 0 then
                            args[3] = position - rayDirection.Unit * dist
                        end
                    end
                end
                return origSend(self, name, unpack(args))
            end
            return origSend(self, name, ...)
        end

        local okSet = pcall(function()
            Network.Send = wrappedSend
        end)
        if okSet then
            meleeState.sendHooked = true
        end
    end

    -- ------------------------------------------------------------------
    -- Public API
    -- ------------------------------------------------------------------
    function Melee.applyBackshot(enabled)
        hookMeleeSend(enabled)
        globals.MeleeBackshot = enabled and true or false
    end

    function Melee.applyZombieHealth(enabled, value)
        meleeState.zombieHealth = value or 100
        pinZombieHealth(enabled)
        globals.ZombieHealth = enabled and true or false
    end

    function Melee.cleanup()
        hookMeleeSend(false)
        pinZombieHealth(false)
    end

    -- Auto-enable from saved state
    if globals.MeleeBackshot then
        task.defer(function() Melee.applyBackshot(true) end)
    end
    if globals.ZombieHealth then
        task.defer(function() Melee.applyZombieHealth(true, meleeState.zombieHealth) end)
    end

    return Melee
end
