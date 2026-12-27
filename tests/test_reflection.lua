-- Behavioral tests for core/reflection.lua.

local H = require("./harness")
local S = require("./support")

local function freshReflection(configure)
    local env = H.newEnv()
    env:installGlobals()
    if configure then configure(env) end
    local Ctx = { _env = env, _loaded = {} }
    local mod = S.loadSource(env, "core/reflection.lua")
    mod(Ctx)
    H.truthy(type(Ctx.Reflection) == "table", "Reflection table exposed")
    return Ctx.Reflection, env
end

local tests = {
    function()
        for _, order in ipairs({ "name_value", "value_name" }) do
            local R = freshReflection(function(env) env:installUpvalueOrder(order) end)
            local fn = function() end
            local target = function() return 7 end
            R = freshReflection(function(env)
                env:installUpvalueOrder(order)
                env:setUpvalues(fn, {
                    env:uv(target, "targetFn"),
                    env:uv(42, "count"),
                    env:uv("hello", "label"),
                })
            end)
            local v1, n1 = R.readUpvalue(fn, 1)
            H.eq(v1, target, order .. " fn value")
            H.eq(n1, "targetFn", order .. " fn name")
            local v2, n2 = R.readUpvalue(fn, 2)
            H.eq(v2, 42, order .. " number value")
            H.eq(n2, "count", order .. " number name")
            local v3, n3 = R.readUpvalue(fn, 3)
            H.eq(v3, "hello", order .. " string value")
            H.eq(n3, "label", order .. " string name")
        end
    end,

    function()
        for _, order in ipairs({ "name_value", "value_name" }) do
            local fn = function() end
            local R = freshReflection(function(env)
                env:installUpvalueOrder(order)
                env:setUpvalues(fn, {
                    env:uv(nil, "missingName"),
                    env:uv(false, "flagName"),
                })
            end)
            local value, name = R.readUpvalue(fn, 1)
            H.eq(value, nil, order .. " nil value")
            H.eq(name, "missingName", order .. " nil name")
            local value2, name2 = R.readUpvalue(fn, 2)
            H.eq(value2, false, order .. " false value")
            H.eq(name2, "flagName", order .. " false name")
        end
    end,

    function()
        for _, order in ipairs({ "name_value", "value_name" }) do
            local fn = function() end
            local R = freshReflection(function(env)
                env:installUpvalueOrder(order)
                env:setUpvalues(fn, {
                    env:uv("stringValue", "stringName"),
                    env:uv("otherValue", "otherName"),
                })
            end)
            local value, name = R.readUpvalue(fn, 1)
            H.eq(value, "stringValue", order .. " ambiguous strings value")
            H.eq(name, "stringName", order .. " ambiguous strings name")
        end
    end,

    function()
        for _, order in ipairs({ "name_value", "value_name" }) do
            local fn = function() end
            local tableValue = { marker = true }
            local R = freshReflection(function(env)
                env:installUpvalueOrder(order)
                env:setUpvalues(fn, {
                    env:uv(tableValue),
                    env:uv("strippedString"),
                    env:uv(123),
                })
            end)
            local v1, n1 = R.readUpvalue(fn, 1)
            H.eq(v1, tableValue, order .. " stripped table value")
            H.eq(n1, nil, order .. " stripped table name")
            local v2, n2 = R.readUpvalue(fn, 2)
            H.eq(v2, "strippedString", order .. " stripped string value")
            H.eq(n2, nil, order .. " stripped string name")
            local v3, n3 = R.readUpvalue(fn, 3)
            H.eq(v3, 123, order .. " stripped number value")
            H.eq(n3, nil, order .. " stripped number name")
        end
    end,

    function()
        local fn = function() end
        local env = H.newEnv()
        local R = freshReflection(function(e)
            e:installUpvalueOrder("value_name")
            e:setUpvalues(fn, {
                e:uv(nil),
                e:uv(11, "slotTwo"),
            })
        end)
        local v, n = R.readUpvalue(fn, 1)
        H.eq(v, nil, "stripped nil value")
        H.eq(n, nil, "stripped nil name")
        local v2, n2 = R.readUpvalue(fn, 2)
        H.eq(v2, 11, "subsequent value")
        H.eq(n2, "slotTwo", "subsequent name")
    end,

    function()
        local fn = function() end
        local R, env = freshReflection(function(e)
            e:setUpvalues(fn, { e:uv(1, "counter") })
        end)
        H.truthy(R.setUpvalue(fn, 1, 99), "setUpvalue returns true")
        H.eq(env:getUpvalueValue(fn, 1), 99, "setUpvalue writes through")
        H.eq(env:getUpvalueEntry(fn, 1).name, "counter", "name preserved")
    end,

    function()
        local fn = function() end
        local env = H.newEnv()
        local R = freshReflection(function(e)
            e:installGlobals()
            e.globals.setupvalue = function() error("locked upvalue") end
        end)
        env:setUpvalues(fn, { env:uv(5, "locked") })
        H.eq(R.setUpvalue(fn, 1, 8), false, "setUpvalue failure returns false")
        H.eq(env:getUpvalueValue(fn, 1), 5, "failed write leaves value")
    end,

    function()
        local fn = function() end
        local R, env = freshReflection(function(e)
            e:setFunctionName(fn, "firearmRecoilProcess")
        end)
        H.eq(R.functionName(fn), "firearmRecoilProcess", "debug.info name")
        H.eq(R.functionName(function() end), nil, "unnamed function is nil")
        H.eq(R.functionName("not a function"), nil, "non-function name nil")
    end,

    function()
        local fn = function() end
        local R = freshReflection(function(e)
            e:installGlobals()
            e.globals.debug = {}
            e.globals.getinfo = function(target, what)
                if target ~= fn then return nil end
                if what == "n" then return "getInfoString" end
                return { name = "getInfoTable" }
            end
        end)
        H.eq(R.functionName(fn), "getInfoTable", "executor getinfo table name")
        local R2 = freshReflection(function(e)
            e:installGlobals()
            e.globals.debug = {}
            e.globals.getinfo = function(target, what)
                if what == "n" then return "getInfoShort" end
                return nil
            end
        end)
        H.eq(R2.functionName(fn), "getInfoShort", "executor getinfo short string")
        local R3 = freshReflection(function(e)
            e:installGlobals()
            e.globals.getinfo = nil
            e.globals.debug = {
                getinfo = function(target) return "debugGetInfo" end,
            }
        end)
        H.eq(R3.functionName(fn), "debugGetInfo", "debug.getinfo fallback")
    end,

    function()
        local fn = function() end
        local R = freshReflection(function(e)
            e:setConstants(fn, { "SpreadVector", "FireImpulse", 42, "Kick" })
        end)
        local constants = R.getConstants(fn)
        H.eq(#constants, 4, "constants count")
        local text = R.constantText(fn)
        H.eq(text, "spreadvector\0fireimpulse\0kick", "constantText lowercased strings")
        H.eq(R.getConstants(nil), nil, "non-function constants nil")
        H.eq(R.constantText(nil), "", "non-function constantText empty")
    end,

    function()
        local fn = function() end
        local R = freshReflection(function(e)
            e:setConstants(fn, { "Alpha", "Beta" })
            e.globals.getconstants = nil
        end)
        local constants = R.getConstants(fn)
        H.eq(#constants, 2, "debug.getconstants fallback")
        local R2 = freshReflection(function(e)
            e:setConstants(fn, { "Gamma", "Delta" })
            e.globals.getconstants = nil
            e.globals.debug = {
                getconstant = function(target, i)
                    local list = { "Gamma", "Delta" }
                    return list[i]
                end,
            }
        end)
        local constants2 = R2.getConstants(fn)
        H.eq(#constants2, 2, "debug.getconstant loop fallback")
        H.eq(constants2[1], "Gamma", "debug.getconstant first")
    end,

    function()
        for _, order in ipairs({ "name_value", "value_name" }) do
            local fn = function() end
            local spreadFn = function() end
            local impulseFn = function() end
            local fallbackFn = function() end
            local R, env = freshReflection(function(e)
                e:installUpvalueOrder(order)
                e:setFunctionName(spreadFn, "getSpreadVector")
                e:setUpvalues(fn, {
                    e:uv(1, "constant"),
                    e:uv(spreadFn, "spreadUpval"),
                    e:uv(impulseFn, "getFireImpulse"),
                    e:uv(fallbackFn),
                })
            end)
            local idx, found, name = R.findUpvalue(fn, { "spreadvector" }, nil, 10)
            H.eq(idx, 2, order .. " spread index")
            H.eq(found, spreadFn, order .. " spread function")
            H.eq(name, "getSpreadVector", order .. " spread name")

            local idx2, _, name2 = R.findUpvalue(fn, { "fireimpulse" }, nil, 10)
            H.eq(idx2, 3, order .. " impulse index")
            H.eq(name2, "getFireImpulse", order .. " impulse upvalue name")

            local idx3 = R.findUpvalue(fn, { "absent" }, 4, 10)
            H.eq(idx3, 4, order .. " fallback index")
            H.eq(R.findUpvalue(fn, { "absent" }, nil, 10), nil, order .. " no match")
            H.eq(R.findUpvalue(fn, { "spreadvector" }, nil, 1), nil, order .. " limit respected")
        end
    end,

    function()
        local fn = function() end
        local fallbackFn = function() end
        local R, env = freshReflection(function(e)
            e:installUpvalueOrder("value_name")
            e:setUpvalues(fn, {
                e:uv(1),
                e:uv(2),
                e:uv(fallbackFn),
            })
        end)
        local idx, found, name = R.findUpvalue(fn, { "missing" }, 3, 10)
        H.eq(idx, 3, "stripped-name fallback index")
        H.eq(found, fallbackFn, "stripped-name fallback function")
        H.eq(name, nil, "stripped-name fallback name nil")
        local idx2 = R.findUpvalue(fn, { "missing" }, 1, 10)
        H.eq(idx2, nil, "fallback to non-function returns nil")
    end,

    function()
        local fn = function() end
        local R = freshReflection(function(e)
            e:installGlobals()
            e.globals.getupvalue = nil
            e.globals.setupvalue = nil
            e:setUpvalues(fn, { e:uv("debugValue", "debugName") })
        end)
        local value, name = R.readUpvalue(fn, 1)
        H.eq(value, "debugValue", "debug.getupvalue fallback value")
        H.eq(name, "debugName", "debug.getupvalue fallback name")
        H.truthy(R.setUpvalue(fn, 1, "changed"), "debug.setupvalue fallback")
    end,
}

H.runTests("reflection", tests)
