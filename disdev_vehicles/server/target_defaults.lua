-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- The door, bonnet and trunk options of ox_target (original and our fork) are turned off with its own supported
-- switch, the replicated convar `ox_target:defaults`: client/defaults.lua of ox_target reads it only when ox_target
-- starts on a client, and its options belong to ox_target (removeGlobalVehicle of another resource cannot touch them).
-- Our options replace them with explicit labels. Put back as it was when the resource stops or Doors.enabled is off,
-- except when the stop comes from ox_target itself stopping (`restart ox_target` stops its dependents first): the
-- convar stays at 0 so that ox_target starts again without its originals for the players already connected.
-- Players connected while it changes keep what they had until they reconnect (card of the Admin Center).
local TargetDefaults = DisDev.module('TargetDefaults')

local CONVAR = 'ox_target:defaults'
local OURS = 'disdev_vehicles:targetDefaults' -- server convar (survives our restarts): '1' = the '0' above is ours

local changed = false -- we wrote '0' (and put '1' back at the stop)
local live = false -- turned off while players were connected

---Turns the original options off (enabled = true) or puts them back (false).
---@param ours boolean our door options are on
function TargetDefaults.apply(ours)
    if ours then
        if GetConvar(CONVAR, '1') ~= '0' then
            SetConvarReplicated(CONVAR, '0')
            SetConvar(OURS, '1')
            changed = true
            live = #GetPlayers() > 0
            DisDev.info(('convar %s set to 0: the door options of ox_target are replaced by ours'):format(CONVAR))
        elseif GetConvar(OURS, '0') == '1' then
            changed = true -- kept at 0 by our previous stop (ox_target restart): still ours to put back
        end
    elseif changed then
        SetConvarReplicated(CONVAR, '1')
        SetConvar(OURS, '0')
        changed, live = false, false
        DisDev.info(('convar %s set back to 1'):format(CONVAR))
    end
end

---true when the original options were turned off while players were connected (they see both until they reconnect).
---@return boolean
function TargetDefaults.live()
    return live
end

---Resource stop: the convar as we found it, unless ox_target is stopping too (it would start again with its originals).
function TargetDefaults.stop()
    if changed and GetResourceState('ox_target') == 'stopping' then
        changed, live = false, false
        DisDev.info(('ox_target is stopping: convar %s kept at 0 for its next start'):format(CONVAR))
        return
    end
    TargetDefaults.apply(false)
end
