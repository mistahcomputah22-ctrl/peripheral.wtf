--!optimize 2
--!nocheck

-- Shared function introspection helpers. Executors disagree on whether debug
-- returns (name, value) or (value, name), and some strip names entirely, so
-- every consumer goes through this normalisation layer.

return function(Ctx)
    local executorGetUpvalue   = type(getupvalue) == "function" and getupvalue or nil
    local executorSetUpvalue   = type(setupvalue) == "function" and setupvalue or nil
    local debugGetUpvalue      = debug and debug.getupvalue
    local debugSetUpvalue      = debug and debug.setupvalue
    local executorGetInfo      = type(getinfo) == "function" and getinfo or nil
    local debugGetInfo         = debug and debug.getinfo
    local debugInfo            = debug and debug.info
    local executorGetConstants = type(getconstants) == "function" and getconstants or nil
    local debugGetConstants    = debug and debug.getconstants
    local debugGetConstant     = debug and debug.getconstant
    local debugGetUpvalueName  = debug and debug.getupvaluename

    local getUpvalue = type(executorGetUpvalue) == "function" and executorGetUpvalue
        or (type(debugGetUpvalue) == "function" and debugGetUpvalue or nil)
    local setUpvalueFn = type(executorSetUpvalue) == "function" and executorSetUpvalue
        or (type(debugSetUpvalue) == "function" and debugSetUpvalue or nil)

    local Reflection = {}

    -- Always returns (value, name). Works with standard Lua (name, value),
    -- executor (value, name), and stripped variants that omit the name.
    local upvalueOrder = nil -- "name_value" or "value_name" once observed

    local function lookupUpvalueName(fn, index)
        if type(debugGetUpvalueName) ~= "function" then return nil end
        local ok, name = pcall(debugGetUpvalueName, fn, index)
        if ok and type(name) == "string" and name ~= "" then return name end
        return nil
    end

    function Reflection.readUpvalue(fn, index)
        if type(getUpvalue) ~= "function" then return nil, nil end
        local ok, a, b = pcall(getUpvalue, fn, index)
        if not ok or (a == nil and b == nil) then return nil, nil end

        -- One unambiguous non-string value pins the executor's return order.
        if a ~= nil and type(a) ~= "string" and type(b) == "string" then
            upvalueOrder = "value_name"
            return a, b
        end
        if type(a) == "string" and b ~= nil and type(b) ~= "string" then
            upvalueOrder = "name_value"
            return b, a
        end

        local reported = lookupUpvalueName(fn, index)

        if type(a) == "string" and type(b) == "string" then
            if reported == b and reported ~= a then
                upvalueOrder = "value_name"
                return a, b
            end
            if reported ~= a and upvalueOrder == "value_name" then
                return a, b
            end
            upvalueOrder = "name_value"
            return b, a
        end

        if a == nil then
            -- (nil, value) from a stripped name_value executor, unless the
            -- second slot is the reported name of a nil-valued upvalue.
            if reported ~= nil and reported == b then
                upvalueOrder = "value_name"
                return nil, b
            end
            if type(b) ~= "string" then upvalueOrder = "name_value" end
            return b, nil
        end

        if b == nil then
            if type(a) ~= "string" then
                upvalueOrder = "value_name"
                return a, nil
            end
            if reported == a then
                upvalueOrder = "name_value"
                return nil, a
            end
            if reported == nil then
                if upvalueOrder == "name_value" then return nil, a end
                upvalueOrder = "value_name"
                return a, nil
            end
            if upvalueOrder == "value_name" then return a, nil end
            upvalueOrder = "name_value"
            return nil, a
        end

        -- Both slots non-nil, neither is a non-string value mixed with a name.
        if upvalueOrder == "value_name" then return a, b end
        upvalueOrder = "name_value"
        return b, a
    end

    function Reflection.setUpvalue(fn, index, value)
        if type(setUpvalueFn) ~= "function" then return false end
        local ok = pcall(setUpvalueFn, fn, index, value)
        return ok
    end

    function Reflection.functionName(fn)
        if type(fn) ~= "function" then return nil end

        if type(debugInfo) == "function" then
            local ok, name = pcall(debugInfo, fn, "n")
            if ok and type(name) == "string" and name ~= "" then return name end
        end

        if type(executorGetInfo) == "function" then
            local ok, info = pcall(executorGetInfo, fn)
            if ok then
                if type(info) == "table" and type(info.name) == "string"
                    and info.name ~= "" then
                    return info.name
                elseif type(info) == "string" and info ~= "" then
                    return info
                end
            end
            local ok2, info2 = pcall(executorGetInfo, fn, "n")
            if ok2 then
                if type(info2) == "string" and info2 ~= "" then return info2 end
                if type(info2) == "table" and type(info2.name) == "string"
                    and info2.name ~= "" then
                    return info2.name
                end
            end
        end

        if type(debugGetInfo) == "function" then
            local ok, info = pcall(debugGetInfo, fn)
            if ok then
                if type(info) == "table" and type(info.name) == "string"
                    and info.name ~= "" then
                    return info.name
                elseif type(info) == "string" and info ~= "" then
                    return info
                end
            end
            local ok2, info2 = pcall(debugGetInfo, fn, "n")
            if ok2 then
                if type(info2) == "string" and info2 ~= "" then return info2 end
                if type(info2) == "table" and type(info2.name) == "string"
                    and info2.name ~= "" then
                    return info2.name
                end
            end
        end

        return nil
    end

    function Reflection.getConstants(fn)
        if type(fn) ~= "function" then return nil end

        if type(executorGetConstants) == "function" then
            local ok, constants = pcall(executorGetConstants, fn)
            if ok and type(constants) == "table" then return constants end
        end
        if type(debugGetConstants) == "function" then
            local ok, constants = pcall(debugGetConstants, fn)
            if ok and type(constants) == "table" then return constants end
        end
        if type(debugGetConstant) == "function" then
            local constants = {}
            for i = 1, 512 do
                local ok, value = pcall(debugGetConstant, fn, i)
                if not ok or value == nil then break end
                constants[#constants + 1] = value
            end
            if #constants > 0 then return constants end
        end
        return nil
    end

    function Reflection.constantText(fn)
        local constants = Reflection.getConstants(fn)
        if type(constants) ~= "table" then return "" end
        local parts = {}
        for _, value in ipairs(constants) do
            if type(value) == "string" then
                parts[#parts + 1] = value:lower()
            end
        end
        return table.concat(parts, "\0")
    end

    -- Finds the first function upvalue whose own name, executor metadata or
    -- stored upvalue name contains one of the lowercase patterns. The fallback
    -- slot is only used when the helper exists as a function but names are
    -- stripped.
    function Reflection.findUpvalue(fn, patterns, fallbackIndex, limit)
        if type(fn) ~= "function" or type(patterns) ~= "table" then return nil end
        limit = tonumber(limit) or 64
        local fallbackValue, fallbackName

        for i = 1, limit do
            local value, upName = Reflection.readUpvalue(fn, i)
            if value == nil and upName == nil then break end

            if i == fallbackIndex then
                fallbackValue, fallbackName = value, upName
            end

            if type(value) == "function" then
                local meta      = Reflection.functionName(value)
                local metaLower = type(meta) == "string" and meta:lower() or ""
                local upLower   = type(upName) == "string" and upName:lower() or ""
                for _, pattern in ipairs(patterns) do
                    local needle = type(pattern) == "string" and pattern:lower() or ""
                    if needle ~= ""
                        and (metaLower:find(needle, 1, true)
                            or upLower:find(needle, 1, true)) then
                        return i, value, meta or upName
                    end
                end
            end
        end

        if type(fallbackValue) == "function" then
            return fallbackIndex, fallbackValue, fallbackName
        end
        return nil, nil, nil
    end

    Ctx.Reflection = Reflection
end
