-- Behavioral tests for modules/combat/no_recoil.lua.
--
-- Camera path contract: the module hookfunctions the recoil processor
-- object itself (Real hookfunction/isfunctionhooked/restorefunction).
-- Tests drive the installed wrapper through env.hooks[fn].replacement and
-- assert the harness hook table directly -- there is no mouse-counter
-- queue and no render binding anymore.

local H = require("./harness")
local S = require("./support")

local function makeCtx(setup)
    local env = H.newEnv()
    if setup then setup(env) end
    local Ctx = S.newCtx(env, { network = false })
    Ctx.Misc.getPlayerChar = function()
        return env.LocalPlayer.Character
    end
    S.load(Ctx, "modules/combat/no_recoil.lua")
    return Ctx, env
end

local function makeCamera(env, name)
    local rot = { Pitch = 0, Yaw = 0 }
    local kick = { pitch = 0.02, yaw = 0.01 }
    local processor
    local step = function(dt)
        processor(dt)
        return "step:" .. tostring(dt)
    end
    processor = function(dt)
        rot.Pitch += kick.pitch
        rot.Yaw += kick.yaw
        return "processor"
    end
    env:setFunctionName(processor, name or "firearmRecoilProcess")
    env:setUpvalues(processor, { env:uv(rot, "rotation") })
    env:setUpvalues(step, { env:uv(processor, name and name:gsub("^%l", string.upper) or "firearmRecoilProcess") })
    env:setFunctionName(step, "Step")
    local camera = { Step = step }
    env.cameras["Character"] = camera
    return { camera = camera, step = step, processor = processor, rot = rot, kick = kick }
end

local function makeFire(env, opts)
    opts = opts or {}
    local impulse = function(weapon, ...)
        return {
            KickUp = 0.8,
            Shift = env.Vector3.new(0.4, 0.2, 0.1),
            Nested = { Speed = 2, Label = "keep" },
        }, 0.4
    end
    if not opts.stripped then
        env:setFunctionName(impulse, opts.fnName or "getFireImpulse")
        env:setConstants(impulse, opts.constants or { "FireImpulse", "Recoil" })
    end
    local fire = function(weapon) return "fired" end
    local list = {}
    for i = 1, 8 do list[i] = env:uv(i, opts.stripped and nil or ("slot" .. i)) end
    list[9] = env:uv(impulse, opts.stripped and nil or "getFireImpulse")
    env:setUpvalues(fire, list)
    env.Modules.bullets.Fire = fire
    return { fire = fire, impulse = impulse }
end

