--!optimize 2
--!nocheck

-- AR2 Melee modifications: backshot, zombie health and zombie farm.
--
-- Backshot: intercepts the "Melee Hit Register" network packet and rewrites
-- RayOrigin so the hit always registers from behind the target, making every
-- melee swing count as a backstab.
--
-- Zombie health: pins zombie health to a configured value (default 100) by
-- scanning Workspace.Zombies and continuously re-applying it every second so
-- the game cannot reset it back down.
--
-- Zombie farm: auto-swings the equipped melee at the nearest zombie in
-- range, yaw-facing it first (melee hit detection is a client-side
-- BulletCastLight raycast, so facing matters).

return function(Ctx)
    local Services    = Ctx.Services
    local Workspace   = Services.Workspace
    local LocalPlayer = Services.LocalPlayer
    local ReplicatedStorage = Services.ReplicatedStorage
    local RunService  = Services.RunService
    local State       = Ctx.State
    local globals     = Ctx.globals
    local Network     = Ctx.Network
    local V3          = Ctx.Math.V3
    local CFrame      = Ctx.Math.CFrame

    local Melee = {}
    Ctx.Melee = Melee

    local meleeState = {
        sendOriginal   = nil,
        sendHooked     = false,
    }

    -- ------------------------------------------------------------------
    -- Melee backshot: hook Network.Send to rewrite "Melee Hit Register"
    -- ------------------------------------------------------------------
    -- Melee backshot layer: rewrites RayOrigin on "Melee Hit Register" packets
    -- so the hit registers from behind the target. Registered with the central
    -- Network.Send hook manager in core/network.lua so it stacks with the
    -- NoFallDamage and library layers instead of overwriting them.
    local function meleeSendLayer(prevSend, name, ...)
        local lname = type(name) == "string" and name:lower() or ""
        if lname:find("melee", 1, true) and lname:find("hit", 1, true) then
            -- Packet shape: WeaponId, AttackId, RayOrigin, RayDirection, Position
            local sendArgs = { ... }
            if #sendArgs >= 5 then
                local position = sendArgs[5]
                local rayDirection = sendArgs[4]
                if typeof(position) == "Vector3" then
                    -- Rework: rewrite RayOrigin behind the hit position so
                    -- the server registers the hit as coming from the
                    -- target's back. Distance is configurable via
                    -- globals.MeleeBackshotDist (default 8 studs).
                    local dist = type(globals.MeleeBackshotDist) == "number"
                        and globals.MeleeBackshotDist or 8
                    if typeof(rayDirection) == "Vector3" and rayDirection.Magnitude > 0 then
                        sendArgs[3] = position - rayDirection.Unit * dist
                    end
                end
            end
            -- NOTE: sendArgs (not the raw varargs) is forwarded so the
            -- RayOrigin rewrite above actually reaches the server.
            return prevSend(name, table.unpack(sendArgs))
        end
        return prevSend(name, ...)
    end

    local function hookMeleeSend(enabled)
        if not enabled then
            if meleeState.sendHooked then
                local network = Ctx.Network
                if network and type(network.RemoveSendLayer) == "function" then
                    network.RemoveSendLayer("melee")
                end
                meleeState.sendHooked = false
            end
            return
        end

        if meleeState.sendHooked then return end

        local network = Ctx.Network
        if not network or type(network.AddSendLayer) ~= "function" then
            warn("[peripheral.wtf] Melee backshot: Network hook manager unavailable")
            return
        end

        network.AddSendLayer("melee", meleeSendLayer)
        meleeState.sendHooked = true
        print("[peripheral.wtf] Melee backshot: registered Network.Send layer")
    end

    -- ------------------------------------------------------------------
    -- Zombie farm: auto-swing the equipped melee at the nearest zombie.
    -- AR2's melee hit detection is a client-side BulletCastLight raycast
    -- (see modules/world/wallbang.lua), so each swing yaw-faces the target
    -- first so the cast actually connects. Only swings while a non-firearm
    -- is equipped (firearms carry FireConfig; melee items don't), so
    -- leaving a gun equipped just does nothing instead of spraying ammo.
    -- ------------------------------------------------------------------
    -- ------------------------------------------------------------------
    -- Public API
    -- ------------------------------------------------------------------
    function Melee.applyBackshot(enabled)
        hookMeleeSend(enabled)
        globals.MeleeBackshot = enabled and true or false
    end

    function Melee.cleanup()
        hookMeleeSend(false)
    end

    -- Auto-enable from saved state
    if globals.MeleeBackshot then
        task.defer(function() Melee.applyBackshot(true) end)
    end

    return Melee
end
