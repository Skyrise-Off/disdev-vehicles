-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Server life: start, settings applied live, other fuel scripts followed, stop. No loop at rest: the trunk watch runs
-- only while somebody is inside a trunk, the nozzle watch only while somebody holds one.
local ServerSettings = DisDev.module('ServerSettings')
local TrunkActions = DisDev.module('TrunkActions')
local Trunks = DisDev.module('Trunks')
local TargetDefaults = DisDev.module('TargetDefaults')
local Doors = DisDev.module('Doors')
local FuelCompat = DisDev.module('FuelCompat')
local FuelState = DisDev.module('FuelState')
local Stations = DisDev.module('FuelStations')
local Sessions = DisDev.module('FuelSessions')
local Center = DisDev.module('Center')
local Keys = DisDev.module('Keys')
local Theft = DisDev.module('Theft')
local ProvenVehicles = DisDev.module('ProvenVehicles')
local KeysCompat = DisDev.module('KeysCompat')
local Inv = DisDev.module('Inv')
local Items = DisDev.module('Items')
local Rate = DisDev.module('Rate')
local Mileage = DisDev.module('Mileage')
local PlateChange = DisDev.module('PlateChange')
local MileageCompat = DisDev.module('MileageCompat')
local Seatbelt = DisDev.module('Seatbelt')
local DriveAids = DisDev.module('DriveAids')
local ServerTakeover = DisDev.module('ServerTakeover')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local SWEEP_MS = 60000
local fuelLogged = nil ---@type string? other fuel script already written in the console
local keysLogged = nil ---@type string? reason our keys are off, already written in the console
local usable = {} ---@type table<string, boolean> key item names made usable
-- frameworks: the `ensure` order does not matter, their start (re)applies what needs them
local FRAMEWORKS = { es_extended = true, ['qb-core'] = true, qbx_core = true }

DisDev.running = false -- true from the start of this resource to its stop (the trunk callbacks refuse outside)

---Our fuel runs: setting on and no other fuel script.
---@return boolean
function DisDev.fuelActive()
    return ServerSettings.runtime('fuelActive') == true
end

---Sets the storage hook of the inventory (again): the lock and lid rules of the settings, and always the stashes of
---the trunks the game cannot open (server/trunk_actions.lua: a vehicle of that plate within reach).
local function applyStashHook()
    Inv.removeTrunkStash()
    if DisDev.running then
        Inv.onTrunkStash(TrunkActions.stashAllowed)
    else
        Fw.resolveTodo('trunk_stash_hook') -- nothing left to protect
    end
end

---Who runs the fuel: us (setting on, no other script), another script (relay) or nobody.
local function applyFuel()
    local other = FuelCompat.detect()
    local active = DisDev.S.Fuel.enabled and not other
    local was = DisDev.fuelActive()
    ServerSettings.setRuntime('fuelOwner', other)
    ServerSettings.setRuntime('fuelActive', active)
    if was and not active then
        Sessions.closeAll() -- money not used goes back
        Stations.hangAll()
    end
    if other and other ~= fuelLogged then
        DisDev.info(('fuel handled by %s: our fuel is off, our exports relay to it'):format(other))
    end
    fuelLogged = other
end

---Who runs the vehicle keys: us (setting on, an inventory that reads metadata, no other key script), another key
---script (its HasKeys answers the trunk lock) or nobody (owner rule of the trunk).
local function applyKeys()
    local other = KeysCompat.detect()
    local supported = Inv.keysSupported()
    local active = DisDev.running and DisDev.S.Keys.enabled and supported and not other
    local was = Keys.active()
    ServerSettings.setRuntime('keysOwner', other)
    ServerSettings.setRuntime('keysActive', active == true)
    if was and not active then
        Keys.unlockAll()
    end
    KeysCompat.refreshAliases()
    local item = DisDev.S.Keys.item
    Items.declare(active and item or nil, Items.clonerOf(DisDev.S)) -- installs itself through disdev_core
    if active and not usable[item] then
        usable[item] = Inv.registerUsable(item, function(src, slot)
            if DisDev.running and DisDev.S.Keys.item == item then
                Keys.useSlot(src, slot)
            end
        end)
    end
    local reason = other and ('keys handled by %s: our keys are off'):format(other)
        or (DisDev.S.Keys.enabled and not supported and 'keys off: no inventory with item metadata (ox_inventory)')
        or nil
    if reason and reason ~= keysLogged then
        DisDev.info(reason)
    end
    keysLogged = reason
