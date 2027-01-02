--!optimize 2
--!nocheck

return function(Ctx)
    local Services    = Ctx.Services
    local RunService  = Services.RunService
    local Workspace   = Services.Workspace
    local LocalPlayer = Services.LocalPlayer
    local UserInputService = Services.UserInputService
    local ReplicatedStorage = Services.ReplicatedStorage
    local State       = Ctx.State
    local globals     = Ctx.globals
    local Reflection  = Ctx.Reflection
    local CFrame      = Ctx.Math.CFrame
    if type(Reflection) ~= "table" then
        error("[peripheral.wtf] core/reflection.lua must load before misc.lua")
    end

    local function resolvePlayerClass()
        local ok, pc = pcall(function()
            return Ctx.Require(ReplicatedStorage.Client.Classes.Players).get()
        end)
        if ok and pc then
            State.PlayerClass = pc
            State.playerClass = pc
        end
    end

    -- Defer the first class resolution so it doesn't block module load; the
    -- CharacterAdded handler above re-resolves on spawn anyway.
    task.defer(resolvePlayerClass)
    if State.Connections.charClassConn then State.Connections.charClassConn:Disconnect() end
    State.Connections.charClassConn = LocalPlayer.CharacterAdded:Connect(function()
        task.defer(resolvePlayerClass)
    end)

    local function FetchPlayerClass()
        if not State.PlayerClass then
            local ok, pc = pcall(function()
                return Ctx.Require(ReplicatedStorage.Client.Classes.Players).get()
            end)
            if ok and pc then State.PlayerClass = pc end
        end
        return State.PlayerClass
    end

    local function getPlayerChar()
        local ok, pc = pcall(function()
            return Ctx.Require(ReplicatedStorage.Client.Classes.Players).get()
        end)
        if ok and pc and pc.Character then return pc.Character end

        if State.PlayerClass and State.PlayerClass.Character then
            return State.PlayerClass.Character
        end

        local uid = LocalPlayer.UserId
        if type(filtergc) == "function" then
            local okGc, objects = pcall(filtergc, "table", { Keys = { "UserId", "Health", "MoveState" } })
            if okGc and type(objects) == "table" then
                for _, v in next, objects do
                    local ok2, match = pcall(function()
                        return rawget(v, "UserId") == uid
                            and type(rawget(v, "Health")) == "table"
                            and type(rawget(v, "MoveState")) == "string"
                    end)
                    if ok2 and match then return v end
                end
            end
        end

        return nil
    end

    local function setSpoofedName(newName)
        State.spoofedUsername = newName
        pcall(function() LocalPlayer.Name = newName end)
        pcall(function() LocalPlayer.DisplayName = newName end)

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

        local circleSpeed = math.max(tonumber(globals.ZombieCircle.Speed) or 32, 8)
        for i, zombie in ipairs(State.zombieList) do
            local root = zombie and zombie:FindFirstChild("HumanoidRootPart")
            if root then
                local rot = math.rad((angle + i * step) % 360)
                local target = Vector3.new(
                    pos.X + math.cos(rot) * globals.ZombieCircle.Radius,
                    pos.Y,
                    pos.Z + math.sin(rot) * globals.ZombieCircle.Radius
                )
                -- Drive the root with velocity instead of snapping its CFrame
                -- every 0.15s: teleporting NPC roots flags movement heuristics.
                local offset = target - root.Position
                if offset.Magnitude > 0.05 then
                    root.AssemblyLinearVelocity = offset.Unit * math.min(offset.Magnitude, circleSpeed)
                else
                    root.AssemblyLinearVelocity = offset * 0
                end
            end
        end
    end

    -- AR2 "No Sprint Penalty" = no Hydration/Energy drain.
    --
    -- Proven live in AR2 (place v44, 2026-12-28): the game drains stats
    -- client-side -- a loop calls Stat:Set(current - rate) on the local
    -- character's Energy/Hydration Stat objects ~10-25x/second. The server
    -- never corrects these values (a 49 s remote capture showed zero
    -- messages while stats drained, and pinning them client-side drew no
    -- sync corrections), so suppressing negative deltas inside Stat:Set
    -- pins the stats completely. Item heals and regen (positive deltas)
    -- pass through untouched. Stat objects hang off the game-side
    -- Character object (filtergc: UserId + Health keys) which is replaced
    -- on respawn, so a 1 s heartbeat re-resolves them.
    local statDrainHook = nil
    -- Luau functions can't carry fields; track installed wrappers here
    -- (weak keys) so a stale wrapper is never stacked onto.
    local statDrainMarks = setmetatable({}, { __mode = "k" })

    local function resolveLocalStatPair(StatsClass)
        if type(filtergc) ~= "function" then return nil, nil end
        local okGc, objects = pcall(filtergc, "table", { Keys = { "UserId", "Health" } })
        if not okGc or type(objects) ~= "table" then return nil, nil end
        local uid = LocalPlayer.UserId
        for _, obj in next, objects do
            if type(obj) == "table" and rawget(obj, "UserId") == uid then
                local health    = rawget(obj, "Health")
                local energy    = rawget(obj, "Energy")
                local hydration = rawget(obj, "Hydration")
                if type(health) == "table" and getmetatable(health) == StatsClass
                    and type(energy) == "table" and getmetatable(energy) == StatsClass
                    and type(hydration) == "table" and getmetatable(hydration) == StatsClass then
                    return energy, hydration
                end
            end
        end
        return nil, nil
    end

    local function getStatsClass()
        local okF, Framework = pcall(function()
            return Ctx.Require(Services.ReplicatedFirst.Framework)
        end)
        if not okF or type(Framework) ~= "table" or type(Framework.require) ~= "function" then
            return nil
        end
        local okS, StatsClass = pcall(function()
            return Framework.require("Classes", "Stats")
        end)
        if not okS or type(StatsClass) ~= "table" or type(StatsClass.Set) ~= "function" then
            return nil
        end
        return StatsClass
    end

    local function applyNoSprintPenalty(enabled)
        if not enabled then
            local hook = statDrainHook
            if not hook then return true end
            statDrainHook = nil
            pcall(task.cancel, hook.thread)
            pcall(function()
                if hook.StatsClass.Set == hook.wrapper then
                    hook.StatsClass.Set = hook.origSet
                end
            end)
            return true
        end

        if statDrainHook then return true end

        local StatsClass = getStatsClass()
        if not StatsClass then return false end
        local current = StatsClass.Set
        if type(current) == "function" and statDrainMarks[current] then
            -- A wrapper from a previous load is still installed; leave it
            -- in place rather than stacking a second one.
            return true
        end

        local hook = { StatsClass = StatsClass, origSet = current }
        local wrapper = function(self, value, a3)
            if (self == hook.energy or self == hook.hydration) and value < self.Value then
                return
            end
            return current(self, value, a3)
        end
        statDrainMarks[wrapper] = true
        hook.wrapper = wrapper
        hook.energy, hook.hydration = resolveLocalStatPair(StatsClass)
        StatsClass.Set = wrapper
        statDrainHook = hook

        hook.thread = task.spawn(function()
            while statDrainHook == hook do
                local energy, hydration = resolveLocalStatPair(StatsClass)
                if energy then hook.energy = energy end
                if hydration then hook.hydration = hydration end
                task.wait(1)
            end
        end)
        return true
    end

    local originalFOV = nil

    local function readFOV(cam)
        return cam.FieldOfView
    end

    local function setFOV(cam, value)
        cam.FieldOfView = value
    end

    local function applyCustomFOV(enabled, fovValue)
        if State.fovTweenConn then
            State.fovTweenConn:Disconnect()
            State.fovTweenConn = nil
        end
        State.customFOVActive = enabled
        local Camera = Services.Camera
        if not enabled then
            if originalFOV ~= nil and Camera then
                pcall(function() Camera.FieldOfView = originalFOV end)
            end
            originalFOV = nil
            return
        end
        if Camera and originalFOV == nil then
            local ok, fov = pcall(function() return Camera.FieldOfView end)
            if ok and type(fov) == "number" then originalFOV = fov end
        end
        State.fovTweenConn = RunService.RenderStepped:Connect(function()
            -- Read the camera FOV directly (no per-frame pcall overhead) and
            -- skip the property write when the camera already holds the target
            -- FOV (something else set it).
            local cam = Services.Camera
            if not cam then return end
            local current = cam.FieldOfView
            if current == fovValue then return end
            cam.FieldOfView = fovValue
        end)
    end

    local footstepConns = {}
    local mutedSounds = {}
    local function setNoFootsteps(enabled)
        State.footstepsMuted = enabled and true or false

        for _, c in ipairs(footstepConns) do c:Disconnect() end
        table.clear(footstepConns)

        if not enabled then
            for sound, volume in pairs(mutedSounds) do
                if sound and sound.Parent then
                    pcall(function() sound.Volume = volume end)
                end
            end
            table.clear(mutedSounds)
            return
        end

        local function muteDesc(desc)
            if desc:IsA("Sound") then
                local name = desc.Name:lower()
                if name:find("step") or name:find("foot") or name:find("land")
                    or name:find("run") or name:find("walk") or name:find("jump") then
                    if mutedSounds[desc] == nil then
                        mutedSounds[desc] = desc.Volume
                    end
                    desc.Volume = 0
                end
            end
        end
        local function muteChar(char)
            if not char then return end
            for _, desc in ipairs(char:GetDescendants()) do muteDesc(desc) end
            table.insert(footstepConns, char.DescendantAdded:Connect(muteDesc))
        end

        if LocalPlayer.Character then muteChar(LocalPlayer.Character) end
        table.insert(footstepConns, LocalPlayer.CharacterAdded:Connect(function(char)
            task.wait(0.3)
            if not State.footstepsMuted then return end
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
                local remote    = ReplicatedStorage:FindFirstChild("DefaultChatSystemChatEvents")
                local sayRemote = remote and remote:FindFirstChild("SayMessageRequest")
                if sayRemote then pcall(sayRemote.FireServer, sayRemote, text, "All") end
            end
        end)
    end

    if State.footstepsMuted == nil then State.footstepsMuted = false end
    -- NOTE: no respawn reset of State.equipAnywhereHooked here. The hooked
    -- Characters class table is a require-cache singleton that survives
    -- respawns and loader re-runs; resetting the flag on CharacterAdded made
    -- the retry in weapon_mods.lua stack a second wrapper over the first.

    -- ------------------------------------------------------------------
    -- Infinite jump. AR2's custom input system sinks the default jump
    -- (UserInputService.JumpRequest never fires), and the game's own
    -- attemptJump (Client.Classes.Characters) refuses mid-air jumps by
    -- design. So on Space/ButtonA while in Freefall we replicate
    -- attemptJump's body ourselves: JumpPower + ChangeState(Jumping) +
    -- the same "Character Jumped" packet a real ground jump sends, with
    -- attemptJump's InCombat charge bookkeeping so the client-side jump
    -- counter stays consistent with the packets the server sees.
    -- ------------------------------------------------------------------
    local jumpConfig = nil
    local function getJumpConfig()
        if jumpConfig ~= nil then return jumpConfig end
        local ok, cfg = pcall(function()
            local Framework = Ctx.Require(Services.ReplicatedFirst.Framework)
            return Framework and Framework.require("Configs", "Character").Jump or nil
        end)
        jumpConfig = (ok and type(cfg) == "table" and cfg) or false
        return jumpConfig
    end

    local lastInfJumpAt = 0
    local lastJumpVelY = 0
    if State.Connections.infJumpConn then State.Connections.infJumpConn:Disconnect() end
    State.Connections.infJumpConn = UserInputService.InputBegan:Connect(function(input, processed)
        if processed then return end
        if input.KeyCode ~= Enum.KeyCode.Space
            and input.KeyCode ~= Enum.KeyCode.ButtonA then return end
        if not globals.InfiniteJump then return end

        local char = getPlayerChar()
        if not char then return end
        local hum = char:FindFirstChildOfClass("Humanoid")
        if not hum or hum.Health <= 0 or char.Sitting then return end

        -- Work like a normal jump: allowed from ground or air. Also allows
        -- jumping at the apex (top) of a jump when vertical velocity is ~0.
        local state = hum:GetState()
        local isGrounded = state == Enum.HumanoidStateType.Running
            or state == Enum.HumanoidStateType.RunningNoPhysics
            or state == Enum.HumanoidStateType.Landed
        local atApex = not isGrounded and math.abs(hum.AssemblyLinearVelocity.Y) < 2
        if not (isGrounded or atApex or state == Enum.HumanoidStateType.Freefall) then return end
        if (char.JumpDebounce or 0) > 0 then return end
        if os.clock() - lastInfJumpAt < 0.15 then return end
        lastInfJumpAt = os.clock()
        lastJumpVelY = hum.AssemblyLinearVelocity and hum.AssemblyLinearVelocity.Y or 0

        local cfg = getJumpConfig()
        local jumpPower = (cfg and cfg.JumpPower) or hum.JumpPower
        local rateLimit = (cfg and cfg.RateLimit) or 0.35

        -- Mirror attemptJump's InCombat charge bookkeeping.
        if char.InCombat then
            char.JumpCharges = (char.JumpCharges or 0) + 1
            char.LastJumpAt = os.clock()
        end
        if char.JumpDebounce ~= nil then char.JumpDebounce = rateLimit end

        local okJump, errJump = pcall(function()
            hum.JumpPower = jumpPower
            hum.UseJumpPower = true
            hum:ChangeState(Enum.HumanoidStateType.Jumping)
        end)
        if not okJump then
            warn("[peripheral.wtf] InfiniteJump: " .. tostring(errJump))
        end
        pcall(function() char.Animator:RunAction("Jump", "Running") end)
        local network = Ctx.Network
        if network then
            pcall(function() network:Send("Character Jumped", "Running") end)
        end
        if char.Jumped then pcall(function() char.Jumped:Fire() end) end
    end)

    -- ------------------------------------------------------------------
    -- No Fall Damage: when the humanoid lands from a freefall, AR2 applies
    -- fall damage based on fall distance. We detect the Landed/Running state
    -- change after Freefall and instantly restore health to MaxHealth so the
    -- damage never sticks. Also hooks Network.Send to drop any fall-damage
    -- packets the server might send.
    -- ------------------------------------------------------------------
    local noFallDamageConn = nil
    local noFallLastState = nil
    local noFallWasFalling = false
    local noFallSendHooked = false
    local noFallOrigSend = nil
    local function applyNoFallDamage(enabled)
        if noFallDamageConn then
            noFallDamageConn:Disconnect()
            noFallDamageConn = nil
        end
        noFallLastState = nil
        noFallWasFalling = false
        -- Remove the fall-damage packet hook when the feature is disabled so
        -- network.Send stops filtering fall/damage packets after toggle-off.
        if noFallSendHooked then
            local network = Ctx.Network
            if network and type(network.RemoveSendLayer) == "function" then
                network.RemoveSendLayer("nofall")
            end
            noFallSendHooked = false
            noFallOrigSend = nil
        end
        if not enabled then return end

        local char = LocalPlayer.Character
        local function bindHumanoid(hum)
            if not hum then return end
            local c
            c = hum.StateChanged:Connect(function(old, new)
                if not globals.NoFallDamage then return end
                if old == Enum.HumanoidStateType.Freefall
                    and (new == Enum.HumanoidStateType.Landed
                        or new == Enum.HumanoidStateType.Running
                        or new == Enum.HumanoidStateType.RunningNoPhysics)
                then
                    -- Fall damage was just applied; heal it back instantly.
                    pcall(function()
                        if hum.Health > 0 and hum.Health < hum.MaxHealth then
                            hum.Health = hum.MaxHealth
                        end
                    end)
                end
                noFallLastState = new
            end)
            noFallWasFalling = (old == Enum.HumanoidStateType.Freefall)
        end

        if char then
            local hum = char:FindFirstChildOfClass("Humanoid")
            if hum then bindHumanoid(hum) end
        end
        noFallDamageConn = LocalPlayer.CharacterAdded:Connect(function(newChar)
            task.defer(function()
                local hum = newChar and newChar:FindFirstChildOfClass("Humanoid")
                if hum then bindHumanoid(hum) end
            end)
        end)

        -- Also drop fall-damage network packets via the central Send hook
        -- manager so the layer stacks with Melee backshot and the library
        -- layer instead of overwriting them.
        local network = Ctx.Network
        if network and type(network.AddSendLayer) == "function" then
            if noFallSendHooked then return end
            network.AddSendLayer("nofall", function(prevSend, packetName, ...)
                local lname = type(packetName) == "string" and packetName:lower() or ""
                if lname:find("fall", 1, true) then
                    return -- drop fall-damage packets entirely
                end
                return prevSend(packetName, ...)
            end)
            noFallSendHooked = true
        end
    end
    State.applyNoFallDamage = applyNoFallDamage

    -- ------------------------------------------------------------------
    -- Anti-AFK: answer Roblox's idle prompt so long farm sessions don't
    -- get kicked. Idled fires while the client considers the user idle;
    -- CaptureController + ClickButton2 resets the timer invisibly.
    -- ------------------------------------------------------------------
    local antiAFKConn = nil
    local function applyAntiAFK(enabled)
        if antiAFKConn then
            antiAFKConn:Disconnect()
            antiAFKConn = nil
        end
        if not enabled then return end
        local ok, VirtualUser = pcall(function()
            return (type(cloneref) == "function" and cloneref(Services.VirtualUser))
                or Services.VirtualUser
        end)
        if not ok or not VirtualUser then
            warn("[peripheral.wtf] Anti-AFK: VirtualUser unavailable")
            return
        end
        antiAFKConn = LocalPlayer.Idled:Connect(function()
            pcall(function()
                VirtualUser:CaptureController()
                VirtualUser:ClickButton2(Vector2.new())
            end)
        end)
    end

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
        applyAntiAFK         = function(enabled)
            globals.AntiAFK = enabled and true or false
            applyAntiAFK(enabled)
        end,
        setInfiniteJump      = function(enabled)
            globals.InfiniteJump = enabled and true or false
        end,
        applyNoFallDamage    = applyNoFallDamage,
    }

    -- Auto-enable from saved state
    if globals.NoFallDamage then
        task.defer(function() applyNoFallDamage(true) end)
    end
end
