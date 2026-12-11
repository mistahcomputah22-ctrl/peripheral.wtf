--!optimize 2
--!nocheck

return function(Ctx)
    local Services        = Ctx.Services
    local LocalPlayer     = Services.LocalPlayer
    local UserInputService = Services.UserInputService
    local globals         = Ctx.globals
    local V3              = Ctx.Math.V3

    local Fly = Ctx.Fly or {}
    Ctx.Fly = Fly

    local UP   = V3(0, 1, 0)
    local ZERO = V3(0, 0, 0)

    local activeChar
    local activeHum
    local savedPlatformStand
    local savedWalkSpeed

    local function getCharacter()
        local char = LocalPlayer.Character
        if not char or not char.Parent then return nil end

        local hum = char:FindFirstChildOfClass("Humanoid")
        local hrp = char:FindFirstChild("HumanoidRootPart")
        if not hum or not hrp or hum.Health <= 0 then return nil end

        return char, hum, hrp
    end

    local function restore()
        if activeHum and activeHum.Parent then
            pcall(function()
                if savedPlatformStand ~= nil then
                    activeHum.PlatformStand = savedPlatformStand
                end
                if savedWalkSpeed ~= nil then
                    activeHum.WalkSpeed = savedWalkSpeed
                end
            end)
        end

        activeChar          = nil
        activeHum           = nil
        savedPlatformStand  = nil
        savedWalkSpeed      = nil
    end

    local function stopVelocity()
        local _, hum, hrp = getCharacter()
        if hrp and not (hum and hum.SeatPart) then
            pcall(function() hrp.AssemblyLinearVelocity = ZERO end)
        end
    end

    function Fly.disable()
        globals.Fly.Enabled = false
        stopVelocity()
        restore()
    end

    function Fly.update()
        if not globals.Fly.Enabled then
            if activeHum then
                stopVelocity()
                restore()
            end
            return
        end

        local char, hum, hrp = getCharacter()
        if not char then
            restore()
            return
        end

        -- Seats/vehicles own the character's assembly; do not fight them.
        if hum.SeatPart then
            restore()
            return
        end

        if activeChar ~= char then
            restore()
            activeChar          = char
            activeHum           = hum
            savedPlatformStand  = hum.PlatformStand
            savedWalkSpeed      = hum.WalkSpeed
        end

        -- Keep the humanoid out of its own locomotion state while flying.
        if not hum.PlatformStand then hum.PlatformStand = true end
        if hum.WalkSpeed ~= 0 then hum.WalkSpeed = 0 end

        local cam = Services.Camera
        local move = ZERO
        if cam and not UserInputService:GetFocusedTextBox() then
            local look  = cam.CFrame.LookVector
            local right = cam.CFrame.RightVector

            if UserInputService:IsKeyDown(Enum.KeyCode.W) then move += look end
            if UserInputService:IsKeyDown(Enum.KeyCode.S) then move -= look end
            if UserInputService:IsKeyDown(Enum.KeyCode.D) then move += right end
            if UserInputService:IsKeyDown(Enum.KeyCode.A) then move -= right end
            if UserInputService:IsKeyDown(Enum.KeyCode.Space) then move += UP end
            if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then move -= UP end
        end

        if move.Magnitude > 0 then
            move = move.Unit * globals.Fly.Speed
        end

        -- Drive the root assembly rather than writing CFrame.
        hrp.AssemblyLinearVelocity = move
    end
end
