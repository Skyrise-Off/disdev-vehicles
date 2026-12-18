-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Mileage on the REAL server files: table created at start, distance counted
-- by the server only (teleport, bucket, attached, passenger, idle, rewritten plate ignored), owned automobiles and
-- motorbikes only (ownership read again), batched saves ADDED to the base and never sent twice (slow base, stop after
-- txAdmin), recycled plate = 0 (traced), history of esx_hud imported ONCE at the first start (never a forged value on the
-- fly), relay, exports, admin tool, purge guards, negative cache, bench of the samples (10 and 200 drivers), mutants.
-- The base is a small fake of oxmysql that understands the queries of server/mileage.lua.
-- Run from the resource root: lua tests/lua/mileage.lua [report]
local Stubs = dofile('tests/lua/stubs.lua')
local check = Stubs.check

local SULTAN = joaat('sultan') & 0xFFFFFFFF
local ELEGY = joaat('elegy') & 0xFFFFFFFF
local K

---------------------------------------------------------------- fake base

local DB
local function freshBase()
    DB = {
        rows = {},
        created = false,
        legacy = true, -- esx_hud added owned_vehicles.mileage
        history = {}, -- owned_vehicles rows with a mileage: { plate, model, miles }
        queries = {},
        hold = false, -- save batches wait for DB.release()
        held = {},
        ownedFails = false,
    }
end
freshBase()

local function count(pattern)
    local n = 0
    for _, q in ipairs(DB.queries) do
        if q:find(pattern, 1, true) then
            n = n + 1
        end
    end
    return n
end

