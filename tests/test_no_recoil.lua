-- Behavioral tests for modules/combat/no_recoil.lua.

local H = require("./harness")
local S = require("./support")

local MOUSE_RAD_PER_PIXEL = math.rad(0.2)
local DEFAULT_FOV_TAN = 2.7474774194546216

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

local function expectedMouse(dx, dy, sensitivity, zoom, aimSpeed)
    sensitivity = sensitivity or 1
    zoom = zoom or 1
    aimSpeed = aimSpeed or 1
    local px = (dx / MOUSE_RAD_PER_PIXEL) / zoom / aimSpeed
    local py = (dy / MOUSE_RAD_PER_PIXEL) / zoom / aimSpeed
    return -px / sensitivity, -py / sensitivity
end

local function fireFlush(env)
    local binding = env.renderBindings["peripheral_no_recoil"]
    H.truthy(binding, "render binding installed")
    binding.fn()
end

local tests = {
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
        H.eq(State.originalCameraRecoil, cam.processor, "original cached")
        H.eq(State.cameraRotationData, cam.rot, "rotation table cached")
        H.truthy(type(State.cameraRecoilWrapper) == "function", "wrapper built")
        H.eq(env:getUpvalueValue(cam.step, 1), State.cameraRecoilWrapper, "wrapper installed")
        H.eq(Ctx.Combat.recoilRenderBound, true, "render bound")
        H.eq(env.renderBindings["peripheral_no_recoil"].priority, 9, "bind priority")
        H.eq(State.noRecoilWatchdog, true, "watchdog started")
        H.truthy(S.contains(env.prints, "camera path"), "camera path print")
        S.contains(env.prints, "firearmrecoilprocess")

        local status = Ctx.Combat.getNoRecoilStatus()
        H.eq(status.mode, "camera", "status mode")
        H.eq(status.strength, 100, "status strength")
        H.eq(status.processorSlot, 1, "status slot")
        H.eq(status.rotation, true, "status rotation")
        H.eq(status.mouse, true, "status mouse")
        H.eq(status.applied, true, "status applied")
        H.eq(status.watchdog, true, "status watchdog")
    end,

    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        local wrapper = Ctx.State.cameraRecoilWrapper
        local beforePitch, beforeYaw = cam.rot.Pitch, cam.rot.Yaw
        local result = wrapper(0.016)
        H.eq(result, "processor", "wrapper returns original result")
        H.near(cam.rot.Pitch, beforePitch + cam.kick.pitch, 1e-9, "pitch kick applied by original")
        H.near(cam.rot.Yaw, beforeYaw + cam.kick.yaw, 1e-9, "yaw kick applied by original")
        H.eq(#env.mouseMoves, 0, "mouse not moved until render flush")
        fireFlush(env)
        H.eq(#env.mouseMoves, 1, "one mouse move queued")
        local ex, ey = expectedMouse(-cam.kick.yaw, -cam.kick.pitch)
        H.near(env.mouseMoves[1].x, ex, 1e-6, "mouse x counters yaw")
        H.near(env.mouseMoves[1].y, ey, 1e-6, "mouse y counters pitch")
    end,

    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(50)
        local wrapper = Ctx.State.cameraRecoilWrapper
        wrapper(0.016)
        fireFlush(env)
        H.eq(#env.mouseMoves, 1, "50 percent mouse move")
        local ex, ey = expectedMouse(-cam.kick.yaw * 0.5, -cam.kick.pitch * 0.5)
        H.near(env.mouseMoves[1].x, ex, 1e-6, "50 percent x")
        H.near(env.mouseMoves[1].y, ey, 1e-6, "50 percent y")
        H.near(cam.rot.Pitch, cam.kick.pitch, 1e-9, "50 percent camera kick visible")
    end,

    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        env.mouseSensitivity = 2
        local wrapper = Ctx.State.cameraRecoilWrapper
        wrapper(0.016)
        fireFlush(env)
        local ex, ey = expectedMouse(-cam.kick.yaw, -cam.kick.pitch, 2)
        H.near(env.mouseMoves[1].x, ex, 1e-6, "sensitivity halves x")
        H.near(env.mouseMoves[1].y, ey, 1e-6, "sensitivity halves y")
    end,

    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        local wrapper = Ctx.State.cameraRecoilWrapper
        for _ = 1, 200 do wrapper(0.016) end
        fireFlush(env)
        H.eq(#env.mouseMoves, 1, "accumulated queue flushed once")
        local x, y = env.mouseMoves[1].x, env.mouseMoves[1].y
        local radMag = math.sqrt((x * MOUSE_RAD_PER_PIXEL) ^ 2 + (y * MOUSE_RAD_PER_PIXEL) ^ 2)
        H.near(radMag, math.rad(35), 1e-5, "queue capped at 35 degrees")
    end,

    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        local wrapper = Ctx.State.cameraRecoilWrapper
        wrapper(0.016)
        env.advance(0.4)
        fireFlush(env)
        H.eq(#env.mouseMoves, 0, "expired queue dropped without mouse move")
        wrapper(0.016)
        fireFlush(env)
        H.eq(#env.mouseMoves, 1, "new queue after expiry flushes")
        local ex, ey = expectedMouse(-cam.kick.yaw, -cam.kick.pitch)
        H.near(env.mouseMoves[1].x, ex, 1e-6, "new queue x only")
        H.near(env.mouseMoves[1].y, ey, 1e-6, "new queue y only")
    end,

    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        local wrapper = Ctx.State.cameraRecoilWrapper
        wrapper(0.016)
        env.globals.mousemoverel = function() error("mouse locked") end
        fireFlush(env)
        H.near(cam.rot.Pitch, 0, 1e-9, "failed mouse rolls pitch back")
        H.near(cam.rot.Yaw, 0, 1e-9, "failed mouse rolls yaw back")
    end,

    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(50)
        local wrapper = Ctx.State.cameraRecoilWrapper
        wrapper(0.016)
        env.globals.mousemoverel = function() error("mouse locked") end
        fireFlush(env)
        H.near(cam.rot.Pitch, cam.kick.pitch * 0.5, 1e-9, "failed mouse leaves half pitch")
        H.near(cam.rot.Yaw, cam.kick.yaw * 0.5, 1e-9, "failed mouse leaves half yaw")
    end,

    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        env.globals.mousemoverel = nil
        local ok = Ctx.Combat.applyNoRecoil(100)
        H.eq(ok, true, "camera path works without mouse")
        local wrapper = Ctx.State.cameraRecoilWrapper
        wrapper(0.016)
        H.near(cam.rot.Pitch, 0, 1e-9, "direct rollback pitch")
        H.near(cam.rot.Yaw, 0, 1e-9, "direct rollback yaw")
        H.eq(#env.mouseMoves, 0, "no mouse moves")
        local status = Ctx.Combat.getNoRecoilStatus()
        H.eq(status.mouse, false, "status mouse false")
        H.eq(status.applied, true, "status still applied")
    end,

    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        env.globals.mousemoverel = nil
        Ctx.Combat.applyNoRecoil(25)
        local wrapper = Ctx.State.cameraRecoilWrapper
        wrapper(0.016)
        H.near(cam.rot.Pitch, cam.kick.pitch * 0.75, 1e-9, "direct rollback partial pitch")
        H.near(cam.rot.Yaw, cam.kick.yaw * 0.75, 1e-9, "direct rollback partial yaw")
    end,

    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        local wrapper = Ctx.State.cameraRecoilWrapper
        H.eq(wrapper(0.016), "processor", "wrapped call result")
        fireFlush(env)
        H.eq(#env.mouseMoves, 1, "first flush moved once")
        local orig = Ctx.State.originalCameraRecoil
        local captured = cam.rot
        -- Strength zero wrapper delegates without queuing.
        Ctx.State.noRecoilStrength = 0
        local p = captured.Pitch
        wrapper(0.016)
        H.near(captured.Pitch, p + cam.kick.pitch, 1e-9, "zero strength delegates")
        fireFlush(env)
        H.eq(#env.mouseMoves, 1, "zero strength adds no queued mouse")
        H.eq(Ctx.State.originalCameraRecoil, orig, "original retained")
    end,

    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        local oldStep, oldProcessor = cam.step, cam.processor
        local oldWrapper = Ctx.State.cameraRecoilWrapper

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
        H.eq(env:getUpvalueValue(oldStep, 1), oldProcessor, "old step restored")
        H.eq(Ctx.State.cameraStep, newStep, "new step cached")
        H.eq(Ctx.State.originalCameraRecoil, newProcessor, "new original cached")
        H.eq(Ctx.State.cameraRotationData, newRot, "new rotation cached")
        local newWrapper = Ctx.State.cameraRecoilWrapper
        H.truthy(newWrapper ~= oldWrapper, "new wrapper built")
        H.eq(env:getUpvalueValue(newStep, 1), newWrapper, "new wrapper installed")
        newWrapper(0.016)
        fireFlush(env)
        local ex, ey = expectedMouse(0, -0.03)
        H.near(env.mouseMoves[#env.mouseMoves].x, ex, 1e-6, "new camera queue x")
        H.near(env.mouseMoves[#env.mouseMoves].y, ey, 1e-6, "new camera queue y")
    end,

    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        H.eq(Ctx.State.noRecoilWatchdog, true, "watchdog on")
        -- Game overwrites the hooked upvalue: watchdog reasserts.
        env.setupvalue(cam.step, 1, cam.processor)
        H.truthy(env:getUpvalueValue(cam.step, 1) ~= Ctx.State.cameraRecoilWrapper, "hook removed")
        env.advance(1)
        H.eq(env:getUpvalueValue(cam.step, 1), Ctx.State.cameraRecoilWrapper, "watchdog reasserted")
        local pendingBefore = #env.scheduler.pending
        Ctx.Combat.applyNoRecoil(90)
        H.eq(#env.scheduler.pending, pendingBefore, "no duplicate watchdog")
    end,

    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        Ctx.Combat.applyNoRecoil(0)
        H.eq(Ctx.State.noRecoilMode, "off", "off after zero")
        H.eq(Ctx.State.noRecoilWatchdog, false, "watchdog off")
        H.eq(Ctx.State.noRecoilStrength, 0, "strength reset")
        H.eq(env:getUpvalueValue(cam.step, 1), cam.processor, "camera hook restored")
        H.eq(Ctx.Combat.recoilRenderBound, true, "binding retained until cleanup")
        H.truthy(env.renderBindings["peripheral_no_recoil"] ~= nil, "binding kept for re-enable")
        env.setupvalue(cam.step, 1, "stale")
        env.advance(2)
        H.eq(env:getUpvalueValue(cam.step, 1), "stale", "stopped watchdog does not reassert")
        local status = Ctx.Combat.getNoRecoilStatus()
        H.eq(status.mode, "off", "status off")
        H.eq(status.applied, false, "status not applied")
        H.eq(status.strength, 0, "status strength zero")
        H.eq(status.watchdog, false, "status watchdog off")

        -- Restart watchdog on a fresh apply.
        env.setupvalue(cam.step, 1, cam.processor)
        H.eq(Ctx.Combat.applyNoRecoil(100), true, "reapply after off")
        H.eq(Ctx.State.noRecoilWatchdog, true, "watchdog restarted")
        env.setupvalue(cam.step, 1, cam.processor)
        env.advance(1)
        H.eq(env:getUpvalueValue(cam.step, 1), Ctx.State.cameraRecoilWrapper, "new watchdog reasserts")
    end,

    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        local wrapper = Ctx.State.cameraRecoilWrapper
        wrapper(0.016)
        Ctx.Combat.cleanupNoRecoil()
        H.eq(Ctx.State.noRecoilStrength, 0, "cleanup clears strength")
        H.eq(Ctx.State.noRecoilMode, "off", "cleanup mode off")
        H.eq(Ctx.State.noRecoilWatchdog, false, "cleanup watchdog false")
        H.eq(env:getUpvalueValue(cam.step, 1), cam.processor, "cleanup restores step")
        H.eq(Ctx.Combat.recoilRenderBound, false, "cleanup unbound")
        H.eq(env.renderBindings["peripheral_no_recoil"], nil, "cleanup removed binding")
        env.advance(2)
        H.eq(env:getUpvalueValue(cam.step, 1), cam.processor, "cleanup watchdog inert")
    end,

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

    function()
        local Ctx, env = makeCtx()
        env.cameras["Character"] = nil
        local fire = makeFire(env, { fnName = "getFireImpulse", constants = { "FireImpulse" } })
        -- Make a competing recoil-named function at slot 4 to test scoring.
        env:setFunctionName(fire.impulse, "getRecoilKick")
        H.eq(Ctx.Combat.applyNoRecoil(100), true, "metadata scoring picks impulse slot")
        H.eq(Ctx.State.recoilUpvalIndex, 9, "impulse name scored over recoil-name")
    end,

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

    function()
        local Ctx, env = makeCtx()
        makeCamera(env)
        local rs = env.RunService
        rawset(rs, "BindToRenderStep", nil)
        H.eq(Ctx.Combat.applyNoRecoil(100), true, "render fallback applies")
        H.eq(env.renderBindings["peripheral_no_recoil"], nil, "no bind entry")
        H.eq(Ctx.Combat.recoilRenderBound, true, "bound flag true")
        H.truthy(Ctx.Combat.recoilRenderConn ~= nil, "render connection set")
        local wrapper = Ctx.State.cameraRecoilWrapper
        wrapper(0.016)
        rs.RenderStepped:Fire()
        H.eq(#env.mouseMoves, 1, "RenderStepped flushes queue")
        Ctx.Combat.cleanupNoRecoil()
        H.eq(Ctx.Combat.recoilRenderConn, nil, "render conn released")
        H.eq(Ctx.Combat.recoilRenderBound, false, "bound false after cleanup")
    end,

    function()
        local Ctx, env = makeCtx()
        local cam = makeCamera(env)
        Ctx.Combat.applyNoRecoil(100)
        -- Zooming camera scales FOV ratio into mouse movement.
        local char = Ctx.Services.LocalPlayer.Character
        rawset(char, "Zooming", true)
        local fov = 70
        -- No camera.Instance set unless findCameraRecoil assigned cameraInstance = camera table; harness plain table has no Instance -> returns 1.
        local wrapper = Ctx.State.cameraRecoilWrapper
        wrapper(0.016)
        fireFlush(env)
        local ex, ey = expectedMouse(-cam.kick.yaw, -cam.kick.pitch)
        H.near(env.mouseMoves[1].x, ex, 1e-6, "zoom fallback ratio 1")
        H.near(env.mouseMoves[1].y, ey, 1e-6, "zoom fallback ratio 1 y")
    end,
}

H.runTests("no_recoil", tests)
