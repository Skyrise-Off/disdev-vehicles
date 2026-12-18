-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Client side on the REAL files: seat layouts of the doors, fuel rules (prices, litres, French texts), the LegacyFuel
-- exports answered through the export events of FiveM (and left to a real LegacyFuel), the aliases of its family,
-- the state `fuel` of the server written to the native of the game, the relay when another fuel script runs.
-- Run from the resource root: lua tests/lua/client.lua [report]
local Stubs = dofile('tests/lua/stubs.lua')
local check = Stubs.check

-- natives of the client used by the files under test
local natives = { fuelLevel = {}, decor = {} }
function SetVehicleFuelLevel(vehicle, level)
    natives.fuelLevel[vehicle] = level
end
function GetVehicleFuelLevel(vehicle)
    return natives.fuelLevel[vehicle] or 65.0
end
function DecorSetFloat(vehicle, _, level)
    natives.decor[vehicle] = level
end
function DecorRegister() end
function DecorIsRegisteredAsType()
    return true
end
function NetworkGetEntityIsNetworked()
    return true
end
function GetGamePool(pool)
    return pool == 'CVehicle' and GetAllVehicles() or {}
end
function NetworkGetNetworkIdFromEntity(entity)
    return entity - 5000
end
function SetFuelConsumptionState() end
function SetFuelConsumptionRateMultiplier() end
function GetVehicleHandlingFloat()
    return 65.0
end
function DoesVehicleUseFuel()
    return true
end
function PlayerPedId()
    return 1001
end
function PlayerId()
    return 1
end
-- every other native of the game: does nothing (LuaLS checks that each one exists)
setmetatable(_G, {
    __index = function(_, name)
        if type(name) == 'string' and name ~= 'DisDev' and name ~= 'Config' and name:match('^%u%a+$') then
            return function() end
        end
    end,
})

---@param fuel table settings of the server for `fuel`
local storageOn = true
local function publish(fuel)
    local value = {
        rev = (GlobalState.disdevVehicles and GlobalState.disdevVehicles.rev or 0) + 1,
        doors = { enabled = true, cargo = true },
        seats = { choose = true, noShuffle = true },
        trunk = { enter = true, lock = true, storage = storageOn, classes = { 0, 1 }, denied = {} },
        fuel = fuel,
    }
    GlobalState.disdevVehicles = value
    Stubs.bagChanged('global', 'disdevVehicles', value)
end

-- seats ------------------------------------------------------------------------------------------------------------
Stubs.load('client')
local Seats = DisDev.Seats
check(
    'seat bones of the game',
    Seats.boneName(-1) == 'seat_dside_f'
        and Seats.boneName(2) == 'seat_pside_r'
        and Seats.boneName(3) == 'seat_dside_r1'
        and Seats.boneName(6) == 'seat_pside_r2'
)
local function y(map)
    return function(key)
        return map[key]
    end
