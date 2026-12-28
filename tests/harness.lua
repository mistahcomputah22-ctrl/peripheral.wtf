-- Shared mock Roblox/executor environment for the test suite.
-- Runs under standalone Luau; nothing here is shipped by loader.lua.

local H = {}
H.origPrint = print

local function clamp(v, a, b)
    if v < a then return a end
    if v > b then return b end
    return v
end

local function add(a, b) return a + b end
local function sub(a, b) return a - b end

local function makeVectors(env)
    local V2MT = {}
    local V3MT = {}

    local function v2(x, y)
        return setmetatable({ X = x or 0, Y = y or 0 }, V2MT)
    end
    V2MT.__type = "Vector2"
    V2MT.__index = function(v, k)
        if k == "Magnitude" then
            return math.sqrt(v.X * v.X + v.Y * v.Y)
        elseif k == "Unit" then
            local m = math.sqrt(v.X * v.X + v.Y * v.Y)
            if m == 0 then return v2(0, 0) end
            return v2(v.X / m, v.Y / m)
        end
        return nil
    end
    V2MT.__add = function(a, b) return v2(a.X + b.X, a.Y + b.Y) end
    V2MT.__sub = function(a, b) return v2(a.X - b.X, a.Y - b.Y) end
    V2MT.__mul = function(a, b)
        if type(a) == "number" then return v2(a * b.X, a * b.Y) end
        if type(b) == "number" then return v2(a.X * b, a.Y * b) end
        return v2(a.X * b.X, a.Y * b.Y)
    end
    V2MT.__div = function(a, b)
        if type(b) == "number" then return v2(a.X / b, a.Y / b) end
        return v2(a.X / b.X, a.Y / b.Y)
    end
    V2MT.__unm = function(a) return v2(-a.X, -a.Y) end
    V2MT.__eq = function(a, b) return a.X == b.X and a.Y == b.Y end
    V2MT.__tostring = function(a) return string.format("Vector2(%g, %g)", a.X, a.Y) end

    local Vector2 = setmetatable({}, { __call = function(_, x, y) return v2(x or 0, y or 0) end })
    function Vector2.new(x, y) return v2(x or 0, y or 0) end
    Vector2.zero = v2(0, 0)

    local function v3(x, y, z)
        return setmetatable({ X = x or 0, Y = y or 0, Z = z or 0 }, V3MT)
    end
    V3MT.__type = "Vector3"
    V3MT.__index = function(v, k)
        if k == "Magnitude" then
            return math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
        elseif k == "Unit" then
            local m = math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
            if m == 0 then return v3(0, 0, 0) end
            return v3(v.X / m, v.Y / m, v.Z / m)
        end
        -- A function __index replaces the metatable-field lookup entirely,
        -- so fall back to V3MT itself to keep Dot/Cross/Lerp/Abs callable.
        return V3MT[k]
    end
    function V3MT.Dot(v, other) return v.X * other.X + v.Y * other.Y + v.Z * other.Z end
    function V3MT.Cross(v, other)
        return v3(
            v.Y * other.Z - v.Z * other.Y,
            v.Z * other.X - v.X * other.Z,
            v.X * other.Y - v.Y * other.X
        )
    end
    function V3MT.Lerp(v, other, t)
        return v3(
            v.X + (other.X - v.X) * t,
            v.Y + (other.Y - v.Y) * t,
            v.Z + (other.Z - v.Z) * t
        )
    end
    function V3MT.Abs(v) return v3(math.abs(v.X), math.abs(v.Y), math.abs(v.Z)) end
    V3MT.__add = function(a, b) return v3(a.X + b.X, a.Y + b.Y, a.Z + b.Z) end
    V3MT.__sub = function(a, b) return v3(a.X - b.X, a.Y - b.Y, a.Z - b.Z) end
    V3MT.__mul = function(a, b)
        if type(a) == "number" then return v3(a * b.X, a * b.Y, a * b.Z) end
        if type(b) == "number" then return v3(a.X * b, a.Y * b, a.Z * b) end
        return v3(a.X * b.X, a.Y * b.Y, a.Z * b.Z)
    end
    V3MT.__div = function(a, b)
        if type(b) == "number" then return v3(a.X / b, a.Y / b, a.Z / b) end
        return v3(a.X / b.X, a.Y / b.Y, a.Z / b.Z)
    end
    V3MT.__unm = function(a) return v3(-a.X, -a.Y, -a.Z) end
    V3MT.__eq = function(a, b) return a.X == b.X and a.Y == b.Y and a.Z == b.Z end
    V3MT.__tostring = function(a) return string.format("Vector3(%g, %g, %g)", a.X, a.Y, a.Z) end

    local Vector3 = setmetatable({}, { __call = function(_, x, y, z) return v3(x or 0, y or 0, z or 0) end })
    function Vector3.new(x, y, z) return v3(x or 0, y or 0, z or 0) end
    Vector3.zero = v3(0, 0, 0)
    Vector3.one = v3(1, 1, 1)

    -- Minimal CFrame with consistent look/right/up vectors and ToOrientation.
    local CFMT = {}
    CFMT.__type = "CFrame"
    local function orientComponents(yaw, pitch)
        local cp, sp = math.cos(pitch), math.sin(pitch)
        local cy, sy = math.cos(yaw), math.sin(yaw)
        return {
            look  = v3(-sy * cp, sp, -cy * cp),
            right = v3(cy, 0, -sy),
            up    = v3(sy * sp, cp, cy * sp),
        }
    end
    local function cframeAt(pos, yaw, pitch)
        local o = orientComponents(yaw or 0, pitch or 0)
        return setmetatable({
            Position = pos or v3(0, 0, 0),
            LookVector = o.look,
            RightVector = o.right,
            UpVector = o.up,
            _yaw = yaw or 0,
            _pitch = pitch or 0,
        }, CFMT)
    end
    CFMT.__index = function(cf, k)
        if k == "X" then return cf.Position.X
        elseif k == "Y" then return cf.Position.Y
        elseif k == "Z" then return cf.Position.Z end
        return nil
    end
    function CFMT:ToOrientation()
        return self._pitch or 0, self._yaw or 0, 0
    end
    function CFMT:PointToWorldSpace(v) return self.Position + v end
    CFMT.__tostring = function(cf) return "CFrame(" .. tostring(cf.Position) .. ")" end

    local CFrame = {}
    function CFrame.new(a, b, c)
        if typeof(a) == "Vector3" then
            if typeof(b) == "Vector3" then return CFrame.lookAt(a, b) end
            return cframeAt(a, 0, 0)
        end
        local pos = v3(a or 0, b or 0, c or 0)
        return cframeAt(pos, 0, 0)
    end
    function CFrame.lookAt(origin, target)
        local d = target - origin
        if d.Magnitude < 1e-9 then return cframeAt(origin, 0, 0) end
        local unit = d.Unit
        local yaw = math.atan2(-unit.X, -unit.Z)
        local pitch = math.asin(clamp(unit.Y, -1, 1))
        return cframeAt(origin, yaw, pitch)
    end
    function CFrame.Angles(rx, ry, rz)
        return cframeAt(v3(0, 0, 0), ry or 0, rx or 0)
    end
    function CFrame.fromEulerAnglesYXZ(rx, ry, rz)
        return cframeAt(v3(0, 0, 0), ry or 0, rx or 0)
    end
    function CFrame.fromOrientation(rx, ry, rz)
        return cframeAt(v3(0, 0, 0), ry or 0, rx or 0)
    end

    env.Vector2 = Vector2
    env.Vector3 = Vector3
    env.CFrame = CFrame
    return Vector2, Vector3, CFrame, cframeAt
