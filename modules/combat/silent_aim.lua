--!optimize 2
--!nocheck

return function(Ctx)
    local Services         = Ctx.Services
    local Players          = Services.Players
    local UserInputService = Services.UserInputService
    local Workspace        = Services.Workspace
    local ReplicatedStorage = Services.ReplicatedStorage
    local LocalPlayer      = Services.LocalPlayer
    local clamp            = Ctx.Math.clamp
    local huge             = math.huge
    local V2               = Ctx.Math.V2
    local V3               = Ctx.Math.V3
    local mfloor           = Ctx.Math.mfloor
    local mabs             = Ctx.Math.mabs
    local msqrt            = Ctx.Math.msqrt
    local Constants        = Ctx.Constants
    local State            = Ctx.State
    local globals          = Ctx.globals
    local getWeaponPhysics = Ctx.Utils.getWeaponPhysics
    local bulletTracer     = Ctx.Visuals.bulletTracer
    local IsTeammate       = Ctx.ESP.IsTeammate
    local sendKillSay      = Ctx.Misc.sendKillSay
    local Combat           = Ctx.Combat
    local getUpvalue       = (debug and debug.getupvalue) or getupvalue

    local MagicAim    = globals.MagicAim
    local MagicBullet = globals.MagicBullet

    local originRP = RaycastParams.new()
    originRP.FilterType = Enum.RaycastFilterType.Exclude
    local _originFilter = {}
    local ORIGIN_RADII  = { 2, 4, 6, 8 }

    local function findClearOrigin(origin, targetPos, maxRadius, targetChar)
        local rp = originRP
        _originFilter[1] = LocalPlayer.Character
        _originFilter[2] = targetChar
        rp.FilterDescendantsInstances = _originFilter

        if not workspace:Raycast(origin, targetPos - origin, rp) then
            return origin, true
        end

        local best, bestD = origin, 0
        for i = 0, 15 do
            local yaw = (i / 16) * math.pi * 2
            for _, r in ipairs(ORIGIN_RADII) do
                local c   = origin + V3(math.cos(yaw) * r, r * 0.15, math.sin(yaw) * r)
                local hit = workspace:Raycast(c, targetPos - c, rp)
                if not hit then return c, true end
                if hit.Distance > bestD then bestD = hit.Distance; best = c end
            end
        end
        return best, false
    end

    local MAGIC_VIS_PARAMS = RaycastParams.new()
    MAGIC_VIS_PARAMS.FilterType = Enum.RaycastFilterType.Blacklist

    local function resolveMagicAim(origin, bulletSpeed)
        if not MagicAim.on then return nil, nil end

        local Camera   = Services.Camera
        local camPos   = Camera.CFrame.Position
        local mousePos = UserInputService:GetMouseLocation()
        local bestDist = huge
        local bestPart, bestModel

        local Characters = Workspace:FindFirstChild("Characters")
        if not Characters then return nil, nil end

        for _, model in ipairs(Characters:GetChildren()) do
            local plr = Players:GetPlayerFromCharacter(model)
            if plr == LocalPlayer then continue end
            local hum = model:FindFirstChildOfClass("Humanoid")
            if not hum or hum.Health <= 0 then continue end

            local part = model:FindFirstChild(MagicAim.part)
                or model:FindFirstChild("Head")
                or model:FindFirstChild("HumanoidRootPart")
            if not part then continue end

            local dist3D = (part.Position - camPos).Magnitude
            if dist3D > MagicAim.maxDist then continue end

            if MagicAim.visCheck then
                MAGIC_VIS_PARAMS.FilterDescendantsInstances = { LocalPlayer.Character, model }
                if Workspace:Raycast(camPos, part.Position - camPos, MAGIC_VIS_PARAMS) then continue end
            end

            if not MagicAim.ignoreFov then
                local sp, on = Camera:WorldToViewportPoint(part.Position)
                if not on then continue end
                local sd = (V2(sp.X, sp.Y) - mousePos).Magnitude
                if sd > MagicAim.fov or sd >= bestDist then continue end
                bestDist = sd; bestPart = part; bestModel = model
            else
                if dist3D >= bestDist then continue end
                bestDist = dist3D; bestPart = part; bestModel = model
            end
        end

        if not bestPart then return nil, nil end
        if math.random(1, 100) > MagicAim.redirectChance then return nil, nil end

        local speed    = MagicAim.bulletSpeed > 0 and MagicAim.bulletSpeed or bulletSpeed
        local absGrav  = mabs(Constants.projectile_grav)
        local finalPos = bestPart.Position

        if MagicAim.dropComp then
            local plr = Players:GetPlayerFromCharacter(bestModel)
            local vel = plr and Combat.getSmoothedVelocity(plr) or V3(0, 0, 0)

            local tFlight = (finalPos - origin).Magnitude / speed
            for _ = 1, 64 do
                local predicted = finalPos + vel * tFlight
                local drop      = globals.BulletDropEnabled and (0.5 * absGrav * tFlight * tFlight) or 0
                local aimPoint  = V3(predicted.X, predicted.Y + drop, predicted.Z)
                local newT      = (aimPoint - origin).Magnitude / speed
                local delta     = mabs(newT - tFlight)
                tFlight = newT
                if delta < 0.000015 then break end
            end

            local f    = finalPos + vel * tFlight
            local drop = globals.BulletDropEnabled and (0.5 * absGrav * tFlight * tFlight) or 0
            finalPos   = V3(f.X, f.Y + drop, f.Z)
        end

        if MagicAim.killSpread then
            local sz = bestPart.Size and bestPart.Size * 0.3 or V3(0.3, 0.3, 0.3)
            finalPos = finalPos + V3(
                (math.random() - 0.5) * sz.X,
                (math.random() - 0.5) * sz.Y,
                (math.random() - 0.5) * sz.Z
            )
        end

        local newOrigin = origin
        if MagicAim.originShift then
            local shifted, found = findClearOrigin(origin, finalPos, mfloor(MagicAim.maxBend / 10), bestModel)
            if found then newOrigin = shifted end
        end

        finalPos = finalPos + (finalPos - newOrigin).Unit * MagicBullet.forwardNudge
        return newOrigin, (finalPos - newOrigin).Unit
    end

    local silentRP = RaycastParams.new()
    silentRP.FilterType = Enum.RaycastFilterType.Blacklist
    local _silentFilter = {}

    local function resolvePartCached(data, character, partName)
        if partName == "Head" and data.Head then return data.Head end
        if partName == "HumanoidRootPart" and data.Root then return data.Root end

        if character ~= data._saChar or not data._saParts then
            data._saChar = character
            data._saParts = {}
        end
        local cache = data._saParts

        local cached = cache[partName]
        if cached and cached.Parent then return cached end

        local part
        if partName == "Random" then
            local nm = State.RandomParts[math.random(1, #State.RandomParts)]
            part = character:FindFirstChild(nm)
            if part then cache[nm] = part end
        elseif partName == "HeadCollider" then
            part = character:FindFirstChild("HeadCollider") or data.Head
        else
            part = character:FindFirstChild(partName)
        end

        if part and part:IsA("BasePart") and part.Size.Magnitude > 0.1 then
            cache[partName] = part
            return part
        end
        return data.Head or data.Root
    end

    local function findSilentTarget(camPos, mousePos, fovSq, maxDistSq)
        local sa = globals.SilentAim
        local camera = Services.Camera
        local bestPart, bestModel, bestPlayer
        local bestSq = huge

        for player, data in next, State.ESPObjects do
            if player == LocalPlayer then continue end
            if sa.TeamCheck and IsTeammate(player) then continue end

            local character = data.Character
            if not character or not character.Parent then continue end

            local ar2 = State.AR2CharacterCache[player.UserId]
            if ar2 then
                local ht = rawget(ar2, "Health")
                if type(ht) == "table" and (tonumber(rawget(ht, "Value")) or 0) <= 0 then continue end
                if rawget(ar2, "IsDead") == true then continue end
            elseif not data.Humanoid or data.Humanoid.Health <= 0 then
                continue
            end

            local part = resolvePartCached(data, character, sa.TargetPart)
            if not part then continue end

            local p = part.Position
            local dx, dy, dz = p.X - camPos.X, p.Y - camPos.Y, p.Z - camPos.Z
            if dx * dx + dy * dy + dz * dz > maxDistSq then continue end

            local sp, onScreen = camera:WorldToViewportPoint(p)
            if not onScreen then continue end

            local sdx, sdy = sp.X - mousePos.X, sp.Y - mousePos.Y
            local sdSq = sdx * sdx + sdy * sdy
            if sdSq > fovSq or sdSq >= bestSq then continue end

            if sa.VisibleCheck then
                _silentFilter[1] = LocalPlayer.Character
                _silentFilter[2] = character
                silentRP.FilterDescendantsInstances = _silentFilter
                if Workspace:Raycast(camPos, p - camPos, silentRP) then continue end
            end

            bestSq = sdSq
            bestPart = part
            bestModel = character
            bestPlayer = player
        end

        return bestPart, bestModel, bestPlayer
    end

    local function resolveVelocity(player, origin, targetPos, bulletSpeed, usePrediction)
        local zero = V3(0, 0, 0)
        if not usePrediction then return zero, zero end

        local tr = State.VelocityTracker[player.UserId]
        if not tr or not tr.smoothed then return zero, zero end

        local dx = targetPos.X - origin.X
        local dy = targetPos.Y - origin.Y
        local dz = targetPos.Z - origin.Z
        local dist = msqrt(dx * dx + dy * dy + dz * dz)

        local predScale = clamp((dist - 5) / 70, 0.0, 1.0)
        local vel = tr.smoothed * predScale

        local accel = tr.accel or zero
        if accel ~= zero then
            accel = accel * (0.35 * predScale)
            if tr.strafeDetected then accel = accel * 0.4 end
            accel = V3(
                clamp(accel.X, -120, 120),
                clamp(accel.Y, -120, 120),
                clamp(accel.Z, -120, 120)
            )
        end

        return vel, accel
    end

    local function solveIntercept(origin, targetPos, vel, accel, bulletSpeed, gravAbs, useDrop, delay)
        local speed = (bulletSpeed and bulletSpeed > 0) and bulletSpeed or 4700
        delay = delay or 0

        local ox, oy, oz = origin.X, origin.Y, origin.Z
        local px, py, pz = targetPos.X, targetPos.Y, targetPos.Z
        local vx, vy, vz = vel.X, vel.Y, vel.Z
        local ax, ay, az = accel.X, accel.Y, accel.Z

        local dx, dy, dz = px - ox, py - oy, pz - oz
        local t = msqrt(dx * dx + dy * dy + dz * dz) / speed

        for _ = 1, 8 do
            local tt = t + delay
            local h = 0.5 * tt * tt
            local drop = useDrop and (0.5 * gravAbs * t * t) or 0
            local mx = px + vx * tt + ax * h - ox
            local my = py + vy * tt + ay * h + drop - oy
            local mz = pz + vz * tt + az * h - oz
            local newT = msqrt(mx * mx + my * my + mz * mz) / speed
            local done = mabs(newT - t) < 0.00001
            t = newT
            if done then break end
        end

        local tt = t + delay
        local h = 0.5 * tt * tt
        local drop = useDrop and (0.5 * gravAbs * t * t) or 0
        return V3(
            px + vx * tt + ax * h,
            py + vy * tt + ay * h + drop,
            pz + vz * tt + az * h
        ), t
    end

    local surfaceRP = RaycastParams.new()
    surfaceRP.FilterType = Enum.RaycastFilterType.Exclude
    local _surfaceFilter = {}

    local function resolveSurfacePoint(origin, predictedPos, part, model)
        _surfaceFilter[1] = LocalPlayer.Character
        _surfaceFilter[2] = model
        surfaceRP.FilterDescendantsInstances = _surfaceFilter

        if not Workspace:Raycast(origin, predictedPos - origin, surfaceRP) then
            return predictedPos, true
        end

        local cf = part.CFrame
        local right, up, look = cf.RightVector, cf.UpVector, cf.LookVector
        local sz = part.Size
        local hx, hy, hz = sz.X * 0.3, sz.Y * 0.4, sz.Z * 0.3
        local candidates = {
            predictedPos + up * hy,
            predictedPos - up * hy,
            predictedPos + right * hx,
            predictedPos - right * hx,
            predictedPos + look * hz,
            predictedPos - look * hz,
        }
        for i = 1, #candidates do
            local c = candidates[i]
            if not Workspace:Raycast(origin, c - origin, surfaceRP) then
                return c, true
            end
        end
        return predictedPos, false
    end

    local _physName = nil
    local _physSpeed = 4700
    local _physGravAbs = mabs(Constants.projectile_grav)

    local function initSilentAim()
        local ok, Bullets = pcall(require, ReplicatedStorage.Client.Libraries.Bullets)
        if not ok or not Bullets then return end

        local chatLib
        pcall(function()
            local chatMod = ReplicatedStorage.Client.Libraries:FindFirstChild("Chat")
            if chatMod then chatLib = require(chatMod) end
        end)

        State.originalFire         = Bullets.Fire
        State.originalFireFunction = Bullets.Fire

        if type(getUpvalue) == "function" then
            -- Executors differ: some return the upvalue name then value,
            -- others return the value only. Normalise both shapes.
            local function readUpvalue(fn, index)
                local ok, a, b = pcall(getUpvalue, fn, index)
                if not ok then return nil, nil end
                -- Roblox/typical executors: (name, value). Some return value
                -- only; a few return (value, name). Detect the shape by type.
                if type(a) == "string" and b ~= nil then return b, a end
                if type(b) == "string" and a ~= nil then return a, b end
                if type(a) == "string" then return nil, a end
                return a, nil
            end

            -- AR2's Fire has had its upvalues reordered between updates, so
            -- fixed indices are not safe. Find the helpers by the debug names
            -- the game itself uses (getSpreadVector / getFireImpulse).
            local function findUpvalue(fn, patterns)
                local sawName = false
                for _, pattern in ipairs(patterns) do
                    for i = 1, 160 do
                        local value, name = readUpvalue(fn, i)
                        if value == nil and name == nil then break end
                        if type(name) == "string" then
                            sawName = true
                            if type(value) == "function" and name:lower():find(pattern, 1, true) then
                                return i, value, name
                            end
                        end
                    end
                end
                return nil, nil, nil, sawName
            end

            local spreadIdx, spreadFn, spreadName =
                findUpvalue(State.originalFireFunction, { "spreadvector", "spread_vector" })
            if type(spreadFn) ~= "function" then
                -- Executors that don't expose upvalue names still work because
                -- AR2 has kept these helper slots stable for years.
                spreadFn, spreadName = readUpvalue(State.originalFireFunction, 3)
                if type(spreadFn) == "function" then spreadIdx = 3 end
            end
            if type(spreadFn) == "function" then
                State.spreadUpvalIndex    = spreadIdx
                State.spreadUpvalName     = spreadName
                State.originalSpreadUpval = spreadFn
            end

            local recoilIdx, recoilFn, recoilName =
                findUpvalue(State.originalFireFunction, { "fireimpulse", "recoil" })
            if type(recoilFn) ~= "function" then
                recoilFn, recoilName = readUpvalue(State.originalFireFunction, 6)
                if type(recoilFn) == "function" then recoilIdx = 6 end
            end
            if type(recoilFn) == "function" then
                State.recoilUpvalIndex    = recoilIdx
                State.recoilUpvalName     = recoilName
                State.originalRecoilUpval = recoilFn
            end
        end

        Bullets.Fire = function(self, playerController, weaponInstance, weaponData, origin, direction, shotId)
            if State.equipAnywhere and weaponData then
                weaponData.CanFire           = true
                weaponData.CanFireInVehicles = true
                weaponData.InVehicle         = false
                weaponData.VehicleFireLocked = false
                local __item = rawget(weaponData, "__item")
                if type(__item) == "table" then
                    __item.CanFire           = true
                    __item.CanFireInVehicles = true
                    __item.InVehicle         = false
                    __item.VehicleFireLocked = false
                end
            end

            if State.unlockFiremodes and weaponData and weaponData.FireMode then
                weaponData.FireMode = "Automatic"
            end

            if weaponData and type(weaponData) == "table" then
                local inner = rawget(weaponData, "__item") or weaponData
                if type(inner) == "table" and inner.Name and inner.Name ~= _physName then
                    _physName = inner.Name
                    local sp, gr = getWeaponPhysics(inner.Name)
                    _physSpeed = sp or 4700
                    _physGravAbs = mabs(gr or Constants.projectile_grav)
                    State.bulletSpeed = _physSpeed
                    if gr then Constants.projectile_grav = gr end
                end
            end

            local bs = _physSpeed
            local gravAbs = _physGravAbs

            if MagicAim.on then
                local mOrigin, mDir = resolveMagicAim(origin, bs)
                if mOrigin and mDir then origin = mOrigin; direction = mDir end
            end

            if globals.SilentAim.Enabled or globals.Wallbang.Enabled then
                local perfect = State.perfectSilentAim
                local usePred = perfect or globals.PredictionEnabled
                local useDrop = perfect or globals.BulletDropEnabled

                local camPos   = Services.Camera.CFrame.Position
                local mousePos = UserInputService:GetMouseLocation()
                local sa = globals.SilentAim

                local part, model, player = findSilentTarget(
                    camPos, mousePos, sa.FOV * sa.FOV, sa.TargetMaxDist * sa.TargetMaxDist
                )

                if part then
                    local vel, accel = resolveVelocity(player, origin, part.Position, bs, usePred)

                    local delay = 0
                    if usePred and (vel.Magnitude > 0.01 or accel.Magnitude > 0.01) then
                        delay = clamp(LocalPlayer:GetNetworkPing() * 0.5, 0, 0.25)
                    end

                    local finalPos = solveIntercept(origin, part.Position, vel, accel, bs, gravAbs, useDrop, delay)

                    if State.magicEnabled and (camPos - finalPos).Magnitude <= State.magicRange then
                        local newOrigin, found = findClearOrigin(origin, finalPos, mfloor(State.magicScanRadius), model)
                        if found then origin = newOrigin end
                    end

                    finalPos = resolveSurfacePoint(origin, finalPos, part, model)

                    local dirVec = finalPos - origin
                    if dirVec.Magnitude > 0.01 then
                        direction = dirVec.Unit
                    end

                    if globals.KillSay.Enabled and model then
                        local humanoid = model:FindFirstChildOfClass("Humanoid")
                        if humanoid and humanoid.Health > 0 then
                            local victimName = model.Name
                            local conn
                            conn = humanoid.Died:Connect(function()
                                conn:Disconnect()
                                sendKillSay(chatLib, victimName)
                            end)
                        end
                    end
                end
            end

            if globals.Tracer.Enabled then
                bulletTracer(
                    Services.Camera.CFrame.Position,
                    origin + direction * 1000,
                    globals.Tracer.Transparency,
                    globals.Tracer.Color,
                    globals.Tracer.Lifetime
                )
            end

            return State.originalFire(self, playerController, weaponInstance, weaponData, origin, direction, shotId)
        end
    end

    initSilentAim()
end
