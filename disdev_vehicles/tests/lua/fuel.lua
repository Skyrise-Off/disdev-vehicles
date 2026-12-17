-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Fuel on the REAL server files: the server computes every quantity and every price (state level x tank of the server,
-- what the player can pay, server clock), money taken in advance and the rest refunded once, distance and station
-- checks, drive reports (drops only), SetFuel of a client (bounded, journal), jerrican, other fuel scripts (ours off,
-- relay, back), LegacyFuel exports. Mutants at the end: a removed check must make a test fail.
-- Run from the resource root: lua tests/lua/fuel.lua [report]
local Stubs = dofile('tests/lua/stubs.lua')
local check = Stubs.check

local STATION = { x = 1246.3, y = -1485.5, z = 33.9 } -- first station of config/stations.lua
local PUMP = vector3(STATION.x + 1.0, STATION.y, STATION.z)

---A fresh world: player 1 at the pump with money, a parked sultan (65 L) beside him at 50 %.
---@return integer car
local function world()
    Stubs.players = {}
    Stubs.vehicles = {}
    Stubs.player(1, { x = STATION.x, y = STATION.y, z = STATION.z, cash = 1000, bank = 5000 })
    Stubs.player(2, { x = STATION.x + 0.5, y = STATION.y, z = STATION.z, cash = 1000, bank = 0 })
    local car = Stubs.vehicle(10, { x = STATION.x + 2.0, y = STATION.y, z = STATION.z })
    Stubs.vehicles[car].state.fuel = 50.0
    return car
end

---@param ms integer?
local function later(ms)
    Stubs.now = Stubs.now + (ms or 1500) -- past the rate limits
end