end

ServerSettings.onChange(function(before, after)
    if not DisDev.running then
        return
    end
    if before.Trunk.lock and not after.Trunk.lock then
        Trunks.unlockAll()
    end
    local b, a = before.Trunk, after.Trunk
    if b.lock ~= a.lock or b.lockBlocksStash ~= a.lockBlocksStash or b.stashNeedsLid ~= a.stashNeedsLid then
        applyStashHook()
    end
    if before.Doors.enabled ~= after.Doors.enabled then
        TargetDefaults.apply(after.Doors.enabled)
    end
    if before.Fuel.enabled ~= after.Fuel.enabled then
        applyFuel()
    end
    local bt, at = before.Theft, after.Theft
    if
        before.Keys.enabled ~= after.Keys.enabled
        or before.Keys.item ~= after.Keys.item
        or bt.enabled ~= at.enabled
        or bt.clone ~= at.clone
        or bt.clonerItem ~= at.clonerItem
    then
        applyKeys() -- also declares the item of the key cloner again
    end
    local bm, am = before.Mileage, after.Mileage
    if bm.enabled ~= am.enabled or bm.source ~= am.source then
        Mileage.apply()
    end
    if before.Seatbelt.enabled ~= after.Seatbelt.enabled then
        Seatbelt.apply()
    end
    if before.Cruise.enabled ~= after.Cruise.enabled or before.Indicators.enabled ~= after.Indicators.enabled then
        DriveAids.apply()
    end
    if before.Cruise.enabled ~= after.Cruise.enabled or before.Seatbelt.enabled ~= after.Seatbelt.enabled then
        SetTimeout(0, ServerTakeover.scan) -- esx_cruisecontrol stopped while ours run, started again when both are off
    end
end)

local function start()
    DisDev.running = true
    if GetConvar('sv_stateBagStrictMode', 'false') ~= 'true' then
        DisDev.warn(
            'sv_stateBagStrictMode is off: clients can write state bags. Trunk locks stay safe (server memory), but the '
                .. 'fuel level (state "fuel") can be written by the client that simulates a vehicle: add '
                .. '`setr sv_stateBagStrictMode true` to server.cfg'
        )
    end
    ServerSettings.setRuntime('oxInventory', Inv.started())
    applyFuel()
    applyKeys()
    ServerSettings.refresh()
    TargetDefaults.apply(DisDev.S.Doors.enabled)
    TrunkActions.register()
    Doors.register()
    FuelState.register()
    Stations.register()
    Sessions.register()
    Keys.register()
    Theft.register()
    applyStashHook()
    Center.register()
    Mileage.start() -- creates its table, then counts
    PlateChange.start() -- creates its table, loads the plate changes of the last 90 days
    Seatbelt.apply()
    DriveAids.apply() -- cruise control and indicators (GlobalState flags)
    SetTimeout(0, ServerTakeover.scan) -- known competing scripts stopped (never from inside a start event)
    CreateThread(function()
        while DisDev.running do
            Wait(SWEEP_MS)
            Rate.sweep(SWEEP_MS)
            Theft.sweep()
            PlateChange.sweep()
        end
    end)
end

