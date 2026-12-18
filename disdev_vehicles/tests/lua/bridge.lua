-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- The standalone bridge (bridge/server/framework.lua) WITHOUT disdev_core, on fake frameworks: ESX Legacy (methods of
-- the xPlayer are callable tables, as they arrive through exports.es_extended:getSharedObject()), QBCore, Qbox and no
-- framework. Identifier, name, job, balances, payment and refund proven by the balance before / after, owners read with
-- oxmysql (3 s limit), a full refuel paid on ESX. Mutant: the old « type(f) == 'function' » test must fail here.
-- Run from the resource root: lua tests/lua/bridge.lua [report]
local Stubs = dofile('tests/lua/stubs.lua')
local check = Stubs.check

local STATION = { x = 1246.3, y = -1485.5, z = 33.9 }
local PUMP = vector3(STATION.x + 1.0, STATION.y, STATION.z)

---A table that can be called like the funcref of an export (never a Lua function).
---@param fn function
---@return table
local function callable(fn)
    return setmetatable({}, {
        __call = function(_, ...)
            return fn(...)
        end,
    })
end

---@param name string
local function only(name)
    for _, fw in ipairs({ 'es_extended', 'qb-core', 'qbx_core' }) do
        Stubs.started[fw] = (fw == name) or nil
    end
end

local wallets = {} ---@type table<integer, { cash: integer, bank: integer }>
local esxBehaviour = 'normal' -- 'normal' | 'ignore' (the call moves nothing) | 'raise' (error, nothing moved)

---ESX xPlayer as received through the export: every method a callable table.
---@param src integer
---@return table?
local function esxPlayer(src)
    local w = wallets[src]
    if not w then
        return nil
    end
    local KEYS = { money = 'cash', bank = 'bank' }
    local function move(name, amount, sign)
        if esxBehaviour == 'raise' then
            error('es_extended failed')
        end
        if esxBehaviour == 'normal' then
            w[KEYS[name]] = w[KEYS[name]] + sign * amount
        end
    end
    return {
        identifier = 'char:' .. src,
        job = { name = 'police', grade = 0 },
        getAccount = callable(function(name)
            return { name = name, money = w[KEYS[name]] }
        end),
        addAccountMoney = callable(function(name, amount)
            move(name, amount, 1)
        end),
        removeAccountMoney = callable(function(name, amount)
            move(name, amount, -1)
        end),
        getName = callable(function()
            return 'Jean Dupont'
        end),
    }
end
Stubs.exports.es_extended = {
    getSharedObject = function()
        return { GetPlayerFromId = callable(esxPlayer) }
    end,
}

---QBCore / Qbox player (plain functions, like their exports give them).
---@param src integer
---@return table?
local function qbPlayer(src)
    local w = wallets[src]
    if not w then
        return nil
    end
    return {
        PlayerData = {
            source = src,
            citizenid = 'CIT' .. src,
            money = { cash = w.cash, bank = w.bank },
            job = { name = 'police', onduty = false },
            charinfo = { firstname = 'Lea', lastname = 'Martin' },
            metadata = { isdead = false, ishandcuffed = true },
        },
        Functions = {
            AddMoney = function(account, amount)
                w[account] = w[account] + amount
                return true
            end,
            RemoveMoney = function(account, amount)
                w[account] = w[account] - amount
                return true
            end,
        },
    }
end
Stubs.exports['qb-core'] = {
    GetCoreObject = function()
        return { Functions = { GetPlayer = qbPlayer } }
    end,
}
Stubs.exports.qbx_core = {
    GetPlayer = function(_, src)
        return qbPlayer(src)
    end,
    AddMoney = function(_, src, account, amount)
        wallets[src][account] = wallets[src][account] + amount
        return true
    end,
    RemoveMoney = function(_, src, account, amount)
        wallets[src][account] = wallets[src][account] - amount
        return true
    end,
}