---Runs the scenario of the money: returns a table of facts (used by the mutants too).
---@param replace table?
---@return table facts
local function scenario(replace)
    local facts = {}
    local car = world()
    Stubs.convars = {}
    Stubs.coreSettings = {} -- the core answers at once (file values)
    local ns = Stubs.startServer(true, replace)
    local ok, err, arg

    -- nozzle
    ok, err = Stubs.call('pump:take', 1, vector3(0.0, 0.0, 0.0))
    facts.farPump = ok == false and (err == 'err_too_far_pump' or err == 'fuel_no_station')
    ok, err = Stubs.call('fuel:start', 1, 10, 'full')
    facts.noNozzle = ok == false and err == 'fuel_no_nozzle'
    later()
    ok = Stubs.call('pump:take', 1, PUMP)
    facts.take = ok == true and type(Stubs.players[1].state.disdevFuelNozzle) == 'table'
    later()
    ok, err = Stubs.call('pump:take', 2, PUMP)
    facts.busy = ok == false and err == 'fuel_pump_busy'

    -- engine on
    Stubs.vehicles[car].running = true
    later()
    ok, err = Stubs.call('fuel:start', 1, 10, 'full')
    facts.engine = ok == false and err == 'fuel_engine_on'
    Stubs.vehicles[car].running = false

    -- vehicle too far from the pump / player too far from the vehicle
    Stubs.vehicles[car].x = STATION.x + 40.0
    later()
    ok, err = Stubs.call('fuel:start', 1, 10, 'full')
    facts.hose = ok == false and err == 'fuel_hose_short'
    Stubs.vehicles[car].x = STATION.x + 2.0
    Stubs.players[1].x = STATION.x - 6.0
    later()
    ok, err = Stubs.call('fuel:start', 1, 10, 'full')
    facts.playerFar = ok == false and (err == 'err_too_far' or err == 'fuel_hose_short')
    Stubs.players[1].x = STATION.x

    -- full: 32.5 L missing x 2 $ = 65 $, cash first
    later()
    Stubs.money = {}
    local plan
    ok, plan = Stubs.call('fuel:start', 1, 10, 'full')
    plan = type(plan) == 'table' and plan or {}
    facts.planned = ok == true and plan.litres == 32.5 and plan.price == 65 and plan.account == 'cash'
    facts.paidFirst = Stubs.money[1] and Stubs.money[1].kind == 'remove' and Stubs.money[1].amount == 65
    facts.seconds = ok == true and math.abs(plan.seconds - 12.5) < 1e-6
    later(0)
    ok, err = Stubs.call('fuel:start', 1, 10, 'full')
    facts.oneSession = ok == false
    -- stopped at once: nothing poured, everything back
    local res
    ok, res = Stubs.call('fuel:finish', 1, plan.sessionId, true)
    res = type(res) == 'table' and res or {}
    facts.stopNow = ok == true
        and res.litres == 0
        and res.price == 0
        and Stubs.players[1].cash == 1000
        and Stubs.vehicles[car].state.fuel == 50.0
    facts.once = Stubs.call('fuel:finish', 1, plan.sessionId, false) == false

    -- the whole time: full tank, 65 $ kept
    later()
    ok, plan = Stubs.call('fuel:start', 1, 10, 'full')
    plan = type(plan) == 'table' and plan or {}
    Stubs.advance(13000)
    ok, res = Stubs.call('fuel:finish', 1, plan.sessionId, false)
    res = type(res) == 'table' and res or {}
    facts.full = ok == true
        and res.litres == 32.5
        and res.price == 65
        and Stubs.players[1].cash == 935
        and Stubs.vehicles[car].state.fuel == 100.0
    later()
    ok, err = Stubs.call('fuel:start', 1, 10, 'full')
    facts.alreadyFull = ok == false and err == 'fuel_full'

    -- half the time, stopped: half paid, the rest refunded
    Stubs.vehicles[car].state.fuel = 0.0
    later()
    ok, plan = Stubs.call('fuel:start', 1, 10, 'full') -- 65 L, 130 $, 25 s
    local cashBefore = Stubs.players[1].cash + (plan.price or 0)
    Stubs.advance(12500)
    ok, res = Stubs.call('fuel:finish', 1, plan.sessionId, true)
    res = type(res) == 'table' and res or {}
    facts.half = ok == true
        and res.litres > 30
        and res.litres < 35
        and res.price == math.ceil((res.litres or 0) * 2 - 1e-9)
        and Stubs.players[1].cash == cashBefore - res.price
    facts.halfLevel = math.abs(Stubs.vehicles[car].state.fuel - (res.litres or 0) / 65 * 100) < 0.2

    -- a client that never finishes: closed by itself as stopped (seconds + grace)
    Stubs.vehicles[car].state.fuel = 50.0
    later()
    ok, plan = Stubs.call('fuel:start', 1, 10, 'full')
    plan = type(plan) == 'table' and plan or {}
    Stubs.advance(13000 + 10000 + 500)
    facts.autoClose = Stubs.call('fuel:finish', 1, plan.sessionId, false) == false
        and Stubs.vehicles[car].state.fuel == 100.0

    -- amount: 5 L asked = 10 $
    Stubs.vehicles[car].state.fuel = 50.0
    later()
    ok, plan = Stubs.call('fuel:start', 1, 10, 'amount', 5)
    plan = type(plan) == 'table' and plan or {}
    facts.amount = ok == true and plan.litres == 5 and plan.price == 10
    Stubs.call('fuel:finish', 1, plan.sessionId, true)
    later()
    ok = Stubs.call('fuel:start', 1, 10, 'amount', -3)
    facts.badAmount = ok == false

    -- not enough money: partial; nothing: refused
    Stubs.players[1].cash, Stubs.players[1].bank = 20, 0
    Stubs.vehicles[car].state.fuel = 0.0
    later()
    ok, plan = Stubs.call('fuel:start', 1, 10, 'full')
    plan = type(plan) == 'table' and plan or {}
    facts.partial = ok == true and plan.partial == true and plan.litres == 10 and plan.price == 20
    Stubs.call('fuel:finish', 1, plan.sessionId, true)
    Stubs.players[1].cash = 1
    later()
    ok, err, arg = Stubs.call('fuel:start', 1, 10, 'full')
    facts.noMoney = ok == false and err == 'fuel_no_money' and type(arg) == 'string'
    Stubs.players[1].cash, Stubs.players[1].bank = 1000, 5000

    -- payment refused by the framework (certain): nothing poured; unknown result: « en vérification » + staff line
    Stubs.payFails = 'refused'
    later()
    ok, err = Stubs.call('fuel:start', 1, 10, 'full')
    facts.payFailed = ok == false and err == 'fuel_pay_failed' and Stubs.todos.fuel_money_check == nil
    Stubs.payFails = 'error'
    later()
    ok, err = Stubs.call('fuel:start', 1, 10, 'full')
    facts.payUncertain = ok == false and err == 'fuel_pay_uncertain' and Stubs.todos.fuel_money_check ~= nil
    Stubs.payFails = nil
    Stubs.todos.fuel_money_check = nil

    -- free service: police car, police on duty
    local cop = Stubs.vehicle(11, { x = STATION.x + 2.0, y = STATION.y + 1.0, z = STATION.z, model = joaat('police') })
    Stubs.vehicles[cop].state.fuel = 10.0
    Stubs.players[1].job = { name = 'police', onDuty = true }
    later()
    ok, plan = Stubs.call('fuel:start', 1, 11, 'full')
    plan = type(plan) == 'table' and plan or {}
    facts.free = ok == true and plan.price == 0 and plan.free == true
    Stubs.call('fuel:finish', 1, plan.sessionId, true)
    Stubs.players[1].job = { name = 'police', onDuty = false }
    later()
    ok, plan = Stubs.call('fuel:start', 1, 11, 'full')
    plan = type(plan) == 'table' and plan or {}
    facts.offDutyPays = ok == true and plan.price > 0
    Stubs.call('fuel:finish', 1, plan.sessionId, true)
    Stubs.players[1].job = nil

    -- electric: price of the kWh, battery of 60 kWh when the handling has none
    local ev = Stubs.vehicle(12, { x = STATION.x + 2.0, y = STATION.y - 1.0, z = STATION.z, model = joaat('voltic') })
    Stubs.vehicles[ev].state.fuel = 50.0
    later()
    ok, plan = Stubs.call('fuel:start', 1, 12, 'full')
    plan = type(plan) == 'table' and plan or {}
    facts.electric = ok == true and plan.litres == 30 and plan.price == 30
    Stubs.call('fuel:finish', 1, plan.sessionId, true)

    -- a tank size reported by a client never changes a vanilla tank
    local stolen = Stubs.vehicle(13, { x = STATION.x + 2.0, y = STATION.y + 2.0, z = STATION.z, driver = 1 })
    later()
    local level = Stubs.call('fuel:init', 1, 13, 80.0, false, 5.0)
    facts.street = type(level) == 'number' and level >= 20 and level <= 60
    facts.vanillaTank = ns.FuelState.tank(stolen) == 65.0
    later()
    facts.initOnce = Stubs.call('fuel:init', 1, 13, 99.0, true, 5.0) == level
    local garage = Stubs.vehicle(14, { x = STATION.x, y = STATION.y + 3.0, z = STATION.z, driver = 1 })
    later()
    facts.garage = Stubs.call('fuel:init', 1, 14, 73.0, true, 65.0) == 73.0
    later()
    Stubs.vehicle(15, { x = STATION.x, y = STATION.y + 4.0, z = STATION.z, driver = 2 })
    facts.initDriverOnly = Stubs.call('fuel:init', 1, 15, 73.0, true, 65.0) == nil
    local _ = garage

    -- drive reports: drops only, driver only
    Stubs.vehicles[stolen].state.fuel = 40.0
    later()
    Stubs.emit('disdev_vehicles:fuel:report', 1, 13, 35.0)
    facts.reportDrop = Stubs.vehicles[stolen].state.fuel == 35.0
    later(2500)
    Stubs.emit('disdev_vehicles:fuel:report', 1, 13, 90.0)
    facts.reportRaise = Stubs.vehicles[stolen].state.fuel == 35.0
    later(2500)
    Stubs.emit('disdev_vehicles:fuel:report', 2, 13, 1.0)
    facts.reportPassenger = Stubs.vehicles[stolen].state.fuel == 35.0

    -- SetFuel of a client: bounded, near only, on a vehicle he simulates and nobody else drives
    later(2500)
    Stubs.audits = {}
    ok = Stubs.call('fuel:set', 1, 13, 150.0)
    facts.setBounded = ok == true and Stubs.vehicles[stolen].state.fuel == 100.0 and Stubs.audited('fuel_set_jump') == 0
    later(500)
    facts.setRate = Stubs.call('fuel:set', 1, 13, 10.0) == false
    Stubs.players[2].x = STATION.x + 200.0
    later(2500)
    facts.setFar = Stubs.call('fuel:set', 2, 13, 10.0) == false
    Stubs.players[2].x = STATION.x + 0.5
    Stubs.vehicles[stolen].owner = 2 -- player 2 simulates it, player 1 drives it
    later(2500)
    facts.setNotOwner = Stubs.call('fuel:set', 1, 13, 90.0) == false
    later(2500)
    facts.setDrivenByOther = Stubs.call('fuel:set', 2, 13, 0.0) == false and Stubs.vehicles[stolen].state.fuel == 100.0
    Stubs.vehicles[stolen].owner = 1
    later(2500)
    facts.setDriverLowers = Stubs.call('fuel:set', 1, 13, 60.0) == true and Stubs.vehicles[stolen].state.fuel == 60.0
    -- a parked vehicle simulated by player 2: lowered only right after its first level (garage spawn)
    local parked = Stubs.vehicle(16, { x = STATION.x + 1.0, y = STATION.y + 5.0, z = STATION.z, owner = 2 })
    local fresh = Stubs.vehicle(17, { x = STATION.x + 1.0, y = STATION.y + 6.0, z = STATION.z, owner = 2 })
    Stubs.exported.SetFuel(16, 80.0)
    Stubs.now = Stubs.now + 20000
    Stubs.exported.SetFuel(17, 80.0)
    ok = Stubs.call('fuel:set', 2, 17, 30.0)
    facts.setFreshLower = ok == true and Stubs.vehicles[fresh].state.fuel == 30.0
    later(2500)
    facts.setParkedLower = Stubs.call('fuel:set', 2, 16, 5.0) == false and Stubs.vehicles[parked].state.fuel == 80.0
    later(2500)
    facts.setParkedRaise = Stubs.call('fuel:set', 2, 16, 90.0) == true
    -- raises summed per player: three steps of 40 = one journal line (no step under a threshold)
    Stubs.audits = {}
    Stubs.exported.SetFuel(16, 0.0)
    for _ = 1, 3 do
        later(2500)
        Stubs.call('fuel:set', 2, 16, (Stubs.vehicles[parked].state.fuel or 0) + 40.0)
        Stubs.exported.SetFuel(16, 0.0)
    end
    later(2500)
    Stubs.call('fuel:set', 2, 16, 40.0)
    facts.setSummed = Stubs.audited('fuel_set_jump') == 1

    -- addon tank: one client never sets it; two different characters agree; the server setting wins
    local addon = joaat('myaddon')
    local a1 = Stubs.vehicle(18, { x = STATION.x, y = STATION.y + 7.0, z = STATION.z, model = addon, driver = 1 })
    later(2500)
    Stubs.call('fuel:init', 1, 18, 50.0, false, 200.0)
    facts.addonOneClient = ns.FuelState.tank(a1) == 65.0
    later(2500)
    Stubs.call('fuel:init', 1, 18, 50.0, false, 15.0) -- same vehicle again: nothing learnt (level given already)
    Stubs.vehicle(19, { x = STATION.x, y = STATION.y + 8.0, z = STATION.z, model = addon, driver = 2 })
    later(2500)
    Stubs.call('fuel:init', 2, 19, 50.0, false, 199.5)
    facts.addonAgreed = ns.FuelState.tank(a1) == 199.5
    Stubs.coreSettings = { Fuel = { tanks = { MyAddon2 = 120, ['bad name!'] = 50, huge = 900 } } }
    Stubs.emit('disdev_core:settingsChanged', '', 'vehicles')
    facts.addonSetting = ns.FuelState.tankOf(joaat('myaddon2')) == 120.0 and ns.FuelState.tankOf(joaat('huge')) == 200.0
    Stubs.coreSettings = {}
    Stubs.emit('disdev_core:settingsChanged', '', 'vehicles')

    -- jerrican: buy, pour, fill
    Stubs.weapon[1] = nil
    later()
    ok, res = Stubs.call('can:buy', 1, PUMP)
    facts.canBuy = ok == true
        and res == 150
        and Stubs.items[#Stubs.items].item == 'WEAPON_PETROLCAN'
        and Stubs.items[#Stubs.items].metadata.ammo == 100
    Stubs.addFails = true
    local cash = Stubs.players[1].cash
    later()
    ok, err = Stubs.call('can:buy', 1, PUMP)
    facts.canRefund = ok == false and err == 'can_no_room' and Stubs.players[1].cash == cash
    Stubs.addFails = nil
    Stubs.weapon[1] = { name = 'WEAPON_PETROLCAN', slot = 3, metadata = {} } -- /giveitem: no metadata = full
    Stubs.vehicles[stolen].state.fuel = 50.0
    later()
    ok, plan = Stubs.call('can:pour', 1, 13)
    plan = type(plan) == 'table' and plan or {}
    facts.pourPlan = ok == true and plan.litres == 20 and plan.price == 0
    Stubs.advance(9000)
    ok, res = Stubs.call('fuel:finish', 1, plan.sessionId, false)
    res = type(res) == 'table' and res or {}
    facts.poured = ok == true
        and res.litres == 20
        and Stubs.weapon[1].metadata.ammo == 0
        and math.abs(Stubs.vehicles[stolen].state.fuel - (50 + 20 / 65 * 100)) < 0.2
    later()
    ok, err = Stubs.call('can:pour', 1, 13)
    facts.emptyCan = ok == false and err == 'can_empty'
    later()
    ok, plan = Stubs.call('can:fill', 1, PUMP)
    plan = type(plan) == 'table' and plan or {}
    facts.fillPlan = ok == true and plan.litres == 20 and plan.price == 40
    Stubs.advance(9000)
    ok, res = Stubs.call('fuel:finish', 1, plan.sessionId, false)
    res = type(res) == 'table' and res or {}
    facts.filled = ok == true and res.price == 40 and Stubs.weapon[1].metadata.ammo == 100
    facts.canServerMeta = Stubs.weapon[1].metadata.disdevFuel == 100
    Stubs.weapon[1] = { name = 'WEAPON_PETROLCAN', slot = 3, metadata = { ammo = 100 } }
    later()
    ok, err = Stubs.call('can:pour', 1, 12)
    facts.canElectric = ok == false and err == 'can_electric'
    Stubs.weapon[1] = { name = 'WEAPON_PETROLCAN', slot = 3, metadata = { ammo = 100, disdevFuel = 0 } }
    later()
    ok, err = Stubs.call('can:pour', 1, 13)
    facts.canForged = ok == false and err == 'can_empty' -- ammo forged by the client: the server level wins
    Stubs.weapon[1] = nil

    -- hang up
    later()
    facts.hang = Stubs.call('pump:hang', 1) == true and Stubs.players[1].state.disdevFuelNozzle == nil
    facts.ns = ns
    return facts
end

local f = scenario()
check('a pump outside any station or out of reach: refused', f.farPump)
check('no nozzle: no refuel (fuel_no_nozzle)', f.noNozzle)
check('nozzle taken: state of the player written by the server', f.take)
check('one nozzle per pump (fuel_pump_busy)', f.busy)
check('engine running refused (fuel_engine_on)', f.engine)
check('vehicle too far from the pump refused (fuel_hose_short)', f.hose)
check('player too far from the vehicle refused', f.playerFar)
check('full: 32,5 L missing (server level x tank of the server) = 65 $, cash first', f.planned)
check('money taken in advance (RemoveMoney 65)', f.paidFirst)
check('time of the session from the pump setting (25 s for a full tank)', f.seconds)
check('one session at a time', f.oneSession)
check('stopped at once: nothing poured, everything refunded, level unchanged', f.stopNow)
check('a session ends once (second finish refused)', f.once)
check('complete session: full tank, 65 $ kept', f.full)
check('full tank refused (fuel_full)', f.alreadyFull)
check('stopped half way: half the litres, their price, the rest refunded', f.half)
check('stopped half way: the level matches the litres poured', f.halfLevel)
check('a session nobody finished is closed by itself as stopped', f.autoClose)
check('amount: 5 L = 10 $', f.amount)
check('amount below 1 L refused', f.badAmount)
check('not enough money: partial refuel of what the player can pay', f.partial)
check('not even 1 L: fuel_no_money with the price of 1 L', f.noMoney)
check('payment refused by the framework: fuel_pay_failed, nothing poured', f.payFailed)
check('payment with an unknown result: « en vérification » and a staff line', f.payUncertain)
check('free service: emergency car + listed job on duty', f.free)
check('off duty: the police pays', f.offDutyPays)
check('electric: kWh price, 60 kWh battery when the handling has none', f.electric)
check('street car: random level between the bounds (20-60)', f.street)
check('a vanilla tank size reported by a client is ignored', f.vanillaTank)
check('init once per vehicle', f.initOnce)
check('garage level kept', f.garage)
check('init by the driver only', f.initDriverOnly)
check('drive report: a drop is kept', f.reportDrop)
check('drive report: a raise is ignored', f.reportRaise)
check('drive report: a passenger is ignored', f.reportPassenger)
check('SetFuel of a client: bounded to 100 (one raise of 65 points: no journal line)', f.setBounded)
check('SetFuel of a client that does not simulate the vehicle refused', f.setNotOwner)
check('SetFuel on a vehicle driven by somebody else refused', f.setDrivenByOther)
check('SetFuel: the driver may lower his level', f.setDriverLowers)
check('SetFuel: lowered right after the first level (garage spawn)', f.setFreshLower)
check('SetFuel: a parked vehicle never lowered later by a non-driver', f.setParkedLower)
check('SetFuel: a parked vehicle may be raised', f.setParkedRaise)
check('SetFuel: raises summed per player, three steps of 40 = one journal line', f.setSummed)
check('addon tank: the size of one client is never used (65 L)', f.addonOneClient)
check('addon tank: used once two characters agree', f.addonAgreed)
check('addon tank: the setting Fuel.tanks wins, bounded, bad names dropped', f.addonSetting)
check('SetFuel of a client far from the vehicle refused', f.setFar)
check('SetFuel of a client: rate limited', f.setRate)
check('jerrican bought: 150 $, given full', f.canBuy)
check('jerrican not given (inventory): money back', f.canRefund)
check('jerrican without metadata (/giveitem) = full: 20 L poured', f.pourPlan)
check('jerrican poured: empty, vehicle +20 L', f.poured)
check('empty jerrican refused', f.emptyCan)
check('jerrican filled at the pump: 20 L = 40 $', f.fillPlan)
check('jerrican filled: full again, paid', f.filled)
check('no jerrican in an electric vehicle', f.canElectric)
check('jerrican: the server writes its own level key', f.canServerMeta)
check('jerrican: ammo forged by the client ignored (server key = 0: empty)', f.canForged)
check('nozzle hung up: player state cleared', f.hang)

---------------------------------------------------------------- exports and other fuel scripts

local ns = f.ns
check(
    'server exports GetFuel / SetFuel',
    type(Stubs.exported.GetFuel) == 'function' and type(Stubs.exported.SetFuel) == 'function'
)
Stubs.exported.SetFuel(13, 42.0)
check('server SetFuel with a netId writes the state', Stubs.exported.GetFuel(13) == 42.0)
check(
    'our fuel runs when no other fuel script runs',
    ns.fuelActive() and GlobalState.disdevVehicles.fuel.active == true
)
check('provide LegacyFuel alone is not « another fuel script »', ns.FuelCompat.detect() == nil)
Stubs.resource('ox_fuel', true)
Stubs.emit('onResourceStart', nil, 'ox_fuel')
check('ox_fuel started: our fuel off', not ns.fuelActive() and GlobalState.disdevVehicles.fuel.active == false)
check('the clients know who runs the fuel', GlobalState.disdevVehicles.fuel.owner == 'ox_fuel')
later()
local ok, err = Stubs.call('pump:take', 1, PUMP)
check('pumps refused while another fuel script runs', ok == false and err == 'err_disabled')
Stubs.players[1].x = STATION.x + 2.0
later(2500)
check(
    'relay: SetFuel of a client writes state.fuel for ox_fuel',
    Stubs.call('fuel:set', 1, 13, 33.0) == true and Stubs.vehicles[13 + 5000].state.fuel == 33.0
)
Stubs.resource('ox_fuel', nil)
Stubs.emit('onResourceStop', nil, 'ox_fuel')
Stubs.advance(500)
check('ox_fuel stopped: our fuel back by itself', ns.fuelActive() and GlobalState.disdevVehicles.fuel.owner == nil)
Stubs.resource('LegacyFuel', true)
Stubs.emit('onResourceStart', nil, 'LegacyFuel')
check('a real LegacyFuel: our fuel off', not ns.fuelActive() and GlobalState.disdevVehicles.fuel.owner == 'LegacyFuel')
Stubs.resource('LegacyFuel', nil)
Stubs.emit('onResourceStop', nil, 'LegacyFuel')
Stubs.advance(500)
check('LegacyFuel gone: our fuel back', ns.fuelActive())

---------------------------------------------------------------- settings: file, convar, Admin Center

check('convar ox_target:defaults set to 0 at start', Stubs.convars['ox_target:defaults'] == '0')
Stubs.coreSettings = { Doors = { enabled = false } }
Stubs.emit('disdev_core:settingsChanged', '', 'vehicles')
check(
    'doors off in the Center: original options of ox_target back (convar 1)',
    Stubs.convars['ox_target:defaults'] == '1'
)
Stubs.coreSettings = { Fuel = { enabled = false } }
Stubs.emit('disdev_core:settingsChanged', '', 'vehicles')
check(
    'fuel off in the Center: our fuel off, published',
    not ns.fuelActive() and GlobalState.disdevVehicles.fuel.active == false
)
Stubs.coreSettings = { Fuel = { tankMinutes = 9999 }, Price = { litre = -1, account = 'crypto' } }
Stubs.emit('disdev_core:settingsChanged', '', 'vehicles')
check(
    'values of the Center bounded again',
    ns.S.Fuel.tankMinutes == 60 and ns.S.Price.litre == 2.0 and ns.S.Price.account == 'auto'
)
Stubs.convars['disdev_vehicles:Fuel.tankMinutes'] = '90'
Stubs.convars['disdev_vehicles:Price.account'] = 'bank'
Stubs.emit('onResourceStop', nil, 'disdev_core')
check('core stopped: the convars over the file', ns.S.Fuel.tankMinutes == 90 and ns.S.Price.account == 'bank')
Stubs.convars['disdev_vehicles:Fuel.tankMinutes'] = '5'
Stubs.emit('onResourceStop', nil, 'disdev_core')
check('a convar out of bounds: the factory value', ns.S.Fuel.tankMinutes == 60)
check('no text missing', #Stubs.missing == 0, table.concat(Stubs.missing, ','))

---------------------------------------------------------------- hook CanRefuel, payer kept by the session

do
    world()
    Stubs.coreSettings = {}
    Stubs.convars = {}
    local ns2 = Stubs.startServer(true)
    local actions, inner = {}, nil
    ns2.Editable.CanRefuel = function(src, netId, action)
        actions[#actions + 1] = action
        if action == 'pump' and not inner then
            Stubs.now = Stubs.now + 1500
            inner = { Stubs.call('fuel:start', src, netId, 'full') } -- a double click while the hook waits
        end
        return true
    end
    Stubs.call('pump:take', 1, PUMP)
    later()
    local ok, plan = Stubs.call('fuel:start', 1, 10, 'full')
    check('a second request while the hook runs is refused', inner and inner[1] == false and inner[2] == 'err_wait')
    check('the first request goes on (one session)', ok == true and type(plan) == 'table')
    -- character switch during the session: refunded offline to the payer, never to the new character
    Stubs.money = {}
    Stubs.players[1].identifier = 'char:1b'
    local cash = Stubs.players[1].cash
    Stubs.emit('disdev_core:playerLoaded', nil, 1)
    local offline = Stubs.money[1]
    check(
        'character switch: session closed, refund offline to the payer',
        offline
            and offline.kind == 'offline'
            and offline.identifier == 'char:1'
            and offline.amount == 65
            and offline.account == 'bank'
            and Stubs.players[1].cash == cash
    )
    Stubs.players[1].identifier = 'char:1'
    -- dropped during the session: offline refund, tried again while the character is still being saved
    later()
    ok, plan = Stubs.call('fuel:start', 1, 10, 'full')
    Stubs.money = {}
    local tries = 0
    Stubs.offlineAnswer = function()
        tries = tries + 1
        if tries < 3 then
            return false, 'player_online'
        end
        return true, 0
    end
    Stubs.emit('playerDropped', 1)
    Stubs.advance(7000)
    check('dropped: refund offline by identifier, tried again until saved', tries == 3 and #Stubs.money == 3)
    Stubs.offlineAnswer = nil
    Stubs.player(1, { x = STATION.x, y = STATION.y, z = STATION.z, cash = 1000, bank = 5000 })
    -- the hook covers the jerrican too
    Stubs.weapon[1] = nil
    actions = {}
    ns2.Editable.CanRefuel = function(_, _, action)
        actions[#actions + 1] = action
        return action ~= 'can_buy', 'not_a_key'
    end
    later()
    ok = Stubs.call('can:buy', 1, PUMP)
    later()
    Stubs.call('can:fill', 1, PUMP)
    later()
    Stubs.call('can:pour', 1, 10)
    check('CanRefuel asked for buying a jerrican (and refused here)', ok == false and actions[1] == 'can_buy')
    check('CanRefuel asked for filling and pouring a jerrican', actions[2] == 'can_fill' and actions[3] == 'can_pour')
    ns2.Editable.CanRefuel = nil
    -- AddItem raises: the count decides (given = kept, not given = refunded)
    Stubs.canCount = 0
    Stubs.addRaises = 'after'
    cash = Stubs.players[1].cash
    later()
    ok = Stubs.call('can:buy', 1, PUMP)
    check(
        'jerrican added before an error of AddItem: kept, no refund',
        ok == true and Stubs.players[1].cash == cash - 150
    )
    Stubs.addRaises = 'before'
    cash = Stubs.players[1].cash
    later()
    ok = Stubs.call('can:buy', 1, PUMP)
    check('jerrican not added (error, count unchanged): refunded', ok == false and Stubs.players[1].cash == cash)
    Stubs.addRaises = nil
    -- settings published only when they change
    local rev = GlobalState.disdevVehicles.rev
    Stubs.emit('disdev_core:settingsChanged', '', 'vehicles')
    check('same settings again: nothing sent to the clients', GlobalState.disdevVehicles.rev == rev)
    for i = #Stubs.missing, 1, -1 do
        if Stubs.missing[i] == 'not_a_key' then
            table.remove(Stubs.missing, i)
        end
    end
end

---------------------------------------------------------------- mutants: each removed check must be caught

local base = Stubs.read('server/fuel_sessions.lua')
local mutants = {
    {
        name = 'price no longer from the server level',
        file = 'server/fuel_sessions.lua',
        from = 'local missing = Rules.missing%(FuelState.ensure%(entity%), tank%)',
        to = 'local missing = tank',
        fact = 'planned',
    },
    {
        name = 'poured no longer bounded by the server clock',
        file = 'server/fuel_sessions.lua',
        from = 'local ratio = math.min%(1.0, elapsed / session.seconds%)',
        to = 'local ratio = 1.0',
        fact = 'stopNow',
    },
    {
        name = 'distance of the vehicle to the pump not checked',
        file = 'server/fuel_sessions.lua',
        from = "return false, 'fuel_hose_short'",
        to = 'local _ = 0',
        fact = 'hose',
    },
    {
        name = 'a session closed twice',
        file = 'server/fuel_sessions.lua',
        from = 'sessions%[source%] = nil %-%- closed before anything else',
        to = 'local _ = nil --',
        fact = 'once',
    },
    {
        name = 'drive report accepts a raise',
        file = 'server/fuel_state.lua',
        from = 'if current and v < current then',
        to = 'if true then',
        fact = 'reportRaise',
    },
    {
        name = 'SetFuel from a client that does not simulate the vehicle',
        file = 'server/fuel_state.lua',
        from = 'if NetworkGetEntityOwner%(entity%) ~= source then',
        to = 'if false then',
        fact = 'setNotOwner',
    },
    {
        name = 'SetFuel lowers a parked vehicle',
        file = 'server/fuel_state.lua',
        from = 'if current and v < current and driver ~= ped then',
        to = 'if false then',
        fact = 'setParkedLower',
    },
    {
        name = 'addon tank from one client',
        file = 'server/fuel_state.lua',
        from = 'if agree >= K.TANK_AGREE then',
        to = 'if agree >= 1 then',
        fact = 'addonOneClient',
    },
    {
        name = 'jerrican level from the ammo only',
        file = 'bridge/server/inventory.lua',
        from = 'level = math.min%(level%(value%), level%(server%)%)',
        to = 'level = level(value)',
        fact = 'canForged',
    },
}
for _, m in ipairs(mutants) do
    local source = m.file == 'server/fuel_sessions.lua' and base or Stubs.read(m.file)
    local mutated, n = source:gsub(m.from, m.to, 1)
    check('mutant applies: ' .. m.name, n == 1)
    if n == 1 then
        local ok2, facts = pcall(scenario, { [m.file] = mutated })
        check('mutant caught: ' .. m.name, ok2 and facts[m.fact] ~= true, not ok2 and facts or nil)
    end
end

-- factory lists: a settings file without them still gives every station and every electric model ------------------
local fresh = Stubs.startServer(false)
local bare = fresh.Settings.bound({ Stations = { blips = 'all' }, Electric = {} })
check(
    'settings file without Stations.list / Electric.models: 32 stations and 25 models of the factory',
    #bare.Stations.list == 32 and #bare.Electric.models == 25
)
check(
    'an empty list stays empty (choice of the server owner)',
    #fresh.Settings.bound({ Stations = { list = {} } }).Stations.list == 0
)
local fileList, factoryList = Config.Stations.list, fresh.Factory.STATIONS
local same = #fileList == #factoryList and #Config.Electric.models == #fresh.Factory.ELECTRIC
for i = 1, #factoryList do
    local a, b = fileList[i], factoryList[i]
    same = same and a.x == b.x and a.y == b.y and a.z == b.z and a.radius == b.radius
end
for i = 1, #fresh.Factory.ELECTRIC do
    same = same and Config.Electric.models[i] == fresh.Factory.ELECTRIC[i]
end
check('config/stations.lua is the same list as shared/factory.lua (editable copy)', same)

Stubs.load('server') -- loaded, not started yet
check(
    'server exports GetFuel / SetFuel declared when the file loads, before the start (lesson 01/12)',
    type(Stubs.exported.GetFuel) == 'function' and type(Stubs.exported.SetFuel) == 'function'
)

Stubs.finish()