AddEventHandler('onResourceStart', function(resource)
    if resource == DisDev.Resource then
        start()
        return
    end
    if not DisDev.running then
        return
    end
    if resource == 'ox_inventory' then
        ServerSettings.setRuntime('oxInventory', true)
        Inv.forgetFrontStorage()
        applyStashHook() -- its hooks were lost with it
        applyKeys()
        Items.sync() -- its item list was read again (and our picture hook lost)
        PlateChange.retryAll() -- trunk storages that could not follow a plate change yet
    elseif FRAMEWORKS[resource] then
        usable = {} -- the usable items of the framework were lost with it (or never set: it started after us)
        applyKeys()
        Items.sync()
    elseif resource == 'qb-inventory' or resource == 'disdev_core' then
        Items.sync()
    elseif FuelCompat.watches(resource) then
        applyFuel()
    elseif resource == 'oxmysql' then
        Mileage.start()
        PlateChange.start()
        Items.sync()
    elseif MileageCompat.watches(resource) then
        SetTimeout(1000, Mileage.apply) -- its exports answer once its files ran
    elseif KeysCompat.watches(resource) then
        applyKeys()
    elseif ServerTakeover.watches(resource) then
        SetTimeout(0, ServerTakeover.scan) -- never stopped from inside its own start event
    elseif KeysCompat.aliasName(resource) then
        KeysCompat.refreshAliases() -- a resource named like an imitated script answers itself
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource == DisDev.Resource then
        DisDev.running = false
        Sessions.closeAll()
        Stations.hangAll()
        Trunks.stopAll()
        Keys.stopAll()
        Theft.stopAll() -- beacons on the vehicles cleared
        Mileage.stop() -- metres not saved yet sent to the base
        Seatbelt.stop() -- every seatbelt state cleared
        DriveAids.stop() -- cruise controls and indicators cleared
        ServerTakeover.restore() -- the scripts we stopped are started again
        TrunkActions.closeStashes() -- our stashes never stay open without their hooks
        Inv.removeTrunkStash()
        Fw.resolveTodo('trunk_stash_hook')
        TargetDefaults.stop()
        return
    end
    if not DisDev.running then
        return
    end
    if resource == 'ox_inventory' then
        ServerSettings.setRuntime('oxInventory', false)
        SetTimeout(0, applyKeys)
    elseif resource == 'disdev_core' then
        Items.sync() -- we install our items ourselves again
    elseif FuelCompat.watches(resource) then
        SetTimeout(0, applyFuel) -- the state of the stopped resource is read after this event
    elseif resource == 'oxmysql' then
        Mileage.dbStopped()
        PlateChange.dbStopped()
    elseif MileageCompat.watches(resource) then
        SetTimeout(0, Mileage.apply)
    elseif KeysCompat.watches(resource) then
        SetTimeout(0, applyKeys)
    elseif ServerTakeover.watches(resource) then
        SetTimeout(0, ServerTakeover.scan) -- the state of the stopped resource is read after this event
    elseif KeysCompat.aliasName(resource) then
        SetTimeout(0, KeysCompat.refreshAliases)
    end
end)

AddEventHandler('playerDropped', function()
    FuelState.dropped(source)
    Theft.onDropped(source)
    TrunkActions.forgetGrant(source)
    Seatbelt.onDropped(source)
    if DisDev.running then
        Trunks.onDropped(source)
    end
end)

Fw.onPlayerLoaded(function(src)
    if DisDev.running then
        Trunks.onLoaded(src)
        PlateChange.onLoaded(src) -- his keys of a plate changed while he was away follow it
    end
end)

-- foreign trunk state bag written by a client (servers without sv_stateBagStrictMode): the server memory wins
---@diagnostic disable-next-line: param-type-mismatch
AddStateBagChangeHandler(K.STATE_NO_TRUNK, nil, function(bagName, _, value)
    if DisDev.running then
        Trunks.onForeignBag(bagName, value)
    end
end)

exports('SetTrunkForeign', Trunks.setForeign)

-- seatbelt state bag written by a client (servers without sv_stateBagStrictMode): the server memory wins
---@diagnostic disable-next-line: param-type-mismatch
AddStateBagChangeHandler(K.STATE_BELT, nil, function(bagName, _, value)
    if DisDev.running then
        Seatbelt.onBag(bagName, value)
    end
end)

-- cruise control and indicators written by a client (servers without sv_stateBagStrictMode): the server memory wins
---@diagnostic disable-next-line: param-type-mismatch
AddStateBagChangeHandler(K.STATE_CRUISE, nil, function(bagName, key, value)
    if DisDev.running then
        DriveAids.onBag(bagName, key, value)
    end
end)
---@diagnostic disable-next-line: param-type-mismatch
AddStateBagChangeHandler(K.STATE_INDICATORS, nil, function(bagName, key, value)
    if DisDev.running then
        DriveAids.onBag(bagName, key, value)
    end
end)

-- lock state bag written by a client (servers without sv_stateBagStrictMode): the server memory wins
---@diagnostic disable-next-line: param-type-mismatch
AddStateBagChangeHandler(K.STATE_LOCKED, nil, function(bagName, _, value)
    if DisDev.running then
        Trunks.onLockBag(bagName, value)
    end
end)

