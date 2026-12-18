-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Cruise control, indicators and takeover of esx_cruisecontrol on the REAL files.
-- Server: cruise only for the driver of a car, alive, setting on, min / max speed, number, quota; off always allowed
-- (also after leaving); indicators only for the driver of a car or a bike, mode 0-3, quota; hazard lights stay after
-- the driver left, a turn signal and the cruise control go; bags written by a client put back; exports read the
-- memory; settings off and our stop clear everything; GlobalState flags. Takeover: esx_cruisecontrol stopped at start
-- and when started again, left running after 3 stops in 10 min (« À traiter »), started again when cruise and seatbelt
-- are both off and at our stop. Client: the lights mapping, the keys, the automatic stop, the speed cap and the brake.
-- Mutants on every server check.
-- Run from the resource root: lua tests/lua/drive.lua [report]
local Stubs = dofile('tests/lua/stubs.lua')
local check = Stubs.check

local CRUISE = 'disdev_vehicles:cruise'
local IND = 'disdev_vehicles:indicator'
local CRUISE_BAG, IND_BAG = 'disdevCruise', 'disdevIndicators'
local CC = 'esx_cruisecontrol'

---@param replace table?
---@param withCruiseControl boolean?
---@return table DisDev
local function boot(replace, withCruiseControl)
    Stubs.players, Stubs.vehicles = {}, {}
    Stubs.coreSettings = {}
    Stubs.invoker = 'disdev_core'
    Stubs.stateOf[CC] = nil
    Stubs.started[CC] = withCruiseControl or nil
    Stubs.unstoppable = {}
    Stubs.resourceCalls = {}
    Stubs.todos = {}
    local ns = Stubs.startServer(true, replace)
    Stubs.advance(500)
    for src = 1, 4 do
        Stubs.player(src, {})
    end
    return ns
end

local function settings(values)
    Stubs.coreSettings = values
    Stubs.invoker = 'disdev_core'
    Stubs.emit('disdev_core:settingsChanged', '', 'vehicles')
    Stubs.advance(250)
end

local function send(name, src, ...)
    Stubs.emit(name, src, ...)
    Stubs.advance(250)
end

local function bag(vehicle, key)
    return Stubs.vehicles[vehicle].state[key]
end

local function count(kind, name)
    local n = 0
    for _, c in ipairs(Stubs.resourceCalls) do
        if c[1] == kind and c[2] == name then
            n = n + 1
        end
    end
    return n
end

