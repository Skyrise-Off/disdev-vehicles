-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Door locks on the client, on the REAL files (bugs of 18/12):
--   * a vehicle whose doors were locked one by one reads « partial » (11) as a whole: the lock readers take the
--     driver door, so an unlocked car never keeps the « Déverrouiller » prompt nor hides « Ouvrir » / F;
--   * the trunk guard never locks the lid on its own (that is what left the vehicles « partial ») and puts back a
--     whole status on a vehicle left « partial »;
--   * a locked car is never entered with F through a broken or open window: the « no forced entry » ped flag is on
--     while keys or theft rules are on, on every new ped, and off at stop;
--   * one display only: with DisDev HUD running (GlobalState.disdevHudActive), no chip of ours (mileage, beacon), and
--     the beacon chip comes back when the HUD stops;
--   * charging stations: placed as local objects (never networked) only near the player, options through
--     addLocalEntity, removed on leaving and at stop, the cable asked to the server with kind 'charger'.
-- Mutants on each rule.
-- Run from the resource root: lua tests/lua/locks.lua [report]
local Stubs = dofile('tests/lua/stubs.lua')
local check = Stubs.check

local PARTIAL, FLAG = 11, 448
---@diagnostic disable-next-line: duplicate-set-field
table.wipe = table.wipe or function(t)
    for k in pairs(t) do
        t[k] = nil
    end
    return t
end

local needed = {
    ['shared/init.lua'] = true,
    ['shared/constants.lua'] = true,
    ['shared/factory.lua'] = true,
    ['shared/key_rules.lua'] = true,
    ['shared/vehicle_layouts.lua'] = true,
    ['shared/settings.lua'] = true,
    ['bridge/client/framework.lua'] = true,
    ['client/settings.lua'] = true,
    ['client/doors.lua'] = true,
    ['client/trunk_guard.lua'] = true,
    ['client/enter_watch.lua'] = true,
    ['client/mileage.lua'] = true,
    ['client/beacon.lua'] = true,
    ['client/target_options.lua'] = true,
    ['client/fuel_pump.lua'] = true,
    ['client/fuel_chargers.lua'] = true,
}

