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

    -- full (18/12, like a real pump): 32.5 L missing x 2 $ = 65 $ at most; the card (bank) was inserted at the take;
    -- nothing is taken when the nozzle goes in, the nozzle is plugged into the vehicle (state of the player)
    later()
    Stubs.money = {}
    local plan
    ok, plan = Stubs.call('fuel:start', 1, 10, 'full')
    plan = type(plan) == 'table' and plan or {}
    facts.planned = ok == true and plan.litres == 32.5 and plan.price == 65 and plan.account == 'bank'
    facts.notTakenFirst = ok == true and #Stubs.money == 0
    local held = Stubs.players[1].state.disdevFuelNozzle
    facts.plugged = type(held) == 'table' and held.veh == 10
    facts.seconds = ok == true and math.abs(plan.seconds - 12.5) < 1e-6
    later(0)
    ok = Stubs.call('fuel:start', 1, 10, 'full')
    facts.oneSession = ok == false
    -- the client can never end a plugged session (only the server: unplug, end, torn off)
    facts.clientCannotFinish = Stubs.call('fuel:finish', 1, plan.sessionId, true) == false
    -- unplugged at once: nothing poured, nothing taken, nozzle back in the hand
    local res
    ok, res = Stubs.call('pump:unplug', 1)
    res = type(res) == 'table' and res or {}
    held = Stubs.players[1].state.disdevFuelNozzle
    facts.stopNow = ok == true
        and res.litres == 0
        and res.price == 0
        and #Stubs.money == 0
        and Stubs.vehicles[car].state.fuel == 50.0
        and type(held) == 'table'
        and held.veh == nil
    -- the end of that session never comes back (closed once: nothing poured nor taken later)
    Stubs.advance(13000)
    facts.once = #Stubs.money == 0 and Stubs.vehicles[car].state.fuel == 50.0

    -- the whole time: ended by the server by itself, full tank, 65 $ taken from the bank, the nozzle stays plugged
    later()
    Stubs.sent = {}
    ok, plan = Stubs.call('fuel:start', 1, 10, 'full')
    Stubs.advance(13000)
    local done = Stubs.events('disdev_vehicles:fuel:done', 1)[1]
    res = done and done.args[1] or {}
    facts.full = res.litres == 32.5
        and res.price == 65
        and Stubs.players[1].bank == 4935
        and Stubs.players[1].cash == 1000
        and Stubs.vehicles[car].state.fuel == 100.0
        and Stubs.players[1].state.disdevFuelNozzle.veh == 10
    later()
    ok, res = Stubs.call('pump:unplug', 1)
    facts.unplugAfter = ok == true and res == nil and Stubs.players[1].bank == 4935
    later()
    ok, err = Stubs.call('fuel:start', 1, 10, 'full')
    facts.alreadyFull = ok == false and err == 'fuel_full'

    -- half the time, unplugged: the price of what was poured only
    Stubs.vehicles[car].state.fuel = 0.0
    later()
    Stubs.call('fuel:start', 1, 10, 'full') -- 65 L, 130 $ at most, 25 s
    local bankBefore = Stubs.players[1].bank
    Stubs.advance(12500)
    ok, res = Stubs.call('pump:unplug', 1)
    res = type(res) == 'table' and res or {}
    facts.half = ok == true
        and res.litres > 30
        and res.litres < 36
        and res.price == math.ceil((res.litres or 0) * 2 - 1e-9)
        and Stubs.players[1].bank == bankBefore - res.price
    facts.halfLevel = math.abs(Stubs.vehicles[car].state.fuel - (res.litres or 0) / 65 * 100) < 0.2

    -- amount: 5 L asked = 10 $ at most
    Stubs.vehicles[car].state.fuel = 50.0
    later()
    ok, plan = Stubs.call('fuel:start', 1, 10, 'amount', 5)
    plan = type(plan) == 'table' and plan or {}
    facts.amount = ok == true and plan.litres == 5 and plan.price == 10
    later()
    Stubs.call('pump:unplug', 1)
    later()
    ok = Stubs.call('fuel:start', 1, 10, 'amount', -3)
    facts.badAmount = ok == false

    -- not enough money on the card: what it holds; nothing: refused
    Stubs.players[1].cash, Stubs.players[1].bank = 0, 20
    Stubs.vehicles[car].state.fuel = 0.0
    later()
    ok, plan = Stubs.call('fuel:start', 1, 10, 'full')
    plan = type(plan) == 'table' and plan or {}
    facts.partial = ok == true and plan.partial == true and plan.litres == 10 and plan.price == 20
    later()
    Stubs.call('pump:unplug', 1)
    Stubs.players[1].bank = 1
    later()
    ok, err, arg = Stubs.call('fuel:start', 1, 10, 'full')
    facts.noMoney = ok == false and err == 'fuel_no_money' and type(arg) == 'string'

    -- the account emptied while it fills: the session stops at the next reading, only what it holds is taken
    Stubs.players[1].bank = 5000
    later()
    Stubs.sent = {}
    Stubs.call('fuel:start', 1, 10, 'full')
    Stubs.players[1].bank = 3
    Stubs.advance(2250)
    done = Stubs.events('disdev_vehicles:fuel:done', 1)[1]
    res = done and done.args[1] or {}
    facts.fundsOut = done ~= nil and done.args[2] == 'fuel_funds_out' and res.price == 3 and Stubs.players[1].bank == 0
    later()
    Stubs.call('pump:unplug', 1)
    -- the account lowered between two readings: never more than it holds (cap of the debit)
    Stubs.players[1].bank = 5000
    later()
    Stubs.call('fuel:start', 1, 10, 'full')
    Stubs.advance(1500)
    Stubs.players[1].bank = 3
    Stubs.now = Stubs.now + 250 -- past the rate limit, before the next reading
    ok, res = Stubs.call('pump:unplug', 1)
    res = type(res) == 'table' and res or {}
    facts.capped = ok == true and (res.litres or 0) > 1 and res.price == 3 and Stubs.players[1].bank == 0
    Stubs.players[1].cash, Stubs.players[1].bank = 1000, 5000
    Stubs.vehicles[car].state.fuel = 50.0

    -- payment refused by the framework at the end (certain): nothing taken, no staff line; unknown: a staff line
    Stubs.payFails = 'refused'
    later()
    Stubs.call('fuel:start', 1, 10, 'full')
    Stubs.advance(1750)
    later()
    ok, res = Stubs.call('pump:unplug', 1)
    res = type(res) == 'table' and res or {}
    facts.payFailed = ok == true and res.price == 0 and Stubs.todos.fuel_money_check == nil
    Stubs.payFails = 'error'
    Stubs.vehicles[car].state.fuel = 50.0
    later()
    Stubs.call('fuel:start', 1, 10, 'full')
    Stubs.advance(1750)
    later()
    ok = Stubs.call('pump:unplug', 1)
    facts.payUncertain = ok == true and Stubs.todos.fuel_money_check ~= nil
    Stubs.payFails = nil
    Stubs.todos.fuel_money_check = nil
    Stubs.vehicles[car].state.fuel = 50.0

    -- driving off plugged: the hose is torn off, what was poured is paid, the vehicle damaged (settings, by its owner),
    -- the nozzle back, the pump out of service a few minutes
    later()
    Stubs.sent, Stubs.money = {}, {}
    Stubs.call('fuel:start', 1, 10, 'full')
    Stubs.advance(1750)
    Stubs.vehicles[car].x = STATION.x + 3.5 -- 1.5 m: it left
    Stubs.advance(750)
    done = Stubs.events('disdev_vehicles:fuel:done', 1)[1]
    res = done and done.args[1] or {}
    local torn = Stubs.events('disdev_vehicles:fuel:torn')[1]
    local back = Stubs.events('disdev_vehicles:pump:back', 1)[1]
    facts.torn = done ~= nil
        and (res.litres or 0) > 0
        and (res.price or 0) > 0
        and #Stubs.money == 1
        and Stubs.money[1].amount == res.price
        and torn ~= nil
        and #Stubs.events('disdev_vehicles:fuel:torn') == 2 -- the 2 players near the pump (player 1 owns the car)
        and torn.args[1] == 10
        and torn.args[2] == 150
        and torn.args[3] == 50
        and back ~= nil
        and back.args[1] == 'fuel_torn'
        and Stubs.players[1].state.disdevFuelNozzle == nil
    Stubs.vehicles[car].x = STATION.x + 2.0
    later()
    ok, err = Stubs.call('pump:take', 1, PUMP)
    facts.outOfService = ok == false and err == 'fuel_out_of_service'
    Stubs.now = Stubs.now + 3 * 60000
    ok = Stubs.call('pump:take', 1, PUMP)
    facts.backInService = ok == true
    Stubs.vehicles[car].state.fuel = 50.0

    -- the hand: past the hose (+ tolerance of the server) the nozzle goes back by itself
    Stubs.sent = {}
    Stubs.players[1].x = STATION.x + 9.0
    Stubs.advance(750)
    back = Stubs.events('disdev_vehicles:pump:back', 1)[1]
    facts.leash = back ~= nil and back.args[1] == 'fuel_hose_end' and Stubs.players[1].state.disdevFuelNozzle == nil
    Stubs.players[1].x = STATION.x
    later()
    Stubs.call('pump:take', 1, PUMP)

    -- no card that can pay: no nozzle
    Stubs.players[2].cash = 0
    later()
    ok, err = Stubs.call('pump:take', 2, vector3(STATION.x - 3.0, STATION.y, STATION.z))
    facts.noCard = ok == false and err == 'fuel_no_money'
    Stubs.players[2].cash = 1000

    -- free service: police car, police on duty
    local cop = Stubs.vehicle(11, { x = STATION.x + 2.0, y = STATION.y + 1.0, z = STATION.z, model = joaat('police') })
    Stubs.vehicles[cop].state.fuel = 10.0
    Stubs.players[1].job = { name = 'police', onDuty = true }
    later()
    Stubs.money = {}
    ok, plan = Stubs.call('fuel:start', 1, 11, 'full')
    plan = type(plan) == 'table' and plan or {}
    Stubs.advance(1750)
    later()
    Stubs.call('pump:unplug', 1)
    facts.free = ok == true and plan.price == 0 and plan.free == true and #Stubs.money == 0
    Stubs.players[1].job = { name = 'police', onDuty = false }
    later()
    ok, plan = Stubs.call('fuel:start', 1, 11, 'full')
    plan = type(plan) == 'table' and plan or {}
    facts.offDutyPays = ok == true and plan.price > 0
    later()
    Stubs.call('pump:unplug', 1)
    Stubs.players[1].job = nil

    -- electric: price of the kWh, battery of 60 kWh when the handling has none
    local ev = Stubs.vehicle(12, { x = STATION.x + 2.0, y = STATION.y - 1.0, z = STATION.z, model = joaat('voltic') })
    Stubs.vehicles[ev].state.fuel = 50.0
    later()
    -- the nozzle of a pump never charges an electric vehicle (18/12): a clear refusal, nothing paid
    local bank = Stubs.players[1].bank
    ok, err = Stubs.call('fuel:start', 1, 12, 'full')
    facts.evAtPump = ok == false and err == 'fuel_use_charger' and Stubs.players[1].bank == bank
    -- a charging cable: only at a known charger (our positions)
    Stubs.call('pump:hang', 1)
    later()
    local CHARGER = vector3(STATION.x - 1.0, STATION.y, STATION.z)
    ok, err = Stubs.call('pump:take', 1, CHARGER, 'charger')
    facts.chargerUnknown = ok == false and err == 'charge_no_charger'
    DisDev.S.Stations.chargers = { { x = CHARGER.x, y = CHARGER.y, z = CHARGER.z, h = 0.0 } }
    later()
    ok = Stubs.call('pump:take', 1, CHARGER, 'charger')
    held = Stubs.players[1].state.disdevFuelNozzle
    facts.chargerTaken = ok == true and type(held) == 'table' and held.kind == 'charger'
    later()
    ok, err = Stubs.call('fuel:start', 1, 10, 'full')
    facts.fuelAtCharger = ok == false and err == 'charge_use_pump'
    later()
    ok, plan = Stubs.call('fuel:start', 1, 12, 'full')
    plan = type(plan) == 'table' and plan or {}
    facts.electric = ok == true and plan.litres == 30 and plan.price == 30
    later()
    Stubs.call('pump:unplug', 1)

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
check('full: 32,5 L missing (server level x tank of the server) = 65 $ at most, card = bank', f.planned)
check('card: nothing taken when the nozzle goes in', f.notTakenFirst)
check('nozzle plugged into the vehicle (player state veh = network id)', f.plugged)
check('the client can never end a plugged session', f.clientCannotFinish)
check('time of the session from the pump setting (25 s for a full tank)', f.seconds)
check('one session at a time', f.oneSession)
check('unplugged at once: nothing poured nor taken, level unchanged, nozzle back in the hand', f.stopNow)
check('a session ends once (its end timer takes nothing more)', f.once)
check('complete session: ended by the server, full tank, 65 $ taken from the bank, still plugged', f.full)
check('unplugged after the end: nothing more taken (no double debit)', f.unplugAfter)
check('full tank refused (fuel_full)', f.alreadyFull)
check('unplugged half way: debit = price of the litres poured', f.half)
check('unplugged half way: the level matches the litres poured', f.halfLevel)
check('amount: 5 L = 10 $', f.amount)
check('amount below 1 L refused', f.badAmount)
check('not enough money: partial refuel of what the card holds', f.partial)
check('not even 1 L: fuel_no_money with the price of 1 L', f.noMoney)
check('account emptied while filling: stopped (fuel_funds_out), only what it holds taken', f.fundsOut)
check('debit capped by the funds available', f.capped)
check('payment refused by the framework at the end: nothing taken, no staff line', f.payFailed)
check('payment with an unknown result: a staff line', f.payUncertain)
check('driving off plugged: hose torn off, poured paid once, damage of the settings, nozzle back', f.torn)
check('torn off: the pump is out of service', f.outOfService)
check('out of service only for the minutes of the settings', f.backInService)
check('in the hand past the hose: the nozzle goes back (fuel_hose_end)', f.leash)
check('no card that can pay: no nozzle (fuel_no_money)', f.noCard)
check('free service: emergency car + listed job on duty', f.free)
check('off duty: the police pays', f.offDutyPays)
check('electric: kWh price, 60 kWh battery when the handling has none', f.electric)
check('electric at a pump: « utilise une borne de recharge », nothing paid', f.evAtPump)
check('charging cable: refused where no charger is known', f.chargerUnknown)
check('charging cable taken at a known charger (kind charger in the state)', f.chargerTaken)
check('petrol car with a charging cable: « utilise une pompe à essence »', f.fuelAtCharger)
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
    -- character switch during the session: what was poured is taken offline from the character who inserted the card
    Stubs.advance(2000)
    Stubs.money = {}
    Stubs.players[1].identifier = 'char:1b'
    local cash, bank = Stubs.players[1].cash, Stubs.players[1].bank
    Stubs.emit('disdev_core:playerLoaded', nil, 1)
    Stubs.advance(250)
    local offline = Stubs.money[1]
    check(
        'character switch: session closed, poured paid offline by the card holder only',
        offline
            and offline.kind == 'offline_remove'
            and offline.identifier == 'char:1'
            and offline.amount > 0
            and offline.amount < 65
            and offline.account == 'bank'
            and #Stubs.money == 1
            and Stubs.players[1].cash == cash
            and Stubs.players[1].bank == bank
    )
    Stubs.players[1].identifier = 'char:1'
    -- dropped during the session: poured paid offline, tried again while the character is still being saved; once
    Stubs.vehicles[10 + 5000].state.fuel = 50.0
    later()
    Stubs.call('pump:take', 1, PUMP)
    later()
    ok, plan = Stubs.call('fuel:start', 1, 10, 'full')
    Stubs.advance(2000)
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
    Stubs.players[1] = nil
    Stubs.advance(20000)
    check(
        'dropped: poured paid offline by identifier, tried again until saved, never twice',
        tries == 3 and #Stubs.money == 3 and Stubs.money[3].kind == 'offline_remove' and Stubs.money[3].amount > 0
    )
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
for _, m in ipairs({
    {
        name = 'electric charged with a pump nozzle',
        file = 'server/fuel_sessions.lua',
        from = "if electric ~= %(nozzle.kind == 'charger'%) then",
        to = 'if false then',
        fact = 'evAtPump',
    },
    {
        name = 'cable taken anywhere',
        file = 'server/fuel_stations.lua',
        from = 'if not Stations.chargerAt%(pump%) then',
        to = 'if false then',
        fact = 'chargerUnknown',
    },
    {
        name = 'kind lost',
        file = 'server/fuel_stations.lua',
        from = "kind = kind == 'charger' and 'charger' or 'pump'",
        to = "kind = 'pump'",
        fact = 'chargerTaken',
    },
}) do
    mutants[#mutants + 1] = m
end
for _, m in ipairs({
    {
        name = 'hose never torn off',
        file = 'server/fuel_stations.lua',
        from = 'or #%(GetEntityCoords%(e%) %- n.at%) > K.PLUG_TEAR_M then',
        to = 'and false then',
        fact = 'torn',
    },
    {
        name = 'account never read while filling',
        file = 'server/fuel_sessions.lua',
        from = 'if balance ~= nil and servedPrice%(s%) >= balance then',
        to = 'if false then',
        fact = 'fundsOut',
    },
    {
        name = 'debit not capped by the funds',
        file = 'server/fuel_payment.lua',
        from = 'amount = math.min%(amount, balance%)',
        to = 'local _ = balance',
        fact = 'capped',
    },
    {
        name = 'nozzle given without a card',
        file = 'server/fuel_stations.lua',
        from = 'if not account and not Payment.freeJob%(source%) then',
        to = 'if false then',
        fact = 'noCard',
    },
    {
        name = 'client ends a plugged session',
        file = 'server/fuel_sessions.lua',
        from = 'if s and s.deferred then%s+return false %-%- a plugged nozzle',
        to = 'if false then return false --',
        fact = 'clientCannotFinish',
    },
    {
        name = 'nozzle never back past the hose',
        file = 'server/fuel_stations.lua',
        from = 'elseif #%(GetEntityCoords%(ped%) %- n.pump%) > K.HOSE_LENGTH %+ 2.0 then',
        to = 'elseif false then',
        fact = 'leash',
    },
}) do
    mutants[#mutants + 1] = m
end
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