---@param replace table?
---@return table facts
local function serverFacts(replace)
    local ns = boot(replace)
    local f = {}
    local car = Stubs.vehicle(10, { type = 'automobile', driver = 1 })
    local car2 = Stubs.vehicle(12, { type = 'automobile', driver = 2 })
    local bike = Stubs.vehicle(11, { type = 'bike', driver = 3 })
    local heli = Stubs.vehicle(13, { type = 'heli', driver = 4 })
    Stubs.players[1].vehicle, Stubs.players[2].vehicle = car, car2
    Stubs.players[3].vehicle, Stubs.players[4].vehicle = bike, heli
    f.globals = GlobalState.disdevCruiseActive == true and GlobalState.disdevIndicatorsActive == true

    ---------------------------------------------------------------- cruise
    Stubs.triggered = {}
    send(CRUISE, 1, 80)
    f.cruiseOn = bag(car, CRUISE_BAG) == 80 and Stubs.exported.GetCruiseSpeed(10) == 80
    f.cruiseEvent = Stubs.triggered[1] ~= nil and Stubs.triggered[1].name == 'disdev_vehicles:cruiseChanged'
    send(CRUISE, 3, 80)
    f.cruiseBikeRefused = bag(bike, CRUISE_BAG) == nil
    send(CRUISE, 2, 20)
    f.cruiseMinRefused = bag(car2, CRUISE_BAG) == nil
    send(CRUISE, 2, 900)
    f.cruiseMaxRefused = bag(car2, CRUISE_BAG) == nil
    send(CRUISE, 2, 0 / 0)
    f.cruiseNanRefused = bag(car2, CRUISE_BAG) == nil
    send(CRUISE, 2, '80')
    f.cruiseTypeRefused = bag(car2, CRUISE_BAG) == nil
    -- a passenger (not the driver seat)
    Stubs.vehicles[car2].driver = 4
    send(CRUISE, 2, 80)
    f.cruisePassengerRefused = bag(car2, CRUISE_BAG) == nil
    Stubs.vehicles[car2].driver = 2
    -- dead
    Stubs.players[2].health = 0
    send(CRUISE, 2, 80)
    f.cruiseDeadRefused = bag(car2, CRUISE_BAG) == nil
    Stubs.players[2].health = 200
    -- quota: 4 per second, the 5th refused
    for _ = 1, 4 do
        Stubs.emit(CRUISE, 2, false)
    end
    Stubs.emit(CRUISE, 2, 90)
    f.cruiseQuota = bag(car2, CRUISE_BAG) == nil
    Stubs.advance(1500)
    send(CRUISE, 2, 90)
    f.cruiseQuotaOver = bag(car2, CRUISE_BAG) == 90
    -- off is always allowed, also after leaving the seat
    Stubs.players[2].vehicle, Stubs.vehicles[car2].driver = nil, nil
    send(CRUISE, 2, false)
    f.cruiseOffAfterLeaving = bag(car2, CRUISE_BAG) == nil
    -- a bag written by a client is put back
    Stubs.vehicles[car].state[CRUISE_BAG] = 200
    Stubs.bagChanged('entity:10', CRUISE_BAG, 200)
    f.cruiseBagReverted = bag(car, CRUISE_BAG) == 80 and Stubs.exported.GetCruiseSpeed(10) == 80
    Stubs.vehicles[car2].state[CRUISE_BAG] = 120
    Stubs.bagChanged('entity:12', CRUISE_BAG, 120)
    f.cruiseForgedCleared = bag(car2, CRUISE_BAG) == nil and Stubs.exported.GetCruiseSpeed(12) == nil
    -- the driver gets out: the sweep turns it off
    Stubs.vehicles[car].driver = nil
    Stubs.advance(2500)
    f.cruiseSweep = bag(car, CRUISE_BAG) == nil
    Stubs.vehicles[car].driver = 1

    ---------------------------------------------------------------- indicators
    send(IND, 1, 1)
    f.indLeft = bag(car, IND_BAG) == 1 and Stubs.exported.GetIndicators(10) == 1
    send(IND, 3, 2)
    f.indBike = bag(bike, IND_BAG) == 2
    send(IND, 4, 3)
    f.indHeliRefused = bag(heli, IND_BAG) == nil
    send(IND, 1, 7)
    f.indRangeRefused = bag(car, IND_BAG) == 1
    send(IND, 1, 'x')
    f.indTypeRefused = bag(car, IND_BAG) == 1
    send(IND, 1, 0)
    f.indOff = bag(car, IND_BAG) == nil and Stubs.exported.GetIndicators(10) == 0
    -- quota: 6 per second
    for _ = 1, 6 do
        Stubs.emit(IND, 1, 0)
    end
    Stubs.emit(IND, 1, 2)
    f.indQuota = bag(car, IND_BAG) == nil
    Stubs.advance(1500)
    -- a passenger cannot
    Stubs.players[2].vehicle = car
    send(IND, 2, 3)
    f.indPassengerRefused = bag(car, IND_BAG) == nil
    -- hazard lights stay when the driver leaves, a turn signal goes
    send(IND, 1, 3)
    send(IND, 3, 1)
    Stubs.vehicles[car].driver, Stubs.vehicles[bike].driver = nil, nil
    Stubs.advance(2500)
    f.hazardStays = bag(car, IND_BAG) == 3
    f.turnSignalGoes = bag(bike, IND_BAG) == nil
    Stubs.vehicles[car].driver = 1
    -- a bag written by a client is put back
    Stubs.vehicles[car].state[IND_BAG] = 1
    Stubs.bagChanged('entity:10', IND_BAG, 1)
    f.indBagReverted = bag(car, IND_BAG) == 3
    -- the vehicle is gone: forgotten
    send(CRUISE, 1, 70)
    Stubs.emit('entityRemoved', nil, car)
    f.removedForgotten = ns.DriveAids.cruiseOf(car) == nil and ns.DriveAids.indicatorsOf(car) == 0

    ---------------------------------------------------------------- settings off, stop
    send(CRUISE, 1, 70)
    send(IND, 1, 3)
    settings({ Cruise = { enabled = false }, Indicators = { enabled = false } })
    f.offClears = bag(car, CRUISE_BAG) == nil
        and bag(car, IND_BAG) == nil
        and GlobalState.disdevCruiseActive == nil
        and GlobalState.disdevIndicatorsActive == nil
    Stubs.advance(1500)
    send(CRUISE, 1, 70)
    send(IND, 1, 3)
    f.offRefused = bag(car, CRUISE_BAG) == nil and bag(car, IND_BAG) == nil
    send(IND, 1, 0)
    f.offStillOff = bag(car, IND_BAG) == nil
    settings({})
    Stubs.advance(1500)
    send(CRUISE, 1, 70)
    send(IND, 1, 3)
    Stubs.emit('onResourceStop', nil, 'disdev_vehicles')
    f.stopClears = bag(car, CRUISE_BAG) == nil
        and bag(car, IND_BAG) == nil
        and GlobalState.disdevCruiseActive == nil
        and GlobalState.disdevIndicatorsActive == nil
    return f
