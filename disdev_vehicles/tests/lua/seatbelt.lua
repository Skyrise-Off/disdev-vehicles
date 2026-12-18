-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Seatbelt on the REAL files. Server: fasten only alive in a car (not a bike), unfasten always, quota, setting off,
-- esx_cruisecontrol stopped by our server (ours keeps running), a bag written by a client put back, the export reads
-- the server memory and unbuckles a player found on foot, stop clears everything.
-- Client: the ejection rule, the key (car / bike / on foot / off), unbuckled on leaving, the watch ejects on a crash
-- like the game (ped flag 32, car velocity before the crash).
-- Mutants on every server check.
-- Run from the resource root: lua tests/lua/seatbelt.lua [report]
local Stubs = dofile('tests/lua/stubs.lua')
local check = Stubs.check

local EVENT = 'disdev_vehicles:seatbelt'
local BAG = 'disdevBelt'

---@param replace table?
---@return table DisDev
local function boot(replace)
    Stubs.players, Stubs.vehicles = {}, {}
    Stubs.coreSettings = {}
    Stubs.invoker = 'disdev_core'
    Stubs.started.esx_cruisecontrol = nil
    Stubs.stateOf.esx_cruisecontrol = nil
    local ns = Stubs.startServer(true, replace)
    Stubs.advance(500)
    Stubs.player(1, {})
    Stubs.player(2, {})
    Stubs.player(3, {})
    return ns
end

local function settings(values)
    Stubs.coreSettings = { Seatbelt = values }
    Stubs.invoker = 'disdev_core'
    Stubs.emit('disdev_core:settingsChanged', '', 'vehicles')
end

local function ask(src, on)
    Stubs.emit(EVENT, src, on)
    Stubs.advance(250)
end

local function belt(src)
    return Stubs.players[src].state[BAG]
end

local function changes()
    local n = 0
    for _, e in ipairs(Stubs.triggered) do
        if e.name == 'disdev_vehicles:seatbeltChanged' then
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
    local car = Stubs.vehicle(10, { type = 'automobile' })
    local bike = Stubs.vehicle(11, { type = 'bike' })
    f.globalOn = GlobalState.disdevBeltActive == true
    -- on foot: refused
    ask(1, true)
    f.footRefused = belt(1) == nil
    -- in a car (passenger seat counts): fastened, export true, event
    Stubs.players[1].vehicle = car
    Stubs.triggered = {}
    ask(1, true)
    f.carOn = belt(1) == true and Stubs.exported.IsSeatbeltOn(1) == true and changes() == 1
    -- a bike: refused
    Stubs.players[2].vehicle = bike
    ask(2, true)
    f.bikeRefused = belt(2) == nil
    -- dead in a car: refused
    Stubs.players[3].vehicle, Stubs.players[3].health = car, 0
    ask(3, true)
    f.deadRefused = belt(3) == nil
    Stubs.players[3].health = 200
    -- a wrong value: refused
    ask(3, 'yes')
    f.badArgRefused = belt(3) == nil
    -- unfasten always allowed
    ask(1, false)
    f.offAllowed = belt(1) == nil and Stubs.exported.IsSeatbeltOn(1) == false
    -- quota: 4 per second, the 5th refused
    Stubs.players[2].vehicle = car
    for _ = 1, 4 do
        Stubs.emit(EVENT, 2, true)
    end
    Stubs.players[2].state[BAG] = nil
    ns.Seatbelt.onDropped(2) -- the memory too, the quota stays
    Stubs.emit(EVENT, 2, true)
    f.quota = belt(2) == nil
    Stubs.advance(1500)
    ask(2, true)
    f.quotaOver = belt(2) == true
    -- a bag written by a client is put back
    Stubs.players[3].state[BAG] = true
    Stubs.bagChanged('player:3', BAG, true)
    f.bagReverted = belt(3) == nil and Stubs.exported.IsSeatbeltOn(3) == false
    -- on foot with a belt the client never cleared: the export says no and clears it
    ask(1, true)
    Stubs.players[1].vehicle = nil
    f.footExport = Stubs.exported.IsSeatbeltOn(1) == false and belt(1) == nil
    -- setting off: refused and cleared
    Stubs.players[1].vehicle = car
    ask(1, true)
    settings({ enabled = false })
    f.offClears = belt(1) == nil and belt(2) == nil and GlobalState.disdevBeltActive == nil
    ask(1, true)
    f.offRefused = belt(1) == nil
    settings({ enabled = true })
    -- esx_cruisecontrol started: stopped by our server, ours keeps running
    Stubs.started.esx_cruisecontrol = true
    ask(1, true)
    Stubs.emit('onResourceStart', nil, 'esx_cruisecontrol')
    Stubs.advance(250)
    f.cruiseStopped = belt(1) == true
        and GlobalState.disdevBeltActive == true
        and Stubs.started.esx_cruisecontrol == nil
    -- our stop clears every belt
    Stubs.emit('onResourceStop', nil, 'disdev_vehicles')
    f.stopClears = belt(1) == nil and GlobalState.disdevBeltActive == nil
    return f
