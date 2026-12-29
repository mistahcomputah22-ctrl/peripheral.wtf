-- Behavioral tests for modules/perks.lua:
--   * perk injection via ActivePerks (Apply All Perks)

local H = require("./harness")
local S = require("./support")

local function makeFixture(env, lp)
    local chars = {}
    local Characters = {
        find = function(model)
            return chars[model]
        end,
    }
    local fakeFramework = {
        require = function(folder, name)
            if folder == "Classes" and name == "Characters" then return Characters end
            return nil
        end,
    }
    local rf = env.game:GetService("ReplicatedFirst")
    local fwInstance = env.newInstance("Folder", { Name = "Framework" }, rf)
    rawset(rf, "Framework", fwInstance)
    rawset(fwInstance, "__mockReturnSet", true)
    rawset(fwInstance, "__mockReturn", fakeFramework)

    local fx = {
        chars = chars,
        Characters = Characters,
        addChar = function(name, perks)
            local model = env.newInstance("Model", { Name = name .. "Char" }, env.workspace)
            local obj = {
                ActivePerks = perks or {},
                PerksChanged = { Fire = function() end },
            }
            chars[model] = obj
            if lp and name == "local" then lp.Character = model end
            return model, obj
        end,
    }
    return fx
end

local function makeCtx()
    local env = H.newEnv()
    local lp = env.LocalPlayer
    local fx = makeFixture(env, lp)
    local Ctx = S.newCtx(env, { network = false })
    S.load(Ctx, "modules/perks.lua")
    return env, lp, fx, Ctx
end

local function has(list, name)
    for _, v in ipairs(list) do
        if v == name then return true end
    end
    return false
end

local tests = {
    --[[ enable injects all perks into ActivePerks ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj = fx.addChar("local")
        local ok = Ctx.Perks.apply(true)
        H.truthy(ok, "apply returns true")
        H.truthy(has(obj.ActivePerks, "Athletic Gear"), "movement perk injected")
        H.truthy(has(obj.ActivePerks, "Electrolytes"), "survival perk injected")
        H.truthy(has(obj.ActivePerks, "Gun Cleaning Kit"), "combat perk injected")
        H.truthy(has(obj.ActivePerks, "EventNinja"), "event perk injected")
        H.eq(#obj.ActivePerks, 19, "exactly the perk list injected (19)")
    end,

    --[[ enable does not duplicate existing perks ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj = fx.addChar("local", { "Athletic Gear" })
        Ctx.Perks.apply(true)
        local count = 0
        for _, v in ipairs(obj.ActivePerks) do
            if v == "Athletic Gear" then count = count + 1 end
        end
        H.eq(count, 1, "no duplicate Athletic Gear")
    end,

    --[[ disable removes injected perks ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj = fx.addChar("local")
        Ctx.Perks.apply(true)
        H.truthy(has(obj.ActivePerks, "Trauma Kit"), "injected while on")
        Ctx.Perks.apply(false)
        H.truthy(not has(obj.ActivePerks, "Trauma Kit"), "removed after disable")
        H.truthy(not has(obj.ActivePerks, "Athletic Gear"), "all removed after disable")
    end,

    --[[ disable twice is safe ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        fx.addChar("local")
        Ctx.Perks.apply(true)
        Ctx.Perks.apply(false)
        local ok = Ctx.Perks.apply(false)
        H.truthy(ok, "second disable returns true")
    end,

    --[[ re-enable after disable re-injects ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj = fx.addChar("local")
        Ctx.Perks.apply(true)
        Ctx.Perks.apply(false)
        Ctx.Perks.apply(true)
        H.truthy(has(obj.ActivePerks, "Padded Soles"), "re-injected on second enable")
    end,

    --[[ respawn re-injects on new character object ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj1 = fx.addChar("local")
        Ctx.Perks.apply(true)
        local _, obj2 = fx.addChar("local")
        env.advance(1.5)
        H.truthy(has(obj2.ActivePerks, "Athletic Gear"), "new object got perks after resolve tick")
        H.truthy(has(obj1.ActivePerks, "Athletic Gear"), "old object untouched by re-inject")
    end,

    --[[ double enable does not stack threads ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj = fx.addChar("local")
        Ctx.Perks.apply(true)
        local lenBefore = #obj.ActivePerks
        Ctx.Perks.apply(true)
        env.advance(2.5)
        H.eq(#obj.ActivePerks, lenBefore, "no stacking growth over time")
    end,

    --[[ missing Characters class returns false, nothing injected ]]
    function()
        local env = H.newEnv()
        local lp = env.LocalPlayer
        local Ctx = S.newCtx(env, { network = false })
        S.load(Ctx, "modules/perks.lua")
        local model = env.newInstance("Model", { Name = "Char" }, env.workspace)
        lp.Character = model
        local ok = Ctx.Perks.apply(true)
        H.eq(ok, false, "apply returns false without Characters class")
    end,

    --[[ apply(true) works without hookfunction/StatsClass available ]]
    function()
        local env, lp, fx, Ctx = makeCtx()
        local _, obj = fx.addChar("local")
        local ok = Ctx.Perks.apply(true)
        H.truthy(ok, "apply true works")
        H.truthy(has(obj.ActivePerks, "Athletic Gear"), "injection works")
    end,
}

H.runTests("perks", tests)