end

local function makeUIData()
    local UDimMT = { __type = "UDim" }
    local function newUDim(scale, offset)
        return setmetatable({ Scale = scale or 0, Offset = offset or 0 }, UDimMT)
    end
    local UDim = {}
    function UDim.new(scale, offset) return newUDim(scale, offset) end

    local UDim2MT = { __type = "UDim2" }
    local function newUDim2(xs, xo, ys, yo)
        return setmetatable({
            X = newUDim(xs, xo),
            Y = newUDim(ys, yo),
        }, UDim2MT)
    end
    local UDim2 = {}
    function UDim2.new(xs, xo, ys, yo) return newUDim2(xs, xo, ys, yo) end
    function UDim2.fromOffset(x, y) return newUDim2(0, x, 0, y) end
    function UDim2.fromScale(x, y) return newUDim2(x, 0, y, 0) end

    local RectMT = { __type = "Rect" }
    local function newRect(minX, minY, maxX, maxY)
        return setmetatable({
            Min = Vector2.new(minX, minY),
            Max = Vector2.new(maxX, maxY),
        }, RectMT)
    end
    local Rect = {}
    function Rect.new(minX, minY, maxX, maxY)
        return newRect(minX, minY, maxX, maxY)
    end

    return UDim, UDim2, Rect
end

local function makeColor3()
    local CMT = {}
    CMT.__type = "Color3"
    CMT.__index = function(c, k)
        if k == "Lerp" then
            return function(self, other, t)
                return makeColor(
                    self.R + (other.R - self.R) * t,
                    self.G + (other.G - self.G) * t,
                    self.B + (other.B - self.B) * t
                )
            end
        end
        return nil
    end
    function CMT.__eq(a, b)
        return a.R == b.R and a.G == b.G and a.B == b.B
    end
    CMT.__tostring = function(c)
        return string.format("Color3(%g, %g, %g)", c.R, c.G, c.B)
    end
    function makeColor(r, g, b)
        return setmetatable({
            R = r, G = g, B = b,
            r = r, g = g, b = b,
        }, CMT)
    end
    local Color3 = {}
    function Color3.new(r, g, b) return makeColor(r or 0, g or 0, b or 0) end
    function Color3.fromRGB(r, g, b)
        return makeColor((r or 0) / 255, (g or 0) / 255, (b or 0) / 255)
    end
    function Color3.fromHSV(h, s, v)
        return makeColor(v or 1, s or 1, h or 0)
    end
    return Color3
end

local function makeEnum()
    local enumCache = {}
    local enumTypeCache = {}
    local function makeEnumItem(enumType, name)
        local key = enumType .. "." .. name
        local item = enumCache[key]
        if not item then
            item = setmetatable({
                Name = name,
                EnumType = enumType,
                Value = #enumTypeCache + 1,
            }, {
                __tostring = function(self) return "Enum." .. enumType .. "." .. name end,
            })
            enumCache[key] = item
            enumTypeCache[enumType] = enumTypeCache[enumType] or {}
            enumTypeCache[enumType][name] = item
        end
        return item
    end
    local Enum = setmetatable({}, {
        __index = function(_, enumType)
            return setmetatable({}, {
                __index = function(_, name)
                    return makeEnumItem(enumType, name)
                end,
            })
        end,
    })
    return Enum
end

local CLASS_PARENTS = {
    Part = "BasePart", MeshPart = "BasePart", UnionOperation = "BasePart",
    WedgePart = "BasePart", CornerWedgePart = "BasePart", TrussPart = "BasePart",
    BasePart = "Instance",
    Model = "PVInstance", PVInstance = "Instance",
    Folder = "Instance", Configuration = "Instance",
    ModuleScript = "LuaSourceContainer", Script = "LuaSourceContainer",
    LocalScript = "LuaSourceContainer", LuaSourceContainer = "Instance",
    Player = "Instance", Camera = "Instance", Terrain = "Instance",
    Atmosphere = "Instance", Sky = "Instance", Clouds = "Instance",
    Sound = "Instance", Highlight = "Instance",
    ParticleEmitter = "Instance", Beam = "Instance", Attachment = "Instance",
    TextLabel = "Instance", TextButton = "Instance", TextBox = "Instance",
    StringValue = "Instance", IntValue = "Instance", NumberValue = "Instance",
    ScreenGui = "Instance", Frame = "Instance", ScrollingFrame = "Instance",
    ImageLabel = "Instance", ImageButton = "Instance", UIStroke = "Instance",
    UIGradient = "Instance", UICorner = "Instance", UIListLayout = "Instance",
    Humanoid = "Instance",
}

local function classIsA(class, target)
    if target == "Instance" then return true end
    local current = class
    while current do
        if current == target then return true end
        current = CLASS_PARENTS[current]
    end
    return false
end