end

local base = serverFacts()
for name, value in pairs(base) do
    check('seatbelt server: ' .. name, value == true)
end
check('seatbelt server: no missing locale', #Stubs.missing == 0, table.concat(Stubs.missing, ', '))

local function mutant(label, path, from, to, fact)
    local src = Stubs.read(path)
    local s, e = src:find(from, 1, true)
    check('mutant pattern found: ' .. label, s ~= nil)
    if s then
        local f = serverFacts({ [path] = src:sub(1, s - 1) .. to .. src:sub(e + 1) })
        check('mutant killed: ' .. label, f[fact] == false)
    end
end
mutant('the car check', 'server/seatbelt.lua', 'not K.BELT_TYPES[GetVehicleType(vehicle)]', 'false', 'bikeRefused')
mutant('the alive check', 'server/seatbelt.lua', 'GetEntityHealth(ped) <= 0', 'false', 'deadRefused')
mutant('the value type', 'server/seatbelt.lua', "type(on) ~= 'boolean'", 'false', 'badArgRefused')
mutant('the quota', 'server/seatbelt.lua', "not Rate.hit(src, 'belt', K.BELT_RATE, K.BELT_RATE_MS)", 'false', 'quota')
mutant(
    'the setting',
    'server/seatbelt.lua',
    'if active and Seatbelt.carOf(src) then',
    'if Seatbelt.carOf(src) then',
    'offRefused'
)
mutant(
    'the bag put back',
    'server/seatbelt.lua',
    'Player(src).state:set(K.STATE_BELT, belts[src], true)',
    '',
    'bagReverted'
)
mutant(
    'the on foot export',
    'server/seatbelt.lua',
    'if not active or not Seatbelt.carOf(src) then',
    'if false then',
    'footExport'
)
mutant(
    'the clear on stop',
    'server/seatbelt.lua',
    'function Seatbelt.stop()\n    clearAll()',
    'function Seatbelt.stop()\n',
    'stopClears'
)

---------------------------------------------------------------- client

-- only the files the seatbelt needs (the others are left empty: their natives are tested in client.lua)
local needed = {
    ['shared/init.lua'] = true,
    ['shared/constants.lua'] = true,
    ['shared/factory.lua'] = true,
    ['shared/key_rules.lua'] = true,
    ['shared/vehicle_layouts.lua'] = true,
    ['shared/settings.lua'] = true,
    ['bridge/client/framework.lua'] = true,
    ['client/settings.lua'] = true,
    ['client/seatbelt.lua'] = true,
}
local empty = setmetatable({}, {
    __index = function(_, path)
        return not needed[path] and '' or nil
    end,
})

-- natives of the client used by client/seatbelt.lua
local world = { speed = 0.0, body = 1000.0, collided = false, moved = nil, ragdoll = false, health = nil, flag = nil }
function SetPedConfigFlag(_, flag, on)
    if flag == 32 then
        world.flag = on
    end
end
function GetEntityVelocity()
    return vector3(0.0, world.speed / 3.6, 0.5) -- world velocity of the car (a small climb)
end
function GetEntitySpeedVector()
    return vector3(0.0, world.speed / 3.6, 0.0)
end
function GetVehicleBodyHealth()
    return world.body
end
function HasEntityCollidedWithAnything()
    return world.collided
end
function GetEntityForwardVector()
    return vector3(0.0, 1.0, 0.0)
end
function SetEntityCoords(_, x, y, z)
    world.moved = { x, y, z }
end
function SetEntityVelocity(_, x, y, z)
    world.velocity = { x, y, z }
end
function SetPedToRagdoll()
    world.ragdoll = true
end
function SetEntityHealth(_, health)
    world.health = health
end
function DisableControlAction() end
function IsDisabledControlJustPressed()
    return false
end

Stubs.players, Stubs.vehicles = {}, {}
Stubs.player(1, {})
local car = Stubs.vehicle(20, { type = 'automobile' })
local bike = Stubs.vehicle(21, { type = 'bike' })
local view = {
    rev = 1,
    seatbelt = {
        active = true,
        key = 'B',
        eject = true,
        ejectSpeed = 70,
        ejectDrop = 45,
        ejectDamage = 25,
        blockExit = false,
        volume = 60,
    },
}
local nui = {}
function SendNUIMessage(msg)
    nui[#nui + 1] = msg
end
GlobalState = { disdevVehicles = view }
LocalPlayer = { state = {} }
cache.vehicle = nil
Stubs.started.disdev_core = nil -- notifications through ox_lib
local ns = Stubs.load('client', empty)
GlobalState.disdevVehicles = view
Stubs.bagChanged('global', 'disdevVehicles', view)
local Belt = ns.ClientSeatbelt
local C = ns.C

check('client: rule ejects on a hard crash', Belt.shouldEject(80, 40, true, C))
check('client: no crash, no ejection (braking)', not Belt.shouldEject(80, 40, false, C))
check('client: below the speed', not Belt.shouldEject(60, 10, true, C))
check('client: a small drop', not Belt.shouldEject(80, 60, true, C))
check('client: reversing never ejects', not Belt.shouldEject(-80, 0, true, C))

-- the key
local bind = nil
local addKeybind = lib.addKeybind
lib.addKeybind = function(data)
    if data.name == 'disdev_vehicles_seatbelt' then
        bind = data
    end
    return addKeybind(data)
end
Belt.start()
check('client flag 32: on foot = false', world.flag == false)
check('client: key mapping B', bind ~= nil and bind.defaultKey == 'B' and bind.onPressed == Belt.toggle)
Stubs.serverEvents = {}
Belt.toggle()
check('client key: on foot = nothing, silent', #Stubs.serverEvents == 0 and #Stubs.notified == 0)
cache.vehicle = bike
Belt.toggle()
check('client key: a bike = no seatbelt', #Stubs.serverEvents == 0 and Stubs.notified[1] ~= nil)
cache.vehicle = car
Belt.toggle()
local sent = Stubs.serverEvents[1]
check('client key: a car asks the server', sent ~= nil and sent.name == EVENT and sent.args[1] == true)

-- the server answered: the bag
Stubs.serverEvents, Stubs.notified, nui = {}, {}, {}
Belt.onBag(true)
check('client: buckled by the server', Belt.isOn())
check(
    'client sound: buckle click for this player, volume of /disdev',
    nui[1] and nui[1].action == 'beltSound' and nui[1].data.on == true and math.abs(nui[1].data.volume - 0.6) < 1e-9
)
check('client: no HUD = a short text too', #Stubs.notified == 1)
-- DisDev HUD shows the icon: the sound stays, the text goes (one display only)
Stubs.notified, nui = {}, {}
Stubs.bagChanged('global', 'disdevHudActive', true)
Belt.onBag(nil)
check('client sound: release and webbing', nui[1] and nui[1].action == 'beltSound' and nui[1].data.on == false)
check('client: DisDev HUD running = no text', #Stubs.notified == 0)
Stubs.bagChanged('global', 'disdevHudActive', nil)
view.seatbelt.volume = 0
Stubs.bagChanged('global', 'disdevVehicles', view)
nui = {}
Belt.onBag(true)
check('client sound: volume 0 = silent', #nui == 0)
view.seatbelt.volume = 60
Stubs.bagChanged('global', 'disdevVehicles', view)
Belt.toggle()
check('client key: unfasten', Stubs.serverEvents[1] and Stubs.serverEvents[1].args[1] == false)
-- leaving the car buckled: unfastened
Stubs.serverEvents = {}
cache.vehicle = nil
Belt.onVehicle()
check('client: leaving unbuckles', Stubs.serverEvents[1] and Stubs.serverEvents[1].args[1] == false)
Belt.onBag(nil)

-- our seatbelt off (setting or another script): the key is silent
view.seatbelt.active = false
Stubs.bagChanged('global', 'disdevVehicles', view)
cache.vehicle = car
Stubs.serverEvents = {}
Belt.toggle()
check('client key: off = nothing', #Stubs.serverEvents == 0)
view.seatbelt.active = true
Stubs.bagChanged('global', 'disdevVehicles', view)

-- the watch: unbuckled, 90 km/h, then a crash
world.speed, world.body = 90.0, 1000.0
cache.vehicle = car
Belt.watch()
check('client flag 32: unbuckled in a car = true (the game breaks the windscreen)', world.flag == true)
Stubs.advance(500)
world.speed, world.body = 20.0, 850.0
Stubs.advance(500)
check('client watch: ejected on a crash', world.moved ~= nil and world.ragdoll and world.health ~= nil)
check(
    'client eject: like the game (same x/y, z - 0.47, car velocity before the crash as is)',
    world.moved[1] == 0.0
        and world.moved[2] == 0.0
        and math.abs(world.moved[3] + 0.47) < 1e-6
        and math.abs(world.velocity[2] - 90 / 3.6) < 1e-6
        and world.velocity[3] == 0.5
)
-- buckled: no ejection
world.moved, world.ragdoll = nil, false
world.speed, world.body = 90.0, 850.0
Belt.onBag(true)
check('client flag 32: buckled = false', world.flag == false)
Stubs.advance(500)
world.speed, world.body = 10.0, 700.0
Stubs.advance(500)
check('client watch: buckled = never ejected', world.moved == nil)
check('client watch: buckled without exit block = no thread', Stubs.liveThreads() == 0)
Belt.onBag(nil)
-- on foot: no thread
cache.vehicle = nil
Belt.onVehicle()
Stubs.advance(500)
check('client: on foot = no thread', Stubs.liveThreads() == 0)
check('client flag 32: out of the car = false', world.flag == false)
cache.vehicle = car
Belt.watch()
Belt.stop()
check('client flag 32: resource stop = false', world.flag == false)
cache.vehicle = nil
check('client: no missing locale', #Stubs.missing == 0, table.concat(Stubs.missing, ', '))

Stubs.finish()