local tests = {
    -- 1: hook installed on the processor, state + status populated.
    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        local ok = Ctx.Combat.applyNoRecoil(100)
        H.eq(ok, true, "apply camera path succeeds")
        local State = Ctx.State
        H.eq(State.noRecoilMode, "camera", "mode camera")
        H.eq(State.noRecoilStrength, 1, "strength 100%")
        H.eq(State.cameraStep, cam.step, "step cached")
        H.eq(State.cameraRecoilUpvalIndex, 1, "upvalue index cached")
        H.eq(State.cameraProcessorHooked, cam.processor, "processor hooked")
        H.truthy(type(State.cameraRecoilOriginal) == "function", "original copy cached")
        H.eq(State.cameraRotationData, cam.rot, "rotation table cached")
        H.eq(State.cameraPitchKey, "Pitch", "pitch key resolved")
        H.eq(State.cameraYawKey, "Yaw", "yaw key resolved")
        H.eq(State.cameraRecoilName, "firearmrecoilprocess", "processor name cached")
        H.eq(env.isfunctionhooked(cam.processor), true, "isfunctionhooked true")
        H.truthy(env.hooks[cam.processor] ~= nil, "hook recorded")
        -- hookfunction patches the function object, not the upvalue slot:
        -- the slot still names the processor.
        H.eq(env:getUpvalueValue(cam.step, 1), cam.processor, "slot untouched by hook")
        H.eq(State.noRecoilWatchdog, true, "watchdog started")
        H.truthy(S.contains(env.prints, "camera path"), "camera path print")
        S.contains(env.prints, "firearmrecoilprocess")

        local status = Ctx.Combat.getNoRecoilStatus()
        H.eq(status.mode, "camera", "status mode")
        H.eq(status.strength, 100, "status strength")
        H.eq(status.processor, "firearmrecoilprocess", "status processor name")
        H.eq(status.processorSlot, 1, "status slot")
        H.eq(status.rotation, true, "status rotation")
        H.eq(status.hooked, true, "status hooked")
        H.eq(status.applied, true, "status applied")
        H.eq(status.watchdog, true, "status watchdog")
    end,

    -- 2: full strength never runs the recoil math; returns identity CFrame.
    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        local hook = env.hooks[cam.processor]
        H.truthy(hook ~= nil, "hook installed")
        local result = hook.replacement(0.016)
        H.eq(env.typeof(result), "CFrame", "full strength returns CFrame")
        H.near(cam.rot.Pitch, 0, 1e-9, "pitch untouched")
        H.near(cam.rot.Yaw, 0, 1e-9, "yaw untouched")
        -- The cached original is the real function: calling it runs the math.
        local origResult = Ctx.State.cameraRecoilOriginal(0.016)
        H.eq(origResult, "processor", "original copy runs real processor")
        H.near(cam.rot.Pitch, cam.kick.pitch, 1e-9, "original mutated pitch")
        H.near(cam.rot.Yaw, cam.kick.yaw, 1e-9, "original mutated yaw")
    end,

    -- 3: partial strength scales the Pitch/Yaw delta by the keep fraction.
    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(50)
        local hook = env.hooks[cam.processor]
        local result = hook.replacement(0.016)
        H.eq(result, "processor", "partial returns original result")
        H.near(cam.rot.Pitch, cam.kick.pitch * 0.5, 1e-9, "pitch half")
        H.near(cam.rot.Yaw, cam.kick.yaw * 0.5, 1e-9, "yaw half")
    end,

    -- 4: delta scaling keeps the existing offset, it does not zero absolute values.
    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(50)
        cam.rot.Pitch = 5
        cam.rot.Yaw = -2
        local hook = env.hooks[cam.processor]
        hook.replacement(0.016)
        H.near(cam.rot.Pitch, 5 + cam.kick.pitch * 0.5, 1e-9, "pitch delta scaled, base kept")
        H.near(cam.rot.Yaw, -2 + cam.kick.yaw * 0.5, 1e-9, "yaw delta scaled, base kept")
    end,

    -- 5: repeated calls accumulate correctly at partial strength.
    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(50)
        local hook = env.hooks[cam.processor]
        for _ = 1, 3 do hook.replacement(0.016) end
        H.near(cam.rot.Pitch, cam.kick.pitch * 1.5, 1e-9, "three half kicks pitch")
        H.near(cam.rot.Yaw, cam.kick.yaw * 1.5, 1e-9, "three half kicks yaw")
    end,

    -- 6: strength changes take effect on the existing hook immediately.
    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(50)
        local hook = env.hooks[cam.processor]
        hook.replacement(0.016)
        H.near(cam.rot.Pitch, cam.kick.pitch * 0.5, 1e-9, "half kick")
        Ctx.Combat.applyNoRecoil(100)
        H.eq(env.isfunctionhooked(cam.processor), true, "still hooked after upgrade")
        H.eq(env.hooks[cam.processor], hook, "same hook object reused")
        hook.replacement(0.016)
        H.near(cam.rot.Pitch, cam.kick.pitch * 0.5, 1e-9, "full strength adds nothing")
        H.near(cam.rot.Yaw, cam.kick.yaw * 0.5, 1e-9, "full strength yaw adds nothing")
    end,

    -- 7: zero restores the hook; the processor runs stock again.
    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        Ctx.Combat.applyNoRecoil(0)
        H.eq(Ctx.State.noRecoilMode, "off", "off after zero")
        H.eq(Ctx.State.noRecoilWatchdog, false, "watchdog off")
        H.eq(Ctx.State.noRecoilStrength, 0, "strength reset")
        H.eq(env.isfunctionhooked(cam.processor), false, "hook removed")
        H.eq(env.hooks[cam.processor], nil, "hook table cleared")
        H.eq(Ctx.State.cameraProcessorHooked, nil, "hooked state cleared")
        H.eq(Ctx.State.cameraRecoilOriginal, nil, "original state cleared")
        H.eq(env:getUpvalueValue(cam.step, 1), cam.processor, "slot still names processor")
        cam.processor(0.016)
        H.near(cam.rot.Pitch, cam.kick.pitch, 1e-9, "restored processor runs stock")
    end,

    -- 8: reapply after off re-hooks and restarts the watchdog.
    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        Ctx.Combat.applyNoRecoil(0)
        H.eq(Ctx.Combat.applyNoRecoil(100), true, "reapply after off")
        H.eq(env.isfunctionhooked(cam.processor), true, "re-hooked")
        H.eq(Ctx.State.noRecoilWatchdog, true, "watchdog restarted")
        local hook = env.hooks[cam.processor]
        hook.replacement(0.016)
        H.near(cam.rot.Pitch, 0, 1e-9, "full disable again")
    end,

    -- 9: cleanup removes the hook and leaves the watchdog inert.
    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        local hook = env.hooks[cam.processor]
        hook.replacement(0.016)
        Ctx.Combat.cleanupNoRecoil()
        H.eq(Ctx.State.noRecoilStrength, 0, "cleanup clears strength")
        H.eq(Ctx.State.noRecoilMode, "off", "cleanup mode off")
        H.eq(Ctx.State.noRecoilWatchdog, false, "cleanup watchdog false")
        H.eq(env.isfunctionhooked(cam.processor), false, "cleanup removes hook")
        H.eq(Ctx.State.cameraProcessorHooked, nil, "cleanup clears hooked")
        env.advance(2)
        H.eq(env.isfunctionhooked(cam.processor), false, "cleanup watchdog inert")
    end,

    -- 10: camera swap under the same Step re-hooks the new processor.
    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        H.eq(env.isfunctionhooked(cam.processor), true, "old processor hooked")

        local newRot = { Pitch = 0, Yaw = 0 }
        local newProcessor = function(dt)
            newRot.Pitch += 0.03
            return "newproc"
        end
        env:setFunctionName(newProcessor, "firearmRecoilProcess")
        env:setUpvalues(newProcessor, { env:uv(newRot, "rotation") })
        local newStep = function(dt)
            newProcessor(dt)
        end
        env:setFunctionName(newStep, "Step")
        env:setUpvalues(newStep, { env:uv(newProcessor, "firearmRecoilProcess") })
        env.cameras["Character"] = { Step = newStep }

        H.eq(Ctx.Combat.applyNoRecoil(100), true, "relookup succeeds")
        H.eq(env.isfunctionhooked(cam.processor), false, "old processor unhooked")
        H.eq(Ctx.State.cameraStep, newStep, "new step cached")
        H.eq(Ctx.State.cameraProcessorHooked, newProcessor, "new processor hooked")
        H.eq(Ctx.State.cameraRotationData, newRot, "new rotation cached")
        H.eq(Ctx.State.cameraRecoilUpvalIndex, 1, "new slot cached")
        local newHook = env.hooks[newProcessor]
        H.truthy(newHook ~= nil, "new hook recorded")
        newHook.replacement(0.016)
        H.near(newRot.Pitch, 0, 1e-9, "new camera full disable")
    end,

    -- 11: watchdog re-hooks when something restores the function.
    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        H.eq(Ctx.State.noRecoilWatchdog, true, "watchdog on")
        env.restorefunction(cam.processor)
        H.eq(env.isfunctionhooked(cam.processor), false, "hook torn out")
        env.advance(1)
        H.eq(env.isfunctionhooked(cam.processor), true, "watchdog re-hooked")
        H.eq(Ctx.State.cameraProcessorHooked, cam.processor, "hooked state intact")
        local hook = env.hooks[cam.processor]
        hook.replacement(0.016)
        H.near(cam.rot.Pitch, 0, 1e-9, "re-hooked wrapper disables")
        local pendingBefore = #env.scheduler.pending
        Ctx.Combat.applyNoRecoil(90)
        H.eq(#env.scheduler.pending, pendingBefore, "no duplicate watchdog")
    end,

    -- 12: stopped watchdog stays quiet; status reflects off.
    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        Ctx.Combat.applyNoRecoil(0)
        H.eq(env.isfunctionhooked(cam.processor), false, "unhooked after off")
        env.advance(2)
        H.eq(env.isfunctionhooked(cam.processor), false, "stopped watchdog does not re-hook")
        local status = Ctx.Combat.getNoRecoilStatus()
        H.eq(status.mode, "off", "status off")
        H.eq(status.applied, false, "status not applied")
        H.eq(status.strength, 0, "status strength zero")
        H.eq(status.watchdog, false, "status watchdog off")
        H.eq(status.hooked, false, "status not hooked")
    end,

    -- 13: regression guard -- no mouse movement, no render binding.
    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        local hook = env.hooks[cam.processor]
        hook.replacement(0.016)
        hook.replacement(0.016)
        env.advance(1)
        H.eq(#env.mouseMoves, 0, "no mouse moves")
        H.eq(env.renderBindings["peripheral_no_recoil"], nil, "no render binding")
        H.eq(Ctx.Combat.recoilRenderBound, nil, "no bound flag")
        H.eq(Ctx.Combat.recoilRenderConn, nil, "no render connection")
    end,

    -- 14: watchdog notices a rebuilt Character camera and re-hooks.
    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        H.eq(env.isfunctionhooked(cam.processor), true, "old hooked")

        local newRot = { Pitch = 0, Yaw = 0 }
        local newProcessor = function(dt)
            newRot.Pitch += 0.03
            return "newproc"
        end
        env:setFunctionName(newProcessor, "firearmRecoilProcess")
        env:setUpvalues(newProcessor, { env:uv(newRot, "rotation") })
        local newStep = function(dt)
            newProcessor(dt)
        end
        env:setFunctionName(newStep, "Step")
        env:setUpvalues(newStep, { env:uv(newProcessor, "firearmRecoilProcess") })
        env.cameras["Character"] = { Step = newStep }

        env.advance(1)
        H.eq(env.isfunctionhooked(cam.processor), false, "old processor released")
        H.eq(env.isfunctionhooked(newProcessor), true, "new processor hooked")
        H.eq(Ctx.State.cameraStep, newStep, "step cache updated")
    end,

    -- 15: reapply at the same strength is idempotent (hook object kept).
    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        local firstHook = env.hooks[cam.processor]
        Ctx.Combat.applyNoRecoil(100)
        H.eq(env.hooks[cam.processor], firstHook, "same hook kept on reapply")
        H.eq(env.isfunctionhooked(cam.processor), true, "still hooked")
        H.eq(Ctx.State.cameraProcessorHooked, cam.processor, "hooked state stable")
    end,

    -- 16: RecoilData proxy path.
    function()
        local Ctx, env = makeCtx()
        env.cameras["Character"] = nil
        local inner = { Name = "Gun", RecoilData = { KickUpSpeed = 1.0, RaiseForce = 0.5, Unrelated = 7 } }
        local original = inner.RecoilData
        rawset(Ctx.Services.LocalPlayer.Character, "EquippedItem", inner)
        local ok = Ctx.Combat.applyNoRecoil(50)
        H.eq(ok, true, "recoil data path succeeds")
        H.eq(Ctx.State.noRecoilMode, "recoildata", "mode recoildata")
        H.truthy(inner.RecoilData ~= original, "proxy installed")
        local proxy = inner.RecoilData
        H.near(proxy.KickUpSpeed, 0.5, 1e-9, "half kick speed")
        H.near(proxy.RaiseForce, 0.25, 1e-9, "half raise force")
        H.eq(proxy.Unrelated, 7, "non-recoil field untouched")
        H.near(original.KickUpSpeed, 1.0, 1e-9, "backing table untouched")
        H.eq(proxy.Missing, nil, "missing key nil")
        proxy.NewField = 42
        H.eq(original.NewField, 42, "proxy writes through to backing table")
        local status = Ctx.Combat.getNoRecoilStatus()
        H.eq(status.mode, "recoildata", "status mode recoildata")
        H.eq(status.strength, 50, "status strength 50")
        H.eq(status.applied, true, "status applied")
        S.contains(env.prints, "RecoilData path")

        -- Strength upgrade rewraps the same backing table.
        H.eq(Ctx.Combat.applyNoRecoil(75), true, "upgrade recoil data strength")
        local proxy2 = inner.RecoilData
        H.truthy(proxy2 ~= proxy, "new proxy built on upgrade")
        H.near(proxy2.KickUpSpeed, 0.25, 1e-9, "quarter kick speed")
        H.near(proxy2.RaiseForce, 0.125, 1e-9, "quarter raise force")
        H.near(original.KickUpSpeed, 1.0, 1e-9, "backing table still untouched")

        -- Disabling restores the original table.
        H.eq(Ctx.Combat.applyNoRecoil(false), true, "zero restores recoil data")
        H.eq(inner.RecoilData, original, "original RecoilData restored")
        H.eq(Ctx.State.noRecoilMode, "off", "mode off after restore")
        H.eq(Ctx.Combat.getNoRecoilStatus().applied, false, "status not applied after disable")
    end,

    -- 17: RecoilData swapped by the game while proxied.
    function()
        local Ctx, env = makeCtx()
        env.cameras["Character"] = nil
        local original = { KickUpSpeed = 2.0 }
        local inner = { RecoilData = original }
        rawset(Ctx.Services.LocalPlayer.Character, "EquippedItem", inner)
        Ctx.Combat.applyNoRecoil(50)
        H.near(inner.RecoilData.KickUpSpeed, 1.0, 1e-9, "initial proxy active")

        -- Game swaps RecoilData while proxy is installed; new table must be wrapped.
        local fresh = { KickUpSpeed = 4.0 }
        inner.RecoilData = fresh
        H.eq(Ctx.Combat.applyNoRecoil(50), true, "reapply wraps replacement")
        H.truthy(inner.RecoilData ~= fresh, "replacement proxied")
        H.near(inner.RecoilData.KickUpSpeed, 2.0, 1e-9, "replacement scaled")
        H.eq(fresh.KickUpSpeed, 4.0, "replacement backing intact")
        H.eq(original.KickUpSpeed, 2.0, "stale original untouched")

        Ctx.Combat.applyNoRecoil(0)
        H.eq(inner.RecoilData, fresh, "replacement restored, not stale table")
    end,

    -- 18: path priority -- RecoilData over Fire, camera over both.
    function()
        local Ctx, env = makeCtx()
        env.cameras["Character"] = nil
        local fire = makeFire(env)
        local original = { KickUpSpeed = 1.5 }
        local inner = { RecoilData = original }
        rawset(Ctx.Services.LocalPlayer.Character, "EquippedItem", inner)

        -- RecoilData wins over Fire while both exist; Fire stays untouched.
        H.eq(Ctx.Combat.applyNoRecoil(100), true, "recoildata preferred over fire")
        H.eq(Ctx.State.noRecoilMode, "recoildata", "mode recoildata")
        H.eq(inner.RecoilData ~= original, true, "recoildata proxy")
        H.eq(env:getUpvalueValue(fire.fire, 9), fire.impulse, "fire slot untouched")

        -- Removing table path falls through to Fire; RecoilData restored.
        inner.RecoilData = nil
        H.eq(Ctx.Combat.applyNoRecoil(100), true, "falls through to fire")
        H.eq(Ctx.State.noRecoilMode, "fire", "mode fire")
        H.eq(Ctx.State.noRecoilFireSlot, 9, "fire slot recorded")
        local wrapper = env:getUpvalueValue(fire.fire, 9)
        H.truthy(wrapper ~= fire.impulse, "fire wrapper installed")
        H.eq(Ctx.Combat.getNoRecoilStatus().applied, true, "fire status applied")
        S.contains(env.prints, "Fire impulse path")

        -- Adding camera later upgrades to camera and restores Fire.
        makeCamera(env)
        H.eq(Ctx.Combat.applyNoRecoil(100), true, "upgrade to camera")
        H.eq(Ctx.State.noRecoilMode, "camera", "mode camera after upgrade")
        H.eq(env:getUpvalueValue(fire.fire, 9), fire.impulse, "fire wrapper restored on upgrade")
        H.eq(Ctx.State.noRecoilFireSlot, 9, "slot metadata retained")
    end,

    -- 19: Fire impulse scaling.
    function()
        local Ctx, env = makeCtx()
        env.cameras["Character"] = nil
        local fire = makeFire(env)
        local ok = Ctx.Combat.applyNoRecoil(50)
        H.eq(ok, true, "fire path applies")
        local wrapper = env:getUpvalueValue(fire.fire, 9)
        local result, extra = wrapper({})
        H.near(result.KickUp, 0.4, 1e-9, "number scaled by 0.5")
        H.near(result.Shift.X, 0.2, 1e-9, "vector scaled x")
        H.near(result.Shift.Y, 0.1, 1e-9, "vector scaled y")
        H.near(result.Shift.Z, 0.05, 1e-9, "vector scaled z")
        H.near(result.Nested.Speed, 1, 1e-9, "nested number scaled")
        H.eq(result.Nested.Label, "keep", "nested string kept")
        H.near(extra, 0.2, 1e-9, "second return scaled")
        H.near(fire.impulse({}).KickUp, 0.8, 1e-9, "original untouched")
        local status = Ctx.Combat.getNoRecoilStatus()
        H.eq(status.mode, "fire", "fire status mode")
        H.eq(status.strength, 50, "fire status strength")
        H.eq(status.fireSlot, 9, "fire status slot")
        H.eq(status.applied, true, "fire status applied")

        -- Strength change rebuilds wrapper around original, not compounding.
        H.eq(Ctx.Combat.applyNoRecoil(90), true, "strength upgrade")
        local wrapper2 = env:getUpvalueValue(fire.fire, 9)
        H.truthy(wrapper2 ~= wrapper, "wrapper rebuilt")
        local result2 = wrapper2({})
        H.near(result2.KickUp, 0.08, 1e-9, "0.1 keep scale, not compounded")
        H.near(result2.Nested.Speed, 0.2, 1e-9, "nested 0.1 scale")

        -- Disable restores the exact original function.
        H.eq(Ctx.Combat.applyNoRecoil(0), true, "disable fire")
        H.eq(env:getUpvalueValue(fire.fire, 9), fire.impulse, "original impulse restored")
        H.eq(Ctx.State.noRecoilMode, "off", "mode off")
    end,

    -- 20: stripped fire falls back to slot 9.
    function()
        local Ctx, env = makeCtx()
        env.cameras["Character"] = nil
        local fire = makeFire(env, { stripped = true })
        H.eq(Ctx.Combat.applyNoRecoil(100), true, "stripped fire fallback slot")
        H.eq(Ctx.State.noRecoilMode, "fire", "stripped fire mode")
        H.eq(Ctx.State.recoilUpvalIndex, 9, "fallback slot 9")
        H.eq(Ctx.State.noRecoilFireSlot, 9, "fire slot 9")
        local wrapper = env:getUpvalueValue(fire.fire, 9)
        H.truthy(wrapper ~= fire.impulse, "stripped wrapper installed")
        local result = wrapper({})
        H.eq(result.KickUp, 0, "keep=0 zeroes numbers")
        H.eq(result.Nested.Speed, 0, "keep=0 zeroes nested")
        H.eq(result.Nested.Label, "keep", "strings survive keep=0")
    end,

    -- 21: metadata scoring picks the impulse slot.
    function()
        local Ctx, env = makeCtx()
        env.cameras["Character"] = nil
        local fire = makeFire(env, { fnName = "getFireImpulse", constants = { "FireImpulse" } })
        -- Make a competing recoil-named function at slot 4 to test scoring.
        env:setFunctionName(fire.impulse, "getRecoilKick")
        H.eq(Ctx.Combat.applyNoRecoil(100), true, "metadata scoring picks impulse slot")
        H.eq(Ctx.State.recoilUpvalIndex, 9, "impulse name scored over recoil-name")
    end,

    -- 22: no path warns once, later success clears the flag.
    function()
        local Ctx, env = makeCtx()
        local ok = Ctx.Combat.applyNoRecoil(100)
        H.eq(ok, false, "no path returns false")
        H.eq(Ctx.State.noRecoilMode, "none", "mode none")
        H.eq(Ctx.State.noRecoilWarned, true, "warned flag")
        H.eq(#env.warnings, 1, "one warning")
        S.contains(env.warnings, "could not locate an AR2 recoil path")
        Ctx.Combat.applyNoRecoil(80)
        H.eq(#env.warnings, 1, "warning only once")
        H.eq(Ctx.Combat.getNoRecoilStatus().applied, false, "status not applied")

        makeCamera(env)
        H.eq(Ctx.Combat.applyNoRecoil(80), true, "later path succeeds")
        H.eq(Ctx.State.noRecoilWarned, false, "warn flag reset on success")
    end,

    -- 23: input coercion and clamping.
    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        H.eq(Ctx.Combat.applyNoRecoil("50"), true, "string percent accepted")
        H.eq(Ctx.Combat.getNoRecoilStatus().strength, 50, "string percent strength")
        H.eq(Ctx.Combat.applyNoRecoil(150), true, "over-range clamped")
        H.eq(Ctx.Combat.getNoRecoilStatus().strength, 100, "clamped to 100")
        H.eq(Ctx.Combat.applyNoRecoil(-25), true, "negative clamped")
        H.eq(Ctx.State.noRecoilMode, "off", "negative behaves as off")
        H.eq(Ctx.Combat.applyNoRecoil(true), true, "boolean true")
        H.eq(Ctx.Combat.getNoRecoilStatus().strength, 100, "true is 100")
        H.eq(Ctx.Combat.applyNoRecoil(false), true, "boolean false")
        H.eq(Ctx.Combat.getNoRecoilStatus().strength, 0, "false is 0")
        H.eq(Ctx.State.noRecoilMode, "off", "false mode off")
        H.truthy(cam.rot ~= nil, "fixture alive")
    end,

    -- 24: camera path leaves RecoilData and Fire untouched.
    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        local fire = makeFire(env)
        local inner = { RecoilData = { KickUpSpeed = 1.0 } }
        rawset(Ctx.Services.LocalPlayer.Character, "EquippedItem", inner)
        H.eq(Ctx.Combat.applyNoRecoil(100), true, "camera applies")
        H.eq(Ctx.State.noRecoilMode, "camera", "camera wins")
        H.eq(env.isfunctionhooked(cam.processor), true, "processor hooked")
        H.near(inner.RecoilData.KickUpSpeed, 1.0, 1e-9, "recoil data untouched")
        H.eq(env:getUpvalueValue(fire.fire, 9), fire.impulse, "fire untouched")
    end,

    -- 25: obfuscator-renamed rotation keys resolve case-insensitively.
    function()
        local Ctx, env = makeCtx()
        local rot = { pitch = 0, yaw = 0 }
        local kick = { pitch = 0.02, yaw = 0.01 }
        local processor = function(dt)
            rot.pitch += kick.pitch
            rot.yaw += kick.yaw
            return "processor"
        end
        env:setFunctionName(processor, "firearmRecoilProcess")
        env:setUpvalues(processor, { env:uv(rot, "rotation") })
        local step = function(dt)
            processor(dt)
            return "step"
        end
        env:setFunctionName(step, "Step")
        env:setUpvalues(step, { env:uv(processor, "firearmRecoilProcess") })
        env.cameras["Character"] = { Step = step }

        H.eq(Ctx.Combat.applyNoRecoil(50), true, "renamed keys apply")
        H.eq(Ctx.State.cameraPitchKey, "pitch", "pitch key resolved")
        H.eq(Ctx.State.cameraYawKey, "yaw", "yaw key resolved")
        local hook = env.hooks[processor]
        hook.replacement(0.016)
        H.near(rot.pitch, kick.pitch * 0.5, 1e-9, "half pitch on renamed key")
        H.near(rot.yaw, kick.yaw * 0.5, 1e-9, "half yaw on renamed key")
    end,
}

H.runTests("no_recoil", tests)