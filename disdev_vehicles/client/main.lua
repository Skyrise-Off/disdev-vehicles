-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Client life. At rest: options of ox_target and events only (0.00 ms). Loops run only during an action: inside a
-- trunk, driving (1 tick per second), holding a nozzle, near a player who holds one.
local ClientSettings = DisDev.module('ClientSettings')
local Doors = DisDev.module('Doors')
local SeatOptions = DisDev.module('SeatOptions')
local TrunkTarget = DisDev.module('TrunkTarget')
local TrunkInside = DisDev.module('TrunkInside')
local TrunkGuard = DisDev.module('TrunkGuard')
local Marks = DisDev.module('Marks')
local TrunkAnims = DisDev.module('TrunkAnims')
local FuelClient = DisDev.module('FuelClient')
local FuelExports = DisDev.module('FuelExports')
local FuelPump = DisDev.module('FuelPump')
local FuelRefuel = DisDev.module('FuelRefuel')
local ClientKeys = DisDev.module('ClientKeys')
local ClientTheft = DisDev.module('ClientTheft')
local ClientBeacon = DisDev.module('ClientBeacon')
local EnterWatch = DisDev.module('EnterWatch')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local pumpsKey = nil ---@type string? models of the pump options (re-added when the settings change them)

---@return string
local function pumpModelsKey()
    return table.concat(DisDev.C.extraPumps, ',')
end

---Every option of ox_target (again after a restart of ox_target: it forgot them).
local function addOptions()
    Marks.start() -- marks of other resources already on the vehicles here
    Doors.start()
    SeatOptions.start()
    TrunkTarget.start()
    FuelRefuel.start()
    FuelPump.addOptions()
    ClientKeys.addOptions()
    ClientTheft.addOptions()
    pumpsKey = pumpModelsKey()
end

local function start()
    addOptions()
    TrunkInside.start()
    FuelClient.start()
    FuelPump.refreshBlips()
    FuelExports.refreshAliases()
    ClientKeys.start()
    EnterWatch.start()
end

ClientSettings.onChange(function(c)
    SeatOptions.applyNoShuffle()
    TrunkTarget.refreshOxStorage()
    FuelPump.refreshBlips()
    if pumpModelsKey() ~= pumpsKey then
        FuelPump.addOptions()
        pumpsKey = pumpModelsKey()
    end
    ClientKeys.refresh()
    ClientKeys.refreshAliases()
    if not c.fuel and FuelPump.holding() then
        FuelPump.drop()
    end
end)

AddEventHandler('onClientResourceStart', function(resource)
    if resource == DisDev.Resource then
        start()
    elseif resource == 'ox_target' then
        addOptions()
    else
        -- only the watched names: never a pass over every resource for each resource that starts (perf P2-3)
        if FuelExports.watches(resource) then
            FuelExports.refreshAliases()
        end
        if ClientKeys.watches(resource) then
            ClientKeys.refreshAliases()
        end
        if resource == 'ox_inventory' then
            ClientKeys.scheduleRefresh()
        end
    end
end)

AddEventHandler('onClientResourceStop', function(resource)
    if resource ~= DisDev.Resource then
        if FuelExports.watches(resource) then
            SetTimeout(0, FuelExports.refreshAliases)
        end
        if ClientKeys.watches(resource) then
            SetTimeout(0, ClientKeys.refreshAliases)
        end
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= DisDev.Resource then
        return
    end
    TrunkInside.stop()
    TrunkTarget.stop()
    TrunkGuard.stop()
    TrunkAnims.release()
    Doors.stop()
    SeatOptions.stop()
    FuelRefuel.stop()
    FuelPump.removeOptions()
    FuelPump.stop()
    FuelClient.stop()
    ClientKeys.stop()
    ClientTheft.stop()
    ClientBeacon.stop()
    EnterWatch.stop()
end)

-- locked trunks known to this client: their lid is kept shut (client/trunk_guard.lua)
---@diagnostic disable-next-line: param-type-mismatch
AddStateBagChangeHandler(K.STATE_LOCKED, nil, function(bagName, _, value) -- every vehicle (bag filter nil)
    TrunkGuard.onLocked(bagName, value)
end)

RegisterNetEvent(K.EVENT .. 'trunk:setLid', function(netId, open)
    TrunkTarget.onSetLid(netId, open)
end)
RegisterNetEvent(K.EVENT .. 'trunk:forceExit', function(reason, point)
    TrunkInside.onForceExit(reason, point)
end)
RegisterNetEvent(K.EVENT .. 'trunk:restore', function(point)
    TrunkInside.onRestore(point)
end)
RegisterNetEvent(K.EVENT .. 'door:apply', function(netId, door, open)
    Doors.onApply(netId, door, open)
end)
-- ToggleEngine of the server (a HUD, an engine script): checked there, applied to the vehicle we drive
RegisterNetEvent(K.EVENT .. 'keys:setEngine', function(netId, on)
    ClientKeys.setEngine(netId, on)
end)
RegisterNetEvent(K.EVENT .. 'keys:fx', function(netId, locked, actor)
    ClientKeys.onFx(netId, locked, actor)
end)
RegisterNetEvent(K.EVENT .. 'theft:alarm', function(netId)
    ClientTheft.onAlarm(netId)
end)
-- police on duty only (chosen by the server): a vehicle alarm, the position of a stolen vehicle with a tracker
RegisterNetEvent(K.EVENT .. 'theft:alert', function(alert)
    ClientTheft.onAlert(alert)
end)
RegisterNetEvent(K.EVENT .. 'theft:tracker', function(id, coords, label)
    ClientTheft.onTracker(id, coords, label)
end)

-- keys carried (display cache of the key options; the server reads the inventory itself)
Fw.onInventoryChange(ClientKeys.scheduleRefresh)

-- at the wheel: key of a vehicle that just came out, then the engine rule
lib.onCache('seat', function(seat)
    ClientKeys.onSeat(seat)
end)

-- beacon of a stolen vehicle on the HUD of its occupants (client/beacon.lua); cache.vehicle is set after this event
lib.onCache('vehicle', function()
    SetTimeout(0, ClientBeacon.refresh)
end)
---@diagnostic disable-next-line: param-type-mismatch
AddStateBagChangeHandler(K.STATE_BEACON, nil, function(bagName)
    ClientBeacon.onBag(bagName)
end)

RegisterNetEvent(K.EVENT .. 'pump:back', function(reason)
    FuelPump.drop(reason)
end)

-- export for the other scripts (docs/API-COMPAT.md): is this player hidden in a trunk?
exports('IsInTrunk', function()
    return TrunkInside.active()
end)