local function answer(query, params)
    DB.queries[#DB.queries + 1] = query
    if query:find('CREATE TABLE IF NOT EXISTS `disdev_vehicle_mileage`', 1, true) then
        DB.created = true
        return { warningStatus = 0 }
    end
    if query:find('information_schema', 1, true) then
        return DB.legacy and { { c = 1 } } or {}
    end
    if query:find('WHERE `mileage` > 0 AND `plate` > ?', 1, true) then
        local out = {}
        table.sort(DB.history, function(a, b)
            return a.plate < b.plate
        end)
        for _, h in ipairs(DB.history) do
            if h.plate > params[1] and #out < params[2] then
                out[#out + 1] = { p = h.plate, v = json.encode({ model = h.model }), m = h.miles }
            end
        end
        return out
    end
    if query:find('INSERT IGNORE INTO `disdev_vehicle_mileage`', 1, true) then
        local n = 0
        for i = 1, #params, 3 do
            if not DB.rows[params[i]] then
                DB.rows[params[i]] = { model = params[i + 1], metres = params[i + 2] }
                n = n + 1
            end
        end
        return { affectedRows = n }
    end
    if query:find('SELECT `vehicle` AS v FROM `owned_vehicles`', 1, true) then
        return {} -- disdev_core already answered « nobody »
    end
    if query:find('SELECT `plate` AS p FROM `owned_vehicles` WHERE `plate` IN', 1, true) then
        if DB.ownedFails then
            return false
        end
        local out = {}
        for _, plate in ipairs(params) do
            if Stubs.owned[plate] then
                out[#out + 1] = { p = plate }
            end
        end
        return out
    end
    if query:find('SELECT `plate` AS p FROM `disdev_vehicle_mileage` WHERE `updated_at`', 1, true) then
        local out = {}
        for plate, r in pairs(DB.rows) do
            if r.old then
                out[#out + 1] = { p = plate }
            end
        end
        return out
    end
    if query:find('SELECT COUNT(*)', 1, true) then
        local n = 0
        for _ in pairs(DB.rows) do
            n = n + 1
        end
        return { { n = n } }
    end
    if query:find('SELECT `model`, `metres` FROM', 1, true) then
        local r = DB.rows[params[1]]
        return r and { { model = r.model, metres = tostring(r.metres) } } or {} -- bigNumberStrings
    end
    if query:find('SELECT `plate`, `model`, `metres` FROM', 1, true) then
        local out = {}
        for _, plate in ipairs(params) do
            local r = DB.rows[plate]
            if r then
                out[#out + 1] = { plate = plate, model = r.model, metres = r.metres }
            end
        end
        return out
    end
    if query:find('ON DUPLICATE KEY UPDATE `plate` = `plate`', 1, true) then
        if not DB.rows[params[1]] then
            DB.rows[params[1]] = { model = params[2], metres = 0 }
        end
        return { affectedRows = 1 }
    end
    if query:find('`metres` = LEAST(`metres` + VALUES(`metres`)', 1, true) then
        for i = 1, #params, 3 do
            local r = DB.rows[params[i]]
            if r then
                r.metres = r.metres + params[i + 2]
            else
                DB.rows[params[i]] = { model = params[i + 1], metres = params[i + 2] }
            end
        end
        return { affectedRows = #params // 3 }
    end
    if query:find('`model` = VALUES(`model`), `metres` = VALUES(`metres`)', 1, true) then
        DB.rows[params[1]] = { model = params[2], metres = params[3] }
        return { affectedRows = 1 }
    end
    if query:find('SET `model` = ?, `metres` = 0 WHERE `plate` = ? AND `model` = ?', 1, true) then
        local r = DB.rows[params[2]]
        if not r or r.model ~= params[3] then
            return { affectedRows = 0 }
        end
        DB.rows[params[2]] = { model = params[1], metres = 0 }
        return { affectedRows = 1 }
    end
    if query:find('SET `plate` = ?, `metres` = LEAST', 1, true) then
        local r = DB.rows[params[3]]
        if not r then
            return { affectedRows = 0 }
        end
        DB.rows[params[3]] = nil
        r.metres = r.metres + params[2]
        DB.rows[params[1]] = r
        return { affectedRows = 1 }
    end
    if query:find('DELETE FROM `disdev_vehicle_mileage`', 1, true) then
        local n = 0
        for i = 1, #params - 1 do
            if DB.rows[params[i]] and DB.rows[params[i]].old then
                DB.rows[params[i]] = nil
                n = n + 1
            end
        end
        return { affectedRows = n }
    end
    error('query not understood by the fake base: ' .. query)
end

Stubs.exports.oxmysql = {
    query = function(_, query, params, cb, _, isPromise)
        DB.promise = isPromise
        if DB.slowPattern and cb and query:find(DB.slowPattern, 1, true) then
            SetTimeout(DB.slowMs, function()
                cb(answer(query, params or {}))
            end)
            return -- a slow base that still writes
        end
        if DB.hold and query:find('LEAST(`metres` + VALUES', 1, true) then
            DB.held[#DB.held + 1] = { query = query, params = params, cb = cb }
            return -- a slow base: no answer yet
        end
        local result = answer(query, params or {})
        if cb then
            cb(result)
        end
    end,
    scalar = function(_, _, _, cb)
        cb(nil)
    end,
}

---Answers the held batches: ok = written, false = refused by the base.
local function release(ok)
    local list = DB.held
    DB.held = {}
    for _, h in ipairs(list) do
        if ok then
            h.cb(answer(h.query, h.params))
        else
            h.cb(nil, 'SQL error') -- promise mode of oxmysql: cb(nil, message) on an error
        end
    end
end

-- attached vehicles (flatbed): the stub of the harness only knows attached peds
local baseAttached = GetEntityAttachedTo
function GetEntityAttachedTo(ent)
    local v = Stubs.vehicles[ent]
    if v then
        return v.attached or 0
    end
    return baseAttached(ent)
end

---Runs fn inside a thread of the harness (exports that read the base), returns what it returned.
---@param fn function
---@return any ...
local function inThread(fn)
    local out
    CreateThread(function()
        out = table.pack(fn())
    end)
    Stubs.advance(250)
    assert(out, 'thread did not finish')
    return table.unpack(out, 1, out.n)
end

---------------------------------------------------------------- world

local car, boat, bike, street
local function world()
    Stubs.players, Stubs.vehicles, Stubs.owned, Stubs.ownedModels = {}, {}, {}, {}
    Stubs.player(1, { identifier = 'char:1' })
    Stubs.player(2, { identifier = 'char:2' })
    Stubs.player(3, { identifier = 'char:3' })
    car = Stubs.vehicle(10, { plate = 'abc 123 ', model = joaat('sultan') })
    boat = Stubs.vehicle(11, { plate = 'BOAT1   ', model = joaat('dinghy'), type = 'boat' })
    bike = Stubs.vehicle(12, { plate = 'BMX1    ', model = joaat('bmx'), type = 'bike' })
    street = Stubs.vehicle(13, { plate = 'STREET  ', model = joaat('sultan') })
    Stubs.owned['ABC 123'], Stubs.ownedModels['ABC 123'] = 'char:1', SULTAN
    Stubs.owned['BOAT1'], Stubs.ownedModels['BOAT1'] = 'char:1', joaat('dinghy') & 0xFFFFFFFF
    Stubs.owned['BMX1'], Stubs.ownedModels['BMX1'] = 'char:1', joaat('bmx') & 0xFFFFFFFF
end

---Player `src` drives vehicle `veh` (nil = gets out).
local function drive(src, veh)
    for _, v in pairs(Stubs.vehicles) do
        if v.driver == src then
            v.driver = nil
        end
    end
    Stubs.players[src].vehicle = veh
    if veh then
        Stubs.vehicles[veh].driver = src
    end
end

---Moves a vehicle by `dx` metres on x every tick, `ticks` times (a tick = K.MILEAGE_TICK_MS).
local function roll(veh, dx, ticks)
    for _ = 1, ticks do
        Stubs.vehicles[veh].x = Stubs.vehicles[veh].x + dx
        Stubs.advance(K.MILEAGE_TICK_MS)
    end
end

---@return table ns
local function start(replace)
    Stubs.coreSettings = {}
    local ns = Stubs.startServer(true, replace)
    K = ns.K
    Stubs.advance(500)
    return ns
end

---------------------------------------------------------------- start: table, one-time import, purge

world()
Stubs.kvp = {}
DB.history = { { plate = 'HIST1', model = SULTAN, miles = 100 }, { plate = 'HIST2', model = SULTAN, miles = 99999999 } }
Stubs.owned['KEEP1'] = 'char:2'
local ns = start()
DB.rows['KEEP1'] = { model = SULTAN, metres = 7000 }
local Mileage, Panel = ns.Mileage, ns.MileagePanel

check('table created at start', DB.created)
check('counter active (GlobalState)', GlobalState.disdevVehicles.mileage.active == true)
check(
    'first start: history of esx_hud imported once (100 mi = 160.9 km)',
    DB.rows['HIST1'] and DB.rows['HIST1'].metres == 160934
)
check(
    'first start: imported value capped at 2 000 000 km',
    DB.rows['HIST2'] and DB.rows['HIST2'].metres == K.MILEAGE_IMPORT_MAX_KM * 1000
)
check('first start: import marked done (KVP)', Stubs.kvp[K.MILEAGE_IMPORT_KVP] == '1')
check('first start: number imported shown in /disdev', (ns.Center.mileageLine() or ''):find('esx_hud', 1, true) ~= nil)
check(
    'server exports declared',
    type(Stubs.exported.GetMileage) == 'function'
        and type(Stubs.exported.GetMileages) == 'function'
        and type(Stubs.exported.SetMileage) == 'function'
        and type(Stubs.exported.RenamePlate) == 'function'
)

---------------------------------------------------------------- counting

drive(1, car)
Stubs.advance(K.MILEAGE_TICK_MS) -- first sample: the ownership is checked, the row created
check('first time at the wheel: row created at 0', DB.rows['ABC 123'] and DB.rows['ABC 123'].metres == 0)
check('state written at the first handling (0 km)', Stubs.vehicles[car].state.disdevMileage == 0)
roll(car, 50.0, 20)
local km = inThread(function()
    return Stubs.exported.GetMileage('ABC 123')
end)
check('1 km driven = 1.0 km (± 3 %)', km and math.abs(km - 1.0) <= 0.03, km)
check('state of the vehicle = 1 km', Stubs.vehicles[car].state.disdevMileage == 1)
check('plate normalised (spaces, case)', inThread(function()
    return Stubs.exported.GetMileage('  abc 123')
end) == km)

Stubs.vehicles[car].x = Stubs.vehicles[car].x + 1000.0
Stubs.advance(K.MILEAGE_TICK_MS)
check('teleport (> 100 m/s): nothing counted', Mileage.read('ABC 123') == km, Mileage.read('ABC 123'))
Stubs.vehicles[car].bucket = 5
roll(car, 20.0, 1)
check('other routing bucket: nothing counted', Mileage.read('ABC 123') == km, Mileage.read('ABC 123'))
Stubs.vehicles[car].attached = 999
roll(car, 20.0, 3)
check('attached (flatbed): nothing counted', Mileage.read('ABC 123') == km, Mileage.read('ABC 123'))
Stubs.vehicles[car].attached = nil
roll(car, 0.2, 5)
check('idle (< 0.5 m per sample): nothing counted', Mileage.read('ABC 123') == km, Mileage.read('ABC 123'))

drive(1, nil)
Stubs.players[2].vehicle = car -- passenger: not at seat -1
roll(car, 30.0, 5)
check('passenger only: nothing counted', Mileage.read('ABC 123') == km, Mileage.read('ABC 123'))
Stubs.players[2].vehicle = nil

drive(3, car)
Stubs.advance(K.MILEAGE_TICK_MS)
roll(car, 50.0, 10)
local km2 = Mileage.read('ABC 123')
check('another driver: same counter, + 0.5 km', km2 and math.abs(km2 - km - 0.5) <= 0.02, km2)

-- the owner rewrites the plate while driving: nothing counted on either plate, traced once
Stubs.owned['FAKE1'], Stubs.ownedModels['FAKE1'] = 'char:2', SULTAN -- even the plate of another owned sultan
Stubs.vehicles[car].plate = 'FAKE1'
roll(car, 50.0, 10)
check('rewritten plate: nothing counted under the noted plate', Mileage.read('ABC 123') == km2, Mileage.read('ABC 123'))
check('rewritten plate: nothing counted under the new plate', DB.rows['FAKE1'] == nil)
check('rewritten plate: traced once', Stubs.audited('mileage_plate_changed') == 1)
Stubs.vehicles[car].plate = 'ABC 123'
roll(car, 50.0, 5)
check('plate put back: counting again', Mileage.read('ABC 123') > km2, Mileage.read('ABC 123'))
drive(3, nil)

for _, case in ipairs({ { street, 'STREET', 'street car' }, { boat, 'BOAT1', 'boat' }, { bike, 'BMX1', 'bicycle' } }) do
    drive(1, case[1])
    Stubs.advance(K.MILEAGE_TICK_MS)
    roll(case[1], 40.0, 5)
    check(case[3] .. ': no counter', DB.rows[case[2]] == nil and Stubs.vehicles[case[1]].state.disdevMileage == nil)
    drive(1, nil)
end

-- a forged value of esx_hud for a plate never counted: never imported on the fly (starts from 0)
Stubs.resource('esx_hud', true)
Stubs.exports.esx_hud = {
    GetMileage = function()
        return 99999999 -- miles, written by a client of esx_hud
    end,
}
DB.history[#DB.history + 1] = { plate = 'NEW1', model = SULTAN, miles = 99999999 }
Stubs.owned['NEW1'], Stubs.ownedModels['NEW1'] = 'char:1', SULTAN
local newCar = Stubs.vehicle(20, { plate = 'NEW1', model = joaat('sultan') })
drive(1, newCar)
Stubs.advance(K.MILEAGE_TICK_MS * 2)
check('forged value of esx_hud: new plate starts from 0', DB.rows['NEW1'] and DB.rows['NEW1'].metres == 0)
drive(1, nil)
Stubs.resource('esx_hud', false)
Stubs.emit('onResourceStop', nil, 'esx_hud')

---------------------------------------------------------------- saving

local before = DB.rows['ABC 123'].metres
DB.queries = {}
Stubs.advance(K.MILEAGE_SAVE_MS)
check(
    'save every 5 min: metres added to the base',
    DB.rows['ABC 123'].metres >= 1700 and DB.rows['ABC 123'].metres > before,
    DB.rows['ABC 123'].metres
)
check('one query per save (batch)', count('LEAST(`metres` + VALUES') == 1, count('LEAST(`metres` + VALUES'))
check('no COUNT(*) at each save (once an hour)', count('COUNT(*)') == 0)

-- a slow base: what is in flight is never sent again; refused = sent again; written = never twice
drive(1, car)
Stubs.advance(K.MILEAGE_TICK_MS)
roll(car, 50.0, 10)
local base0 = DB.rows['ABC 123'].metres
local mem0 = Mileage.read('ABC 123')
DB.hold = true
Stubs.advance(K.MILEAGE_SAVE_MS) -- sent, no answer
check('slow base: GetMileage still counts the metres in flight', Mileage.read('ABC 123') >= mem0)
Stubs.advance(K.MILEAGE_SAVE_MS) -- next save: nothing new to send (car parked)
check('slow base: the batch in flight is not sent again', #DB.held == 1, #DB.held)
release(true)
DB.hold = false
check(
    'slow base answered: metres written once',
    math.abs(DB.rows['ABC 123'].metres - base0 - 500) <= 1,
    DB.rows['ABC 123'].metres - base0
)
roll(car, 50.0, 4)
DB.hold = true
Stubs.advance(K.MILEAGE_SAVE_MS)
release(false) -- refused by the base: nothing written
DB.hold = false
local base1 = DB.rows['ABC 123'].metres
Stubs.advance(K.MILEAGE_SAVE_MS)
check(
    'SQL error: metres sent again once at the next save',
    DB.rows['ABC 123'].metres - base1 >= 199 and DB.rows['ABC 123'].metres - base1 <= 201,
    DB.rows['ABC 123'].metres - base1
)
check('saves use the promise mode of oxmysql (errors call back)', DB.promise == true)
-- a base that never answers: after K.MILEAGE_FLIGHT_MAX_MS the batch is dropped and the plate is free again
roll(car, 50.0, 4)
DB.hold = true
Stubs.advance(K.MILEAGE_SAVE_MS)
check('never answered: batch in flight', #DB.held == 1)
Stubs.advance(K.MILEAGE_FLIGHT_MAX_MS + 1000)
local okLate, codeLate = inThread(function()
    return Stubs.exported.SetMileage('ABC 123', 20)
end)
check('never answered: SetMileage passes after the max age', okLate == true, codeLate)
DB.held, DB.hold = {}, false
drive(1, nil)

---------------------------------------------------------------- exports

local ok, code = inThread(function()
    return Stubs.exported.SetMileage('ABC 123', 12345)
end)
check('SetMileage: done', ok == true and DB.rows['ABC 123'].metres == 12345000, code)
check('SetMileage: traced in the journal', Stubs.audited('mileage_set') == 2)
ok, code = inThread(function()
    return Stubs.exported.SetMileage('STREET', 10)
end)
check('SetMileage refused for a plate nobody owns', ok == false and code == 'not_owned', code)
ok, code = inThread(function()
    return Stubs.exported.SetMileage('ABC 123', -1)
end)
check('SetMileage refused out of bounds', ok == false and code == 'invalid', code)
ok, code = inThread(function()
    return Stubs.exported.SetMileage('ABC 123', K.MILEAGE_MAX_KM + 1)
end)
check('SetMileage refused above the max', ok == false and code == 'invalid', code)
check('SetMileage outside a thread: refused, no error', Stubs.exported.SetMileage('ABC 123', 5) == false)
drive(1, car)
Stubs.advance(K.MILEAGE_TICK_MS * 2)
check('the driven car shows the corrected value', Stubs.vehicles[car].state.disdevMileage == 12345)
drive(1, nil)

local many = inThread(function()
    return Stubs.exported.GetMileages({ 'ABC 123', 'KEEP1', 'NOPE' })
end)
check('GetMileages: known plates', many['ABC 123'] and many['KEEP1'] == 7.0 and many['NOPE'] == nil, json.encode(many))
local big = {}
for i = 1, 250 do
    big[i] = 'P' .. i
end
DB.queries = {}
inThread(function()
    return Stubs.exported.GetMileages(big)
end)
check('GetMileages: one query, 200 plates at most', #DB.queries == 1)
DB.queries = {}
inThread(function()
    Stubs.exported.GetMileage('NOPE2')
    Stubs.exported.GetMileage('NOPE2')
    return Stubs.exported.GetMileages(big)
end)
check('negative cache: unknown plates not read again for a minute', #DB.queries == 1, #DB.queries)

-- a row read by GetMileage counts nothing by itself: a sultan with the plate of a sold car stays at 0
DB.rows['SOLD1'] = { model = SULTAN, metres = 3000 }
inThread(function()
    return Stubs.exported.GetMileage('SOLD1')
end)
local sold = Stubs.vehicle(21, { plate = 'SOLD1', model = joaat('sultan') })
drive(2, sold)
Stubs.advance(K.MILEAGE_TICK_MS)
roll(sold, 50.0, 10)
check('row of a sold car read by GetMileage: nothing counted', Mileage.read('SOLD1') == 3.0, Mileage.read('SOLD1'))
drive(2, nil)

-- the ownership is read again: a car deleted from owned_vehicles stops counting
drive(1, car)
Stubs.advance(K.MILEAGE_TICK_MS)
Stubs.owned['ABC 123'] = nil
Stubs.advance(K.MILEAGE_RECHECK_MS)
local frozen = Mileage.read('ABC 123')
roll(car, 50.0, 10)
check('no longer owned (checked again): nothing counted', Mileage.read('ABC 123') == frozen, Mileage.read('ABC 123'))
Stubs.owned['ABC 123'] = 'char:1'
drive(1, nil)
Stubs.advance(K.MILEAGE_NOT_OWNED_MS)

-- recycled plate: another owned model with the same plate starts from 0, traced
Stubs.ownedModels['ABC 123'] = ELEGY
local elegy = Stubs.vehicle(14, { plate = 'ABC 123', model = joaat('elegy') })
drive(1, elegy)
Stubs.advance(K.MILEAGE_TICK_MS * 2)
check('recycled plate on another owned model: counter at 0', DB.rows['ABC 123'].metres == 0, DB.rows['ABC 123'].metres)
check('recycled plate: traced (the admin can restore it)', Stubs.audited('mileage_reset') == 1)
roll(elegy, 40.0, 5)
Stubs.advance(K.MILEAGE_SAVE_MS)
local saved = DB.rows['ABC 123'].metres
local fake = Stubs.vehicle(15, { plate = 'ABC 123', model = joaat('sultan') })
drive(1, nil)
drive(2, fake)
roll(fake, 40.0, 5)
Stubs.advance(K.MILEAGE_SAVE_MS)
check('copied plate on another model: no reset, nothing counted', DB.rows['ABC 123'].metres == saved, saved)
drive(2, nil)

-- RenamePlate: the new plate must be owned with the same model, traced
ok, code = inThread(function()
    return Stubs.exported.RenamePlate('ABC 123', 'NEW 1')
end)
check('RenamePlate refused when the new plate is not owned', ok == false and code == 'not_owned', code)
Stubs.owned['NEW 1'], Stubs.ownedModels['NEW 1'] = 'char:1', ELEGY -- the plate script saved it
DB.slowPattern, DB.slowMs = 'SET `plate` = ?', 4000 -- slower than the 3 s of a read: still a success
ok, code = nil, nil
CreateThread(function()
    ok, code = Stubs.exported.RenamePlate('ABC 123', 'NEW 1')
end)
Stubs.advance(5000)
DB.slowPattern = nil
check('RenamePlate: counter moved (slow base)', ok == true and DB.rows['NEW 1'] and DB.rows['ABC 123'] == nil, code)
check('RenamePlate on a slow base: no orphan entry of the old plate', Mileage.read('ABC 123') == nil)
check('RenamePlate: traced', Stubs.audited('mileage_rename') == 1)
ok, code = inThread(function()
    return Stubs.exported.RenamePlate('NEW 1', 'KEEP1')
end)
check('RenamePlate refused when the new plate has a counter', ok == false and code == 'exists', code)

---------------------------------------------------------------- relay

Stubs.resource('esx_hud', true)
Stubs.exports.esx_hud = {
    GetMileage = function(_, plate)
        return plate == 'HUD1' and 100 or nil
    end,
}
ns.ServerSettings.setCore({ Mileage = { source = 'other' } })
Stubs.advance(500)
check('relay: our counter stopped', GlobalState.disdevVehicles.mileage.active == false)
check('relay: GetMileage = value of esx_hud in km', Mileage.read('HUD1') == 100 * K.MILES_KM)
ok, code = inThread(function()
    return Stubs.exported.SetMileage('HUD1', 5)
end)
check('relay: SetMileage refused', ok == false and code == 'relay', code)
check('relay: the status line warns about prices', (ns.Center.mileageLine() or ''):find('prix', 1, true) ~= nil)
Stubs.resource('esx_hud', false)
Stubs.emit('onResourceStop', nil, 'esx_hud')
Stubs.advance(500)
check('esx_hud stopped: back to our counter', GlobalState.disdevVehicles.mileage.active == true)
ns.ServerSettings.setCore({})
Stubs.advance(500)

---------------------------------------------------------------- admin tool

Stubs.access[2] = 'edit'
Stubs.access[3] = 'view'
local view = Panel.definition().fetch({ source = 2 })
check('tool: form shown', view.blocks[2] and view.blocks[2].type == 'form')
local res = inThread(function()
    return Panel.action({ source = 3 }, 'check', { plate = 'NEW 1', km = 50 })
end)
check('tool: refused without the edit level', res.ok == false and res.error == 'no_right')
res = inThread(function()
    return Panel.action({ source = 2 }, 'check', { plate = 'STREET', km = 50 })
end)
check('tool: plate nobody owns refused', res.ok == false and res.field == 'plate', json.encode(res))
res = inThread(function()
    return Panel.action({ source = 2 }, 'check', { plate = 'new 1', km = 2500 })
end)
check('tool: one action per second', res.ok == false and res.error == 'rate', json.encode(res))
Stubs.now = Stubs.now + 1500
res = inThread(function()
    return Panel.action({ source = 2 }, 'check', { plate = 'new 1', km = 2500 })
end)
check('tool: check ok', res.ok == true, json.encode(res))
view = Panel.definition().fetch({ source = 2 })
check(
    'tool: confirmation asked',
    view.blocks[1].text and view.blocks[1].text:find('NEW 1', 1, true) and view.blocks[2].type == 'actions'
)
Stubs.access[2] = 'view' -- the right was taken away between the two steps
Stubs.now = Stubs.now + 1500
res = inThread(function()
    return Panel.action({ source = 2 }, 'apply', {})
end)
check('tool: apply checks the level again', res.ok == false and res.error == 'no_right')
Stubs.access[2] = 'edit'
Stubs.now = Stubs.now + 1500
res = inThread(function()
    return Panel.action({ source = 2 }, 'apply', {})
end)
check('tool: counter corrected', res.ok == true and DB.rows['NEW 1'].metres == 2500000, json.encode(res))
check('tool: traced', Stubs.audited('mileage_set') == 3)
check('thousands grouped', Panel.group(1234567) == '1\u{00A0}234\u{00A0}567' and Panel.group(12) == '12')

---------------------------------------------------------------- stop: sent once

local colCar = Stubs.vehicle(17, { plate = 'COL1', model = joaat('sultan') })
Stubs.owned['COL1'], Stubs.ownedModels['COL1'] = 'char:1', SULTAN
drive(1, colCar)
Stubs.advance(K.MILEAGE_TICK_MS * 2)
roll(colCar, 50.0, 4)
local colBefore = DB.rows['COL1'].metres
Stubs.emit('txAdmin:events:serverShuttingDown', nil)
Stubs.emit('onResourceStop', nil, 'disdev_vehicles')
local added = DB.rows['COL1'].metres - colBefore
check('stop after txAdmin: metres sent once', added >= 199 and added <= 201, added)

for _, path in ipairs({ 'server/mileage.lua', 'server/mileage_compat.lua', 'server/mileage_panel.lua' }) do
    local text = Stubs.read(path)
    check(
        path .. ': no net event, no callback',
        not text:find('RegisterNetEvent', 1, true) and not text:find('lib.callback', 1, true)
    )
end

---------------------------------------------------------------- second start: no import again, purge guards

world()
DB.history = { { plate = 'HIST3', model = SULTAN, miles = 50 } }
start()
check('second start: the history is never imported again', DB.rows['HIST3'] == nil)
Stubs.emit('onResourceStop', nil, 'disdev_vehicles')
world()
freshBase()
Stubs.kvp = {}
DB.rows['OURS1'] = { model = SULTAN, metres = 10 }
DB.history = { { plate = 'HIST4', model = SULTAN, miles = 50 } }
start()
check('first start on a table that already counts: nothing imported', DB.rows['HIST4'] == nil)
check('first start on a table that already counts: marked done', Stubs.kvp[K.MILEAGE_IMPORT_KVP] == '1')
Stubs.emit('onResourceStop', nil, 'disdev_vehicles')

---Old rows: `n` of plates nobody owns and `kept` owned; returns how many old rows are left after a start.
local function purgeCase(n, kept, ownedFails, replace)
    world()
    freshBase()
    Stubs.kvp[K.MILEAGE_IMPORT_KVP] = '1'
    for i = 1, n do
        DB.rows['G' .. i] = { model = SULTAN, metres = 1, old = true }
    end
    for i = 1, kept do
        DB.rows['K' .. i] = { model = SULTAN, metres = 1, old = true }
        Stubs.owned['K' .. i] = 'char:1'
    end
    DB.ownedFails = ownedFails
    Stubs.todos = {}
    start(replace)
    local left = 0
    for _, r in pairs(DB.rows) do
        if r.old then
            left = left + 1
        end
    end
    Stubs.emit('onResourceStop', nil, 'disdev_vehicles')
    return left
end
check('purge guard: ownership unreadable = nothing deleted', purgeCase(5, 5, true) == 10)
check('purge guard: a few unowned among many = deleted', purgeCase(5, 300, false) == 300)
check('purge guard: too many unowned = nothing deleted', purgeCase(150, 10, false) == 160)
check('purge guard: « À traiter » opened', Stubs.todos.mileage_purge_held ~= nil)

---------------------------------------------------------------- vehicles deleted mid-pass (strict entities)

-- a burst of vehicles spawned and deleted (photo session, garages): every native on a deleted handle raises, like
-- FXServer. Deleted between collection and use: entityCreated, the slices of a pass (Wait(0)), the ownership read.
do
    world()
    freshBase()
    Stubs.kvp[K.MILEAGE_IMPORT_KVP] = '1'
    local nsS = start()
    Stubs.strictEntities = true
    local fakeT = 0
    os.nanotime = function()
        fakeT = fakeT + 100000 -- 0.1 ms per read: a slice every ~5 drivers
        return fakeT
    end
    local cars = {}
    for i = 1, 30 do
        Stubs.player(100 + i, { identifier = 'char:s' .. i })
        local plate = ('S%d'):format(i)
        cars[i] = Stubs.vehicle(200 + i, { plate = plate, model = joaat('sultan') })
        Stubs.owned[plate], Stubs.ownedModels[plate] = 'char:s' .. i, SULTAN
        drive(100 + i, cars[i])
    end
    local okRun, errRun = pcall(function()
        Stubs.advance(K.MILEAGE_TICK_MS) -- first sight: ownership read in threads
        for i = 1, 30, 3 do
            Stubs.vehicles[cars[i]] = nil -- deleted while its ownership is being read
        end
        Stubs.advance(K.MILEAGE_TICK_MS * 2)
        local passDone = false
        CreateThread(function()
            nsS.Mileage.sample()
            passDone = true
        end)
        for i = 2, 30, 3 do
            Stubs.vehicles[cars[i]] = nil -- deleted between two slices of the same pass
            Stubs.emit('entityRemoved', nil, cars[i])
        end
        while not passDone do
            Stubs.advance(250)
        end
        local ghost = Stubs.vehicle(400, { plate = 'GHOST', model = joaat('sultan') })
        Stubs.vehicles[ghost] = nil -- spawned and deleted in the same frame
        Stubs.emit('entityCreated', nil, ghost)
        Stubs.advance(K.CREATED_READ_MS + K.MILEAGE_TICK_MS * 3)
    end)
    check('vehicles deleted mid-pass: no « invalid entity »', okRun, errRun)
    Stubs.strictEntities = false
    os.nanotime = nil
    Stubs.emit('onResourceStop', nil, 'disdev_vehicles')
end

---------------------------------------------------------------- bench: 10 and 200 drivers

-- server clock in ns: each read moves 20 µs (≈ the cost of a driver), so the slice of 0.5 ms holds ~25 drivers
local fakeNs = 0
os.nanotime = function()
    fakeNs = fakeNs + 20000
    return fakeNs
end
local NATIVES = {
    'GetPlayerPed',
    'GetVehiclePedIsIn',
    'GetPedInVehicleSeat',
    'GetVehicleNumberPlateText',
    'GetEntityCoords',
    'GetEntityRoutingBucket',
    'GetEntityAttachedTo',
    'GetEntityModel',
    'GetVehicleType',
    'Entity',
}
local calls, benchCo = 0, nil
for _, name in ipairs(NATIVES) do
    local real = _G[name]
    _G[name] = function(...)
        if coroutine.running() == benchCo then
            calls = calls + 1 -- only the pass measured (not the sample loop of the resource running meanwhile)
        end
        return real(...)
    end
end

---@param drivers integer
---@return table { nativesPerDriver, ticks, heapGrowth, msPerPass }
local function bench(drivers)
    freshBase()
    Stubs.kvp[K.MILEAGE_IMPORT_KVP] = '1'
    Stubs.players, Stubs.vehicles, Stubs.owned, Stubs.ownedModels = {}, {}, {}, {}
    local cars = {}
    for i = 1, drivers do
        Stubs.player(i, { identifier = 'char:' .. i })
        local plate = ('B%d'):format(i)
        cars[i] = Stubs.vehicle(100 + i, { plate = plate, model = joaat('sultan') })
        Stubs.owned[plate], Stubs.ownedModels[plate] = 'char:' .. i, SULTAN
        drive(i, cars[i])
    end
    local ns3 = start()
    Stubs.advance(K.MILEAGE_TICK_MS * 3) -- every plate checked
    for _, v in ipairs(cars) do
        Stubs.vehicles[v].x = Stubs.vehicles[v].x + 30.0
    end
    local function onePass()
        local yields, done = 0, false
        CreateThread(function()
            benchCo = coroutine.running()
            ns3.Mileage.sample()
            done = true
        end)
        while not done do
            yields = yields + 1
            Stubs.advance(250)
        end
        return yields
    end
    onePass()
    calls = 0
    local ticks = onePass()
    local perDriver = calls / drivers
    local heapGrowth = 0
    if ticks <= 1 then -- passes without a yield: nothing else of the harness runs, the heap is ours only
        collectgarbage('collect')
        local heap = collectgarbage('count')
        for _ = 1, 100 do
            for _, v in ipairs(cars) do
                Stubs.vehicles[v].x = Stubs.vehicles[v].x + 30.0
            end
            ns3.Mileage.sample() -- called directly: a thread of the harness would stay in its list until the next advance
        end
        collectgarbage('collect')
        heapGrowth = collectgarbage('count') - heap
    end
    -- Lua time per pass, called directly (a Wait outside a thread does nothing here): median of 5 runs of 20 000 driver samples (os.clock is coarse on Windows)
    local passes = math.max(20, 20000 // drivers)
    local runs = {}
    for r = 1, 5 do
        local clock = os.clock()
        for _ = 1, passes do
            for _, v in ipairs(cars) do
                Stubs.vehicles[v].x = Stubs.vehicles[v].x + 30.0
            end
            ns3.Mileage.sample()
        end
        runs[r] = (os.clock() - clock) * 1000 / passes
    end
    table.sort(runs)
    Stubs.emit('onResourceStop', nil, 'disdev_vehicles')
    return { nativesPerDriver = perDriver, ticks = ticks, heapGrowth = heapGrowth, ms = runs[3] }
end
local b10, b200 = bench(10), bench(200)
check('bench 10 drivers: at most 9 natives per driver', b10.nativesPerDriver <= 9, b10.nativesPerDriver)
check('bench 10 drivers: one server tick', b10.ticks <= 1, b10.ticks)
check('bench 200 drivers: at most 9 natives per driver', b200.nativesPerDriver <= 9, b200.nativesPerDriver)
check('bench 200 drivers: spread over several ticks (0.5 ms slices)', b200.ticks >= 6, b200.ticks)
check('bench 10 drivers: heap stable over 100 passes (< 16 KB)', b10.heapGrowth < 16, b10.heapGrowth)
check(
    ('bench (info, plain Lua with fake natives): %.3f ms per pass at 10 drivers, %.3f ms at 200'):format(
        b10.ms,
        b200.ms
    ),
    true
)
-- ratio to the reference load measured in the same session (never an absolute time: machines differ)
local perDriver10, perDriver200 = b10.ms / 10, b200.ms / 200
check(
    'bench: cost per driver grows linearly (200 drivers <= 3x the cost per driver at 10)',
    perDriver10 <= 0 or perDriver200 <= perDriver10 * 3,
    ('%.4f vs %.4f ms'):format(perDriver200, perDriver10)
)
os.nanotime = nil

---------------------------------------------------------------- mutants

---@param replace table?
---@return table facts
local function facts(replace)
    world()
    freshBase()
    Stubs.kvp[K.MILEAGE_IMPORT_KVP] = '1'
    Stubs.access = { [2] = 'edit', [3] = 'view' }
    local f = {}
    local ns4 = start(replace)
    drive(1, car)
    Stubs.advance(K.MILEAGE_TICK_MS * 2)
    Stubs.vehicles[car].x = Stubs.vehicles[car].x + 1000.0
    Stubs.advance(K.MILEAGE_TICK_MS)
    f.teleport = (ns4.Mileage.read('ABC 123') or -1) == 0
    Stubs.advance(K.PLATE_SETTLE_MS) -- past the time a garage may still set the plate of a new vehicle
    Stubs.vehicles[car].plate = 'OTHER1'
    Stubs.owned['OTHER1'], Stubs.ownedModels['OTHER1'] = 'char:1', SULTAN
    roll(car, 30.0, 5)
    f.plate = (ns4.Mileage.read('ABC 123') or -1) == 0 and DB.rows['OTHER1'] == nil
    Stubs.vehicles[car].plate = 'ABC 123'
    drive(1, nil)
    Stubs.players[2].vehicle = car
    roll(car, 30.0, 5)
    f.passenger = (ns4.Mileage.read('ABC 123') or -1) == 0
    Stubs.players[2].vehicle = nil
    drive(1, street)
    Stubs.advance(K.MILEAGE_TICK_MS)
    roll(street, 30.0, 5)
    f.street = DB.rows['STREET'] == nil
    drive(1, nil)
    -- seen under an owned plate, plate rewritten 5 s later to another owned sultan: kept, nothing counted
    Stubs.owned['SET1'], Stubs.ownedModels['SET1'] = 'char:1', SULTAN
    Stubs.owned['SET2'], Stubs.ownedModels['SET2'] = 'char:2', SULTAN
    local settle = Stubs.vehicle(30, { plate = 'SET1', model = joaat('sultan') })
    drive(1, settle)
    Stubs.advance(K.MILEAGE_TICK_MS)
    roll(settle, 30.0, 1)
    Stubs.vehicles[settle].plate = 'SET2'
    roll(settle, 30.0, 5)
    f.settle = (ns4.Mileage.read('SET1') or -1) <= 31 and DB.rows['SET2'] == nil
    drive(1, nil)
    -- created by the framework for its owner (proven), plate rewritten before anyone drove: nothing counted
    Stubs.owned['PRV1'], Stubs.ownedModels['PRV1'] = 'char:1', SULTAN
    Stubs.owned['PRV2'], Stubs.ownedModels['PRV2'] = 'char:2', SULTAN
    local proven = Stubs.vehicle(31, { plate = 'PRV1', model = joaat('sultan') })
    ns4.ProvenVehicles.prove(proven, 'PRV1')
    Stubs.vehicles[proven].plate = 'PRV2'
    drive(1, proven)
    Stubs.advance(K.MILEAGE_TICK_MS)
    roll(proven, 30.0, 5)
    f.proven = DB.rows['PRV2'] == nil and DB.rows['PRV1'] == nil
    drive(1, nil)
    -- ProveVehicle (other garages): only a plate owned with the model of the entity
    local garage = Stubs.vehicle(32, { plate = 'GAR1', model = joaat('elegy') })
    Stubs.owned['GAR1'], Stubs.ownedModels['GAR1'] = 'char:1', SULTAN -- GAR1 is a sultan, the entity an elegy
    local okBad = inThread(function()
        return Stubs.exported.ProveVehicle(garage, 'GAR1')
    end)
    Stubs.ownedModels['GAR1'] = ELEGY
    local okGood = inThread(function()
        return Stubs.exported.ProveVehicle(garage, 'GAR1')
    end)
    local invoker = Stubs.invoker
    Stubs.invoker = nil
    local okNoRes = inThread(function()
        return Stubs.exported.ProveVehicle(garage, 'GAR1')
    end)
    Stubs.invoker = invoker
    local okMismatch = inThread(function()
        return Stubs.exported.ProveVehicle(garage, 'OTHER')
    end)
    f.prove = okBad == false
        and okGood == true
        and okNoRes == false
        and okMismatch == false
        and ns4.ProvenVehicles.notedPlate(garage) == 'GAR1'
    local r1 = inThread(function()
        return ns4.MileagePanel.action({ source = 3 }, 'check', { plate = 'ABC 123', km = 5 })
    end)
    f.right = r1.ok == false and r1.error == 'no_right'
    inThread(function()
        return ns4.MileagePanel.action({ source = 2 }, 'check', { plate = 'ABC 123', km = 5 })
    end)
    local r2 = inThread(function()
        return ns4.MileagePanel.action({ source = 2 }, 'check', { plate = 'ABC 123', km = 5 })
    end)
    f.rate = r2.ok == false and r2.error == 'rate'
    Stubs.emit('onResourceStop', nil, 'disdev_vehicles')
    f.guard = purgeCase(150, 10, false, replace) == 160
    return f
end
local base = facts()
local all = true
for _, v in pairs(base) do
    all = all and v
end
check('mutants: base facts hold', all, json.encode(base))
local sources = {
    ['server/proven_vehicles.lua'] = Stubs.read('server/proven_vehicles.lua'),
    ['server/mileage.lua'] = Stubs.read('server/mileage.lua'),
    ['server/mileage_panel.lua'] = Stubs.read('server/mileage_panel.lua'),
}
local function mutant(name, path, from, to, fact)
    local src = sources[path]
    check('mutant pattern found: ' .. name, src:find(from, 1, true) ~= nil)
    local f = facts({ [path] = src:gsub(from:gsub('%p', '%%%0'), (to:gsub('%%', '%%%%')), 1) })
    check('mutant killed: ' .. name, f[fact] == false, json.encode(f))
end
mutant('no speed limit', 'server/mileage.lua', 'and dist / (dt / 1000) <= K.MILEAGE_MAX_SPEED', '', 'teleport')
mutant('any seat counts', 'server/mileage.lua', 'GetPedInVehicleSeat(vehicle, -1) == ped', 'true', 'passenger')
mutant(
    'no ownership check',
    'server/mileage.lua',
    'local owned = Fw.plateOwnedWithModel(key, model)',
    'local owned = true',
    'street'
)
mutant(
    'rewritten plate counted',
    'server/mileage.lua',
    'local ok = key ~= nil and current == key',
    'local ok = current ~= nil',
    'plate'
)
mutant(
    'no purge guard',
    'server/mileage.lua',
    'if #gone > K.MILEAGE_PURGE_GUARD and #gone > #old / 2 then',
    'if false then',
    'guard'
)
mutant(
    'settle window adopts any owned plate',
    'server/mileage.lua',
    'if not key and memo then',
    'if false then',
    'settle'
)
mutant(
    'proven plate ignored',
    'server/mileage.lua',
    'local key = plateKey(ProvenVehicles.notedPlate(vehicle))',
    'local key = nil',
    'proven'
)
mutant(
    'ProveVehicle without ownership check',
    'server/proven_vehicles.lua',
    'if not owned or not DoesEntityExist(handle) or plateOf(handle) ~= p then',
    'if false then',
    'prove'
)
mutant('no edit level', 'server/mileage_panel.lua', "not Fw.hasAccess(admin, 'edit')", 'false', 'right')
mutant(
    'no rate limit',
    'server/mileage_panel.lua',
    "not Rate.hit('admin:' .. admin, 'mileage', 1, 1000)",
    'false',
    'rate'
)

check('no text missing', #Stubs.missing == 0, table.concat(Stubs.missing, ','))
Stubs.finish()