local sql = { answer = nil, silent = false, queries = {} }
Stubs.exports.oxmysql = {
    scalar = function(_, query, params, cb)
        sql.queries[#sql.queries + 1] = { query = query, params = params }
        if not sql.silent then
            cb(sql.answer)
        end
    end,
    query = function(_, query, params, cb)
        sql.queries[#sql.queries + 1] = { query = query, params = params }
        if sql.silent then
            return
        end
        if sql.fails then
            error('query failed')
        end
        cb(sql.answer and { { o = sql.answer } } or {})
    end,
}

---Runs fn in a thread (Citizen.Await of the SQL reads) and returns its result once done.
---@param fn function
---@param ms integer? clock moved meanwhile
---@return any
local function inThread(fn, ms)
    local result, done = nil, false
    CreateThread(function()
        result = fn()
        done = true
    end)
    if not done then
        Stubs.advance(ms or 500)
    end
    return result
end

---@param replace table?
---@return table DisDev
local function start(replace)
    Stubs.players, Stubs.vehicles = {}, {}
    Stubs.player(1, { x = STATION.x, y = STATION.y, z = STATION.z })
    Stubs.player(2, { x = STATION.x, y = STATION.y, z = STATION.z })
    wallets = { [1] = { cash = 1000, bank = 200 } }
    esxBehaviour = 'normal'
    return Stubs.startServer(false, replace)
end

---------------------------------------------------------------- ESX Legacy without disdev_core

only('es_extended')
local ns = start()
local Fw = ns.Fw
check('no disdev_core: no module registered', Stubs.module == nil)
check('ESX: identifier of the character', Fw.identifier(1) == 'char:1')
check('ESX: RP name through a callable getName', Fw.name(1) == 'Jean Dupont')
check('ESX: balances read through a callable getAccount', Fw.money(1, 'cash') == 1000 and Fw.money(1, 'bank') == 200)
check('ESX: job without duty = on duty', Fw.job(1).name == 'police' and Fw.job(1).onDuty == true)
check('ESX: death state unknown (nil)', Fw.isDead(1) == nil)
local ok, code = Fw.pay(1, 'cash', 50, 'test')
check('ESX: pay proven by the balance', ok == true and wallets[1].cash == 950)
ok, code = Fw.pay(1, 'bank', 500, 'test')
check(
    'ESX: not enough money = certain refusal',
    ok == false and code == 'insufficient_funds' and not Fw.uncertain(code)
)
ok = Fw.refund(1, 'cash', 50, 'test')
check('ESX: refund proven by the balance', ok == true and wallets[1].cash == 1000)
esxBehaviour = 'ignore'
ok, code = Fw.pay(1, 'cash', 10, 'test')
check('ESX: a call that moves nothing = certain refusal', ok == false and not Fw.uncertain(code), code)
esxBehaviour = 'raise'
ok, code = Fw.pay(1, 'cash', 10, 'test')
check('ESX: an error that moved nothing = certain', ok == false and not Fw.uncertain(code), code)
esxBehaviour = 'normal'
ok, code = Fw.pay(2, 'cash', 10, 'test')
check(
    'ESX: character not loaded = certain refusal',
    ok == false and code == 'not_loaded' and Fw.money(2, 'cash') == nil
)
check('ESX: no offline refund without disdev_core', select(2, Fw.refundOffline('char:1', 10, 'test')) == 'unsupported')

-- owners with oxmysql
sql.answer = 'char:2'
local owner = inThread(function()
    return Fw.vehicleOwner('ABC 1  ')
end)
local q = sql.queries[#sql.queries]
check(
    'ESX: owner read in owned_vehicles, plate trimmed and padded',
    owner == 'char:2'
        and q.query:find('owned_vehicles', 1, true)
        and q.params[1] == 'ABC 1'
        and q.params[2] == 'ABC 1   '
)
sql.answer = 1
local owns = inThread(function()
    return Fw.ownsVehicle(1, 'XYZ 9')
end)
q = sql.queries[#sql.queries]
check('ESX: ownership with the identifier in the query', owns == true and q.params[3] == 'char:1')
sql.silent = true
local timedOut = inThread(function()
    return Fw.vehicleOwner('SLOW 1')
end, 3500)
check('ESX: a query that never answers = unknown (nil) after 3 s, never « nobody »', timedOut == nil)
sql.silent = false
sql.answer = nil
check('ESX: read and no row = nobody owns it (false)', inThread(function()
    return Fw.vehicleOwner('NONE 1')
end) == false)
sql.fails = true
check('ESX: query error = unknown (nil)', inThread(function()
    return Fw.vehicleOwner('ERR 1')
end) == nil)
sql.fails = nil
sql.answer = 'char:3'
check('ESX: an unknown answer is never cached (asked again)', inThread(function()
    return Fw.vehicleOwner('ERR 1')
end) == 'char:3')
sql.silent = false
Stubs.started.oxmysql = nil
check('ESX: oxmysql stopped = unknown (nil)', inThread(function()
    return Fw.vehicleOwner('NOSQL 1')
end) == nil)
Stubs.started.oxmysql = true

-- a full refuel paid on ESX without disdev_core
local car = Stubs.vehicle(10, { x = STATION.x + 2.0, y = STATION.y, z = STATION.z })
Stubs.vehicles[car].state.fuel = 50.0
Stubs.call('pump:take', 1, PUMP)
Stubs.now = Stubs.now + 1500
local started, plan = Stubs.call('fuel:start', 1, 10, 'full')
check(
    'ESX: card (bank) without disdev_core, nothing taken when the nozzle goes in',
    started == true
        and type(plan) == 'table'
        and plan.price == 65
        and wallets[1].cash == 1000
        and wallets[1].bank == 200,
    type(plan) == 'string' and plan or nil
)
Stubs.now = Stubs.now + 1500
local fin, res = Stubs.call('pump:unplug', 1)
check(
    'ESX: unplugged after 1,5 s, what was poured taken from the bank through the framework',
    fin == true and res.price > 0 and res.price < 65 and wallets[1].bank == 200 - res.price
)

-- mutant: the old test of methods (type == 'function') reads no balance on ESX
local source = Stubs.read('bridge/server/framework.lua')
local mutated, n =
    source:gsub('if isCallable%(player%.getAccount%) then', "if type(player.getAccount) == 'function' then")
check('mutant applies: ESX methods tested as functions', n == 1)
local mns = start({ ['bridge/server/framework.lua'] = mutated })
check('mutant caught: no balance read on ESX', mns.Fw.money(1, 'cash') ~= 1000)

---------------------------------------------------------------- QBCore without disdev_core

only('qb-core')
ns = start()
Fw = ns.Fw
check('QBCore: citizenid', Fw.identifier(1) == 'CIT1')
check('QBCore: name from charinfo', Fw.name(1) == 'Lea Martin')
check('QBCore: balances', Fw.money(1, 'cash') == 1000 and Fw.money(1, 'bank') == 200)
check('QBCore: off duty', Fw.job(1).onDuty == false)
check('QBCore: handcuffed from the metadata', Fw.isRestrained(1) == true and Fw.isDead(1) == false)
ok = Fw.pay(1, 'bank', 150, 'test')
check('QBCore: pay proven by the balance', ok == true and wallets[1].bank == 50)
ok = Fw.refund(1, 'bank', 150, 'test')
check('QBCore: refund', ok == true and wallets[1].bank == 200)
sql.answer = 'CIT2'
owner = inThread(function()
    return Fw.vehicleOwner('QB 1')
end)
check(
    'QBCore: owner read in player_vehicles',
    owner == 'CIT2' and sql.queries[#sql.queries].query:find('player_vehicles', 1, true) ~= nil
)

---------------------------------------------------------------- Qbox without disdev_core

only('qbx_core')
ns = start()
Fw = ns.Fw
check('Qbox: citizenid', Fw.identifier(1) == 'CIT1')
ok = Fw.pay(1, 'cash', 100, 'test')
check('Qbox: pay through its exports, proven by the balance', ok == true and wallets[1].cash == 900)
ok = Fw.refund(1, 'cash', 100, 'test')
check('Qbox: refund', ok == true and wallets[1].cash == 1000)

---------------------------------------------------------------- no framework

only('none')
ns = start()
Fw = ns.Fw
check('no framework: identifier = license', Fw.identifier(1) == 'license:1')
check('no framework: no balance', Fw.money(1, 'cash') == nil)
ok, code = Fw.pay(1, 'cash', 10, 'test')
check('no framework: payment refused for sure', ok == false and code == 'no_framework' and not Fw.uncertain(code))
ok, code = Fw.payOffline('char:1', 10, 'test')
check(
    'without disdev_core: no offline payment (unsupported, certain)',
    ok == false and code == 'unsupported' and not Fw.uncertain(code)
)
check('no framework: nobody owns a vehicle', inThread(function()
    return Fw.vehicleOwner('ANY 1')
end) == false)
car = Stubs.vehicle(10, { x = STATION.x + 2.0, y = STATION.y, z = STATION.z })
Stubs.vehicles[car].state.fuel = 50.0
Stubs.now = Stubs.now + 1500
local refused, key = Stubs.call('pump:take', 1, PUMP)
check(
    'no framework: « paiement indisponible », never « pas assez d’argent »',
    refused == false and key == 'fuel_pay_unavailable',
    key
)

only('es_extended')
check('no text missing', #Stubs.missing == 0, table.concat(Stubs.missing, ','))
Stubs.finish()
