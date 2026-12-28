--!optimize 2
--!nocheck

-- AR2 perk forcing.
--
-- Game-side Character objects carry ActivePerks (plain string array, set at
-- spawn). Class:HasPerk(name) scans it; every effect fetches tuning BY NAME
-- from Client.Configs.PerkTuning. Injecting names into ActivePerks grants
-- the perks — no hookfunc needed, no tuning table to fight.

return function(Ctx)
    local Services    = Ctx.Services
    local LocalPlayer = Services.LocalPlayer

    local Perks = Ctx.Perks or {}
    Ctx.Perks = Perks

    local PERK_LIST = {
        -- Movement
        "Athletic Gear",
        "Climbing Gear",
        "Padded Soles",
        "EventNinja",
        -- Survival
        "Electrolytes",
        "Energy Supplement",
        "Trauma Kit",
        "Mess Kit",
        "Seasoning Kit",
        "Multivitamin Booster",
        "Transfusion Bag",
        "Blood Vial",
        "Water Purification",
        -- Combat / utility
        "Gun Cleaning Kit",
        "Sharpening Stone",
        "Blunt Griptape",
        "Scent Cover",
        "Mechanics Toolset",
        "Fuel Syphon",
    }

    -- Perk categories for the 5 category pickers in the UI.
    local PERK_CATEGORIES = {
        Movement = { "Athletic Gear", "Climbing Gear", "Padded Soles" },
        Survival = { "Electrolytes", "Energy Supplement", "Trauma Kit", "Mess Kit",
                     "Seasoning Kit", "Multivitamin Booster", "Transfusion Bag",
                     "Blood Vial", "Water Purification" },
        Combat   = { "Gun Cleaning Kit", "Sharpening Stone", "Blunt Griptape" },
        Event    = { "EventNinja" },
        Utility  = { "Scent Cover", "Mechanics Toolset", "Fuel Syphon" },
    }

    local perkState = nil -- { charObj, injected = {}, thread }

    local function getFramework()
        local ok, Framework = pcall(function()
            return require(game:GetService("ReplicatedFirst").Framework)
        end)
        if not ok or type(Framework) ~= "table" or type(Framework.require) ~= "function" then
            return nil
        end
        return Framework
    end

    local function getCharactersClass()
        local Framework = getFramework()
        if not Framework then return nil end
        local ok2, Characters = pcall(function()
            return Framework.require("Classes", "Characters")
        end)
        if not ok2 or type(Characters) ~= "table" or type(Characters.find) ~= "function" then
            return nil
        end
        return Characters
    end

    local function resolveCharObj(Characters)
        local char = LocalPlayer.Character
        if not char or not char.Parent then return nil end
        local ok, obj = pcall(function() return Characters.find(char) end)
        if not ok or type(obj) ~= "table" then return nil end
        if type(obj.ActivePerks) ~= "table" then return nil end
        return obj
    end

    local function removeInjected(charObj, injected)
        if not charObj or type(charObj.ActivePerks) ~= "table" then return end
        local list = charObj.ActivePerks
        for _, name in ipairs(injected) do
            for i = #list, 1, -1 do
                if list[i] == name then
                    table.remove(list, i)
                end
            end
        end
    end

    local function inject(Characters, state)
        local obj = resolveCharObj(Characters)
        if not obj then return end

        if state.charObj ~= obj then
            state.charObj = obj
            table.clear(state.injected)
        end

        local list = obj.ActivePerks
        for _, name in ipairs(PERK_LIST) do
            local found = false
            for _, existing in ipairs(list) do
                if existing == name then
                    found = true
                    break
                end
            end
            if not found then
                list[#list + 1] = name
                state.injected[#state.injected + 1] = name
            end
        end

        pcall(function()
            if obj.PerksChanged and obj.PerksChanged.Fire then
                obj.PerksChanged:Fire()
            end
        end)
    end

    function Perks.apply(enabled)
        if not enabled then
            if perkState then
                local state = perkState
                perkState = nil
                pcall(task.cancel, state.thread)
                removeInjected(state.charObj, state.injected)
                state.charObj = nil
            end
            return true
        end

        local Characters = getCharactersClass()
        if not Characters then return false end

        if not perkState then
            local state = { injected = {} }
            perkState = state
            inject(Characters, state)
            state.thread = task.spawn(function()
                while perkState == state do
                    inject(Characters, state)
                    task.wait(1)
                end
            end)
        end

        return true
    end

    function Perks.cleanup()
        Perks.apply(false)
    end

    function Perks.forcePerk(name, enabled)
        if type(name) ~= "string" or name == "" then return false end
        local Characters = getCharactersClass()
        if not Characters then return false end
        local obj = resolveCharObj(Characters)
        if not obj or type(obj.ActivePerks) ~= "table" then return false end
        local list = obj.ActivePerks
        if enabled then
            local found = false
            for _, v in ipairs(list) do
                if v == name then found = true break end
            end
            if not found then list[#list + 1] = name end
        else
            for i = #list, 1, -1 do
                if list[i] == name then table.remove(list, i) end
            end
        end
        pcall(function()
            if obj.PerksChanged and obj.PerksChanged.Fire then
                obj.PerksChanged:Fire()
            end
        end)
        return true
    end

    function Perks.forceCategory(category, enabled)
        local names = PERK_CATEGORIES[category]
        if not names then return false end
        for _, name in ipairs(names) do
            Perks.forcePerk(name, enabled)
        end
        return true
    end
end