-- objects placed by the chargers (handles from 9000)
local objects, nextObject, created = {}, 9000, {}
function CreateObjectNoOffset(model, x, y, z, network)
    nextObject = nextObject + 1
    objects[nextObject] = { model = model, x = x, y = y, z = z, network = network }
    created[#created + 1] = nextObject
    return nextObject
end
function SetEntityHeading(entity, h)
    if objects[entity] then
        objects[entity].h = h
    end
end
function FreezeEntityPosition(entity, on)
    if objects[entity] then
        objects[entity].frozen = on
    end
end
function DeleteEntity(entity)
    objects[entity] = nil
end
function SetEntityVisible(entity, on)
    if objects[entity] then
        objects[entity].visible = on
    end
end
function SetEntityCollision(entity, on)
    if objects[entity] then
        objects[entity].collision = on
    end
end
function TaskTurnPedToFaceEntity() end
function GetPlayerServerId(player)
    return player -- the stubs use the server id as player index
end
lib.progressBar = function()
    return true -- the card inserted
end
local points = {}
lib.points = {
    new = function(data)
        local point = data
        point.remove = function(self)
            self.removed = true
        end
        points[#points + 1] = point
        return point
    end,
}
lib.requestModel = function(model)
    return model
end

-- natives of the client used by the files under test
local individual = {} ---@type table<integer, table<integer, integer>>
local individualCalls = 0
local flags = {} ---@type table<integer, table<integer, boolean>>
function GetVehicleIndividualDoorLockStatus(vehicle, door)
    return (individual[vehicle] or {})[door] or 0
end
function SetVehicleIndividualDoorsLocked(vehicle, door, status)
    individualCalls = individualCalls + 1
    individual[vehicle] = individual[vehicle] or {}
    individual[vehicle][door] = status
    Stubs.vehicles[vehicle].lock = PARTIAL -- what the game does (checked in game 18/12)
end
function SetPedConfigFlag(ped, flag, on)
    flags[ped] = flags[ped] or {}
    flags[ped][flag] = on
end
function GetVehicleDoorAngleRatio()
    return 0.0
end
local nui = {}
function SendNUIMessage(msg)
    nui[#nui + 1] = msg
end
function NetworkGetEntityIsNetworked()
    return true
end
function NetworkDoesNetworkIdExist(netId)
    return Stubs.vehicles[netId + 5000] ~= nil
end
function NetToVeh(netId)
    return Stubs.vehicles[netId + 5000] and netId + 5000 or 0
end
function NetworkGetNetworkIdFromEntity(entity)
    return entity - 5000
end
function DoesEntityExist(entity)
    return Stubs.vehicles[entity] ~= nil or objects[entity] ~= nil or entity == 1001 or entity == 1002
end
local stubCoords = GetEntityCoords
function GetEntityCoords(entity)
    local o = objects[entity]
    if o then
        return vector3(o.x, o.y, o.z)
    end
    return stubCoords(entity)
end
-- every other native of the game: does nothing (LuaLS checks that each one exists)
setmetatable(_G, {
    __index = function(_, name)
        if type(name) == 'string' and name ~= 'DisDev' and name ~= 'Config' and name:match('^%u%a+$') then
            return function() end
        end
    end,
})

---@param replace table?
---@return table<string, boolean>
local function facts(replace)
    local files = setmetatable({}, {
        __index = function(_, path)
            if replace and replace[path] then
                return replace[path]
            end
            return not needed[path] and '' or nil
        end,
    })
    Stubs.players, Stubs.vehicles = {}, {}
    Stubs.player(1, {})
    individual, individualCalls, flags = {}, 0, {}
    cache.ped, cache.vehicle, cache.seat = 1001, nil, nil
    local view = { rev = 1, keys = { active = true }, theft = { enabled = true } }
    GlobalState = { disdevVehicles = view }
    local ns = Stubs.load('client', files)
    GlobalState.disdevVehicles = view
    Stubs.bagChanged('global', 'disdevVehicles', view)
    local f = {}
    local Doors, Guard, Watch = ns.Doors, ns.TrunkGuard, ns.EnterWatch

    -- reader: partial = the driver door
    local car = Stubs.vehicle(30, { lock = PARTIAL })
    individual[car] = { [0] = 1 }
    f.partialUnlocked = Doors.lockStatus(car) == 1
    individual[car][0] = 2
    f.partialLocked = Doors.lockStatus(car) == 2
    individual[car][0] = 0
    f.partialUnset = Doors.lockStatus(car) == 1
    Stubs.vehicles[car].lock = 7
    f.wholeKept = Doors.lockStatus(car) == 7

    -- trunk guard: never a lid locked on its own, a « partial » vehicle healed by its owner
    Stubs.vehicles[car].lock = 2
    Guard.onLocked('entity:30', true)
    Stubs.advance(1500)
    f.noLidLock = individualCalls == 0 and Stubs.vehicles[car].lock == 2
    Stubs.vehicles[car].lock = PARTIAL
    individual[car] = { [0] = 1 }
    Guard.onLocked('entity:30', nil)
    f.healed = Stubs.vehicles[car].lock == 1
    local foreign = Stubs.vehicle(31, { lock = PARTIAL, owner = 2 })
    individual[foreign] = { [0] = 1 }
    Guard.onLocked('entity:31', nil)
    f.foreignLeft = Stubs.vehicles[foreign].lock == PARTIAL -- only the network owner sets the lock

    -- « no forced entry » flag: a locked car is never entered with F through an open window
    Watch.start()
    f.flagOn = flags[1001] and flags[1001][FLAG] == true
    cache.ped = 1002
    Watch.refreshFlag()
    f.flagNewPed = flags[1002] and flags[1002][FLAG] == true and flags[1001][FLAG] == false
    view = { rev = 2, keys = { active = false }, theft = { enabled = false } }
    GlobalState.disdevVehicles = view
    Stubs.bagChanged('global', 'disdevVehicles', view)
    Watch.refreshFlag()
    f.flagOffWhenUnused = flags[1002][FLAG] == false
    view = { rev = 3, keys = { active = true }, theft = { enabled = false } }
    GlobalState.disdevVehicles = view
    Stubs.bagChanged('global', 'disdevVehicles', view)
    Watch.refreshFlag()
    f.flagKeysOnly = flags[1002][FLAG] == true
    Watch.stop()
    f.flagOffAtStop = flags[1002][FLAG] == false
    cache.ped = 1001

    -- one display only: DisDev HUD running hides our chips
    view = { rev = 4, keys = { active = true }, theft = { enabled = true }, mileage = { active = true, show = true } }
    GlobalState.disdevVehicles = view
    Stubs.bagChanged('global', 'disdevVehicles', view)
    local driven = Stubs.vehicle(40, { lock = 1 })
    Stubs.vehicles[driven].state.disdevMileage = 1234
    Stubs.vehicles[driven].state.disdevBeacon = 'active'
    cache.vehicle, cache.seat = driven, -1
    local function lastOf(action)
        for i = #nui, 1, -1 do
            if nui[i].action == action then
                return nui[i].data
            end
        end
    end
    ns.ClientMileage.onSeat(-1)
    Stubs.advance(250)
    local chip = lastOf('mileage')
    f.mileageWithoutHud = chip ~= nil and chip.visible == true
    ns.ClientMileage.stop()
    Stubs.bagChanged('global', 'disdevHudActive', true)
    nui = {}
    ns.ClientMileage.onSeat(-1)
    Stubs.advance(250)
    chip = lastOf('mileage')
    f.mileageHiddenWithHud = chip == nil or chip.visible == false
    ns.ClientBeacon.refresh()
    chip = lastOf('beacon')
    f.beaconHiddenWithHud = chip ~= nil and chip.visible == false
    Stubs.bagChanged('global', 'disdevHudActive', nil)
    ns.ClientBeacon.redraw()
    chip = lastOf('beacon')
    f.beaconBackWithoutHud = chip ~= nil and chip.visible == true
    ns.ClientBeacon.stop()
    cache.vehicle, cache.seat = nil, nil

    -- charging stations placed by this resource
    objects, created, points = {}, {}, {}
    Stubs.targets.localEntity = {}
    local spots = { { x = 10.0, y = 20.0, z = 30.0, h = 90.0 }, { x = 500.0, y = 20.0, z = 30.0, h = 0.0 } }
    view = { rev = 5, fuel = { active = true, chargers = spots, extraChargers = {} } }
    GlobalState.disdevVehicles = view
    Stubs.bagChanged('global', 'disdevVehicles', view)
    local Chargers = ns.FuelChargers
    Chargers.refresh()
    f.chargerPointsOnly = #points == 2 and #created == 0 and points[1].distance == 120.0
    points[1].onEnter()
    local obj = created[1]
    local o = obj and objects[obj]
    f.chargerPlaced = o ~= nil
        and o.x == 10.0
        and o.h == 90.0
        and o.frozen == true
        and o.model == joaat('disdev_ev_charger')
    f.chargerNotNetworked = o ~= nil and o.network == false
    local opts = obj and Stubs.targets.localEntity[obj]
    f.chargerOptions = opts ~= nil and opts[1].name == 'disdev_vehicles:charger_take'
    local empty = created[2] and objects[created[2]]
    f.chargerPair = empty ~= nil
        and empty.model == joaat('disdev_ev_charger_empty')
        and o.visible == true
        and o.collision == true
        and empty.visible == false
        and empty.collision == false
        and Stubs.targets.localEntity[created[2]] ~= nil
    -- another player takes its plug: the charger without plug shown (his cable is the rope)
    Stubs.player(7, { x = 10.0, y = 20.0, z = 30.0 })
    Stubs.bagChanged('player:7', 'disdevFuelNozzle', { x = 10.0, y = 20.0, z = 30.0, kind = 'charger' })
    f.chargerSwapped = o.visible == false and empty.visible == true and empty.collision == true
    Stubs.bagChanged('player:7', 'disdevFuelNozzle', nil)
    f.chargerBack = o.visible == true and empty.visible == false
    -- the hose: as long as the distance plus a little slack (never 8 m piled up), never past the hose
    local len = ns.FuelPump.hoseLength
    f.hoseLength = math.abs(len(vec3(0, 0, 0), vec3(3, 0, 0)) - 3.61) < 1e-6
        and len(vec3(0, 0, 0), vec3(0, 0, 0)) == 0.5
        and len(vec3(0, 0, 0), vec3(20, 0, 0)) == 5.5
    Stubs.players[7] = nil
    Chargers.refresh()
    f.chargerKept = #points == 2 and objects[obj] ~= nil -- same settings: nothing rebuilt
    Stubs.clientCalls = {}
    ns.FuelPump.take({ entity = obj }, 'charger')
    local call = Stubs.clientCalls[1]
    f.cableAsked = call ~= nil and call.name == 'disdev_vehicles:pump:take' and call.args[2] == 'charger'
    points[1].onExit()
    f.chargerGone = objects[obj] == nil and Stubs.targets.localEntity[obj] == nil
    points[1].onEnter()
    Chargers.stop()
    f.chargersStopped = next(objects) == nil and points[1].removed and points[2].removed
    return f
end

local f = facts()
for name, value in pairs(f) do
    check('locks: ' .. name, value == true)
end

local function mutant(label, path, from, to, fact)
    local src = Stubs.read(path)
    local s, e = src:find(from, 1, true)
    check('mutant pattern found: ' .. label, s ~= nil)
    if s then
        local ok, m = pcall(facts, { [path] = src:sub(1, s - 1) .. to .. src:sub(e + 1) })
        check('mutant killed: ' .. label, not ok or m[fact] == false, not ok and tostring(m):sub(1, 80) or nil)
    end
end
mutant(
    'partial read as whole',
    'client/doors.lua',
    'if status == K.LOCK_PARTIAL then',
    'if false then',
    'partialUnlocked'
)
mutant(
    'heal removed',
    'client/trunk_guard.lua',
    'SetVehicleDoorsLocked(vehicle, Doors.lockStatus(vehicle))',
    '',
    'healed'
)
mutant(
    'heal by anyone',
    'client/trunk_guard.lua',
    'owned(vehicle) and GetVehicleDoorLockStatus',
    'GetVehicleDoorLockStatus',
    'foreignLeft'
)
mutant(
    'locked car entered by F',
    'client/enter_watch.lua',
    'SetPedConfigFlag(ped, K.PED_FLAG_NO_FORCED_ENTRY, want)',
    'SetPedConfigFlag(ped, K.PED_FLAG_NO_FORCED_ENTRY, false)',
    'flagOn'
)
mutant(
    'mileage chip over the HUD',
    'client/mileage.lua',
    'if ClientSettings.hudShows() then',
    'if false then',
    'mileageHiddenWithHud'
)
mutant('beacon chip over the HUD', 'client/beacon.lua', ' or ClientSettings.hudShows()', '', 'beaconHiddenWithHud')
mutant(
    'charger networked',
    'client/fuel_chargers.lua',
    'CreateObjectNoOffset(hash, c.x, c.y, c.z, false, false, false)',
    'CreateObjectNoOffset(hash, c.x, c.y, c.z, true, false, false)',
    'chargerNotNetworked'
)
mutant(
    'cable asked as a pump',
    'client/fuel_pump.lua',
    "'pump:take', false, pump, kind)",
    "'pump:take', false, pump)",
    'cableAsked'
)
mutant('charger kept on leaving', 'client/fuel_chargers.lua', '                unplace(index)\n', '', 'chargerGone')
mutant(
    'charger never shown without its plug',
    'client/fuel_chargers.lua',
    'local used = FuelPump.inUse(GetEntityCoords(pair.full))',
    'local used = false',
    'chargerSwapped'
)
mutant('flag kept at stop', 'client/enter_watch.lua', '    EnterWatch.refreshFlag(true)\n', '', 'flagOffAtStop')

Stubs.finish()
