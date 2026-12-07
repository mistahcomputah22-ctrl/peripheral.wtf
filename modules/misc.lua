--!optimize 2
--!nocheck

return function(Ctx)
    local Services    = Ctx.Services
    local RunService  = Services.RunService
    local Workspace   = Services.Workspace
    local LocalPlayer = Services.LocalPlayer
    local State       = Ctx.State
    local globals     = Ctx.globals

    local function resolvePlayerClass()
        local ok, pc = pcall(function()
            return require(game:GetService("ReplicatedStorage").Client.Classes.Players).get()
        end)
        if ok and pc then
            State.PlayerClass = pc
            State.playerClass = pc
        end
    end

    resolvePlayerClass()
    if State.Connections.charClassConn then State.Connections.charClassConn:Disconnect() end
    State.Connections.charClassConn = LocalPlayer.CharacterAdded:Connect(resolvePlayerClass)

    local function FetchPlayerClass()
        if not State.PlayerClass then
            local ok, pc = pcall(function()
                return require(game:GetService("ReplicatedStorage").Client.Classes.Players).get()
            end)
            if ok and pc then State.PlayerClass = pc end
        end
        return State.PlayerClass
    end

    local function getPlayerChar()
        local ok, pc = pcall(function()
            return require(game:GetService("ReplicatedStorage").Client.Classes.Players).get()
        end)
        if ok and pc and pc.Character then return pc.Character end

        if State.PlayerClass and State.PlayerClass.Character then
            return State.PlayerClass.Character
        end

        local uid = LocalPlayer.UserId
        for _, v in next, filtergc("table", { Keys = { "UserId", "Health", "MoveState" } }) do
            local ok2, match = pcall(function()
                return rawget(v, "UserId") == uid
                    and type(rawget(v, "Health")) == "table"
                    and type(rawget(v, "MoveState")) == "string"
            end)
            if ok2 and match then return v end
        end

        return nil
    end

    local function setSpoofedName(newName)
        State.spoofedUsername   = newName
        LocalPlayer.Name        = newName
        LocalPlayer.DisplayName = newName

        local plrGui = LocalPlayer.PlayerGui
        if plrGui then
            for _, gui in ipairs(plrGui:GetDescendants()) do
                if gui:IsA("TextLabel") and gui.Text == State.originalUsername then
                    gui.Text = newName
                end
            end
        end

        local leaderstats = LocalPlayer:FindFirstChild("leaderstats")
        local nameStat    = leaderstats and leaderstats:FindFirstChild("Name")
        if nameStat and nameStat:IsA("StringValue") then
            nameStat.Value = newName
        end
    end

    local zombieCircleTimer = 0
    local function zombieCircle()
        if not State.zombieList then State.zombieList = {} end

        if tick() - zombieCircleTimer < 0.15 then return end
        zombieCircleTimer = tick()

        local char = LocalPlayer.Character
        if not char then return end
        local hrp = char:FindFirstChild("HumanoidRootPart")
        if not hrp then return end
        local mobs = Workspace:FindFirstChild("Zombies")
        if not mobs then return end

        table.clear(State.zombieList)
        for _, zombie in ipairs(mobs:GetChildren()) do
            if zombie:FindFirstChild("HumanoidRootPart") then
                table.insert(State.zombieList, zombie)
            end
        end

        if #State.zombieList == 0 then return end

        local pos   = hrp.Position
        local step  = 360 / #State.zombieList
        local angle = (tick() * globals.ZombieCircle.Speed) % 360

        for i, zombie in ipairs(State.zombieList) do
            local rot = math.rad((angle + i * step) % 360)
            zombie.HumanoidRootPart.CFrame = CFrame.new(
                pos.X + math.cos(rot) * globals.ZombieCircle.Radius,
                pos.Y,
                pos.Z + math.sin(rot) * globals.ZombieCircle.Radius
            )
        end
    end

    local function applyNoSprintPenalty(enabled)
        if not enabled then
            if State.originalPenaltyFunc and State.originalPenaltyIdx then
                pcall(debug.setupvalue, State.originalPenaltyFunc, State.originalPenaltyIdx, State.originalPenaltyUpval)
            end
            State.originalPenaltyFunc  = nil
            State.originalPenaltyIdx   = nil
            State.originalPenaltyUpval = nil
            return
        end

        local found = false
        for _, v in next, filtergc("function", { IgnoreExecutor = true }) do
            if found then break end
            if not islclosure(v) then continue end
            local ok, info = pcall(getinfo, v)
            if not ok or not info then continue end

            for i = 1, 20 do
                local ok2, upval = pcall(debug.getupvalue, v, i)
                if not ok2 then break end
                if type(upval) == "number" and upval > 0.1 and upval < 1.0 then
                    local ok3, name = pcall(debug.getupvaluename or function() return "" end, v, i)
                    local nm = (ok3 and name or ""):lower()
                    if nm:find("penalty") or nm:find("sprint") or nm:find("stamina") or nm:find("speed") then
                        State.originalPenaltyFunc  = v
                        State.originalPenaltyIdx   = i
                        State.originalPenaltyUpval = upval
                        pcall(debug.setupvalue, v, i, 0)
                        found = true
                        break
                    end
                end
            end
        end

        if not found then
            local ok, pc = pcall(function()
                return require(game:GetService("ReplicatedStorage").Client.Classes.Players).get()
            end)
            if ok and pc and pc.Character then
                local char = pc.Character
                pcall(function()
                    if type(rawget(char, "SprintPenalty")) == "number" then
                        rawset(char, "SprintPenalty", 0)
                    end
                    if type(rawget(char, "AimPenalty")) == "number" then
                        rawset(char, "AimPenalty", 0)
                    end
                end)
            end
        end
    end

    local function applyCustomFOV(enabled, fovValue)
        if State.fovTweenConn then
            State.fovTweenConn:Disconnect()
            State.fovTweenConn = nil
        end
        State.customFOVActive = enabled
        if not enabled then return end
        State.fovTweenConn = RunService.RenderStepped:Connect(function()
            Services.Camera.FieldOfView = fovValue
        end)
    end

    local footstepConns = {}
    local function setNoFootsteps(enabled)
        for _, c in ipairs(footstepConns) do c:Disconnect() end
        table.clear(footstepConns)
        if not enabled then return end

        local function muteChar(char)
            if not char then return end
            local function muteDesc(desc)
                if desc:IsA("Sound") then
                    local name = desc.Name:lower()
                    if name:find("step") or name:find("foot") or name:find("land")
                        or name:find("run") or name:find("walk") or name:find("jump") then
                        desc.Volume = 0
                    end
                end
            end
            for _, desc in ipairs(char:GetDescendants()) do muteDesc(desc) end
            table.insert(footstepConns, char.DescendantAdded:Connect(muteDesc))
        end

        if LocalPlayer.Character then muteChar(LocalPlayer.Character) end
        table.insert(footstepConns, LocalPlayer.CharacterAdded:Connect(function(char)
            task.wait(0.3)
            muteChar(char)
        end))
    end

    local function sendKillSay(chatLib, victimName)
        if not globals.KillSay.Enabled then return end
        local text = string.format(State.KillInsults[math.random(1, #State.KillInsults)], victimName)
        task.delay(0.2, function()
            if chatLib and chatLib.Send then
                pcall(chatLib.Send, chatLib, text)
            else
                local remote    = game:GetService("ReplicatedStorage"):FindFirstChild("DefaultChatSystemChatEvents")
                local sayRemote = remote and remote:FindFirstChild("SayMessageRequest")
                if sayRemote then pcall(sayRemote.FireServer, sayRemote, text, "All") end
            end
        end)
    end

    LocalPlayer.CharacterAdded:Connect(function()
        State.equipAnywhereHooked = false
    end)

    Ctx.Misc = {
        resolvePlayerClass   = resolvePlayerClass,
        FetchPlayerClass     = FetchPlayerClass,
        getPlayerChar        = getPlayerChar,
        setSpoofedName       = setSpoofedName,
        zombieCircle         = zombieCircle,
        applyNoSprintPenalty = applyNoSprintPenalty,
        applyCustomFOV       = applyCustomFOV,
        setNoFootsteps       = setNoFootsteps,
        sendKillSay          = sendKillSay,
    }
end