AddEventHandler('entityCreated', function(entity)
    -- a vehicle spawned and deleted in the same frame arrives here already gone (« invalid entity »)
    if DisDev.running and DoesEntityExist(entity) then
        Keys.onCreated(entity) -- time and first owner of every vehicle (rules R2 / R4 of a key claim)
        if GetEntityType(entity) == 2 then
            SetTimeout(K.CREATED_READ_MS, function() -- a plate or lock set by the server right after the creation
                if DisDev.running and DoesEntityExist(entity) then
                    Trunks.onCreated(entity) -- its plate is noted now, not at the first action (lesson of 13/12)
                    Theft.onCreated(entity) -- a parked car of the street left « breakable » becomes locked
                end
            end)
        end
    end
end)

AddEventHandler('entityRemoved', function(entity)
    FuelState.forget(entity)
    DriveAids.onRemoved(entity)
    if DisDev.running then
        Trunks.onEntityRemoved(entity)
        Keys.onRemoved(entity)
        Theft.onRemoved(entity)
        TrunkActions.onRemoved(entity)
        ProvenVehicles.forget(entity)
        Mileage.onRemoved(entity)
    end
end)

-- door lock state bag written by a client (servers without sv_stateBagStrictMode): the server memory wins
---@diagnostic disable-next-line: param-type-mismatch
AddStateBagChangeHandler(K.STATE_VEH_LOCKED, nil, function(bagName, _, value)
    if DisDev.running then
        Keys.onLockBag(bagName, value)
    end
end)

-- exports for the other scripts (docs/API-COMPAT.md), read from the server memory
exports('IsInTrunk', function(playerId)
    return Trunks.inside(tonumber(playerId) or -1) ~= nil
end)
exports('GetTrunkOccupant', function(netId)
    return Trunks.occupant(tonumber(netId) or -1)
end)
exports('IsTrunkLocked', function(netId)
    local entity = NetworkGetEntityFromNetworkId(tonumber(netId) or 0)
    return entity ~= 0 and Trunks.isLocked(entity)
end)

-- keys (docs/API-COMPAT.md): a server script is trusted, the rules of a remise still apply (no key twice)
exports('GiveKey', function(playerId, vehicle)
    local entity = Keys.vehicleFrom(vehicle)
    if not entity then
        return false, 'no_vehicle'
    end
    return Keys.issue(math.tointeger(tonumber(playerId)) or -1, entity, 'export')
end)
exports('GiveDuplicateKey', function(playerId, plate)
    return Keys.duplicate(math.tointeger(tonumber(playerId)) or -1, plate, 'export')
end)
exports('HasKey', function(playerId, vehicleOrPlate)
    local src = math.tointeger(tonumber(playerId)) or -1
    if type(vehicleOrPlate) == 'string' then
        return Keys.hasPlate(src, vehicleOrPlate)
    end
    local entity = Keys.vehicleFrom(vehicleOrPlate)
    local plate = entity and Keys.judgedPlate(entity)
    return plate ~= nil and Keys.carries(src, entity --[[@as integer]], plate)
end)
exports('CanStartEngine', function(playerId, vehicle)
    return Keys.canStartEngine(playerId, vehicle)
end)
exports('ToggleEngine', function(playerId, vehicle, on)
    return Keys.toggleEngine(playerId, vehicle, on)
end)
exports('RemoveKey', function(playerId, plate)
    return Keys.removeOne(math.tointeger(tonumber(playerId)) or -1, plate, 'export')
end)
exports('SetVehicleLocked', function(vehicle, state)
    local entity = Keys.vehicleFrom(vehicle)
    if not entity then
        return false
    end
    Keys.setLocked(entity, state == true, nil)
    TrunkActions.followDoors(entity, state == true, nil) -- central locking: the trunk follows the doors
    return true
end)
exports('IsVehicleLocked', function(vehicle)
    local entity = Keys.vehicleFrom(vehicle)
    return entity ~= nil and Keys.isLocked(entity)
end)
-- server export of a key item pasted with server.export = 'disdev_vehicles.useKey' (install doc before 12/12; the item
-- installed by disdev_core and install/ox_items.lua use ESX.RegisterUsableItem instead): ox_inventory asks it
-- before the use; false = nothing else happens (no animation, nothing consumed), the toggle runs in its own thread
exports('useKey', function(event, _, inventory, slot)
    if GetInvokingResource() ~= 'ox_inventory' or event ~= 'usingItem' or type(inventory) ~= 'table' then
        return false
    end
    local src = math.tointeger(inventory.id)
    if src and src > 0 then
        CreateThread(function()
            Keys.useSlot(src, slot)
        end)
    end
    return false
end)