function H.newEnv()
    local env = {}
    env.genv = {}
    env.warnings = {}
    env.prints = {}
    env.threadErrors = {}

    local origRequire = require
    local function mockRequire(mod)
        if type(mod) == "table" and rawget(mod, "__mockReturnSet") then
            return rawget(mod, "__mockReturn")
        end
        return origRequire(mod)
    end
    env.origRequire = origRequire
    env.mockRequire = mockRequire

    local function newFixture()
        env.warnings = {}
        env.prints = {}
        env.mouseMoves = {}
        env.mouseSensitivity = 1
        env.mouseLocation = nil
        env.keys = {}
        env.renderBindings = {}
        env.renderBindingOrder = {}
        env.renderPropertyWrites = 0
        env.drawings = {}
        env.drawCounter = 0
        env.upvalues = setmetatable({}, { __mode = "k" })
        env.functionNames = setmetatable({}, { __mode = "k" })
        env.constantsByFn = setmetatable({}, { __mode = "k" })
        env.upvalueOrder = "name_value"
        env.debugInfoOverride = nil
        env.getInfoOverride = nil
        env.warnLog = {}
        env.printLog = {}
    end
    newFixture()

    -- Scheduler / virtual clock -------------------------------------------------
    local Scheduler = {}
    Scheduler.__index = Scheduler
    function Scheduler.new()
        return setmetatable({ now = 1000, pending = {} }, Scheduler)
    end
    local scheduler = Scheduler.new()
    env.scheduler = scheduler

    local function resumeEntry(entry, ...)
        if entry.dead then return end
        entry.started = true
        local ok, y = coroutine.resume(entry.co, ...)
        if not ok then
            entry.dead = true
            error(y, 0)
        end
        if coroutine.status(entry.co) == "dead" then
            entry.dead = true
            return
        end
        local delay = 0
        if type(y) == "number" then delay = y elseif type(y) == "table" then delay = tonumber(y.time) or 0 end
        if delay <= 0 then delay = 1 / 60 end
        entry.wake = scheduler.now + delay
    end

    function Scheduler:spawn(fn, ...)
        local entry = {
            co = coroutine.create(fn),
            wake = self.now,
            started = false,
            dead = false,
        }
        table.insert(self.pending, entry)
        resumeEntry(entry, ...)
        return entry
    end

    function Scheduler:schedule(delay, fn, ...)
        local entry = {
            co = coroutine.create(fn),
            wake = self.now + math.max(delay or 0, 0),
            args = table.pack(...),
            started = false,
            dead = false,
        }
        table.insert(self.pending, entry)
        return entry
    end

    function Scheduler:advance(dt)
        local target = self.now + (dt or 0)
        while true do
            local bestIndex, bestWake
            for i, entry in ipairs(self.pending) do
                if not entry.dead and entry.wake <= target then
                    if not bestWake or entry.wake < bestWake then
                        bestIndex, bestWake = i, entry.wake
                    end
                end
            end
            if not bestIndex then break end
            local entry = self.pending[bestIndex]
            self.now = bestWake
            if entry.started then
                resumeEntry(entry)
            else
                resumeEntry(entry, table.unpack(entry.args, 1, entry.args.n))
            end
            local alive = {}
            for _, e in ipairs(self.pending) do
                if not e.dead then alive[#alive + 1] = e end
            end
            self.pending = alive
        end
        self.now = target
    end

    local taskObj = {}
    function taskObj.spawn(fn, ...)
        local entry = scheduler:spawn(fn, ...)
        return entry.co
    end
    function taskObj.wait(seconds)
        if not coroutine.isyieldable() then return 0 end
        local delay = tonumber(seconds)
        if delay == nil then delay = 1 / 60 end
        return coroutine.yield(delay)
    end
    function taskObj.delay(seconds, fn, ...)
        local entry = scheduler:schedule(tonumber(seconds) or 0, fn, ...)
        return entry.co
    end
    function taskObj.defer(fn, ...)
        local entry = scheduler:schedule(0, fn, ...)
        return entry.co
    end
    taskObj.cancel = function() end

    env.task = taskObj
    env.tick = function() return scheduler.now end
    env.advance = function(a, b)
        -- Accept both env.advance(dt) and env:advance(dt).
        local dt = b
        if dt == nil then dt = a end
        if type(dt) ~= "number" then dt = 0 end
        scheduler:advance(dt)
    end

    function env:run(fn, ...)
        return scheduler:spawn(fn, ...)
    end

    -- Signals ------------------------------------------------------------------
    local function newSignal(name)
        local conns = {}
        local signal = { name = name, _conns = conns }
        function signal:Connect(fn)
            assert(type(fn) == "function", "Connect expects function")
            local conn = {
                Connected = true,
                _fn = fn,
                _signal = self,
            }
            function conn:Disconnect()
                if not self.Connected then return end
                self.Connected = false
                for i, c in ipairs(conns) do
                    if c == self then table.remove(conns, i); break end
                end
            end
            table.insert(conns, conn)
            return conn
        end
        signal.connect = signal.Connect
        function signal:Once(fn)
            local conn
            conn = self:Connect(function(...)
                conn:Disconnect()
                return fn(...)
            end)
            return conn
        end
        function signal:Fire(...)
            local snapshot = {}
            for _, c in ipairs(conns) do
                if c.Connected then snapshot[#snapshot + 1] = c end
            end
            for _, c in ipairs(snapshot) do
                if c.Connected then
                    scheduler:spawn(c._fn, ...)
                end
            end
        end
        function signal:Wait()
            error("Signal:Wait not implemented in tests")
        end
        function signal:ConnectionCount()
            local n = 0
            for _, c in ipairs(conns) do
                if c.Connected then n += 1 end
            end
            return n
        end
        function signal:DisconnectAll()
            for _, c in ipairs(conns) do c.Connected = false end
            table.clear(conns)
        end
        return signal
    end
    env.newSignal = newSignal

    -- Types, vectors, colors -----------------------------------------------
    function env:uv(value, name)
        return { __uvEntry = true, value = value, name = name }
    end

    function env:setUpvalues(fn, list)
        local entries = {}
        for i = 1, #list do
            local item = list[i]
            if type(item) == "table" and rawget(item, "__uvEntry") then
                entries[i] = { value = item.value, name = item.name }
            else
                entries[i] = { value = item, name = nil }
            end
        end
        env.upvalues[fn] = entries
    end

    function env:setUpvalueEntry(fn, index, value, name)
        local list = env.upvalues[fn]
        if not list then list = {}; env.upvalues[fn] = list end
        list[index] = { value = value, name = name }
    end

    function env:getUpvalueEntry(fn, index)
        local list = env.upvalues[fn]
        return list and list[index] or nil
    end

    function env:getUpvalueValue(fn, index)
        local e = env:getUpvalueEntry(fn, index)
        return e and e.value or nil
    end

    function env:setFunctionName(fn, name)
        env.functionNames[fn] = name
    end

    function env:setConstants(fn, list)
        env.constantsByFn[fn] = list
    end

    function env:setGlobals(tbl)
        for k, v in pairs(tbl) do env[k] = v end
    end

    function env:installUpvalueOrder(order)
        env.upvalueOrder = order
    end

    env.getupvalue = function(fn, index)
        local entry = env:getUpvalueEntry(fn, index)
        if not entry then return nil, nil end
        if env.upvalueOrder == "value_name" then
            return entry.value, entry.name
        end
        return entry.name, entry.value
    end

    env.setupvalue = function(fn, index, value)
        local list = env.upvalues[fn]
        if not list or not list[index] then return nil end
        list[index].value = value
        return list[index].name
    end

    env.getconstants = function(fn)
        local constants = env.constantsByFn[fn]
        if constants ~= nil then return constants end
        return nil
    end

    env.getinfo = function(fn, what)
        if env.getInfoOverride then return env.getInfoOverride(fn, what) end
        if env.debugInfoOverride then return env.debugInfoOverride(fn, what) end
        if what == "n" or what == nil then return env.functionNames[fn] or "" end
        return nil
    end

    local mockDebug = {}
    function mockDebug.info(fn, what)
        if env.debugInfoOverride then return env.debugInfoOverride(fn, what) end
        if what == "n" or what == nil then return env.functionNames[fn] or "" end
        return nil
    end
    function mockDebug.getinfo(fn, what)
        if env.getInfoOverride then return env.getInfoOverride(fn, what) end
        return nil
    end
    function mockDebug.getupvalue(fn, i)
        return env.getupvalue(fn, i)
    end
    function mockDebug.setupvalue(fn, i, value)
        return env.setupvalue(fn, i, value)
    end
    function mockDebug.getconstants(fn)
        return env.getconstants(fn)
    end
    function mockDebug.getconstant(fn, i)
        local constants = env.getconstants(fn)
        return constants and constants[i] or nil
    end
    function mockDebug.getupvaluename(fn, i)
        local entry = env:getUpvalueEntry(fn, i)
        return entry and entry.name or nil
    end
    function mockDebug.traceback(...)
        return ""
    end

    env.typeof = function(value)
        if type(value) == "table" then
            local mt = getmetatable(value)
            if type(mt) == "table" and type(rawget(mt, "__type")) == "string" then
                return rawget(mt, "__type")
            end
        end
        return type(value)
    end

    local V2, V3, CFrame, cframeAt = makeVectors(env)
    local UDim, UDim2, Rect = makeUIData()
    local Color3 = makeColor3()
    local Enum = makeEnum()
    env.Color3 = Color3
    env.Enum = Enum
    env.UDim = UDim
    env.UDim2 = UDim2
    env.Rect = Rect

    env.RGB = Color3.fromRGB

    local ColorSequence = {
        new = function(c) return { color = c, __type = "ColorSequence" } end,
    }
    local NumberSequence = {
        new = function(v) return { value = v, __type = "NumberSequence" } end,
    }

    local RaycastParams = {}
    function RaycastParams.new()
        return setmetatable({
            FilterType = Enum.RaycastFilterType.Blacklist,
            FilterDescendantsInstances = {},
        }, { __type = "RaycastParams" })
    end

    -- Instance mock ------------------------------------------------------------
    local InstanceMethods = {}

    local function fireInstanceSignal(inst, name, ...)
        local sig = rawget(inst, name)
        if sig and type(sig.Fire) == "function" then
            sig:Fire(...)
        end
    end
    env.fireInstanceSignal = fireInstanceSignal

    local function propagateDescendantAdded(ancestor, child)
        local node = ancestor
        while node do
            fireInstanceSignal(node, "DescendantAdded", child)
            node = rawget(node, "Parent")
        end
    end

    local function propagateDescendantRemoved(ancestor, child)
        local node = ancestor
        while node do
            fireInstanceSignal(node, "DescendantRemoved", child)
            node = rawget(node, "Parent")
        end
    end

    local function setParent(inst, newParent)
        local oldParent = rawget(inst, "Parent")
        if oldParent == newParent then return end

        if oldParent then
            local siblings = rawget(oldParent, "_children")
            if siblings then
                for i, c in ipairs(siblings) do
                    if c == inst then table.remove(siblings, i); break end
                end
            end
            fireInstanceSignal(oldParent, "ChildRemoved", inst)
            propagateDescendantRemoved(oldParent, inst)
        end

        rawset(inst, "Parent", newParent)

        if newParent then
            local siblings = rawget(newParent, "_children")
            if siblings then
                local found = false
                for _, c in ipairs(siblings) do
                    if c == inst then found = true; break end
                end
                if not found then table.insert(siblings, inst) end
            end
            fireInstanceSignal(newParent, "ChildAdded", inst)
            propagateDescendantAdded(newParent, inst)
        end

        fireInstanceSignal(inst, "AncestryChanged", inst, newParent)
    end

    local function setInstanceProperty(inst, key, value)
        if key == "Parent" then
            setParent(inst, value)
            return
        end
        if key == "CFrame" and typeof(value) == "CFrame" then
            rawset(inst, "CFrame", value)
            rawset(inst, "Position", value.Position)
        elseif key == "Position" and typeof(value) == "Vector3" then
            rawset(inst, "Position", value)
            local existing = rawget(inst, "CFrame")
            if existing and typeof(existing) == "CFrame" then
                local cf = cframeAt(value, existing._yaw or 0, existing._pitch or 0)
                rawset(inst, "CFrame", cf)
            else
                rawset(inst, "CFrame", cframeAt(value, 0, 0))
            end
        else
            rawset(inst, key, value)
        end
        local props = rawget(inst, "_propSignals")
        if props then
            local sig = props[key]
            if sig then sig:Fire() end
        end
        local changed = rawget(inst, "Changed")
        if changed then changed:Fire(key) end
    end

    local InstanceMT = {}
    InstanceMT.__type = "Instance"
    InstanceMT.__index = function(inst, key)
        local value = rawget(inst, key)
        if value ~= nil then return value end
        local method = InstanceMethods[key]
        if method then return method end
        local children = rawget(inst, "_children")
        if children then
            for _, child in ipairs(children) do
                if rawget(child, "Name") == key then return child end
            end
        end
        return nil
    end
    InstanceMT.__newindex = function(inst, key, value)
        setInstanceProperty(inst, key, value)
    end

    local function newInstance(class, props, parent)
        local inst = {}
        rawset(inst, "_class", class)
        rawset(inst, "_children", {})
        rawset(inst, "_propSignals", {})
        rawset(inst, "_env", env)
        rawset(inst, "Name", class)
        rawset(inst, "Parent", nil)

        -- Event signals common to instances.
        rawset(inst, "ChildAdded", newSignal("ChildAdded"))
        rawset(inst, "ChildRemoved", newSignal("ChildRemoved"))
        rawset(inst, "DescendantAdded", newSignal("DescendantAdded"))
        rawset(inst, "DescendantRemoved", newSignal("DescendantRemoved"))
        rawset(inst, "AncestryChanged", newSignal("AncestryChanged"))
        rawset(inst, "Changed", newSignal("Changed"))
        rawset(inst, "Destroying", newSignal("Destroying"))

        if classIsA(class, "BasePart") or class == "Terrain" then
            rawset(inst, "Position", V3(0, 0, 0))
            rawset(inst, "CFrame", cframeAt(V3(0, 0, 0), 0, 0))
            rawset(inst, "Size", V3(2, 2, 2))
            rawset(inst, "Color", Color3.fromRGB(163, 162, 165))
            rawset(inst, "Material", Enum.Material.Plastic)
            rawset(inst, "LocalTransparencyModifier", 0)
            rawset(inst, "Transparency", 0)
            rawset(inst, "CanCollide", true)
            rawset(inst, "Anchored", false)
            rawset(inst, "AssemblyLinearVelocity", V3(0, 0, 0))
            rawset(inst, "AssemblyAngularVelocity", V3(0, 0, 0))
        elseif class == "Model" then
            rawset(inst, "PrimaryPart", nil)
        elseif class == "Humanoid" then
            rawset(inst, "Health", 100)
            rawset(inst, "MaxHealth", 100)
            rawset(inst, "PlatformStand", false)
            rawset(inst, "SeatPart", nil)
            rawset(inst, "FloorMaterial", Enum.Material.Plastic)
            rawset(inst, "MoveState", nil)
            rawset(inst, "Died", newSignal("Died"))
        elseif class == "Sound" then
            rawset(inst, "Volume", 0.5)
            rawset(inst, "SoundId", "")
            rawset(inst, "Playing", false)
        elseif class == "Highlight" then
            rawset(inst, "Enabled", false)
            rawset(inst, "FillColor", Color3.fromRGB(255, 255, 255))
            rawset(inst, "FillTransparency", 0)
            rawset(inst, "OutlineColor", Color3.fromRGB(0, 0, 0))
            rawset(inst, "OutlineTransparency", 0)
        elseif class == "ParticleEmitter" or class == "Beam" then
            rawset(inst, "Enabled", true)
        elseif class == "Camera" then
            rawset(inst, "CFrame", cframeAt(V3(0, 0, 0), 0, 0))
            rawset(inst, "FieldOfView", 70)
            rawset(inst, "ViewportSize", V2(1920, 1080))
        elseif class == "Atmosphere" then
            rawset(inst, "Density", 0.5)
            rawset(inst, "Offset", 0.2)
            rawset(inst, "Haze", 2)
            rawset(inst, "Glare", 0.1)
        elseif class == "Clouds" then
            rawset(inst, "Enabled", true)
        elseif class == "Sky" then
            rawset(inst, "SkyboxBk", "")
            rawset(inst, "SkyboxDn", "")
            rawset(inst, "SkyboxFt", "")
            rawset(inst, "SkyboxLf", "")
            rawset(inst, "SkyboxRt", "")
            rawset(inst, "SkyboxUp", "")
        elseif class == "TextLabel" or class == "TextButton" or class == "TextBox" then
            rawset(inst, "Text", "")
            rawset(inst, "Visible", true)
        elseif class == "StringValue" then
            rawset(inst, "Value", "")
        elseif class == "Lighting" then
            rawset(inst, "Brightness", 2)
            rawset(inst, "ClockTime", 14)
            rawset(inst, "FogEnd", 1000)
            rawset(inst, "FogStart", 0)
            rawset(inst, "GlobalShadows", true)
            rawset(inst, "Ambient", Color3.fromRGB(70, 70, 70))
            rawset(inst, "OutdoorAmbient", Color3.fromRGB(128, 128, 128))
            rawset(inst, "EnvironmentDiffuseScale", 1)
            rawset(inst, "EnvironmentSpecularScale", 1)
        elseif class == "Player" or class == "Players" then
            rawset(inst, "CharacterAdded", newSignal("CharacterAdded"))
            rawset(inst, "CharacterRemoving", newSignal("CharacterRemoving"))
            rawset(inst, "PlayerAdded", newSignal("PlayerAdded"))
            rawset(inst, "PlayerRemoving", newSignal("PlayerRemoving"))
        end

        setmetatable(inst, InstanceMT)
        if props then
            for k, v in pairs(props) do setInstanceProperty(inst, k, v) end
        end
        if parent then setParent(inst, parent) end
        return inst
    end

    local Instance = {}
    function Instance.new(class) return newInstance(class) end
    env.Instance = Instance
    env.newInstance = newInstance

    function InstanceMethods:IsA(target)
        return classIsA(rawget(self, "_class"), target)
    end
    function InstanceMethods:FindFirstChild(name)
        for _, c in ipairs(rawget(self, "_children")) do
            if rawget(c, "Name") == name then return c end
        end
        return nil
    end
    function InstanceMethods:FindFirstChildOfClass(target)
        for _, c in ipairs(rawget(self, "_children")) do
            if classIsA(rawget(c, "_class"), target) then return c end
        end
        return nil
    end
    function InstanceMethods:FindFirstChildWhichIsA(target)
        return self:FindFirstChildOfClass(target)
    end
    function InstanceMethods:WaitForChild(name)
        return self:FindFirstChild(name)
    end
    function InstanceMethods:GetChildren()
        local out = {}
        for i, c in ipairs(rawget(self, "_children")) do out[i] = c end
        return out
    end
    function InstanceMethods:GetDescendants()
        local out = {}
        local function walk(inst)
            for _, c in ipairs(rawget(inst, "_children")) do
                out[#out + 1] = c
                walk(c)
            end
        end
        walk(self)
        return out
    end
    function InstanceMethods:GetPropertyChangedSignal(prop)
        local map = rawget(self, "_propSignals")
        local sig = map[prop]
        if not sig then
            sig = newSignal("prop:" .. prop)
            map[prop] = sig
        end
        return sig
    end
    function InstanceMethods:IsDescendantOf(ancestor)
        local node = rawget(self, "Parent")
        while node do
            if node == ancestor then return true end
            node = rawget(node, "Parent")
        end
        return false
    end
    function InstanceMethods:Destroy()
        if rawget(self, "_destroyed") then return end
        fireInstanceSignal(self, "Destroying")
        setParent(self, nil)
        rawset(self, "_destroyed", true)
    end
    function InstanceMethods:Remove()
        self:Destroy()
    end
    function InstanceMethods:GetNetworkOwner()
        return rawget(self, "_networkOwner") or env.LocalPlayer
    end
    function InstanceMethods:SetNetworkOwner(player)
        rawset(self, "_networkOwner", player)
    end
    function InstanceMethods:Play()
        rawset(self, "Playing", true)
    end
    function InstanceMethods:Stop()
        rawset(self, "Playing", false)
    end
    function InstanceMethods:GetNetworkPing()
        return env.networkPing or 0.05
    end
    function InstanceMethods:WorldToViewportPoint(pos)
        if env.worldToViewportPointHook then
            return env.worldToViewportPointHook(self, pos)
        end
        local camCF = rawget(self, "CFrame")
        local vp = rawget(self, "ViewportSize") or V2(1920, 1080)
        local fov = rawget(self, "FieldOfView") or 70
        local rel = pos - camCF.Position
        local depth = rel:Dot(camCF.LookVector)
        if depth <= 1e-6 then return V3(0, 0, depth), false end
        local focal = (vp.Y * 0.5) / math.tan(math.rad(fov) * 0.5)
        local sx = vp.X * 0.5 + rel:Dot(camCF.RightVector) * focal / depth
        local sy = vp.Y * 0.5 - rel:Dot(camCF.UpVector) * focal / depth
        local onScreen = sx >= 0 and sx <= vp.X and sy >= 0 and sy <= vp.Y
        return V3(sx, sy, depth), onScreen
    end
    function InstanceMethods:Raycast(origin, direction, params)
        if env.raycastHook then return env.raycastHook(origin, direction, params) end
        return nil
    end

    -- Drawing + render property mocks ------------------------------------------
    local DrawingMethods = {}
    function DrawingMethods:Remove()
        rawset(self, "Visible", false)
        rawset(self, "_removed", true)
    end
    function DrawingMethods:Destroy()
        self:Remove()
    end
    local DrawingMT = { __type = "Drawing", __index = DrawingMethods }
    local Drawing = {}
    function Drawing.new(kind)
        env.drawCounter += 1
        local obj = setmetatable({
            _id = env.drawCounter,
            _kind = kind,
            Visible = false,
            Transparency = 1,
            Color = Color3.fromRGB(255, 255, 255),
            Position = V2(0, 0),
        }, DrawingMT)
        env.drawings[#env.drawings + 1] = obj
        return obj
    end
    env.Drawing = Drawing

    env.setrenderproperty = function(obj, prop, value)
        env.renderPropertyWrites += 1
        obj[prop] = value
    end
    env.isrenderobj = function(obj)
        return typeof(obj) == "Drawing"
    end

    -- Environment globals ------------------------------------------------------
    env.Enum = Enum
    env.Color3 = Color3
    env.ColorSequence = ColorSequence
    env.NumberSequence = NumberSequence
    env.RaycastParams = RaycastParams
    env.UserSettings = function()
        return { GameSettings = { MouseSensitivity = env.mouseSensitivity } }
    end
    env.mousemoverel = function(x, y)
        env.mouseMoves[#env.mouseMoves + 1] = { x = x, y = y }
    end
    env.getgenv = function() return env.genv end
    env.getfenv = function(...) return env.genv end
    env.warn = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring(select(i, ...)) end
        local msg = table.concat(parts, " ")
        env.warnings[#env.warnings + 1] = msg
    end
    env.print = function(...)
        local parts = {}
        for i = 1, select("#", ...) do parts[i] = tostring(select(i, ...)) end
        env.prints[#env.prints + 1] = table.concat(parts, " ")
    end
    env.cleardrawcache = function() end
    env.cloneref = function(ref) return ref end
    env.cache = {
        invalidate = function() end,
        iscached = function() return true end,
        replace = function() end,
    }
    env.islclosure = function(fn) return type(fn) == "function" end
    env.filtergc = nil
    env.getrawmetatable = nil
    env.setreadonly = nil
    env.getnamecallmethod = function() return nil end
    env.firetouchinterest = function() end
    env.sethiddenproperty = function() end
    env.gethiddenproperty = function() end

    -- Executor function-hooking mocks. hookfunction records the replacement
    -- and returns a copy that runs the original target's behavior; tests
    -- drive the installed wrapper via env.hooks[fn].replacement.
    env.hooks = {}
    env.hookfunction = function(target, replacement)
        local copy = function(...) return target(...) end
        env.hooks[target] = { replacement = replacement, copy = copy }
        return copy
    end
    env.isfunctionhooked = function(fn) return env.hooks[fn] ~= nil end
    env.restorefunction = function(fn) env.hooks[fn] = nil end

    -- Services and game tree ---------------------------------------------------
    local game = newInstance("DataModel", { Name = "game" })

    local Players = newInstance("Players", { Name = "Players" })
    local RunService = newInstance("RunService", { Name = "RunService" })
    local UserInputService = newInstance("UserInputService", { Name = "UserInputService" })
    local CollectionService = newInstance("CollectionService", { Name = "CollectionService" })
    local Lighting = newInstance("Lighting", { Name = "Lighting" })
    local Workspace = newInstance("Workspace", { Name = "Workspace" })
    local ReplicatedStorage = newInstance("ReplicatedStorage", { Name = "ReplicatedStorage" })
    env.ReplicatedStorage = ReplicatedStorage
    env.Workspace = Workspace
    env.Lighting = Lighting
    env.Players = Players
    env.RunService = RunService
    env.UserInputService = UserInputService
    env.CollectionService = CollectionService

    rawset(RunService, "RenderStepped", newSignal("RenderStepped"))
    rawset(RunService, "Heartbeat", newSignal("Heartbeat"))
    rawset(RunService, "Stepped", newSignal("Stepped"))
    rawset(RunService, "BindToRenderStep", function(self, name, priority, fn)
        env.renderBindings[name] = { priority = priority, fn = fn }
        env.renderBindingOrder[name] = priority
    end)
    rawset(RunService, "UnbindFromRenderStep", function(self, name)
        env.renderBindings[name] = nil
    end)
    rawset(RunService, "IsStudio", function() return false end)

    rawset(UserInputService, "GetMouseLocation", function()
        return env.mouseLocation or V2(960, 540)
    end)
    rawset(UserInputService, "IsKeyDown", function(self, key)
        local name = type(key) == "table" and key.Name or tostring(key)
        return env.keys[name] == true
    end)
    rawset(UserInputService, "GetFocusedTextBox", function() return nil end)
    rawset(UserInputService, "GetKeysPressed", function() return {} end)
    rawset(UserInputService, "InputBegan", newSignal("InputBegan"))
    rawset(UserInputService, "InputEnded", newSignal("InputEnded"))
    rawset(UserInputService, "InputChanged", newSignal("InputChanged"))

    local tags = {}
    rawset(CollectionService, "HasTag", function(self, inst, tag)
        return tags[inst] ~= nil and tags[inst][tag] == true
    end)
    rawset(CollectionService, "AddTag", function(self, inst, tag)
        tags[inst] = tags[inst] or {}
        tags[inst][tag] = true
    end)
    rawset(CollectionService, "RemoveTag", function(self, inst, tag)
        if tags[inst] then tags[inst][tag] = nil end
    end)
    rawset(CollectionService, "GetTagged", function(self, tag)
        local out = {}
        for inst, set in pairs(tags) do if set[tag] then out[#out + 1] = inst end end
        return out
    end)
    env.tags = tags

    -- Lighting atmosphere/damage fade defaults.
    local Atmosphere = newInstance("Atmosphere", { Name = "Atmosphere" }, Lighting)
    env.Atmosphere = Atmosphere
    local DamageFade = newInstance("Folder", { Name = "DamageFade", Enabled = true }, Lighting)
    env.DamageFade = DamageFade
    -- Folder default doesn't have Enabled; add raw property as the game object does.
    rawset(DamageFade, "Enabled", true)

    -- Workspace fixtures.
    local Characters = newInstance("Folder", { Name = "Characters" }, Workspace)
    local Terrain = newInstance("Terrain", { Name = "Terrain" }, Workspace)
    local Clouds = newInstance("Clouds", { Name = "Clouds", Enabled = true }, Terrain)
    env.CharactersFolder = Characters
    env.Terrain = Terrain
    env.Clouds = Clouds
    rawset(Workspace, "Terrain", Terrain)

    local Camera = newInstance("Camera", {
        Name = "Camera",
        CFrame = cframeAt(V3(0, 5, 20), 0, 0),
        FieldOfView = 70,
        ViewportSize = V2(1920, 1080),
    }, Workspace)
    rawset(Workspace, "CurrentCamera", Camera)
    env.Camera = Camera

    -- Players.
    env.players = {}
    local localPlayer
    function env:addPlayer(name, opts)
        opts = opts or {}
        local player = newInstance("Player", {
            Name = name,
            UserId = opts.userId or (#env.players + 1),
            Team = opts.team,
            DisplayName = name,
        }, Players)
        rawset(player, "CharacterAdded", newSignal("CharacterAdded"))
        rawset(player, "CharacterRemoving", newSignal("CharacterRemoving"))
        rawset(player, "PlayerGui", newInstance("Folder", { Name = "PlayerGui" }, player))
        rawset(player, "Character", nil)
        table.insert(env.players, player)
        if opts["local"] or not localPlayer then
            localPlayer = player
            rawset(Players, "LocalPlayer", player)
            env.LocalPlayer = player
        end
        if not opts.silent then
            rawset(Players, "PlayerAdded", rawget(Players, "PlayerAdded") or newSignal("PlayerAdded"))
            rawget(Players, "PlayerAdded"):Fire(player)
        end
        return player
    end
    rawset(Players, "PlayerAdded", newSignal("PlayerAdded"))
    rawset(Players, "PlayerRemoving", newSignal("PlayerRemoving"))
    rawset(Players, "GetPlayers", function(self)
        local out = {}
        for i, p in ipairs(env.players) do out[i] = p end
        return out
    end)
    rawset(Players, "GetPlayerFromCharacter", function(self, char)
        if not char then return nil end
        for _, p in ipairs(env.players) do
            if rawget(p, "Character") == char then return p end
        end
        for _, p in ipairs(env.players) do
            if char.Name == p.Name then return p end
        end
        return nil
    end)
    rawset(Players, "GetPlayerByUserId", function(self, uid)
        for _, p in ipairs(env.players) do if p.UserId == uid then return p end end
        return nil
    end)

    local function spawnCharacter(player, opts)
        opts = opts or {}
        local name = opts.name or (player and rawget(player, "Name") or "Character")
        local char = newInstance("Model", { Name = name })
        local rootPos = opts.position or V3(0, 5, 0)
        local root = newInstance("Part", {
            Name = "HumanoidRootPart",
            Position = rootPos,
            Size = V3(2, 2, 1),
        }, char)
        local head = newInstance("Part", {
            Name = "Head",
            Position = rootPos + V3(0, 1.5, 0),
            Size = V3(2, 1, 2),
        }, char)
        local hum = newInstance("Humanoid", { Name = "Humanoid" }, char)
        rawset(char, "PrimaryPart", root)
        rawset(char, "Humanoid", hum)
        rawset(char, "Head", head)
        rawset(char, "HumanoidRootPart", root)
        if opts.equipped ~= false then
            local equipped = newInstance("Folder", { Name = "Equipped" }, char)
            rawset(char, "Equipped", equipped)
        end
        local parent = opts.parent or env.CharactersFolder
        setParent(char, parent)
        if player then
            rawset(player, "Character", char)
            if opts.fire ~= false then
                local sig = rawget(player, "CharacterAdded")
                if sig then sig:Fire(char) end
            end
        end
        return char, root, hum, head
    end
    env.spawnCharacter = spawnCharacter

    localPlayer = env:addPlayer("LocalPlayer", {
        userId = 1,
        ["local"] = true,
        silent = true,
    })
    local defaultChar = spawnCharacter(localPlayer, { fire = false })

    function env:setCharacter(player, char, fire)
        rawset(player, "Character", char)
        if fire and rawget(player, "CharacterAdded") then
            rawget(player, "CharacterAdded"):Fire(char)
        end
    end

    -- ReplicatedStorage module tree.
    local Client = newInstance("Folder", { Name = "Client" }, ReplicatedStorage)
    local Configs = newInstance("Folder", { Name = "Configs" }, Client)
    local Libraries = newInstance("Folder", { Name = "Libraries" }, Client)
    local Classes = newInstance("Folder", { Name = "Classes" }, Client)
    rawset(ReplicatedStorage, "Client", Client)

    local function addModule(parent, name, returnValue)
        local mod = newInstance("ModuleScript", { Name = name }, parent)
        rawset(mod, "__mockReturnSet", true)
        rawset(mod, "__mockReturn", returnValue)
        return mod
    end
    env.addModule = addModule

    addModule(Configs, "ItemData", {
        AK47 = { FireConfig = { MuzzleVelocity = 5200, InternalMag = true, InternalMagSize = 30 } },
        ["AK-47"] = { FireConfig = { MuzzleVelocity = 5200, InternalMag = true, InternalMagSize = 30 } },
        M4A1 = { FireConfig = { MuzzleVelocity = 5000, InternalMag = false, InternalMagSize = 30 } },
    })
    addModule(Configs, "globals", { ProjectileGravity = -31.392 })

    env.networkLog = {}
    local network = {}
    function network:Send(name, ...)
        table.insert(env.networkLog, { kind = "Send", name = name, args = table.pack(...) })
        return "sent"
    end
    function network:Fetch(name, ...)
        table.insert(env.networkLog, { kind = "Fetch", name = name, args = table.pack(...) })
        return "fetched"
    end
    local NetworkModule = addModule(Libraries, "Network", network)

    env.fireLog = {}
    local bullets = {}
    function bullets.Fire(self, playerController, weaponInstance, weaponData, origin, direction, shotId)
        table.insert(env.fireLog, {
            self = self,
            playerController = playerController,
            weaponInstance = weaponInstance,
            weaponData = weaponData,
            origin = origin,
            direction = direction,
            shotId = shotId,
        })
        return "fired", shotId
    end
    local BulletsModule = addModule(Libraries, "Bullets", bullets)

    env.cameras = {}
    local cameras = {}
    function cameras:GetCamera(name)
        return env.cameras[name]
    end
    local CamerasModule = addModule(Libraries, "Cameras", cameras)

    local chat = {}
    function chat.Send(self, text)
        table.insert(env.networkLog, { kind = "Chat", text = text })
    end
    local ChatModule = addModule(Libraries, "Chat", chat)

    env.playerClass = nil
    local playersClass = {}
    function playersClass.get()
        return env.playerClass
    end
    local PlayersClassModule = addModule(Classes, "Players", playersClass)

    env.Modules = {
        network = network,
        networkModule = NetworkModule,
        bullets = bullets,
        bulletsModule = BulletsModule,
        cameras = cameras,
        camerasModule = CamerasModule,
        chat = chat,
        chatModule = ChatModule,
        playersClass = playersClass,
        playersClassModule = PlayersClassModule,
    }

    -- Fake executor globals -----------------------------------------------------
    env.debug = mockDebug
    env.game = game
    env.workspace = Workspace
    env.task = taskObj
    env.spawn = taskObj.spawn
    env.wait = taskObj.wait
    env.delay = taskObj.delay
    env.typeof = env.typeof
    env.tick = env.tick

    -- Global table assignment happens in installGlobals below.
    function env:installGlobals()
        local globals = {
            Vector2 = V2,
            Vector3 = V3,
            CFrame = CFrame,
            UDim = UDim,
            UDim2 = UDim2,
            Rect = Rect,
            Color3 = Color3,
            Enum = Enum,
            ColorSequence = ColorSequence,
            NumberSequence = NumberSequence,
            RaycastParams = RaycastParams,
            Instance = Instance,
            Drawing = Drawing,
            typeof = env.typeof,
            task = taskObj,
            spawn = taskObj.spawn,
            wait = taskObj.wait,
            delay = taskObj.delay,
            tick = env.tick,
            game = game,
            workspace = Workspace,
            UserSettings = env.UserSettings,
            mousemoverel = env.mousemoverel,
            getgenv = env.getgenv,
            getfenv = env.getfenv,
            warn = env.warn,
            print = env.print,
            cleardrawcache = env.cleardrawcache,
            cloneref = env.cloneref,
            cache = env.cache,
            islclosure = env.islclosure,
            filtergc = env.filtergc,
            getrawmetatable = env.getrawmetatable,
            setreadonly = env.setreadonly,
            hookfunction = env.hookfunction,
            isfunctionhooked = env.isfunctionhooked,
            restorefunction = env.restorefunction,
            getnamecallmethod = env.getnamecallmethod,
            getupvalue = env.getupvalue,
            setupvalue = env.setupvalue,
            getconstants = env.getconstants,
            getinfo = env.getinfo,
            debug = mockDebug,
            require = mockRequire,
            setrenderproperty = env.setrenderproperty,
            isrenderobj = env.isrenderobj,
            getfenv = getfenv,
            setfenv = setfenv,
            pcall = pcall,
        }
        globals._G = globals
        setmetatable(globals, { __index = getfenv(1) })
        env.globals = globals
        return globals
    end

    -- Game service table and methods.
    local Services = {
        Players = Players,
        RunService = RunService,
        UserInputService = UserInputService,
        CollectionService = CollectionService,
        Lighting = Lighting,
        Workspace = Workspace,
        ReplicatedStorage = ReplicatedStorage,
        TweenService = newInstance("TweenService", { Name = "TweenService" }),
        HttpService = newInstance("HttpService", { Name = "HttpService" }),
        TextService = newInstance("TextService", { Name = "TextService" }),
        SoundService = newInstance("SoundService", { Name = "SoundService" }),
    }
    env.services = Services
    rawset(game, "GetService", function(self, name)
        local svc = Services[name]
        if not svc then
            if name == "ScriptContext" then
                svc = newInstance("ScriptContext", { Name = name })
                svc.Error = newSignal("Error")
            else
                svc = newInstance(name, { Name = name })
            end
            Services[name] = svc
        end
        return svc
    end)
    rawset(game, "HttpGet", function(self, url)
        return env.httpGetHook and env.httpGetHook(url) or ""
    end)

    -- Helpers to mutate scenarios after loading.
    function env:makePart(name, pos, parent, props)
        local part = newInstance("Part", {
            Name = name,
            Position = pos or V3(0, 0, 0),
        }, parent)
        if props then
            for k, v in pairs(props) do setInstanceProperty(part, k, v) end
        end
        return part
    end

    function env:makeModel(name, parent)
        return newInstance("Model", { Name = name }, parent)
    end

    function env:setGlobals(tbl)
        for k, v in pairs(tbl) do
            if env.globals then env.globals[k] = v end
            if k == "filtergc" then env.filtergc = v
            elseif k == "getrawmetatable" then env.getrawmetatable = v
            elseif k == "setreadonly" then env.setreadonly = v
            elseif k == "getupvalue" or k == "setupvalue" or k == "getconstants" or k == "getinfo" then
                env.globalOverrides = env.globalOverrides or {}
                env.globalOverrides[k] = v
            elseif k == "debug" then env.debug = v
            elseif k == "require" then env.requireOverride = v end
        end
    end

    function env:runRenderBindings()
        local names = {}
        for name in pairs(env.renderBindings) do names[#names + 1] = name end
        table.sort(names, function(a, b)
            local pa = env.renderBindings[a].priority or 0
            local pb = env.renderBindings[b].priority or 0
            if pa == pb then return a < b end
            return pa < pb
        end)
        for _, name in ipairs(names) do
            local entry = env.renderBindings[name]
            if entry and entry.fn then
                scheduler:spawn(entry.fn)
            end
        end
    end

    env.defaultChar = defaultChar
    env.installGlobals()

    -- Rebind globals that tests can override via env fields directly.
    env.setMouseSensitivity = function(v)
        env.mouseSensitivity = v
    end
    env.setMouseMoveHandler = function(fn)
        env.globals.mousemoverel = fn or env.mousemoverel
        env.mousemoverel = fn or env.mousemoverel
    end

    return env
end

-- Assertion helpers -------------------------------------------------------------
function H.check(condition, message)
    if not condition then
        error("assertion failed: " .. tostring(message or "condition"), 2)
    end
end

function H.eq(actual, expected, message)
    if actual ~= expected then
        error(string.format(
            "assertion failed: %s (expected %s, got %s)",
            tostring(message or "equal"),
            tostring(expected),
            tostring(actual)
        ), 2)
    end
end

function H.near(actual, expected, epsilon, message)
    epsilon = epsilon or 1e-6
    if type(actual) ~= "number" or math.abs(actual - expected) > epsilon then
        error(string.format(
            "assertion failed: %s (expected %.9f, got %s, eps %g)",
            tostring(message or "near"),
            expected,
            tostring(actual),
            epsilon
        ), 2)
    end
end

function H.truthy(value, message)
    if not value then error("assertion failed: " .. tostring(message or "truthy"), 2) end
end

function H.contains(list, value, message)
    for _, item in ipairs(list) do
        if item == value then return end
    end
    error("assertion failed: " .. tostring(message or "list contains value"), 2)
end

function H.runTests(suiteName, tests)
    local passed, failed = 0, 0
    local errors = {}
    for name, fn in ipairs(tests) do
        local testName = type(name) == "string" and name or ("test " .. name)
        local ok, err = pcall(fn)
        if ok then
            passed += 1
        else
            failed += 1
            errors[#errors + 1] = testName .. ": " .. tostring(err)
        end
    end
    H.origPrint(string.format("[%s] %d passed, %d failed", suiteName, passed, failed))
    for _, err in ipairs(errors) do
        H.origPrint("  FAIL " .. err)
    end
    if failed > 0 then
        error(suiteName .. " had " .. failed .. " failing test(s)", 0)
    end
    return passed
end

return H
