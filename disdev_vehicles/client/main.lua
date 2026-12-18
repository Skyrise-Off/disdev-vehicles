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
local ClientMileage = DisDev.module('ClientMileage')
local ClientSeatbelt = DisDev.module('ClientSeatbelt')
local ClientCruise = DisDev.module('ClientCruise')
local ClientIndicators = DisDev.module('ClientIndicators')
local EnterWatch = DisDev.module('EnterWatch')
local FuelChargers = DisDev.module('FuelChargers')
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
    FuelChargers.refresh(true) -- placed chargers and their options (again after a restart of ox_target)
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
    ClientSeatbelt.start()
    ClientCruise.start()
    ClientIndicators.start()
end

ClientSettings.onChange(function(c)
    SeatOptions.applyNoShuffle()
    TrunkTarget.refreshOxStorage()
    FuelPump.refreshBlips()
    FuelChargers.refresh() -- positions or models changed (or fuel turned on / off)
    if pumpModelsKey() ~= pumpsKey then
        FuelPump.addOptions()
        pumpsKey = pumpModelsKey()
    end
    ClientKeys.refresh()
    ClientKeys.refreshAliases()
    if not c.fuel and FuelPump.pump() then
        FuelPump.drop()
    end
    ClientSeatbelt.watch() -- ejection or exit block turned on or off
    if not c.cruise then
        ClientCruise.stop(true)
    end
    ClientIndicators.watch() -- indicators turned on or off
    EnterWatch.refreshFlag() -- keys or theft turned on or off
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
    FuelChargers.stop()
    FuelClient.stop()
    ClientKeys.stop()
    ClientTheft.stop()
    ClientBeacon.stop()
    ClientMileage.stop()
    EnterWatch.stop()
    ClientSeatbelt.stop()
    ClientCruise.shutdown()
    ClientIndicators.stop()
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
    ClientMileage.onSeat(seat) -- the counter shows a few seconds (client/mileage.lua)
    SetTimeout(0, ClientCruise.onVehicle) -- another seat: the cruise control stops
    SetTimeout(0, ClientIndicators.onVehicle) -- driver seat taken or left: watch of the lights
end)
-- first value of the counter written by the server just after taking the wheel
---@diagnostic disable-next-line: param-type-mismatch
AddStateBagChangeHandler(K.STATE_MILEAGE, nil, function(bagName, _, value)
    ClientMileage.onBag(bagName, value)
end)

-- DisDev HUD started or stopped: one display only (client/settings.lua)
ClientSettings.onHud(function(shown)
    if shown then
        ClientMileage.stop()
    end
    ClientBeacon.redraw()
end)

-- a new ped (model change, respawn) loses its config flags
lib.onCache('ped', function()
    SetTimeout(0, EnterWatch.refreshFlag)
end)

-- beacon of a stolen vehicle on the HUD of its occupants (client/beacon.lua); cache.vehicle is set after this event
lib.onCache('vehicle', function()
    SetTimeout(0, ClientBeacon.refresh)
    SetTimeout(0, ClientSeatbelt.onVehicle) -- unbuckled on leaving, watch of the car (client/seatbelt.lua)
    SetTimeout(0, ClientCruise.onVehicle) -- out of the vehicle: the cruise control stops
    SetTimeout(0, ClientIndicators.onVehicle) -- lights of the vehicle taken applied, watch of the driver
end)
-- cruise control and indicators of every vehicle, written by the server only (client/cruise.lua, client/indicators.lua)
---@diagnostic disable-next-line: param-type-mismatch
AddStateBagChangeHandler(K.STATE_CRUISE, nil, function(bagName, _, value)
    ClientCruise.onBag(bagName, value)
end)
---@diagnostic disable-next-line: param-type-mismatch
AddStateBagChangeHandler(K.STATE_INDICATORS, nil, function(bagName, _, value)
    ClientIndicators.onBag(bagName, value)
end)
-- seatbelt of this player, written by the server only
AddStateBagChangeHandler(K.STATE_BELT, ('player:%d'):format(cache.serverId), function(_, _, value)
    ClientSeatbelt.onBag(value)
end)
---@diagnostic disable-next-line: param-type-mismatch
AddStateBagChangeHandler(K.STATE_BEACON, nil, function(bagName)
    ClientBeacon.onBag(bagName)
end)

RegisterNetEvent(K.EVENT .. 'pump:back', function(reason)
    FuelPump.drop(reason)
end)

RegisterNetEvent(K.EVENT .. 'fuel:done', function(result, reason)
    FuelRefuel.done(type(result) == 'table' and result or nil, reason)
end)

-- export for the other scripts (docs/API-COMPAT.md): is this player hidden in a trunk?
exports('IsInTrunk', function()
    return TrunkInside.active()
end)
