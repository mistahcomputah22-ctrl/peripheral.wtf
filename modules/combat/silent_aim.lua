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
    local Reflection       = Ctx.Reflection
    if type(Reflection) ~= "table" then
        error("[peripheral.wtf] core/reflection.lua must load before silent_aim.lua")
    end
    local readUpvalue      = Reflection.readUpvalue

    local MagicAim    = globals.MagicAim
    local MagicBullet = globals.MagicBullet

    local originRP = RaycastParams.new()
    local _rf      = Enum.RaycastFilterType
    -- Exclude is the newer API name; Blacklist exists on every client version.
    originRP.FilterType = _rf.Blacklist or _rf.Exclude
    local _originFilter = {}
    local ORIGIN_RADII  = { 3, 6 }
    local ORIGIN_STEPS  = 8
    local TAU           = math.pi * 2
    -- Shared immutable zero vector (Vector3 is a value type).
    local ZERO = V3(0, 0, 0)

    -- One pending KillSay connection per victim humanoid. Weak keys let
    -- destroyed humanoids (and their conns) garbage-collect.
    local pendingKillConns = setmetatable({}, { __mode = "k" })

    local function findClearOrigin(origin, targetPos, maxRadius, targetChar)
        local rp = originRP
        _originFilter[1] = LocalPlayer.Character
        _originFilter[2] = targetChar
        rp.FilterDescendantsInstances = _originFilter

        if not workspace:Raycast(origin, targetPos - origin, rp) then
            return origin, true
        end

        -- 8 yaw steps x 2 radii (17 casts worst case instead of 65).
        local best, bestD = origin, 0
        for i = 0, ORIGIN_STEPS - 1 do
            local yaw = (i / ORIGIN_STEPS) * TAU
            local cx, cz = math.cos(yaw), math.sin(yaw)
            for _, r in ipairs(ORIGIN_RADII) do
                local c   = origin + V3(cx * r, r * 0.15, cz * r)
                local hit = workspace:Raycast(c, targetPos - c, rp)
                if not hit then return c, true end
                if hit.Distance > bestD then bestD = hit.Distance; best = c end
            end
        end
        return best, false
    end

    local MAGIC_VIS_PARAMS = RaycastParams.new()
    MAGIC_VIS_PARAMS.FilterType = Enum.RaycastFilterType.Blacklist
    local _magicVisFilter = {}

    local function resolveMagicAim(origin, bulletSpeed)
        if not MagicAim.on then return nil, nil end

        local Camera   = Services.Camera
        local camPos   = Camera.CFrame.Position
        local mousePos = UserInputService:GetMouseLocation()
        local bestDist = huge
        local bestPart, bestModel

        local Characters = Workspace:FindFirstChild("Characters")
        if not Characters then return nil, nil end

        -- Settings are read once for the whole scan: the loop is synchronous,
        -- so they cannot change mid-iteration.
        local mp        = MagicAim.part
        local maxDist   = MagicAim.maxDist
        local visCheck  = MagicAim.visCheck
        local ignoreFov = MagicAim.ignoreFov
        local fov       = MagicAim.fov

        for _, model in ipairs(Characters:GetChildren()) do
            local plr = Players:GetPlayerFromCharacter(model)
            if plr == LocalPlayer then continue end
            local hum = model:FindFirstChildOfClass("Humanoid")
            if not hum or hum.Health <= 0 then continue end

            local part = model:FindFirstChild(mp)
                or model:FindFirstChild("Head")
                or model:FindFirstChild("HumanoidRootPart")
            if not part then continue end

            local dist3D = (part.Position - camPos).Magnitude
            if dist3D > maxDist then continue end

            if visCheck then
                _magicVisFilter[1] = LocalPlayer.Character
                _magicVisFilter[2] = model
                MAGIC_VIS_PARAMS.FilterDescendantsInstances = _magicVisFilter
                if Workspace:Raycast(camPos, part.Position - camPos, MAGIC_VIS_PARAMS) then continue end
            end

            if not ignoreFov then
                local sp, on = Camera:WorldToViewportPoint(part.Position)
                if not on then continue end
                local sd = (V2(sp.X, sp.Y) - mousePos).Magnitude
                if sd > fov or sd >= bestDist then continue end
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
            local vel = plr and Combat.getSmoothedVelocity(plr) or ZERO

            -- Invariants of the intercept loop, hoisted out of it. halfG
            -- preserves the exact left-associated product order of the
            -- original expression (bit-identical results).
            local useDrop = globals.BulletDropEnabled
            local halfG   = 0.5 * absGrav
            local tFlight = (finalPos - origin).Magnitude / speed
            for _ = 1, 64 do
                local predicted = finalPos + vel * tFlight
                local drop      = useDrop and (halfG * tFlight * tFlight) or 0
                local aimPoint  = V3(predicted.X, predicted.Y + drop, predicted.Z)
                local newT      = (aimPoint - origin).Magnitude / speed
                local delta     = mabs(newT - tFlight)
                tFlight = newT
                if delta < 0.000015 then break end
            end

            local f    = finalPos + vel * tFlight
            local drop = useDrop and (halfG * tFlight * tFlight) or 0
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

        local deltaVec = finalPos - newOrigin
        if deltaVec.Magnitude > 0.0001 then
            finalPos = finalPos + deltaVec.Unit * MagicBullet.forwardNudge
        end
        -- newOrigin == finalPos yields a zero vector; Unit on it would throw.
        return newOrigin, deltaVec.Magnitude > 0.0001 and deltaVec.Unit or V3(0, 0, 1)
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
            if not onScreen or sp.Z <= 0 then continue end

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

    local function readAssemblyVelocity(part)
        return part.AssemblyLinearVelocity
    end

    local function resolveVelocity(player, part, origin, targetPos, bulletSpeed, usePrediction)
        if not usePrediction then return ZERO, ZERO end

        local tr = State.VelocityTracker[player.UserId]
        if not tr then return ZERO, ZERO end

        -- Choose velocity source by movement type:
        --  * Jumping: raw vertical velocity (smoothed lags behind gravity/jump force)
        --  * Jittering/strafing: raw instantaneous velocity (smoothed lags direction flips)
        --  * Grounded walking: smoothed velocity (stable, filters noise)
        local useRaw = tr.isJumping or tr.jitterScore > 0.3
        local vx, vy, vz
        if useRaw then
            vx, vy, vz = tr.rawVelX or 0, tr.rawVelY or 0, tr.rawVelZ or 0
        else
            local sm = tr.smoothed
            vx, vy, vz = sm.X, sm.Y, sm.Z
        end

        -- Fallback to direct AssemblyLinearVelocity when tracker is cold.
        if (vx == 0 and vy == 0 and vz == 0) then
            local root = (part.Parent and part.Parent.PrimaryPart) or part
            local okVelocity, direct = pcall(readAssemblyVelocity, root)
            if okVelocity and typeof(direct) == "Vector3" then
                vx, vy, vz = direct.X, direct.Y, direct.Z
            else
                return ZERO, ZERO
            end
        end

        local dx = targetPos.X - origin.X
        local dy = targetPos.Y - origin.Y
        local dz = targetPos.Z - origin.Z
        local dist = msqrt(dx * dx + dy * dy + dz * dz)

        -- Prediction scale: distance-based, boosted for jumpers/jitterers
        -- since erratic targets need more lead to compensate for solver lag.
        local predScale = clamp((dist - 3) / 60, 0.0, 1.0)
        if tr.isJumping then predScale = clamp(predScale + 0.25, 0, 1) end
        if tr.jitterScore > 0.5 then predScale = clamp(predScale + 0.15, 0, 1) end

        -- Higher velocity clamp for jumpers and fast strafers.
        local vCap = tr.isJumping and 220 or (tr.jitterScore > 0.3 and 160 or 140)
        local vel = V3(
            clamp(vx, -vCap, vCap),
            clamp(vy, -vCap, vCap),
            clamp(vz, -vCap, vCap)
        ) * predScale

        -- Acceleration: boosted when jittering (actively changing direction)
        -- and when jumping (gravity + jump impulse).
        local accel = tr.accel or ZERO
        local accScale = 0.45 * predScale
        if tr.jitterScore > 0.3 then accScale = accScale * 1.5 end
        if tr.isJumping then accScale = accScale * 1.25 end
        accel = V3(
            clamp(accel.X * accScale, -200, 200),
            clamp(accel.Y * accScale, -200, 200),
            clamp(accel.Z * accScale, -200, 200)
        )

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
        local dist = msqrt(dx * dx + dy * dy + dz * dz)
        local t = dist / speed

        -- Fixed-point iteration: more iterations (16 vs 8) converge tighter
        -- on the intercept point, critical for fast or erratic targets.
        for _ = 1, 16 do
            local tt = t + delay
            local h = 0.5 * tt * tt
            local drop = useDrop and (0.5 * gravAbs * tt * tt) or 0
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
        local drop = useDrop and (0.5 * gravAbs * tt * tt) or 0
        return V3(
            px + vx * tt + ax * h,
            py + vy * tt + ay * h + drop,
            pz + vz * tt + az * h
        ), t
    end

    local surfaceRP = RaycastParams.new()
    -- Exclude is the newer API name; Blacklist exists on every client version.
    surfaceRP.FilterType = _rf.Blacklist or _rf.Exclude
    local _surfaceFilter = {}
    local _surfaceCands = {}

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
        _surfaceCands[1] = predictedPos + up * hy
        _surfaceCands[2] = predictedPos - up * hy
        _surfaceCands[3] = predictedPos + right * hx
        _surfaceCands[4] = predictedPos - right * hx
        _surfaceCands[5] = predictedPos + look * hz
        _surfaceCands[6] = predictedPos - look * hz
        for i = 1, 6 do
            local c = _surfaceCands[i]
            if not Workspace:Raycast(origin, c - origin, surfaceRP) then
                return c, true
            end
        end
        return predictedPos, false
    end

    local _physName = nil
    local _physSpeed = 4700
    local _physGravAbs = mabs(Constants.projectile_grav)

    local function rawIndex(tbl, key)
        return tbl[key]
    end

    local function readField(tbl, key)
        if type(tbl) ~= "table" then return nil end
        local ok, value = pcall(rawIndex, tbl, key)
        if ok and value ~= nil then return value end
        local inner = rawget(tbl, "__item")
        if type(inner) == "table" and inner ~= tbl then
            ok, value = pcall(rawIndex, inner, key)
            if ok then return value end
        end
        return nil
    end

    local function weaponStats(weaponData)
        local inner   = type(weaponData) == "table"
            and (rawget(weaponData, "__item") or weaponData) or nil
        local name    = inner and inner.Name or nil
        local speed   = nil
        local gravity = nil

        local fireConfig = readField(weaponData, "FireConfig")
        if type(fireConfig) == "table" then
            speed = tonumber(readField(fireConfig, "MuzzleVelocity"))
        end

        if name then
            local fallbackSpeed, fallbackGravity = getWeaponPhysics(name)
            speed   = speed or fallbackSpeed
            gravity = gravity or fallbackGravity
        end

        local configuredGrav = Constants.Globals and Constants.Globals.ProjectileGravity
        gravity = tonumber(configuredGrav) or tonumber(gravity) or Constants.projectile_grav

        _physName    = name or _physName
        _physSpeed   = (type(speed) == "number" and speed > 100) and speed or 4700
        _physGravAbs = mabs(gravity)
        State.bulletSpeed = _physSpeed
        return _physSpeed, _physGravAbs
    end

    local function initSilentAim()
        local ok, Bullets = pcall(require, ReplicatedStorage.Client.Libraries.Bullets)
        if not ok or not Bullets or type(Bullets.Fire) ~= "function" then return end

        local chatLib
        pcall(function()
            local chatMod = ReplicatedStorage.Client.Libraries:FindFirstChild("Chat")
            if chatMod then chatLib = require(chatMod) end
        end)

        -- Idempotency guard: re-requiring this chunk must not stack a new
        -- Bullets.Fire wrapper over an already-installed one. State persists
        -- across requires, so if State.originalFire is set, Bullets.Fire is
        -- already wrapped and we bail out instead of wrapping the wrapper.
        if State.originalFire then return end

        State.originalFire         = Bullets.Fire
        State.originalFireFunction = Bullets.Fire

        -- Current AR2: uv3=getSpredAngle, uv5=getSpreadVector,
        -- uv6=castLocalBullet, uv9=getFireImpulse. Metadata wins; the
        -- fallback slots keep executors without getinfo working.
        local spreadIdx, spreadFn, spreadName = Reflection.findUpvalue(
            State.originalFireFunction, { "spreadvector" }, 5, 64
        )
        State.spreadUpvalIndex    = spreadIdx
        State.spreadUpvalName     = spreadName
        State.originalSpreadUpval = type(spreadFn) == "function" and spreadFn or nil

        local recoilIdx, recoilFn, recoilName = Reflection.findUpvalue(
            State.originalFireFunction, { "fireimpulse" }, 9, 64
        )
        State.recoilUpvalIndex    = recoilIdx
        State.recoilUpvalName     = recoilName
        State.originalRecoilUpval = type(recoilFn) == "function" and recoilFn or nil

        -- Fire calls getSpreadVector(random, direction, spreadAngle).
        -- Returning direction removes the visual cone around the aim
        -- point; the server still receives the same direction argument.
        -- The wrapper is built once; `currentSpread` is swapped per shot.
        local currentSpread = nil
        local function noSpread(_, inDirection, ...)
            if typeof(inDirection) == "Vector3" and inDirection.Magnitude > 0.0001 then
                return inDirection.Unit
            end
            local cur = currentSpread
            if type(cur) ~= "function" then
                return inDirection
            end
            return cur(_, inDirection, ...)
        end

        local function fireWithSpreadBypass(...)
            local fireFn = State.originalFireFunction
            local index  = State.spreadUpvalIndex
            local originalSpread = State.originalSpreadUpval
            if type(fireFn) ~= "function" or type(index) ~= "number"
                or type(originalSpread) ~= "function"
                or type(Reflection.setUpvalue) ~= "function" then
                return fireFn(...)
            end

            local current = readUpvalue(fireFn, index)
            if type(current) ~= "function" then current = originalSpread end
            currentSpread = current

            local changed = pcall(Reflection.setUpvalue, fireFn, index, noSpread)
            local results = table.pack(pcall(fireFn, ...))
            if changed then
                pcall(Reflection.setUpvalue, fireFn, index, current)
            end

            if not results[1] then error(results[2], 0) end
            return table.unpack(results, 2, results.n)
        end

        Bullets.Fire = function(self, playerController, weaponInstance, weaponData, origin, direction, shotId)
            -- The wrapper body never yields, so the camera position is read
            -- once here and shared by the aim path and the tracer below.
            local camPos = Services.Camera.CFrame.Position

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

            local bs, gravAbs = weaponStats(weaponData)
            local aimed = false

            if MagicAim.on then
                local mOrigin, mDir = resolveMagicAim(origin, bs)
                if mOrigin and mDir then
                    origin, direction = mOrigin, mDir
                    aimed = true
                end
            end

            if globals.SilentAim.Enabled or globals.Wallbang.Enabled then
                local perfect = State.perfectSilentAim
                local usePred = perfect or globals.PredictionEnabled
                local useDrop = perfect or globals.BulletDropEnabled

                local mousePos = UserInputService:GetMouseLocation()
                local sa = globals.SilentAim

                -- Bypass spread only when a silent target was resolved: the
                -- spread upvalue is swapped to noSpread (returns direction.Unit)
                -- before the fire call and restored immediately after, so aimed
                -- shots fire dead-center. Shots with no target fire normally.
                local part, model, player = findSilentTarget(
                    camPos, mousePos, sa.FOV * sa.FOV, sa.TargetMaxDist * sa.TargetMaxDist
                )

                if part then
                    local vel, accel = resolveVelocity(player, part, origin, part.Position, bs, usePred)

                    local delay = 0
                    if usePred and (vel.Magnitude > 0.01 or accel.Magnitude > 0.01) then
                        local pingDelay = clamp(LocalPlayer:GetNetworkPing() * 0.5, 0, 0.25)
                        -- Erratic targets need slightly more lead compensation:
                        -- jitter makes the intercept point less certain, so we
                        -- add a small buffer on top of ping-based delay.
                        local jitter = Combat.getJitterScore and Combat.getJitterScore(player) or 0
                        delay = clamp(pingDelay + jitter * 0.08, 0, 0.3)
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
                        aimed = true
                    end

                    if globals.KillSay.Enabled and model then
                        local humanoid = model:FindFirstChildOfClass("Humanoid")
                        -- Arm at most one Died listener per victim, or N
                        -- pre-death shots fire N chat messages on death.
                        if humanoid and humanoid.Health > 0
                            and not pendingKillConns[humanoid] then
                            local victimName = model.Name
                            local conn
                            conn = humanoid.Died:Connect(function()
                                conn:Disconnect()
                                pendingKillConns[humanoid] = nil
                                sendKillSay(chatLib, victimName)
                            end)
                            pendingKillConns[humanoid] = conn
                        end
                    end
                end

            end

            if globals.Tracer.Enabled then
                bulletTracer(
                    camPos,
                    origin + direction * 1000,
                    globals.Tracer.Transparency,
                    globals.Tracer.Color,
                    globals.Tracer.Lifetime
                )
            end

            if aimed then
                return fireWithSpreadBypass(
                    self, playerController, weaponInstance, weaponData,
                    origin, direction, shotId
                )
            end

            return State.originalFire(
                self, playerController, weaponInstance, weaponData,
                origin, direction, shotId
            )
        end
    end

    initSilentAim()
end