end
local sedan = Seats.layout(4, y({ [1] = -0.5, [2] = -0.5 }), y({ door_dside_r = 0.0, door_pside_r = 0.0 }), function()
    return false
end)
check('sedan: each rear door gives its seat', Seats.reach(sedan, 1) == 'side' and Seats.reach(sedan, 2) == 'side')
local van = Seats.layout(
    8,
    y({ [1] = -0.5, [2] = -0.5, [3] = -1.0, [4] = -1.0, [5] = -1.5, [6] = -1.5 }),
    y({ door_dside_r = -2.5, door_pside_r = -2.5 }),
    function()
        return false
    end
)
check('van: the doors at the back give every rear seat', van.back == true and Seats.reach(van, 6) == 'back')
local bus = Seats.layout(
    6,
    y({ [1] = -0.5, [2] = -0.5, [3] = -1.0, [4] = -1.0 }),
    y({ door_dside_r = 0.0, door_pside_r = 0.0 }),
    function()
        return false
    end
)
check('one side door, two seats on that side: a list', Seats.reach(bus, 1) == 'list' and Seats.reach(bus, 3) == 'list')
local coupe = Seats.layout(4, y({ [1] = -0.5, [2] = -0.5 }), y({}), function()
    return false
end)
check('no rear door (coupe): rear seats not reached by a door', Seats.reach(coupe, 1) == nil)
Seats.summarise(sedan)
Seats.summarise(van)
Seats.summarise(bus)
Seats.summarise(coupe)
check('summary: sedan = each rear seat by its side door', sedan.variant[1] == 'side' and sedan.variant[2] == 'side')
check('summary: van = every rear seat from the back', van.variant[1] == 'back' and van.variant[6] == 'back')
check('summary: bus = several seats per side door', bus.variant[1] == 'list' and bus.variant[3] == 'list')
check('summary: coupe = no rear seat reached (no option)', coupe.variant[1] == nil and #coupe.benches == 0)
local stockade = Seats.summarise(
    Seats.layout(8, y({ [1] = -0.5, [2] = -0.5, [3] = -1.0, [4] = -1.0 }), y({ door_dside_r = -2.5 }), function(i)
        return i == 6 -- a turret seat
    end)
)
check(
    'summary: seats without bone reached from the back are benches, turret never offered',
    stockade.variant[5] == 'bench' and stockade.variant[6] == nil and #stockade.benches == 1
)
local MIN, MAX = { x = -1.0, y = -2.5, z = -0.5 }, { x = 1.0, y = 2.5, z = 1.5 }
local function pointOf(layout, index, seat)
    return { Seats.entryPoint(layout, index, seat, MIN, MAX) }
end
local left, right = pointOf(van, 3, { x = -0.4, y = -1.0, z = 0.3 }), pointOf(van, 4, { x = 0.4, y = -1.0, z = 0.3 })
check(
    'entry point: rear left row 2 on the left side of the body at its row, rear right on the right side',
    left[1] == -1.0 and left[2] == -1.0 and left[3] == 0.3 and right[1] == 1.0 and right[2] == -1.0
)
local bench = pointOf(stockade, 5, nil)
check('entry point: a bench seat at the back of the vehicle', bench[1] == 0.0 and bench[2] == -2.5 and bench[3] == 0.5)
check('entry point: a seat no door reaches has none', pointOf(coupe, 1, { x = -0.4, y = -0.5, z = 0.3 })[1] == nil)

-- fuel rules -------------------------------------------------------------------------------------------------------
local R = DisDev.FuelRules
check('missing litres', R.missing(50, 65) == 32.5 and R.missing(120, 65) == 0)
check('price rounded up to the dollar', R.price(32.5, 2.0) == 65 and R.price(0.2, 2.0) == 1 and R.price(0, 2.0) == 0)
check('what a balance pays (whole litres... tenth of a litre)', R.affordable(20, 2.0) == 10)
check('French texts (no-break space before $)', R.litresText(32.5) == '32,5' and R.unitText(2) == '2,00\u{a0}$')
check('thousands with a no-break space', R.moneyText(12500) == '12\u{a0}500\u{a0}$')
check(
    'money text: 0, 3 digits, millions, negative and decimals',
    R.moneyText(0) == '0\u{a0}$'
        and R.moneyText(999) == '999\u{a0}$'
        and R.moneyText(1250000) == '1\u{a0}250\u{a0}000\u{a0}$'
        and R.moneyText(-5) == '0\u{a0}$'
        and R.moneyText(65.7) == '65\u{a0}$'
)
check(
    'refusal texts: known key formatted, forged key = generic text',
    DisDev.text('fuel_no_money', '2 $') == Stubs.fr.fuel_no_money:format('2 $')
        and DisDev.text('not a key') == Stubs.fr.err_generic
        and DisDev.text({}) == Stubs.fr.err_generic
)
check(
    'plates trimmed, empty plate = nil',
    DisDev.trimPlate('  AB 123  ') == 'AB 123' and DisDev.trimPlate('        ') == nil and DisDev.trimPlate(5) == nil
)
check('level after pouring', math.abs(R.levelAfter(50, 6.5, 65) - 60) < 1e-6)
check('consumption multiplier of the game for 60 min', math.abs(R.multiplier(60) - 7.0) < 1e-6)

-- exports and LegacyFuel ------------------------------------------------------------------------------------------
Stubs.server = false
publish({ active = true, tankMinutes = 60, electric = {}, stations = {}, extraPumps = {} })
Stubs.player(1, {})
local car = Stubs.vehicle(10, {})
Stubs.vehicles[car].state.fuel = 42.0
check('client settings read from GlobalState', DisDev.C.fuel == true)
check(
    'own exports GetFuel / SetFuel',
    type(Stubs.exported.GetFuel) == 'function' and type(Stubs.exported.SetFuel) == 'function'
)
Stubs.emit('onClientResourceStart', nil, 'disdev_vehicles')
local function viaExport(resource, name)
    local got
    Stubs.emit(('__cfx_export_%s_%s'):format(resource, name), nil, function(fn)
        got = fn
    end)
    return got
end
local legacyGet = viaExport('LegacyFuel', 'GetFuel')
check('exports.LegacyFuel:GetFuel answered by us', type(legacyGet) == 'function')
check('LegacyFuel GetFuel = level of the server', legacyGet and legacyGet(car) == 42.0)
check('exports of cdn-fuel answered too', type(viaExport('cdn-fuel', 'GetFuel')) == 'function')
local legacySet = viaExport('LegacyFuel', 'SetFuel')
Stubs.clientCalls = {}
legacySet(car, 80)
check(
    'LegacyFuel SetFuel: native at once, request to the server',
    natives.fuelLevel[car] == 80.0
        and Stubs.clientCalls[1]
        and Stubs.clientCalls[1].name == 'disdev_vehicles:fuel:set'
        and Stubs.clientCalls[1].args[1] == 10
        and Stubs.clientCalls[1].args[2] == 80.0
)
Stubs.clientCalls = {}
legacySet(car, 0 / 0)
legacySet('car', 50)
check('SetFuel with a bad level or entity: nothing', #Stubs.clientCalls == 0)
check('GetFuel of a bad entity: 0', legacyGet(123456) == 0.0)

Stubs.resource('cdn-fuel', true)
DisDev.FuelExports.refreshAliases()
check('a real cdn-fuel on the server: its exports left to it', viaExport('cdn-fuel', 'GetFuel') == nil)
Stubs.resource('cdn-fuel', nil)
DisDev.FuelExports.refreshAliases()
check('cdn-fuel gone: answered again', type(viaExport('cdn-fuel', 'GetFuel')) == 'function')

-- state bag -> native ----------------------------------------------------------------------------------------------
Stubs.vehicles[car].owner = 1
Stubs.bagChanged('entity:10', 'fuel', 37.5)
check('state fuel of the server written to the native', natives.fuelLevel[car] == 37.5)
check('decor of LegacyFuel written by the network owner', natives.decor[car] == 37.5)

-- another fuel script runs: relay -----------------------------------------------------------------------------------
publish({ active = false, owner = 'ox_fuel', electric = {}, stations = {}, extraPumps = {} })
natives.fuelLevel[car] = 10.0
Stubs.bagChanged('entity:10', 'fuel', 55.0)
check('our fuel off: the state no longer written to the native', natives.fuelLevel[car] == 10.0)
Stubs.vehicles[car].state.fuel = 55.0
check('with ox_fuel: GetFuel reads its state', legacyGet(car) == 55.0)
Stubs.clientCalls = {}
legacySet(car, 20)
check('with ox_fuel: SetFuel relayed to the server (state for ox_fuel)', Stubs.clientCalls[1] ~= nil)
publish({ active = false, owner = 'LegacyFuel', electric = {}, stations = {}, extraPumps = {} })
natives.fuelLevel[car] = 33.0
check('with another script: GetFuel reads the native', legacyGet(car) == 33.0)
Stubs.clientCalls = {}
legacySet(car, 20)
check(
    'with another script: SetFuel only the native (no request)',
    #Stubs.clientCalls == 0 and natives.fuelLevel[car] == 20.0
)

-- storage option of ox_inventory: hidden with the DisDev fork, untouched with the original ox_target -----------
local rules, nextRule = {}, 0
Stubs.exports.ox_target.hideOption = function(_, kind, matcher)
    nextRule = nextRule + 1
    rules[nextRule] = { kind = kind, matcher = matcher }
    return nextRule
end
Stubs.exports.ox_target.showOption = function(_, id)
    local had = rules[id] ~= nil
    rules[id] = nil
    return had
end
local fuelOn = { active = true, electric = {}, stations = {}, extraPumps = {} }
publish(fuelOn)
local rule = rules[nextRule]
check(
    'fork: storage option of ox_inventory hidden (vehicle, resource + icon)',
    rule ~= nil
        and rule.kind == 'vehicle'
        and rule.matcher.resource == 'ox_inventory'
        and rule.matcher.icon == 'fas fa-truck-ramp-box'
)
publish(fuelOn)
check('fork: hidden once (no second rule on a settings change)', nextRule == 1)
storageOn = false
publish(fuelOn)
check('fork: our storage off, option of ox_inventory shown again', next(rules) == nil)
storageOn = true
publish(fuelOn)
Stubs.emit('onClientResourceStart', nil, 'ox_target')
check('fork: ox_target restarted, hidden again (rule forgotten by it)', nextRule == 3)
Stubs.exports.ox_target.hideOption, Stubs.exports.ox_target.showOption = nil, nil
storageOn = false
local ok = pcall(publish, fuelOn)
storageOn = true
ok = ok and pcall(publish, fuelOn)
check('original ox_target (no export): nothing breaks', ok)

-- seat options: one « Monter » per seat at its own place, a table read before any native ---------------------------
local seatOptions = {}
for _, o in ipairs(Stubs.targets.vehicle) do
    if o.name:find('^disdev_vehicles:seat_') then
        seatOptions[o.name] = o
    end
end
local seatCount = 0
for _, o in pairs(seatOptions) do
    seatCount = seatCount + 1
    check(
        'seat option ' .. o.name .. ': « Monter » / « Place N », one action « seat » (key chosen by the player)',
        (o.label == Stubs.fr.seat_enter or o.label == ('Place ' .. (o.name:match('seat_back_(%d+)$') or '?')))
            and o.actionId == 'seat'
            and o.defaultKey == 'F' -- product decision (13/12): F gets in
            and o.secondary == nil
    )
end
check(
    '26 seat options (2 front + 14 rear by a side door + 10 from the back), no list option',
    seatCount == 2 + 14 + 10,
    seatCount
)
-- the DisDev ox_target draws an option without place on the vehicle body anchor, whose prompt loses the focus to the
-- door prompts: its F line never showed (rear seats, in-game test 12/12). Every seat option needs a place.
local placeless = {}
for name, o in pairs(seatOptions) do
    if not o.bones and not o.offset then
        placeless[#placeless + 1] = name
    end
end
check(
    'every seat option has a place (bones / offset), never the bare vehicle body',
    #placeless == 0,
    table.concat(placeless, ', ')
)
check(
    'rear left / right on the bones of their door (prompt of that door), other rows on their seat bone, the seats from '
        .. 'the back at the back (place of the trunk options)',
    seatOptions['disdev_vehicles:seat_1'].bones[1] == 'door_dside_r'
        and seatOptions['disdev_vehicles:seat_1'].bones[2] == 'seat_dside_r'
        and seatOptions['disdev_vehicles:seat_2'].bones[1] == 'door_pside_r'
        and seatOptions['disdev_vehicles:seat_4'].bones == 'seat_pside_r1'
        and seatOptions['disdev_vehicles:seat_back_1'].offset.x == 0.5
        and seatOptions['disdev_vehicles:seat_back_1'].offset.y == 0.0
        and seatOptions['disdev_vehicles:seat_back_3'].label == 'Place 3'
)
local bonesOf = {
    [joaat('sultan')] = { seat_dside_r = -0.5, seat_pside_r = -0.5, door_dside_r = 0.0, door_pside_r = 0.0 },
    [joaat('speedo')] = { -- rear doors at the back: every rear seat from the back
        seat_dside_r = -0.5,
        seat_pside_r = -0.5,
        seat_dside_r1 = -1.0,
        seat_pside_r1 = -1.0,
        door_dside_r = -2.5,
        door_pside_r = -2.5,
    },
    [joaat('minibus')] = { -- side doors ahead of two rows: several seats per side door
        seat_dside_r = -0.5,
        seat_pside_r = -0.5,
        seat_dside_r1 = -1.0,
        seat_pside_r1 = -1.0,
        door_dside_r = 0.0,
        door_pside_r = 0.0,
    },
    [joaat('stockade')] = { seat_dside_r = -0.5, seat_pside_r = -0.5, door_dside_r = -2.5, door_pside_r = -2.5 },
    [joaat('tailgater')] = { -- 4 doors as a Sultan: front hinges, front seats, rear hinges, rear seats
        door_dside_f = 0.9,
        door_pside_f = 0.9,
        seat_dside_f = 0.0,
        seat_pside_f = 0.0,
        door_dside_r = -0.25,
        door_pside_r = -0.25,
        seat_dside_r = -0.85,
        seat_pside_r = -0.85,
    },
}
DisDev.VehicleBones.localY = function(entity, bone)
    return bonesOf[GetEntityModel(entity)][bone]
end
DisDev.VehicleBones.position = function(entity, bone) -- vehicle at the origin, facing north: local = world
    local yb = bonesOf[GetEntityModel(entity)][bone]
    return yb and vec3(bone:find('dside') and -0.4 or 0.4, yb, 0.3) or nil
end
function GetModelDimensions()
    return vec3(-1.0, -2.5, -0.5), vec3(1.0, 2.5, 1.5)
end
function GetOffsetFromEntityGivenWorldCoords(_, x, y, z)
    return vec3(x, y, z)
end
function GetOffsetFromEntityInWorldCoords(_, x, y, z)
    return vec3(x, y, z)
end
local seatCounts = { [joaat('speedo')] = 6, [joaat('minibus')] = 6, [joaat('stockade')] = 6 } -- stockade: 3, 4 benches
function GetVehicleModelNumberOfSeats(model)
    return seatCounts[model] or 4
end
function IsTurretSeat()
    return false
end
local seatFree = {}
local seatFreeCalls = 0
function IsVehicleSeatFree(_, index)
    seatFreeCalls = seatFreeCalls + 1
    return seatFree[index] ~= false
end
local sedanCar = Stubs.vehicle(30, { model = joaat('sultan'), lock = 1 })
local vanCar = Stubs.vehicle(31, { model = joaat('speedo'), lock = 1 })
local busCar = Stubs.vehicle(33, { model = joaat('minibus'), lock = 1 })
local stockadeCar = Stubs.vehicle(32, { model = joaat('stockade'), lock = 1 })
local function seat(index)
    return seatOptions['disdev_vehicles:seat_' .. index]
end
local function backSeat(index)
    return seatOptions['disdev_vehicles:seat_back_' .. index]
end
seat(3).canInteract(sedanCar) -- layout read once
seatFreeCalls = 0
check(
    'sedan: no option for seat 3, without one native seat call',
    not seat(3).canInteract(sedanCar) and not backSeat(1).canInteract(sedanCar) and seatFreeCalls == 0
)
check('sedan: « Monter » for the rear left seat at its door', seat(1).canInteract(sedanCar))
check(
    'side doors serving two rows: « Monter » rear left row 2 only when aiming at the left side at row 2',
    seat(3).canInteract(busCar, 1.0, vec3(-1.0, -1.0, 0.4))
        and not seat(3).canInteract(busCar, 1.0, vec3(1.0, -1.0, 0.4))
        and not seat(3).canInteract(busCar, 1.0, vec3(-1.0, 1.0, 0.4))
        and seat(4).canInteract(busCar, 1.0, vec3(1.0, -1.0, 0.4))
)
check(
    'aiming at the window of row 2 also works (height ignored)',
    seat(3).canInteract(busCar, 1.0, vec3(-0.9, -1.1, 1.3))
)
check(
    'DisDev ox_target: the place of the option (the seat bone itself) is in the entry area',
    seat(3).canInteract(busCar, 1.0, vec3(-0.4, -1.0, 0.3))
        and seat(1).canInteract(sedanCar, 1.0, vec3(-0.4, -0.5, 0.3))
)
-- every door its own prompt (in-game review 13/12): the DisDev ox_target gives each option the point of its own bone
-- (front door, rear door: never merged any more), the original the aimed point. Each door answers at its own place,
-- wherever the player stands, and only there.
local byName = {}
for _, o in ipairs(Stubs.targets.vehicle) do
    byName[o.name:gsub('disdev_vehicles:', '')] = o
end
local fourDoor = Stubs.vehicle(34, { model = joaat('tailgater'), lock = 1 })
local realGetIsDoorValid, realDoorOpen = GetIsDoorValid, DisDev.VehicleBones.doorOpen
GetIsDoorValid = function()
    return true
end
DisDev.VehicleBones.doorOpen = function()
    return false
end
---Options among `names` shown at a point of the 4-door car.
local function shownAt(point, names)
    local shown = {}
    for _, name in ipairs(names) do
        local o = byName[name]
        if o and o.canInteract(fourDoor, 1.0, point) then
            shown[#shown + 1] = name
        end
    end
    return table.concat(shown, ', ')
end
local DOOR_NAMES =
    { 'door_open_0', 'door_open_1', 'door_open_2', 'door_open_3', 'seat_-1', 'seat_0', 'seat_1', 'seat_2' }
-- DisDev ox_target: the options of one prompt are the options on the same bone, each checked at that bone
local BONE_OF_DOOR = { [0] = 'door_dside_f', [1] = 'door_pside_f', [2] = 'door_dside_r', [3] = 'door_pside_r' }
local forkOk, forkDetail = true, nil
for door = 0, 3 do
    local bone = BONE_OF_DOOR[door]
    local onBone = {}
    for _, name in ipairs(DOOR_NAMES) do
        local b = byName[name].bones
        if (type(b) == 'table' and b[1] or b) == bone then
            onBone[#onBone + 1] = name
        end
    end
    local p = DisDev.VehicleBones.position(fourDoor, bone)
    local shown = shownAt(p, onBone)
    local want = ('door_open_%d, seat_%d'):format(door, door - 1)
    if shown ~= want then
        forkOk, forkDetail = false, bone .. ': ' .. shown
    end
end
check(
    '4 doors, DisDev ox_target: one prompt per door, with « Ouvrir » and « Monter » of that door, all four shown',
    forkOk,
    forkDetail
)
check(
    'original ox_target: aimed at the rear hinge, the rear door only (not the front seat next to it)',
    shownAt(vec3(-0.4, -0.25, 0.3), DOOR_NAMES) == 'door_open_2, seat_1',
    shownAt(vec3(-0.4, -0.25, 0.3), DOOR_NAMES)
)
check(
    'original ox_target: aimed at the middle of the rear left panel, the rear door only',
    shownAt(vec3(-1.0, -0.6, 0.5), DOOR_NAMES) == 'door_open_2, seat_1',
    shownAt(vec3(-1.0, -0.6, 0.5), DOOR_NAMES)
)
check(
    'original ox_target: aimed at the front left panel, the front door only',
    shownAt(vec3(-1.0, 0.5, 0.5), DOOR_NAMES) == 'door_open_0, seat_-1',
    shownAt(vec3(-1.0, 0.5, 0.5), DOOR_NAMES)
)
GetIsDoorValid, DisDev.VehicleBones.doorOpen = realGetIsDoorValid, realDoorOpen

local area = { x = -1.2, y = -1.0, rx = 0.7, ry = 0.45, sx = -0.3, sy = -1.0, reach = 0.6 }
check(
    'entry area: a seat bone deep inside a wide body still answers, another row does not',
    Seats.inEntryArea(area, -0.3, -1.0) and not Seats.inEntryArea(area, -0.3, 0.0)
)
check(
    'van with doors at the back: « Place 1 » to « Place 4 » at the back, no « Monter » at a seat bone',
    backSeat(1).canInteract(vanCar)
        and backSeat(4).canInteract(vanCar)
        and not backSeat(5).canInteract(vanCar)
        and not seat(1).canInteract(vanCar, 1.0, vec3(-0.4, -0.5, 0.3))
)
check(
    'stockade: the benches are numbered places at the back too',
    backSeat(3).canInteract(stockadeCar)
        and backSeat(4).canInteract(stockadeCar)
        and not backSeat(5).canInteract(stockadeCar)
)
check(
    'a vehicle knows when its rear seats are reached from the back',
    DisDev.SeatOptions.fromBack(vanCar)
        and DisDev.SeatOptions.fromBack(stockadeCar)
        and not DisDev.SeatOptions.fromBack(sedanCar)
        and not DisDev.SeatOptions.fromBack(busCar)
)
seatFree[3] = false
check('van: a taken seat has no option', not backSeat(3).canInteract(vanCar))
local entered
function TaskEnterVehicle(_, vehicle, _, index)
    entered = { vehicle = vehicle, index = index }
end
backSeat(4).onSelect({ entity = vanCar })
check('van: « Place 4 » seats the player in that exact seat', entered and entered.index == 4)
entered = nil
backSeat(3).onSelect({ entity = vanCar })
check('van: seat taken meanwhile: nothing, a message', entered == nil)
seatFree[3] = nil

-- trunk options at the back: the cases of 13/12 (closed: Ouvrir, Verrouiller; open: Stockage, Fermer, Monter / Places;
-- locked: Déverrouiller) -------------------------------------------------------------------------------------------
local lidOpen, cargoOpen, trunkLocked = {}, {}, {}
local real = {
    side = DisDev.TrunkGeometry.side,
    doorOpen = DisDev.VehicleBones.doorOpen,
    isCargo = DisDev.Doors.isCargo,
    cargoOpenFn = DisDev.Doors.cargoOpen,
    isLocked = DisDev.TrunkGuard.isLocked,
    hasKey = DisDev.ClientKeys.hasKey,
    active = DisDev.TrunkInside.active,
    busy = DisDev.TrunkInside.busy,
    storage = DisDev.Fw.openTrunkStorage,
    request = DisDev.Doors.request,
    layout = DisDev.VehicleLayout.of,
}
local layouts = {
    [sedanCar] = { trunk = { rear = { door = 5 } }, climb = true, stash = false, class = 0 },
    [vanCar] = { trunk = {}, climb = true, stash = false, class = 12 }, -- no lid: its rear doors are the trunk
    [stockadeCar] = { trunk = {}, climb = true, stash = false, class = 12 },
}
DisDev.VehicleLayout.of = function(vehicle)
    return layouts[vehicle] or { trunk = {}, climb = true, stash = false, class = 0 }
end
local withLid = { [sedanCar] = true }
DisDev.TrunkGeometry.side = function()
    return 'rear'
end
function GetIsDoorValid(vehicle, door)
    if door == 5 then
        return withLid[vehicle] == true
    end
    return true
end
function GetVehicleClass()
    return 0
end
DisDev.VehicleBones.doorOpen = function(vehicle, door)
    return door == 5 and lidOpen[vehicle] == true
end
DisDev.Doors.isCargo = function(vehicle)
    return vehicle == vanCar or vehicle == stockadeCar
end
DisDev.Doors.cargoOpen = function(vehicle)
    return cargoOpen[vehicle] == true
end
DisDev.TrunkGuard.isLocked = function(vehicle)
    return trunkLocked[vehicle] == true
end
local hasKey = true
DisDev.ClientKeys.hasKey = function()
    return hasKey
end
DisDev.TrunkInside.active = function()
    return false
end
DisDev.TrunkInside.busy = function()
    return false
end
local c = DisDev.C
local saved = { keys = c.keys, lock = c.lock, storage = c.storage, enter = c.enter, doors = c.doors, cargo = c.cargo }
c.keys, c.lock, c.storage, c.enter, c.doors, c.cargo = true, true, true, true, true, true
c.classes = c.classes or {}
c.classes[0] = true

---Labels shown at the back of a vehicle, in the order of the menu (every key is chosen by the player now).
local function atBack(vehicle)
    local e, seen = {}, {}
    for _, o in ipairs(Stubs.targets.vehicle) do
        local n = o.name
        local back = not seen[n] -- options added again after a restart of ox_target in the tests above
        seen[n] = true
        back = back
            and (
                (n:find('^disdev_vehicles:trunk_') and not n:find('_front$'))
                or n:find('^disdev_vehicles:cargo_')
                or n:find('^disdev_vehicles:seat_back_')
            )
        if back and o.canInteract(vehicle, 1.0, vec3(0.0, -2.5, 0.5)) then
            e[#e + 1] = o.label
        end
    end
    return table.concat(e, ', ')
end
local function sorted(text)
    local t = {}
    for w in text:gmatch('[^,]+') do
        t[#t + 1] = w:match('^%s*(.-)%s*$')
    end
    table.sort(t)
    return table.concat(t, ', ')
end
local e = atBack(sedanCar)
check('closed car: Ouvrir, Verrouiller (no storage, no climbing in)', sorted(e) == 'Ouvrir, Verrouiller', e)
lidOpen[sedanCar] = true
e = atBack(sedanCar)
check('open car: Stockage, Fermer, Monter dans le coffre', sorted(e) == 'Fermer, Monter dans le coffre, Stockage', e)
layouts[sedanCar].climb = false
e = atBack(sedanCar)
check('open car too small for a person: no « Monter dans le coffre »', sorted(e) == 'Fermer, Stockage', e)
layouts[sedanCar].climb = true
lidOpen[sedanCar] = nil
e = atBack(vanCar)
check('closed van: Ouvrir, Verrouiller, no places', sorted(e) == 'Ouvrir, Verrouiller', e)
cargoOpen[vanCar] = true
e = atBack(vanCar)
check(
    'open van: Stockage, Fermer, Place 1 to Place 4',
    sorted(e) == 'Fermer, Place 1, Place 2, Place 3, Place 4, Stockage',
    e
)
seatFree[2] = false
e = atBack(vanCar)
check('open van: a taken seat leaves the list', not e:find('Place 2') and e:find('Place 3') ~= nil, e)
seatFree[2] = nil
cargoOpen[vanCar] = nil
cargoOpen[stockadeCar] = true
e = atBack(stockadeCar)
check('open stockade: benches as numbered places', e:find('Place 4') ~= nil, e)
cargoOpen[stockadeCar] = nil
trunkLocked[sedanCar], trunkLocked[vanCar] = true, true
e = atBack(sedanCar)
check('locked car: Déverrouiller only', e == 'Déverrouiller', e)
e = atBack(vanCar)
check('locked van: Déverrouiller only', e == 'Déverrouiller', e)
local realNoTrunk = DisDev.Marks.noTrunk
DisDev.Marks.noTrunk = function(vehicle)
    return vehicle == vanCar
end
trunkLocked[vanCar] = nil
e = atBack(vanCar)
check("van whose trunk is another resource's (disdevNoTrunk): its rear doors offer nothing", e == '', e)
cargoOpen[vanCar] = true
e = atBack(vanCar)
check('…open: its seats only (no « Fermer », no storage)', sorted(e) == 'Place 1, Place 2, Place 3, Place 4', e)
cargoOpen[vanCar] = nil
DisDev.Marks.noTrunk = realNoTrunk
trunkLocked[vanCar] = true
hasKey = false
Stubs.now = Stubs.now + 60000
e = atBack(sedanCar)
check('locked without the key: nothing at all (the server is asked, answer not known yet)', e == '', e)
hasKey = true
trunkLocked[sedanCar], trunkLocked[vanCar] = nil, nil

-- « Stockage » on a closed trunk: the lid (or the rear doors of a van) opens first, then the storage
local opened = {}
DisDev.Fw.openTrunkStorage = function(vehicle, door)
    opened[#opened + 1] = { vehicle = vehicle, door = door }
    return true
end
Stubs.awaitAnswers['disdev_vehicles:trunk:lid'] = function(_, open)
    lidOpen[sedanCar] = open == true
    return true
end
local storageOpt
for _, o in ipairs(Stubs.targets.vehicle) do
    if o.name == 'disdev_vehicles:trunk_storage' then
        storageOpt = o
    end
end
storageOpt.onSelect({ entity = sedanCar })
check('Stockage, lid closed: the lid opens, then the storage', lidOpen[sedanCar] and opened[1] and opened[1].door == 5)
DisDev.Doors.request = function(vehicle, door, open)
    if door == 'cargo' and open then
        cargoOpen[vehicle] = true
    end
end
storageOpt.onSelect({ entity = vanCar })
check(
    'Stockage, van closed: the rear doors open, then the storage of both doors',
    cargoOpen[vanCar] and opened[2] and type(opened[2].door) == 'table'
)
Stubs.awaitAnswers['disdev_vehicles:trunk:lid'] = nil
lidOpen[sedanCar] = nil
DisDev.TrunkGeometry.side, DisDev.VehicleBones.doorOpen = real.side, real.doorOpen
DisDev.Doors.isCargo, DisDev.Doors.cargoOpen, DisDev.Doors.request = real.isCargo, real.cargoOpenFn, real.request
DisDev.TrunkGuard.isLocked, DisDev.ClientKeys.hasKey = real.isLocked, real.hasKey
DisDev.TrunkInside.active, DisDev.TrunkInside.busy, DisDev.Fw.openTrunkStorage = real.active, real.busy, real.storage
DisDev.VehicleLayout.of = real.layout
GetIsDoorValid, GetVehicleClass = nil, nil
c.keys, c.lock, c.storage, c.enter, c.doors, c.cargo =
    saved.keys, saved.lock, saved.storage, saved.enter, saved.doors, saved.cargo

-- GetFuel: no state bag read once the level is known; the native for the driver ---------------------------------
publish({ active = true, tankMinutes = 60, electric = {}, stations = {}, extraPumps = {} })
local realEntity, entityReads = Entity, 0
Entity = function(e)
    entityReads = entityReads + 1
    return realEntity(e)
end
Stubs.vehicles[car].state.fuel = 44.0
Stubs.bagChanged('entity:10', 'fuel', 44.0)
entityReads = 0
local level = Stubs.exported.GetFuel(car)
for _ = 1, 50 do
    Stubs.exported.GetFuel(car)
end
check('GetFuel every frame: level kept by the state handler, no state bag read', level == 44.0 and entityReads == 0)
cache.vehicle, cache.seat = car, -1
natives.fuelLevel[car] = 43.2
check('GetFuel of the driver: the native (freshest)', Stubs.exported.GetFuel(car) == 43.2)
cache.vehicle, cache.seat = nil, nil
Entity = realEntity

-- rear doors of a van: one by one, never opened while its trunk is locked ----------------------------------------
local opened = {}
function NetworkDoesNetworkIdExist()
    return true
end
function NetToVeh(id)
    return id + 5000
end
function GetIsDoorValid()
    return true
end
function SetVehicleDoorOpen(_, door)
    opened[#opened + 1] = door
end
local realCargo, realLocked = DisDev.Doors.isCargo, DisDev.TrunkGuard.isLocked
DisDev.Doors.isCargo = function()
    return true
end
DisDev.TrunkGuard.isLocked = function()
    return true
end
DisDev.Doors.onApply(31, 2, true)
check('van with a locked trunk: rear door 2 alone never opened', #opened == 0)
local realOwner = NetworkGetEntityOwner
NetworkGetEntityOwner = function()
    return cache.playerId -- this client simulates the van: it moves the doors itself
end
Stubs.option('disdev_vehicles:door_open_2').onSelect({ entity = 5031 })
Stubs.option('disdev_vehicles:cargo_open').onSelect({ entity = 5031 })
check('van with a locked trunk, network owner: rear doors never opened', #opened == 0)
check(
    'van with a locked trunk: « Ouvrir » of the rear doors hidden',
    not Stubs.option('disdev_vehicles:cargo_open').canInteract(5031)
)
NetworkGetEntityOwner = realOwner
DisDev.TrunkGuard.isLocked = function()
    return false
end
DisDev.Doors.onApply(31, 2, true)
check('van unlocked: rear door 2 opens', opened[1] == 2)
DisDev.Doors.isCargo, DisDev.TrunkGuard.isLocked = realCargo, realLocked

-- heavy vehicles: the rate is written from the rate of the model (never multiplied twice) -------------------------
local rates = {}
function GetVehicleHandlingFloat(vehicle, _, field)
    if field == 'fPetrolConsumptionRate' then
        return rates[vehicle] or 0.5
    end
    return 65.0
end
function SetVehicleHandlingFloat(vehicle, _, _, value)
    rates[vehicle] = value
end
function GetVehicleClass()
    return 20
end
DisDev.FuelClient.tune(vanCar)
DisDev.FuelClient.forgetTuned() -- the bounded table emptied while the vehicle is still around
DisDev.FuelClient.tune(vanCar)
check('heavy vehicle tuned twice: rate x1.5 once', rates[vanCar] == 0.75, rates[vanCar])

-- inside a trunk: black screen, centred prompt of our NUI, everything given back on exit ------------------------------
local nui, fades = {}, {}
function SendNUIMessage(msg)
    nui[#nui + 1] = msg
end
function DoScreenFadeOut(ms)
    fades[#fades + 1] = 'out' .. ms
end
function DoScreenFadeIn(ms)
    fades[#fades + 1] = 'in' .. ms
end
function IsScreenFadedIn()
    return true -- another script faded the screen in
end
table.wipe = table.wipe or function(t) -- CfxLua
    for k in pairs(t) do
        t[k] = nil
    end
end
LocalPlayer = { state = { [DisDev.K.STATE_INSIDE] = 70 } }
function GetHeadingFromVector_2d()
    return 0.0
end
local Geometry = DisDev.TrunkGeometry
Geometry.hold = function()
    return -1.0, 0.3
end
Geometry.standPoint = function()
    return vector3(0.0, -4.0, 0.0)
end
Geometry.side = function()
    return 'rear'
end
Geometry.place = function() end
local trunkCar = Stubs.vehicle(70, {})
Stubs.awaitAnswers['disdev_vehicles:trunk:enter'] = function()
    return true, { emergencyMs = 0 }
end
local textUIs = 0
local realShow = lib.showTextUI
lib.showTextUI = function()
    textUIs = textUIs + 1
end
DisDev.TrunkInside.start()
DisDev.TrunkInside.enter(trunkCar)
local last = nui[#nui]
check('inside: the screen goes black', fades[1] == 'out500', fades[1])
check(
    'inside: centred prompt « [F] SORTIR DU COFFRE » (unlocked)',
    last
        and last.action == 'trunkPrompt'
        and last.data.visible
        and last.data.state == 'exit'
        and last.data.key == 'F'
        and last.data.label == Stubs.fr.trunk_prompt_exit
)
local sent = #nui
DisDev.TrunkInside.watchPass()
check('the prompt is sent only when it changes', #nui == sent)
check('a screen faded in by another script is black again', fades[#fades] == 'out0')
local realGuard = DisDev.TrunkGuard.onLocked
DisDev.TrunkGuard.onLocked = function() end -- lid guard tested elsewhere
Stubs.bagChanged('entity:70', DisDev.K.STATE_LOCKED, true)
DisDev.TrunkGuard.onLocked = realGuard
last = nui[#nui]
check(
    'locked trunk: prompt greyed « COFFRE VERROUILLÉ »',
    last.data.state == 'locked' and last.data.label == Stubs.fr.trunk_prompt_locked
)
DisDev.TrunkInside.onForceExit('admin')
last = nui[#nui]
check('forced exit: screen given back and prompt hidden', fades[#fades] == 'in500' and last.data.visible == false)
check('never the text UI of ox_lib', textUIs == 0)
DisDev.TrunkInside.enter(trunkCar)
DisDev.TrunkInside.stop()
check('resource stop inside: screen given back at once', fades[#fades] == 'in0' and nui[#nui].data.visible == false)
lib.showTextUI = realShow

-- keys: door options (display cache only), client exports of the key scripts ------------------------------------------
local keyCar = Stubs.vehicle(71, { plate = 'CLI 71', model = 970598228 })
local lockOption = Stubs.option('disdev_vehicles:veh_lock_0')
check(
    '« Verrouiller » at the front doors (no secondary)',
    lockOption ~= nil and lockOption.secondary == nil and Stubs.option('disdev_vehicles:veh_unlock_1') ~= nil
)
check('client: no key in the cache = no option', not DisDev.ClientKeys.hasKey(keyCar))
check(
    'client alias of qb-vehiclekeys HasKeys answered (resource absent)',
    Stubs.handlers['__cfx_export_qb-vehiclekeys_HasKeys'] ~= nil or not DisDev.C.keys
)

-- engine: one watch and at most one new check per drive, whatever the inventory changes (perf P2-1) ----------------
local function withKeys(on)
    local value = {}
    for k, v in pairs(GlobalState.disdevVehicles) do
        value[k] = v
    end
    value.rev = value.rev + 1
    value.keys = on and { active = true, engine = true } or nil
    GlobalState.disdevVehicles = value
    Stubs.bagChanged('global', 'disdevVehicles', value)
end
withKeys(true)
check('client: keys on from GlobalState', DisDev.C.keys == true and DisDev.C.keyEngine == true)
do
    local engineCalls, allow = 0, false
    local realSearch = Stubs.exports.ox_inventory.Search
    local keySlots = {}
    Stubs.exports.ox_inventory.Search = function(_, kind, item)
        return kind == 'slots' and item == DisDev.C.keyItem and keySlots or {}
    end
    function SetVehicleEngineOn() end
    Stubs.awaitAnswers['disdev_vehicles:keys:engine'] = function()
        engineCalls = engineCalls + 1
        return { allowed = allow }
    end
    Stubs.awaitAnswers['disdev_vehicles:keys:claim'] = function()
        return { ok = true }
    end
    Stubs.vehicles[keyCar].driver = 1
    Stubs.players[1].vehicle = keyCar
    DisDev.ClientKeys.onSeat(-1)
    check('engine: refused at the wheel, one question', engineCalls == 1, engineCalls)
    for _ = 1, 5 do
        DisDev.ClientKeys.refresh() -- inventory changes without a key of this car: no new question
    end
    check('engine: inventory changes without its key = no new question', engineCalls == 1, engineCalls)
    keySlots = { { slot = 4, count = 1, metadata = { plate = 'CLI 71', model = 970598228 } } }
    allow = true
    for _ = 1, 5 do
        DisDev.ClientKeys.refresh()
    end
    check('engine: the key arrives = one new question only', engineCalls == 2, engineCalls)
    check('client: the key in the cache shows the options', DisDev.ClientKeys.hasKey(keyCar))
    DisDev.ClientKeys.onSeat(nil)
    Stubs.players[1].vehicle, Stubs.vehicles[keyCar].driver = nil, nil
    Stubs.exports.ox_inventory.Search = realSearch
    Stubs.awaitAnswers['disdev_vehicles:keys:engine'] = nil
    Stubs.awaitAnswers['disdev_vehicles:keys:claim'] = nil
    Stubs.advance(1000)
end
withKeys(false)

check('no text missing', #Stubs.missing == 0, table.concat(Stubs.missing, ','))
-- Product decisions (13/12): default key of each action (DisDev fork `defaultKey`, the player's choice wins) ----
local function keyOf(name)
    local o = Stubs.option('disdev_vehicles:' .. name)
    return o and (o.defaultKey or 'E') or 'missing'
end
check(
    'front doors unlocked: U Verrouiller, E Ouvrir / Fermer, F Monter',
    keyOf('veh_lock_0') == 'U'
        and keyOf('veh_lock_1') == 'U'
        and keyOf('door_open_0') == 'E'
        and keyOf('door_close_1') == 'E'
        and keyOf('seat_-1') == 'F'
        and keyOf('seat_0') == 'F'
)
check('front doors locked: U Déverrouiller', keyOf('veh_unlock_0') == 'U' and keyOf('veh_unlock_1') == 'U')
check(
    'trunk unlocked closed: U Verrouiller, E Ouvrir',
    keyOf('trunk_lock') == 'U'
        and keyOf('trunk_open') == 'E'
        and keyOf('trunk_lock_front') == 'U'
        and keyOf('trunk_open_front') == 'E'
)
check(
    'trunk open: E Stockage / Fermer, F Monter dans le coffre or F Place 1, 2…',
    keyOf('trunk_storage') == 'E'
        and keyOf('trunk_close') == 'E'
        and keyOf('trunk_enter') == 'F'
        and keyOf('seat_back_1') == 'F'
        and keyOf('seat_back_2') == 'F'
)
check('trunk locked: U Déverrouiller (13/12)', keyOf('trunk_unlock') == 'U' and keyOf('trunk_unlock_front') == 'U')

-- break in (13/12): every option red, an icon of what it does, the same choices at a locked trunk
local THEFT_ICONS = { smash = 'fa-solid fa-hammer', force = 'fa-solid fa-hammer', pick = 'fa-solid fa-unlock-keyhole' }
THEFT_ICONS.clone = 'fa-solid fa-tower-broadcast'
local theftOk, theftDetail = true, nil
for _, name in ipairs({
    'theft_smash_0',
    'theft_pick_0',
    'theft_clone_1',
    'theft_trunk_force',
    'theft_trunk_pick',
    'theft_trunk_clone',
    'theft_trunk_force_front',
}) do
    local o = Stubs.option('disdev_vehicles:' .. name)
    local method = name:match('theft_trunk_(%a+)') or name:match('theft_(%a+)_')
    if not o or o.iconColor ~= DisDev.K.THEFT_ICON_COLOR or o.icon ~= THEFT_ICONS[method] then
        theftOk, theftDetail = false, name
    end
end
check('break in: every option red with the icon of its action, trunk included', theftOk, theftDetail)

-- a door left open on a locked vehicle closes with « Fermer » (13/12), never opens
do
    local lockedCar = Stubs.vehicle(36, { model = joaat('tailgater'), lock = 2 })
    local realValid, realOpen, realAt = GetIsDoorValid, DisDev.VehicleBones.doorOpen, DisDev.Doors.atDoor
    GetIsDoorValid = function()
        return true
    end
    DisDev.Doors.atDoor = function()
        return true
    end
    DisDev.VehicleBones.doorOpen = function()
        return true
    end
    local close = Stubs.option('disdev_vehicles:door_close_0')
    check('locked vehicle, door open: « Fermer » shown', close.canInteract(lockedCar, 1.0, vec3(0, 0, 0)) == true)
    DisDev.VehicleBones.doorOpen = function()
        return false
    end
    local open = Stubs.option('disdev_vehicles:door_open_0')
    check('locked vehicle, door shut: « Ouvrir » hidden', not open.canInteract(lockedCar, 1.0, vec3(0, 0, 0)))
    GetIsDoorValid, DisDev.VehicleBones.doorOpen, DisDev.Doors.atDoor = realValid, realOpen, realAt
end

-- one lock action per press: the remote and « Verrouiller » of a prompt share U
Stubs.now = Stubs.now + 5000
check('lock press: the first action claims it', DisDev.ClientKeys.claim() == true)
check('lock press: a second action of the same press does nothing', DisDev.ClientKeys.claim() == false)
Stubs.now = Stubs.now + DisDev.K.KEY_ACTION_GAP_MS + 10
check('lock press: the next press acts again', DisDev.ClientKeys.claim() == true)

-- beacon of a stolen vehicle on the HUD (state bag written by the server): chip shown, beep while it sends
do
    local beaconCar = Stubs.vehicle(37, { model = joaat('tailgater'), lock = 1 })
    local sounds = {}
    PlaySoundFrontend = function(_, name, set)
        sounds[#sounds + 1] = name .. '/' .. set
    end
    IsPauseMenuActive = function()
        return false
    end
    local function lastBeacon()
        for i = #nui, 1, -1 do
            if nui[i].action == 'beacon' then
                return nui[i].data
            end
        end
    end
    cache.vehicle = beaconCar
    Entity(beaconCar).state:set(DisDev.K.STATE_BEACON, 'active', true)
    DisDev.ClientBeacon.refresh()
    local shown = lastBeacon()
    check(
        'beacon active: chip with its texts',
        shown and shown.visible == true and shown.state == 'active' and shown.title == 'Balise active'
    )
    Stubs.advance(DisDev.K.BEACON_LOOP_MS + 10)
    check('beacon active: a beep of the game', sounds[1] == '5_SEC_WARNING/HUD_MINI_GAME_SOUNDSET', sounds[1])
    cache.vehicle = nil
    DisDev.ClientBeacon.refresh()
    shown = lastBeacon()
    check('out of the vehicle: chip hidden', shown and shown.visible == false)
    Stubs.advance(DisDev.K.BEACON_LOOP_MS * 2)
end
check(
    'rear doors: E Ouvrir, F Monter; hood E',
    keyOf('door_open_2') == 'E'
        and keyOf('seat_1') == 'F'
        and keyOf('hood_open') == 'E'
        and keyOf('hood_close_rear') == 'E'
)

-- every door its own prompt: the options of one door resolve to the same bone (the DisDev ox_target gives them one
-- prompt at that door), two doors never share a bone; checked on the bones of the models of the game dump
local MODEL_BONES = {
    btype = 'door_dside_f door_dside_r door_pside_f door_pside_r seat_pside_f seat_dside_f seat_dside_r seat_pside_r',
    btype2 = 'seat_pside_r seat_dside_r seat_dside_f seat_pside_f door_pside_r door_pside_f door_dside_f door_dside_r',
    stromberg = 'seat_pside_f seat_dside_f door_pside_f door_dside_f',
    toreador = 'door_dside_f door_dside_r door_pside_f door_pside_r seat_dside_f seat_dside_r seat_pside_r seat_pside_f',
    zr380 = 'door_dside_f door_pside_f seat_pside_f seat_dside_f',
    coquette = 'door_pside_f door_dside_f seat_pside_f seat_dside_f',
    coquette2 = 'door_dside_f door_pside_f seat_dside_f seat_pside_f',
    flashgt = 'door_pside_f door_dside_f seat_dside_f seat_pside_f',
    furoregt = 'door_dside_f door_pside_f seat_pside_f seat_dside_f',
    jester = 'door_pside_f door_dside_f seat_pside_f seat_dside_f',
    neon = 'door_dside_f door_dside_r door_pside_f door_pside_r seat_dside_f seat_dside_r seat_pside_f seat_pside_r',
    ruston = 'door_dside_f door_pside_f seat_dside_f seat_pside_f',
    specter = 'seat_pside_f seat_dside_f door_dside_f door_pside_f',
    specter2 = 'seat_pside_f seat_dside_f door_dside_f door_pside_f',
    pfister811 = 'door_dside_f seat_pside_f seat_dside_f door_pside_f',
    banshee2 = 'door_dside_f door_pside_f seat_pside_f seat_dside_f',
    bullet = 'door_pside_f seat_pside_f seat_dside_f door_dside_f',
}
local function resolve(bones, set)
    if type(bones) == 'string' then
        return set[bones] and bones or nil
    end
    for _, b in ipairs(bones or {}) do
        if set[b] then
            return b
        end
    end
end
local DOOR_ACTIONS =
    { 'door_open_%d', 'door_close_%d', 'veh_lock_%d', 'veh_unlock_%d', 'theft_pick_%d', 'theft_smash_%d' }
local SEAT_OF_DOOR = { [0] = 'seat_-1', [1] = 'seat_0', [2] = 'seat_1', [3] = 'seat_2' }
for model, list in pairs(MODEL_BONES) do
    local set = {}
    for b in list:gmatch('%S+') do
        set[b] = true
    end
    local ok, detail, used = true, nil, {}
    for door = 0, 3 do
        local own = 'door_' .. DisDev.K.DOOR_BONES[door]
        if set[own] then
            local names = { SEAT_OF_DOOR[door] }
            for _, f in ipairs(DOOR_ACTIONS) do
                names[#names + 1] = f:format(door)
            end
            for _, name in ipairs(names) do
                local o = Stubs.option('disdev_vehicles:' .. name)
                if o and resolve(o.bones, set) ~= own then
                    ok, detail = false, name .. ' -> ' .. tostring(resolve(o.bones, set))
                end
            end
            if used[own] then
                ok, detail = false, 'two doors on ' .. own
            end
            used[own] = true
        end
    end
    check(('%s: each door has its own prompt with its own options (bones of the model)'):format(model), ok, detail)
end
local layouts = DisDev.Layouts.merge({}, 64)
local missing = {}
for _, model in ipairs({
    'btype',
    'btype2',
    'stromberg',
    'toreador',
    'zr380',
    'coquette',
    'coquette2',
    'flashgt',
    'furoregt',
    'neon',
    'ruston',
    'specter',
    'specter2',
    'pfister811',
    'banshee2',
    'bullet',
    'jester',
}) do
    if not DisDev.Layouts.usesStash(layouts, joaat(model)) then
        missing[#missing + 1] = model
    end
end
check(
    'listed models: a trunk at the end the table gives (storage even without a lid bone)',
    #missing == 0,
    table.concat(missing, ', ')
)

-- canInteract of the trunk and theft options never reads a state bag (they run every frame in ox_target, 13/12); the
-- mark of another resource (disdevNoTrunk) comes from client/vehicle_marks.lua, kept by its state bag handler
local marked = Stubs.vehicle(41, { model = joaat('sultan'), lock = 1 })
local reads, realEntity2 = 0, Entity
Entity = function(ent)
    reads = reads + 1
    return realEntity2(ent)
end
local trunkOptions = {}
for _, o in ipairs(Stubs.targets.vehicle) do
    if o.name:find('trunk_', 1, true) or o.name:find('theft_', 1, true) then
        trunkOptions[#trunkOptions + 1] = o
        pcall(o.canInteract, marked, 1.0, vec3(0.0, -2.5, 0.5))
    end
end
check('trunk and theft options: no state bag read in canInteract', #trunkOptions > 0 and reads == 0, reads)
Entity = realEntity2
local function anyTrunkShown()
    for _, o in ipairs(trunkOptions) do
        local ok, shown = pcall(o.canInteract, marked, 1.0, vec3(0.0, -2.5, 0.5))
        if ok and shown then
            return true
        end
    end
    return false
end
for _, h in ipairs(Stubs.bagHandlers) do
    if h and h.key == 'disdevNoTrunk' then
        h.fn('entity:41', 'disdevNoTrunk', true)
    end
end
check('disdevNoTrunk kept by its handler', DisDev.Marks.noTrunk(marked) == true)
check('disdevNoTrunk: no trunk option shown', not anyTrunkShown())

-- mileage chip at the wheel (client/mileage.lua): value of the server, unit of the player, 6 s, nothing for a passenger
do
    local odoCar = Stubs.vehicle(42, { model = joaat('sultan'), lock = 1 })
    local metric = true
    ShouldUseMetricMeasurements = function()
        return metric
    end
    IsPauseMenuActive = function()
        return false
    end
    local function lastMileage()
        for i = #nui, 1, -1 do
            if nui[i].action == 'mileage' then
                return nui[i].data
            end
        end
    end
    local C = DisDev.C
    C.mileage, C.mileageShow, C.mileageUnit = true, true, 'auto'
    Entity(odoCar).state:set(DisDev.K.STATE_MILEAGE, 12345, true)
    cache.vehicle, cache.seat = odoCar, -1
    DisDev.ClientMileage.onSeat(-1)
    Stubs.advance(250)
    local shown = lastMileage()
    check(
        'mileage: chip at the wheel with the value of the server',
        shown and shown.visible == true and shown.title == 'Compteur' and shown.text == '12\u{00A0}345 km',
        shown and shown.text
    )
    Stubs.advance(DisDev.K.MILEAGE_SHOW_MS + 500)
    shown = lastMileage()
    check('mileage: chip gone after 6 s', shown and shown.visible == false)
    metric = false
    check('mileage: imperial game setting = miles', DisDev.ClientMileage.text(16093) == '9\u{00A0}999 mi')
    C.mileageUnit = 'km'
    check('mileage: km forced by the server', DisDev.ClientMileage.unit() == 'km')
    C.mileageUnit = 'auto'
    -- first time at the wheel: the value arrives after the seat (server check)
    local newCar = Stubs.vehicle(43, { model = joaat('sultan'), lock = 1 })
    local count = #nui
    cache.vehicle = newCar
    DisDev.ClientMileage.onSeat(-1)
    Stubs.advance(250)
    check('mileage: nothing before the server value', #nui == count)
    DisDev.ClientMileage.onBag('entity:43', 7)
    shown = lastMileage()
    check(
        'mileage: first value of the server shown',
        shown and shown.visible == true and shown.text == '4 mi',
        shown and shown.text
    )
    DisDev.ClientMileage.onSeat(0)
    shown = lastMileage()
    check('mileage: passenger seat hides it', shown and shown.visible == false)
    count = #nui
    cache.seat = 0
    DisDev.ClientMileage.onSeat(0)
    DisDev.ClientMileage.onBag('entity:43', 8)
    check('mileage: no chip for a passenger', #nui == count)
    check('mileage: client export reads the state', Stubs.exported.GetMileage(odoCar) == 12345)
    check('mileage: client export of an unknown entity = nil', Stubs.exported.GetMileage(999999) == nil)
    cache.vehicle, cache.seat = nil, nil
end

Stubs.finish()