end

local base = serverFacts()
for name, value in pairs(base) do
    check('drive server: ' .. name, value == true)
end
check('drive server: no missing locale', #Stubs.missing == 0, table.concat(Stubs.missing, ', '))

---------------------------------------------------------------- takeover

---@param replace table?
---@return table facts
local function takeoverFacts(replace)
    boot(replace, true)
    local f = {}
    f.stoppedAtStart = count('stop', CC) == 1 and Stubs.started[CC] == nil
    -- started again (by the owner or a script): stopped again, twice more
    for _ = 1, 2 do
        StartResource(CC)
        Stubs.emit('onResourceStart', nil, CC)
        Stubs.advance(250)
    end
    f.stoppedThreeTimes = count('stop', CC) == 3 and Stubs.started[CC] == nil and Stubs.todos.takeover_failed == nil
    -- a 4th time within 10 min: left running, « À traiter »
    StartResource(CC)
    Stubs.emit('onResourceStart', nil, CC)
    Stubs.advance(250)
    f.leftRunning = count('stop', CC) == 3 and Stubs.started[CC] == true and Stubs.todos.takeover_failed ~= nil
    -- 10 min later: stopped again, the line closes
    Stubs.advance(10 * 60 * 1000)
    Stubs.emit('onResourceStart', nil, CC)
    Stubs.advance(250)
    f.windowOver = count('stop', CC) == 4 and Stubs.started[CC] == nil and Stubs.todos.takeover_failed == nil
    -- cruise and seatbelt both off: started again; one back on: stopped again
    settings({ Cruise = { enabled = false }, Seatbelt = { enabled = false } })
    f.bothOffStarts = Stubs.started[CC] == true and count('start', CC) >= 4
    settings({ Cruise = { enabled = false } })
    f.oneOnStops = Stubs.started[CC] == nil and count('stop', CC) == 5
    -- our stop: started again
    Stubs.emit('onResourceStop', nil, 'disdev_vehicles')
    f.restoredAtStop = Stubs.started[CC] == true
    -- a script that cannot be stopped: « À traiter »
    boot(replace, true)
    Stubs.unstoppable[CC] = true
    StartResource(CC)
    Stubs.emit('onResourceStart', nil, CC)
    Stubs.advance(250)
    f.unstoppable = Stubs.todos.takeover_failed ~= nil and Stubs.started[CC] == true
    return f
end

local tk = takeoverFacts()
for name, value in pairs(tk) do
    check('takeover: ' .. name, value == true)
end

local function mutant(label, path, from, to, facts, fact)
    local src = Stubs.read(path)
    local s, e = src:find(from, 1, true)
    check('mutant pattern found: ' .. label, s ~= nil)
    if s then
        local ok, f = pcall(facts, { [path] = src:sub(1, s - 1) .. to .. src:sub(e + 1) })
        check('mutant killed: ' .. label, not ok or f[fact] == false, not ok and tostring(f):sub(1, 80) or nil)
    end
end
local SD = 'server/drive_aids.lua'
mutant('driver seat', SD, 'GetPedInVehicleSeat(vehicle, -1) ~= ped or ', '', serverFacts, 'cruisePassengerRefused')
mutant('vehicle type', SD, ' or not types[GetVehicleType(vehicle)]', '', serverFacts, 'cruiseBikeRefused')
mutant('alive', SD, 'GetEntityHealth(ped) <= 0', 'false', serverFacts, 'cruiseDeadRefused')
mutant('cruise min speed', SD, 'kmh < DisDev.S.Cruise.minSpeed or ', '', serverFacts, 'cruiseMinRefused')
mutant('cruise max speed', SD, ' or kmh > K.CRUISE_MAX_KMH', '', serverFacts, 'cruiseMaxRefused')
mutant('cruise NaN', SD, ' or kmh ~= kmh', '', serverFacts, 'cruiseNanRefused')
mutant(
    'cruise quota',
    SD,
    "not Rate.hit(src, 'cruise', K.CRUISE_RATE, K.CRUISE_RATE_MS)",
    'false',
    serverFacts,
    'cruiseQuota'
)
mutant(
    'cruise setting',
    SD,
    '    if not DisDev.running or not DisDev.S.Cruise.enabled then\n        return\n    end\n',
    '',
    serverFacts,
    'offRefused'
)
mutant('indicator range', SD, 'mode < 0 or mode > 3', 'false', serverFacts, 'indRangeRefused')
mutant(
    'indicator quota',
    SD,
    "not Rate.hit(src, 'indicator', K.INDICATOR_RATE, K.INDICATOR_RATE_MS)",
    'false',
    serverFacts,
    'indQuota'
)
mutant('bag put back', SD, 'Entity(vehicle).state:set(key, truth, true)', '', serverFacts, 'cruiseBagReverted')
mutant('hazard kept', SD, 'elseif entry.mode ~= 3 then', 'else', serverFacts, 'hazardStays')
mutant(
    'clear on stop',
    SD,
    'function DriveAids.stop()\n    for vehicle in pairs(cruise) do\n        DriveAids.setCruise(vehicle, nil, 0)\n    end\n',
    'function DriveAids.stop()\n',
    serverFacts,
    'stopClears'
)
local ST = 'server/takeover.lua'
mutant('takeover limit', ST, 'if not Takeover.mayStop(list, now) then', 'if false then', takeoverFacts, 'leftRunning')
mutant('takeover restore', ST, '            startOne(entry.name)\n', '', takeoverFacts, 'restoredAtStop')
mutant(
    'takeover settings',
    ST,
    'local wanted = Takeover.wanted(entry, DisDev.S)',
    'local wanted = true',
    takeoverFacts,
    'bothOffStarts'
)

---------------------------------------------------------------- client

local needed = {
    ['shared/init.lua'] = true,
    ['shared/constants.lua'] = true,
    ['shared/factory.lua'] = true,
    ['shared/key_rules.lua'] = true,
    ['shared/vehicle_layouts.lua'] = true,
    ['shared/settings.lua'] = true,
    ['shared/takeover.lua'] = true,
    ['bridge/client/framework.lua'] = true,
    ['client/settings.lua'] = true,
    ['client/cruise.lua'] = true,
    ['client/indicators.lua'] = true,
}
local empty = setmetatable({}, {
    __index = function(_, path)
        return not needed[path] and '' or nil
    end,
})

local world = { speed = 0.0, side = 0.0, body = 1000.0, collided = false, wheels = true, engine = true, pedal = 0.0 }
local pressed = {} ---@type table<integer, number> gas pressed for the driver this frame
function GetEntitySpeedVector()
    return vector3(world.side, world.speed / 3.6, 0.0)
end
function IsVehicleOnAllWheels()
    return world.wheels
end
function GetIsVehicleEngineRunning()
    return world.engine
end
function GetControlNormal(_, control)
    return control == 71 and world.pedal or 0.0
end
function SetControlNormal(_, control, value)
    pressed[control] = value
end
function GetVehicleBodyHealth()
    return world.body
end
function HasEntityCollidedWithAnything()
    return world.collided
end
function ShouldUseMetricMeasurements()
    return true
end

Stubs.players, Stubs.vehicles = {}, {}
Stubs.player(1, {})
local car = Stubs.vehicle(20, { type = 'automobile' })
local other = Stubs.vehicle(21, { type = 'automobile' })
local view = {
    rev = 1,
    cruise = { active = true, key = 'CAPITAL', minSpeed = 30, step = 5 },
    indicators = { active = true, keyLeft = 'LEFT', keyRight = 'RIGHT', keyHazard = 'UP', autoCancel = true },
}
GlobalState = { disdevVehicles = view }
cache.vehicle, cache.seat = nil, nil
Stubs.started.disdev_hud = nil -- notifications through ox_lib
local ns = Stubs.load('client', empty)
GlobalState.disdevVehicles = view
Stubs.bagChanged('global', 'disdevVehicles', view)
local T, Cruise, Ind = ns.Takeover, ns.ClientCruise, ns.ClientIndicators

-- pure rules
check('rule: same key again = off', T.nextIndicator(1, 1) == 0 and T.nextIndicator(1, 3) == 3)
check('rule: turn taken at 60°', T.turned(10, 75) and not T.turned(10, 50) and T.turned(350, 60))
check('rule: fix only when different', T.indicatorFix(3, 3) == nil and T.indicatorFix(nil, 1) == 0)
check('rule: mode bounds', T.indicatorMode(9) == 0 and T.indicatorMode(2.0) == 2 and T.indicatorMode('1') == 0)
-- real cruise control: gas, cap, the driver's foot
local gas, cap = Cruise.drive({ kmh = 70, target = 90, pedal = 0.0, ours = 0.0 })
check('rule: far below = more gas, capped', cap and gas > 0.9)
local gasNear = Cruise.drive({ kmh = 89.5, target = 90, pedal = 0.0, ours = 0.0 })
check('rule: near the speed = light gas', gasNear > 0 and gasNear < 0.5)
gas, cap = Cruise.drive({ kmh = 100, target = 90, pedal = 0.0, ours = 0.0 })
check('rule: above (after a takeover) = coast, no cap', gas == 0 and not cap)
gas, cap = Cruise.drive({ kmh = 90, target = 90, pedal = 1.0, ours = 0.3 })
check('rule: driver presses more = takeover, no cap', gas == 0 and not cap)
gas, cap = Cruise.drive({ kmh = 90, target = 90, pedal = 0.3, ours = 0.3 })
check('rule: our own gas read back = no takeover', gas > 0 and cap)
check(
    'rule: off road / engine off stop it',
    Cruise.shouldStop({ braking = false, sameSeat = true, exists = true, crashed = false, offRoadMs = 600 })
        and Cruise.shouldStop({ braking = false, sameSeat = true, exists = true, crashed = false, engine = false })
        and not Cruise.shouldStop({ braking = false, sameSeat = true, exists = true, crashed = false, offRoadMs = 200 })
)
check(
    'rule: cruise stops on brake / seat / crash',
    Cruise.shouldStop({ braking = true, sameSeat = true, exists = true, crashed = false })
        and Cruise.shouldStop({ braking = false, sameSeat = false, exists = true, crashed = false })
        and Cruise.shouldStop({ braking = false, sameSeat = true, exists = true, crashed = true })
        and not Cruise.shouldStop({ braking = false, sameSeat = true, exists = true, crashed = false })
)

-- lights mapping (the BUG of 18/12: left must light turnSignal 1, right turnSignal 0)
Ind.apply(car, 1)
check('lights: left = turnSignal 1 = read 1', GetVehicleIndicatorLights(car) == 1)
Ind.apply(car, 2)
check('lights: right = turnSignal 0 = read 2', GetVehicleIndicatorLights(car) == 2)
Ind.apply(car, 3)
check('lights: hazard = both', GetVehicleIndicatorLights(car) == 3)
Ind.apply(car, 0)

-- keys
local binds = {}
local addKeybind = lib.addKeybind
lib.addKeybind = function(data)
    binds[data.name] = data
    return addKeybind(data)
end
Cruise.start()
Ind.start()
check(
    'client: key mappings',
    binds.disdev_vehicles_cruise
        and binds.disdev_vehicles_cruise.defaultKey == 'CAPITAL'
        and binds.disdev_vehicles_indicator_left.defaultKey == 'LEFT'
        and binds.disdev_vehicles_indicator_right.defaultKey == 'RIGHT'
        and binds.disdev_vehicles_hazard.defaultKey == 'UP'
)
Stubs.serverEvents = {}
binds.disdev_vehicles_indicator_left.onPressed()
Cruise.toggle()
check('client keys: on foot = nothing, silent', #Stubs.serverEvents == 0 and #Stubs.notified == 0)
cache.vehicle, cache.seat = car, 0
binds.disdev_vehicles_indicator_left.onPressed()
Cruise.toggle()
check('client keys: passenger = nothing', #Stubs.serverEvents == 0)
cache.seat = -1
Stubs.nuiFocused = true
binds.disdev_vehicles_indicator_left.onPressed()
check('client keys: NUI focused = nothing', #Stubs.serverEvents == 0)
Stubs.nuiFocused = false
binds.disdev_vehicles_indicator_left.onPressed()
check('client keys: driver asks left', Stubs.serverEvents[1] and Stubs.serverEvents[1].args[1] == 1)

-- the server answered: every client applies, the driver watch stops the turn signal after the turn
Stubs.vehicles[car].state[IND_BAG] = 1
Ind.onBag('entity:20', 1)
check('client: bag applied', GetVehicleIndicatorLights(car) == 1)
Ind.onBag('entity:21', 3)
check('client: another vehicle applied too', GetVehicleIndicatorLights(other) == 3)
Stubs.serverEvents = {}
Ind.watch()
Stubs.vehicles[car].heading = 90.0
Stubs.steering = 20.0
Stubs.advance(500)
check('client: still turning = kept', #Stubs.serverEvents == 0)
Stubs.steering = 1.0
Stubs.advance(500)
check('client: turn taken = off asked', Stubs.serverEvents[1] and Stubs.serverEvents[1].args[1] == 0)
-- another script changed the lights: ours win
Stubs.vehicles[car].state[IND_BAG] = 3
Ind.onBag('entity:20', 3)
SetVehicleIndicatorLights(car, 0, false)
Stubs.advance(500)
check('client: lights put back', GetVehicleIndicatorLights(car) == 3)

-- cruise: too slow
Stubs.serverEvents, Stubs.notified = {}, {}
world.speed = 20.0
Cruise.toggle()
check('client cruise: too slow = told, nothing asked', #Stubs.serverEvents == 0 and Stubs.notified[1] ~= nil)
world.speed = 92.4
Cruise.toggle()
check('client cruise: asks the speed', Stubs.serverEvents[1] and Stubs.serverEvents[1].args[1] == 92)
Stubs.vehicles[car].state[CRUISE_BAG] = 92
Cruise.onBag('entity:20', 92)
Stubs.serverEvents = {}
world.pedal, pressed = 0.0, {}
Stubs.advance(250)
check('client cruise: on = speed held', Cruise.speed() == 92)
check('client cruise: cap at the speed', math.abs((Stubs.maxSpeed[car] or 0) - 92 / 3.6) < 0.01)
check('client cruise: gas pressed for the driver', (pressed[71] or 0) > 0)
check('client cruise: kept while driving', #Stubs.serverEvents == 0)
-- the driver accelerates: he takes over, the cap goes; he lets go: back to the speed
world.pedal = 1.0
Stubs.advance(250)
check('client cruise: takeover = no cap', Stubs.maxSpeed[car] == 999.0 and Cruise.speed() == 92)
world.pedal, world.speed = 0.0, 110.0
pressed = {}
Stubs.advance(250)
check('client cruise: let go above = coasts, no gas', Stubs.maxSpeed[car] == 999.0 and pressed[71] == nil)
world.speed = 92.0
Stubs.advance(250)
check('client cruise: back at the speed = held again', math.abs(Stubs.maxSpeed[car] - 92 / 3.6) < 0.01)
-- hidden keys: faster / slower by the step
Stubs.serverEvents = {}
Cruise.adjust(1)
check('client cruise: faster = +step asked', Stubs.serverEvents[1] and Stubs.serverEvents[1].args[1] == 97)
Cruise.onBag('entity:20', 97)
check('client cruise: new speed held', Cruise.speed() == 97)
Stubs.serverEvents = {}
Cruise.onBag('entity:20', 30)
Cruise.adjust(-1)
check('client cruise: never below the minimum', #Stubs.serverEvents == 0)
Cruise.onBag('entity:20', 92)
-- off the road (not on its wheels) for a while
world.wheels = false
Stubs.advance(1000)
world.wheels = true
check('client cruise: off the road = off', Cruise.speed() == nil)
Cruise.onBag('entity:20', 92)
world.engine = false
Stubs.advance(250)
world.engine = true
check('client cruise: engine off = off', Cruise.speed() == nil)
Cruise.onBag('entity:20', 92)
Stubs.serverEvents = {}
Stubs.controls[72] = true
Stubs.advance(250)
Stubs.controls[72] = nil
check(
    'client cruise: brake = cap removed, server told',
    Cruise.speed() == nil and Stubs.maxSpeed[car] == 999.0 and Stubs.serverEvents[1].args[1] == false
)
-- a crash
Cruise.onBag('entity:20', 92)
world.body = 900.0
Stubs.advance(250)
check('client cruise: crash = off', Cruise.speed() == nil)
-- a passenger never caps
cache.seat = 0
Stubs.maxSpeed[car] = nil
Cruise.onBag('entity:20', 80)
check('client cruise: passenger = display only', Stubs.maxSpeed[car] == nil and Cruise.speed() == nil)
cache.seat = -1
-- leaving the seat
Cruise.onBag('entity:20', 80)
cache.vehicle = nil
Cruise.onVehicle()
check('client cruise: leaving = off', Cruise.speed() == nil)
Cruise.shutdown()
Ind.stop()
Stubs.advance(500)
check('client: stop = lights off, no thread', GetVehicleIndicatorLights(other) == 0 and Stubs.liveThreads() == 0)
check('client: no missing locale', #Stubs.missing == 0, table.concat(Stubs.missing, ', '))

Stubs.finish()
