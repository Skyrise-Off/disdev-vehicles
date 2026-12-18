-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- ChangePlate / IsPlateRetired on the REAL server files: caller and input
-- checks, the change must be in the base already, the live vehicle follows without a « forged plate » line (keys,
-- trunk lock, mileage), keys of connected players at once and of the others at their first use or connection, a key
-- made after the change never follows, trunk storage moved all or nothing, mileage moved (mileage_rename), retries,
-- 90 days, mutants. The base is a small fake of oxmysql that understands the queries of the resource.
-- Run from the resource root: lua tests/lua/plate_change.lua [report]
local Stubs = dofile('tests/lua/stubs.lua')
local check = Stubs.check

-- unix time of the server (keys and moves are stamped with it): moved by hand
local clock = 1800000000
os.time = function()
    return clock
end

-- vehicles of this file are made by the server (garage) unless a test says otherwise (firstOwner = a player)
local makeVehicle = Stubs.vehicle
Stubs.vehicle = function(netId, v)
    v.firstOwner = v.firstOwner or -1
    return makeVehicle(netId, v)
end

local SULTAN = joaat('sultan') & 0xFFFFFFFF
local ELEGY = joaat('elegy') & 0xFFFFFFFF

---------------------------------------------------------------- fake base and stashes

local DB
local function freshBase()
    DB = { moves = {}, mileage = {}, failMoves = false }
end
freshBase()

local function answer(query, params)
    if query:find('CREATE TABLE', 1, true) or query:find('information_schema', 1, true) then
        return {}
    end
    if query:find('owned_vehicles', 1, true) then
        return {} -- disdev_core answered first
    end
    if query:find('`disdev_vehicle_plate_moves`', 1, true) then
        if query:find('^%s*DELETE') then
            return { affectedRows = 0 }
        end
        if query:find('^%s*SELECT') then
            local out = {}
            for key, m in pairs(DB.moves) do
                local plate, model = key:match('^(.*)|(%d+)$')
                out[#out + 1] = { o = plate, m = tonumber(model), n = m.to, a = m.at, p = m.pending and 1 or 0 }
            end
            return out
        end
        if DB.failMoves then
            return false
        end
        if query:find('^%s*UPDATE') then
            local m = DB.moves[params[1] .. '|' .. params[2]]
            if m then
                m.pending = false
            end
            return { affectedRows = m and 1 or 0 }
        end
        DB.moves[params[1] .. '|' .. params[2]] = { to = params[3], at = params[4], by = params[5], pending = true }
        return { affectedRows = 1 }
    end
    -- mileage
    if query:find('SELECT COUNT(*)', 1, true) then
        return { { n = 0 } }
    end
    if query:find('`updated_at` <', 1, true) then
        return {}
    end
    if query:find('SELECT `model`, `metres` FROM', 1, true) then
        local r = DB.mileage[params[1]]
        return r and { { model = r.model, metres = r.metres } } or {}
    end
    if query:find('DELETE FROM `disdev_vehicle_mileage` WHERE `plate` = ?', 1, true) then
        DB.mileage[params[1]] = nil
        return { affectedRows = 1 }
    end
    if query:find('SET `plate` = ?, `metres` = LEAST', 1, true) then
        local r = DB.mileage[params[3]]
        if not r then
            return { affectedRows = 0 }
        end
        DB.mileage[params[3]] = nil
        r.metres = r.metres + params[2]
        DB.mileage[params[1]] = r
        return { affectedRows = 1 }
    end
    if query:find('ON DUPLICATE KEY UPDATE `plate` = `plate`', 1, true) then
        DB.mileage[params[1]] = DB.mileage[params[1]] or { model = params[2], metres = 0 }
        return { affectedRows = 1 }
    end
    if query:find('LEAST(`metres` + VALUES', 1, true) then
        for i = 1, #params, 3 do
            local r = DB.mileage[params[i]] or { model = params[i + 1], metres = 0 }
            r.metres = r.metres + params[i + 2]
            DB.mileage[params[i]] = r
        end
        return { affectedRows = #params // 3 }
    end
    error('query not understood by the fake base: ' .. query)
end
Stubs.exports.oxmysql = {
    query = function(_, query, params, cb)
        local result = answer(query, params or {})
        if cb then
            cb(result)
        end
    end,
    scalar = function(_, _, _, cb)
        cb(nil)
    end,
}

-- stashes of ox_inventory: string ids hold items; players keep the harness behaviour
local stashItems = {} ---@type table<string, table<integer, table>>
local ox = Stubs.exports.ox_inventory
local addPlayer, removePlayer, metaPlayer = ox.AddItem, ox.RemoveItem, ox.SetMetadata
ox.AddItem = function(self, inv, item, count, metadata, slot)
    if type(inv) ~= 'string' then
        return addPlayer(self, inv, item, count, metadata)
    end
    local st = stashItems[inv] or {}
    stashItems[inv] = st
    if Stubs.stashAddFails and item == Stubs.stashAddFails then
        return false
    end
    if Stubs.stashAddRaises and item == Stubs.stashAddRaises then
        error('AddItem: bad metadata') -- an error of the export (never a false)
    end
    st[slot or (#st + 1)] = { name = item, count = count, metadata = metadata, slot = slot }
    return true
end
ox.RemoveItem = function(self, inv, item, count, metadata, slot)
    if type(inv) ~= 'string' then
        return removePlayer(self, inv, item, count, metadata, slot)
    end
    local st = stashItems[inv] or {}
    st[slot] = nil
    return true
end
ox.GetInventoryItems = function(_, inv)
    if Stubs.readRaisesAfterClear == inv and Stubs.clearedIds and Stubs.clearedIds[inv] then
        error('GetInventoryItems failed') -- the source was emptied, its read again fails
    end
    local out = {}
    for slot, it in pairs(stashItems[inv] or {}) do
        out[#out + 1] = { name = it.name, count = it.count, metadata = it.metadata, slot = slot }
    end
    return out
end
ox.ClearInventory = function(_, inv)
    if Stubs.clearRaises == inv then
        error('ClearInventory failed')
    end
    stashItems[inv] = nil
    Stubs.cleared[#Stubs.cleared + 1] = inv
    Stubs.clearedIds = Stubs.clearedIds or {}
    Stubs.clearedIds[inv] = true
end
ox.SetMetadata = function(self, src, slot, metadata)
    local v = (Stubs.inv[src] or {})[slot]
    if v then
        v.metadata = metadata
        return
    end
    return metaPlayer(self, src, slot, metadata)
end

---------------------------------------------------------------- world

local K, ns
---@param plate string
---@param src integer
---@return table? metadata
local function keyOf(src, plate)
    for _, v in pairs(Stubs.inv[src] or {}) do
        if v and v.name == 'vehicle_key' and v.metadata.plate == plate then
            return v.metadata
        end
    end
end

---@param replace table?
local function boot(replace)
    freshBase()
    stashItems = {}
    Stubs.players, Stubs.vehicles, Stubs.owned, Stubs.ownedModels, Stubs.inv = {}, {}, {}, {}, {}
    Stubs.kvp = { mileage_import_done = '1' }
    Stubs.coreSettings = {}
    Stubs.invoker = 'disdev_core'
    ns = Stubs.startServer(true, replace)
    K = ns.K
    Stubs.advance(500)
end

---A garage script writes the change in the base (owned_vehicles), then calls the export.
---@param old string
---@param new string
---@param model integer
local function writeBase(old, new, model)
    Stubs.owned[new], Stubs.ownedModels[new] = Stubs.owned[old], model
    Stubs.owned[old], Stubs.ownedModels[old] = nil, nil
end

---@param ... any
---@return any ...
local function export(name, ...)
    local args, out = table.pack(...), nil
    Stubs.invoker = 'disdev_mechanicworks'
    CreateThread(function()
        out = table.pack(Stubs.exported[name](table.unpack(args, 1, args.n)))
    end)
    Stubs.advance(250)
    Stubs.invoker = 'disdev_core'
    assert(out, 'export did not finish')
    return table.unpack(out, 1, out.n)
end

---------------------------------------------------------------- checks of the caller and of the inputs

boot()
check(
    'exports declared',
    type(Stubs.exported.ChangePlate) == 'function' and type(Stubs.exported.IsPlateRetired) == 'function'
)
Stubs.player(1, { identifier = 'char:1' })
Stubs.owned['OLD 1'], Stubs.ownedModels['OLD 1'] = 'char:1', SULTAN
local car = Stubs.vehicle(10, { plate = 'OLD 1', model = joaat('sultan') })

local ok, code
for _, bad in ipairs({ 'abc!', 'ÉTÉ', '   ', '', '123456789', 'AB\n12' }) do
    ok, code = export('ChangePlate', 'OLD 1', bad, car)
    check(('invalid new plate refused: [%s]'):format((bad:gsub('\n', '\\n'))), ok == false and code == 'invalid', code)
end
ok, code = export('ChangePlate', 'OLD 1', 'OLD 1', car)
check('same plate refused', ok == false and code == 'invalid', code)
ok, code = export('ChangePlate', 'OLD 1', 'NEW 1', 'car')
check('vehicle that is not a handle refused', ok == false and code == 'invalid', code)
Stubs.invoker = 'disdev_mechanicworks'
local outThread = table.pack(Stubs.exported.ChangePlate('OLD 1', 'NEW 1', car))
Stubs.invoker = 'disdev_core'
check('outside a thread: refused, no error', outThread[1] == false and outThread[2] == 'no_thread', outThread[2])
local nobody
Stubs.invoker = nil
CreateThread(function()
    nobody = table.pack(Stubs.exported.ChangePlate('OLD 1', 'NEW 1', car))
end)
Stubs.advance(250)
Stubs.invoker = 'disdev_core'
check('no calling resource: refused', nobody[1] == false and nobody[2] == 'invalid', nobody[2])
local stranger
Stubs.invoker = 'some_plate_shop'
CreateThread(function()
    stranger = table.pack(Stubs.exported.ChangePlate('OLD 1', 'NEW 1', car))
end)
Stubs.advance(250)
Stubs.invoker = 'disdev_core'
check(
    'a resource outside the list of /disdev: refused and journaled',
    stranger[1] == false and stranger[2] == 'not_allowed' and Stubs.audited('plate_change_refused') == 1,
    stranger[2]
)

ok, code = export('ChangePlate', 'OLD 1', 'NEW 1', car)
check('change not in the base yet (new plate owned by nobody): refused', ok == false and code == 'not_owned', code)
Stubs.owned['NEW 1'], Stubs.ownedModels['NEW 1'] = 'char:1', SULTAN
ok, code = export('ChangePlate', 'OLD 1', 'NEW 1', car)
check('old plate still a saved vehicle: refused (keys never hijacked)', ok == false and code == 'not_owned', code)
check(
    'a refused change records nothing',
    next(DB.moves) == nil and Stubs.exported.IsPlateRetired('OLD 1', SULTAN) == false
)
Stubs.owned['NEW 1'], Stubs.ownedModels['NEW 1'] = nil, nil

---------------------------------------------------------------- a full change

-- player 1 drives his car, a key in his inventory (made before), its trunk storage holds things, its counter runs
local keySlot = Stubs.giveKey(1, 'OLD 1', SULTAN)
Stubs.player(2, { identifier = 'char:2' })
local otherSlot = Stubs.giveKey(2, 'OLD 1', SULTAN) -- a second key given to a friend
Stubs.giveKey(2, 'OLD 1', ELEGY) -- a key of the same plate for another model: never follows
stashItems[K.STASH_PREFIX .. 'OLD 1'] = { [3] = { name = 'water', count = 2 }, [7] = { name = 'bread', count = 1 } }
DB.mileage['OLD 1'] = { model = SULTAN, metres = 42000 }
Stubs.players[1].vehicle, Stubs.vehicles[car].driver = car, 1
ns.ProvenVehicles.prove(car, 'OLD 1') -- came out of the garage of the framework
Stubs.advance(K.MILEAGE_TICK_MS * 2)
clock = clock + 60

writeBase('OLD 1', 'NEW 1', SULTAN)
Stubs.plateSyncMs = 3000 -- the owner client applies the new plate 3 s later
ok, code = export('ChangePlate', 'OLD 1', 'NEW 1', car)
check('ChangePlate: done', ok == true, code)
check('move recorded in the base', DB.moves['OLD 1|' .. SULTAN] and DB.moves['OLD 1|' .. SULTAN].to == 'NEW 1')
check('IsPlateRetired: old plate of this model', Stubs.exported.IsPlateRetired('old 1', SULTAN) == true)
check('IsPlateRetired: another model is free', Stubs.exported.IsPlateRetired('OLD 1', ELEGY) == false)
check('mileage moved under the new plate', DB.mileage['NEW 1'] and DB.mileage['OLD 1'] == nil)
check(
    'journal: mileage_rename and plate_changed',
    Stubs.audited('mileage_rename') == 1 and Stubs.audited('plate_changed') == 1
)
check(
    'trunk storage moved (same slots)',
    stashItems[K.STASH_PREFIX .. 'NEW 1']
        and stashItems[K.STASH_PREFIX .. 'NEW 1'][3].name == 'water'
        and stashItems[K.STASH_PREFIX .. 'NEW 1'][7].name == 'bread'
        and stashItems[K.STASH_PREFIX .. 'OLD 1'] == nil
)
check('keys of the connected players follow at once', keyOf(1, 'NEW 1') ~= nil and keyOf(2, 'NEW 1') ~= nil)
check('key of another model never follows', keyOf(2, 'OLD 1') and keyOf(2, 'OLD 1').model == ELEGY)
check(
    'the key keeps its slot',
    Stubs.inv[1][keySlot].metadata.plate == 'NEW 1' and Stubs.inv[2][otherSlot].metadata.plate == 'NEW 1'
)
-- the clients still show the old plate for 3 s: nothing is flagged, then the new plate counts
Stubs.vehicles[car].x = Stubs.vehicles[car].x + 40.0
Stubs.advance(K.MILEAGE_TICK_MS)
Stubs.advance(3000)
for _ = 1, 5 do
    Stubs.vehicles[car].x = Stubs.vehicles[car].x + 40.0
    Stubs.advance(K.MILEAGE_TICK_MS)
end
check('entity carries the new plate', Stubs.vehicles[car].plate == 'NEW 1')
check(
    'no « forged plate » line (mileage or keys)',
    Stubs.audited('mileage_plate_changed') == 0 and Stubs.audited('key_plate_changed') == 0
)
local km = ns.Mileage.read('NEW 1')
check('the counter goes on under the new plate', km and km > 42.1, km)
Stubs.now = Stubs.now + 11000
Stubs.vehicles[car].x = 0.0 -- back next to its driver (the ped of the harness does not move with it)
local answer = Stubs.call('keys:toggle', 1, 10, 'remote')
check('the followed key locks the vehicle', answer.ok == true and answer.locked == true, answer.error)
Stubs.plateSyncMs = 0

-- a player away during the change: his key follows when he connects
local offlineSlot = Stubs.giveKey(7, 'OLD 1', SULTAN)
Stubs.player(7, { identifier = 'char:7' })
Stubs.invoker = 'disdev_core'
Stubs.emit('disdev_core:playerLoaded', nil, 7)
Stubs.advance(250)
check('offline key follows at the connection', Stubs.inv[7][offlineSlot].metadata.plate == 'NEW 1')

-- a key kept in a stash, taken later: follows at its first use
local lateSlot = Stubs.giveKey(2, 'OLD 1', SULTAN)
Stubs.now = Stubs.now + 11000
Stubs.call('keys:toggle', 2, 10, 'remote')
check('key taken from a stash follows at its first use', Stubs.inv[2][lateSlot].metadata.plate == 'NEW 1')

-- the old plate given later to another sultan: its new key never follows the old change
clock = clock + 60
Stubs.owned['OLD 1'], Stubs.ownedModels['OLD 1'] = 'char:2', SULTAN
local newer = Stubs.vehicle(11, { plate = 'OLD 1', model = joaat('sultan') })
ns.ProvenVehicles.prove(newer, 'OLD 1')
CreateThread(function()
    ns.Keys.issue(2, newer, 'export')
end)
Stubs.advance(250)
local issuedSlot
for slot, v in pairs(Stubs.inv[2]) do
    if v and v.metadata.plate == 'OLD 1' and v.metadata.model == SULTAN and v.metadata.issued then
        issuedSlot = slot
    end
end
check('a key made after the change carries its time', issuedSlot ~= nil)
Stubs.now = Stubs.now + 11000
Stubs.call('keys:toggle', 2, 11, 'remote')
check('a key made after the change never follows it', issuedSlot and Stubs.inv[2][issuedSlot].metadata.plate == 'OLD 1')

-- retried by the caller: idempotent
ok, code = export('ChangePlate', 'OLD 1', 'NEW 1', car)
check(
    'a second call (retry) is refused only because the old plate is owned again',
    ok == false and code == 'not_owned',
    code
)

-- successive changes: an old key follows to the last plate
Stubs.owned['OLD 1'], Stubs.ownedModels['OLD 1'] = nil, nil
writeBase('NEW 1', 'NEW 2', SULTAN)
ok, code = export('ChangePlate', 'NEW 1', 'NEW 2', car)
check('second change: done', ok == true, code)
local chainSlot = Stubs.giveKey(3, 'OLD 1', SULTAN)
Stubs.player(3, { identifier = 'char:3' })
Stubs.emit('disdev_core:playerLoaded', nil, 3)
Stubs.advance(250)
check('a key of the first plate follows both changes', Stubs.inv[3][chainSlot].metadata.plate == 'NEW 2')

-- 90 days later the move is forgotten: a key never updated opens nothing (a double at the garage)
clock = clock + (K.PLATE_MOVE_DAYS + 1) * 86400
check('after 90 days: the old plate is free again', Stubs.exported.IsPlateRetired('OLD 1', SULTAN) == false)
local lostSlot = Stubs.giveKey(4, 'NEW 1', SULTAN)
Stubs.player(4, { identifier = 'char:4' })
Stubs.emit('disdev_core:playerLoaded', nil, 4)
Stubs.advance(250)
check('after 90 days: an old key no longer follows', Stubs.inv[4][lostSlot].metadata.plate == 'NEW 1')

---------------------------------------------------------------- storage moved all or nothing, base busy

boot()
Stubs.player(1, { identifier = 'char:1' })
Stubs.owned['A 1'], Stubs.ownedModels['A 1'] = 'char:1', SULTAN
local van = Stubs.vehicle(20, { plate = 'A 1', model = joaat('sultan') })
ns.ProvenVehicles.prove(van, 'A 1')
stashItems[K.STASH_PREFIX .. 'A 1'] = { [1] = { name = 'water', count = 1 }, [2] = { name = 'gold', count = 1 } }
Stubs.stashAddFails = 'gold'
writeBase('A 1', 'B 1', SULTAN)
ok = export('ChangePlate', 'A 1', 'B 1', van)
Stubs.stashAddFails = nil
check(
    'storage that cannot be moved: kept whole under the old plate',
    ok == true
        and stashItems[K.STASH_PREFIX .. 'A 1'][1]
        and stashItems[K.STASH_PREFIX .. 'A 1'][2]
        and next(stashItems[K.STASH_PREFIX .. 'B 1'] or {}) == nil
)
Stubs.owned['C 1'], Stubs.ownedModels['C 1'] = 'char:1', SULTAN
local third = Stubs.vehicle(21, { plate = 'C 1', model = joaat('sultan') })
ns.ProvenVehicles.prove(third, 'C 1')
DB.failMoves = true
writeBase('C 1', 'D 1', SULTAN)
ok, code = export('ChangePlate', 'C 1', 'D 1', third)
check('base cannot record the move: unknown (the caller tries again)', ok == false and code == 'unknown', code)
DB.failMoves = false
ok, code = export('ChangePlate', 'C 1', 'D 1', third)
check('tried again: done', ok == true, code)

-- no vehicle given: the only vehicle of this model carrying the plate is found; two copies = none trusted
Stubs.owned['E 1'], Stubs.ownedModels['E 1'] = 'char:1', SULTAN
local e1 = Stubs.vehicle(22, { plate = 'E 1', model = joaat('sultan') })
ns.ProvenVehicles.prove(e1, 'E 1')
writeBase('E 1', 'F 1', SULTAN)
ok = export('ChangePlate', 'E 1', 'F 1')
check('vehicle found by its plate and model', ok == true and ns.ProvenVehicles.notedPlate(e1) == 'F 1')
Stubs.owned['G 1'], Stubs.ownedModels['G 1'] = 'char:1', SULTAN
local g1 = Stubs.vehicle(23, { plate = 'G 1', model = joaat('sultan') })
local g2 = Stubs.vehicle(24, { plate = 'G 1', model = joaat('sultan') })
ns.ProvenVehicles.prove(g1, 'G 1')
ns.ProvenVehicles.prove(g2, 'G 1')
DB.mileage['G 1'] = { model = SULTAN, metres = 10 } -- the link: the counter of the old plate, same model
writeBase('G 1', 'H 1', SULTAN)
ok = export('ChangePlate', 'G 1', 'H 1')
check(
    'two vehicles with the plate: none takes the new plate',
    ok == true and ns.ProvenVehicles.notedPlate(g1) == 'G 1' and ns.ProvenVehicles.notedPlate(g2) == 'G 1'
)
Stubs.owned['I 1'], Stubs.ownedModels['I 1'] = 'char:1', SULTAN
local i1 = Stubs.vehicle(25, { plate = 'I 1', model = joaat('elegy') })
writeBase('I 1', 'J 1', SULTAN)
ok, code = export('ChangePlate', 'I 1', 'J 1', i1)
check('a vehicle of another model given, nothing else links: refused', ok == false and code == 'not_linked', code)

---------------------------------------------------------------- audit 18/12: proof, link, storage, pending

---Units of every item in a stash (the total never changes in a move: no duplicate, nothing lost).
---@param id string
---@return integer
local function unitsIn(id)
    local n = 0
    for _, it in pairs(stashItems[id] or {}) do
        n = n + it.count
    end
    return n
end

-- M1: a copy of the old plate that was never proven gets nothing (the change in the base still follows)
boot()
Stubs.player(1, { identifier = 'char:1' })
Stubs.owned['VIC 1'], Stubs.ownedModels['VIC 1'] = 'char:1', SULTAN
DB.mileage['VIC 1'] = { model = SULTAN, metres = 1000 } -- the real car (in the garage) is linked by its counter
local copy = Stubs.vehicle(40, { plate = 'VIC 1', model = joaat('sultan'), firstOwner = 5 }) -- made by a cheater
local street = Stubs.vehicle(41, { plate = 'VIC 1', model = joaat('sultan'), x = 900.0 }) -- server-made, not proven
writeBase('VIC 1', 'VIC 2', SULTAN)
ok, code = export('ChangePlate', 'VIC 1', 'VIC 2')
Stubs.advance(100)
check('copies of the old plate: the change follows (linked by the counter)', ok == true, code)
check(
    'copies of the old plate: none is proven under the new plate, none gets it',
    ns.ProvenVehicles.plateOf(copy) == nil
        and ns.ProvenVehicles.plateOf(street) == nil
        and Stubs.vehicles[copy].plate == 'VIC 1'
        and Stubs.vehicles[street].plate == 'VIC 1'
)
Stubs.owned['VIC 3'], Stubs.ownedModels['VIC 3'] = 'char:1', SULTAN
Stubs.owned['VIC 2'], Stubs.ownedModels['VIC 2'] = nil, nil
ok, code = export('ChangePlate', 'VIC 2', 'VIC 3', copy) -- the copy given by a careless caller
Stubs.advance(100)
check(
    'a copy given by the caller: never proven nor renamed',
    ok == true and ns.ProvenVehicles.plateOf(copy) == nil and Stubs.vehicles[copy].plate == 'VIC 1',
    code
)

-- M2: the new plate must be the vehicle of the old one
boot()
Stubs.player(1, { identifier = 'char:1' })
Stubs.player(5, { identifier = 'char:5' })
Stubs.giveKey(5, 'ATK 1', SULTAN) -- kept by the cheater, his car sold since (its row is gone)
stashItems[K.STASH_PREFIX .. 'ATK 1'] = { [1] = { name = 'junk', count = 1 } }
stashItems[K.STASH_PREFIX .. 'VIC 1'] = {}
Stubs.owned['VIC 1'], Stubs.ownedModels['VIC 1'] = 'char:1', SULTAN
ok, code = export('ChangePlate', 'ATK 1', 'VIC 1')
check('old plate of someone else, nothing links it: refused not_linked', ok == false and code == 'not_linked', code)
check(
    'refused: nothing recorded, his key stays on the old plate, no storage merged',
    next(DB.moves) == nil and keyOf(5, 'VIC 1') == nil and unitsIn(K.STASH_PREFIX .. 'VIC 1') == 0
)
DB.mileage['ATK 1'] = { model = ELEGY, metres = 5 }
ok, code = export('ChangePlate', 'ATK 1', 'VIC 1')
check('counter of the old plate of another model: refused before any write', ok == false and code == 'not_linked', code)
DB.mileage['ATK 1'] = nil
-- link by the owner: the cache read the old plate just before the change (same owner as the new plate)
Stubs.owned['OWN 1'], Stubs.ownedModels['OWN 1'] = 'char:1', SULTAN
local seen
CreateThread(function()
    seen = ns.Fw.vehicleOwner('OWN 1')
end)
Stubs.advance(250)
writeBase('OWN 1', 'OWN 2', SULTAN)
ok, code = export('ChangePlate', 'OWN 1', 'OWN 2')
check('same owner read just before: linked', seen == 'char:1' and ok == true, code)
Stubs.owned['OTH 1'], Stubs.ownedModels['OTH 1'] = 'char:5', SULTAN
CreateThread(function()
    ns.Fw.vehicleOwner('OTH 1')
end)
Stubs.advance(250)
Stubs.owned['OTH 1'], Stubs.ownedModels['OTH 1'] = nil, nil
Stubs.owned['OTH 2'], Stubs.ownedModels['OTH 2'] = 'char:1', SULTAN
ok, code = export('ChangePlate', 'OTH 1', 'OTH 2')
check('another owner read just before: refused', ok == false and code == 'not_linked', code)
check('the caller is noted with the move', DB.moves['OWN 1|' .. SULTAN].by == 'disdev_mechanicworks')
ns.S.Keys.plateCallers = {}
ok, code = export('ChangePlate', 'OWN 2', 'OWN 3')
check('list of /disdev emptied: even the factory caller is refused', ok == false and code == 'not_allowed', code)
ns.S.Keys.plateCallers = { 'disdev_mechanicworks' }

-- M3: the storage moves all or nothing, never twice, never into a storage that holds things
boot()
Stubs.player(1, { identifier = 'char:1' })
local function linkedCar(netId, old, new)
    Stubs.owned[old], Stubs.ownedModels[old] = 'char:1', SULTAN
    local v = Stubs.vehicle(netId, { plate = old, model = joaat('sultan') })
    ns.ProvenVehicles.prove(v, old)
    writeBase(old, new, SULTAN)
    return v
end
local r1 = linkedCar(50, 'R 1', 'R 2')
stashItems[K.STASH_PREFIX .. 'R 1'] =
    { [1] = { name = 'water', count = 3 }, [2] = { name = 'gold', count = 1 }, [4] = { name = 'bread', count = 2 } }
Stubs.stashAddRaises = 'gold'
ok, code = export('ChangePlate', 'R 1', 'R 2', r1)
check(
    'AddItem raises on the 2nd item: change done, storage kept whole under the old plate, the copy undone',
    ok == true and unitsIn(K.STASH_PREFIX .. 'R 1') == 6 and unitsIn(K.STASH_PREFIX .. 'R 2') == 0,
    code
)
for _ = 1, 3 do
    ns.PlateChange.retryStash('R 2') -- the storage of the new plate opened three times
end
check(
    'retried at each opening: never a duplicate',
    unitsIn(K.STASH_PREFIX .. 'R 1') + unitsIn(K.STASH_PREFIX .. 'R 2') == 6
)
check('not moved: a line for the staff', Stubs.todos.plate_stash_not_moved ~= nil)
Stubs.stashAddRaises = nil
ns.PlateChange.retryStash('R 2')
check(
    'the next opening after the fix: moved, line gone from the memory',
    unitsIn(K.STASH_PREFIX .. 'R 2') == 6
        and unitsIn(K.STASH_PREFIX .. 'R 1') == 0
        and not ns.PlateChange.stashBlocked('R 1')
        and DB.moves['R 1|' .. SULTAN].pending == false
)
local r3 = linkedCar(51, 'R 3', 'R 4')
stashItems[K.STASH_PREFIX .. 'R 3'] = { [1] = { name = 'water', count = 1 } }
stashItems[K.STASH_PREFIX .. 'R 4'] = { [3] = { name = 'phone', count = 1 } } -- left by the previous car of R 4
ok = export('ChangePlate', 'R 3', 'R 4', r3)
check(
    'destination not empty: nothing moved, nothing of the destination removed',
    ok == true
        and unitsIn(K.STASH_PREFIX .. 'R 3') == 1
        and stashItems[K.STASH_PREFIX .. 'R 4'][3]
        and stashItems[K.STASH_PREFIX .. 'R 4'][3].name == 'phone'
        and unitsIn(K.STASH_PREFIX .. 'R 4') == 1
)
local r5 = linkedCar(52, 'R 5', 'R 6')
stashItems[K.STASH_PREFIX .. 'R 5'] = { [1] = { name = 'water', count = 2 } }
Stubs.clearRaises = K.STASH_PREFIX .. 'R 5'
ok = export('ChangePlate', 'R 5', 'R 6', r5)
Stubs.clearRaises = nil
check(
    'the source cannot be emptied: the copy is undone, never the same items twice',
    ok == true and unitsIn(K.STASH_PREFIX .. 'R 5') == 2 and unitsIn(K.STASH_PREFIX .. 'R 6') == 0
)

-- M4: a storage still to move survives a restart and is never given to another vehicle
boot()
Stubs.player(1, { identifier = 'char:1' })
Stubs.player(7, { x = 300.0, y = 0.0, z = 0.0, identifier = 'char7' })
Stubs.owned['P 1'], Stubs.ownedModels['P 1'] = 'char:1', SULTAN
local p1 = Stubs.vehicle(60, { plate = 'P 1', model = joaat('sultan'), x = 900.0 })
ns.ProvenVehicles.prove(p1, 'P 1')
stashItems[K.STASH_PREFIX .. 'P 1'] = { [1] = { name = 'gold', count = 5 } }
Stubs.stashAddFails = 'gold'
writeBase('P 1', 'P 2', SULTAN)
ok = export('ChangePlate', 'P 1', 'P 2', p1)
Stubs.stashAddFails = nil
check('storage not moved: waiting in the base', ok == true and DB.moves['P 1|' .. SULTAN].pending == true)
-- the server restarts (the base and the stashes stay)
Stubs.emit('onResourceStop', nil, 'disdev_vehicles')
Stubs.stashAddFails = 'gold'
ns = Stubs.startServer(true)
Stubs.advance(500)
Stubs.stashAddFails = nil
check('after a restart: still waiting', ns.PlateChange.stashBlocked('P 1') == true)
-- another player gets the old plate for another model and opens its trunk storage
Stubs.owned['P 1'], Stubs.ownedModels['P 1'] = 'char7', joaat('adder') & 0xFFFFFFFF
local other =
    Stubs.vehicle(61, { x = 300.5, y = 1.0, z = 0.0, lock = 1, model = joaat('adder'), plate = 'P 1', pop = 2 })
ns.ProvenVehicles.prove(other, 'P 1')
Stubs.now = Stubs.now + 60000
local opened, why = Stubs.call('trunk:stash', 7, 61)
local forced = Stubs.forced[#Stubs.forced]
check(
    'the old storage is never opened for another vehicle while it waits',
    opened == true and forced and forced.id ~= K.STASH_PREFIX .. 'P 1' and unitsIn(K.STASH_PREFIX .. 'P 1') == 5,
    why or (forced and forced.id)
)

---------------------------------------------------------------- mutants

---@param replace table?
---@return table facts
local function facts(replace)
    boot(replace)
    local f = {}
    Stubs.player(1, { identifier = 'char:1' })
    Stubs.owned['M 1'], Stubs.ownedModels['M 1'] = 'char:1', SULTAN
    Stubs.owned['M 2'], Stubs.ownedModels['M 2'] = 'char:2', SULTAN
    local v = Stubs.vehicle(30, { plate = 'M 1', model = joaat('sultan') })
    ns.ProvenVehicles.prove(v, 'M 1')
    Stubs.giveKey(1, 'M 1', SULTAN)
    local okA = export('ChangePlate', 'M 1', 'M 2', v) -- M 1 still owned: hijack attempt
    f.stillOwned = okA == false and keyOf(1, 'M 2') == nil
    Stubs.owned['Q!1'], Stubs.ownedModels['Q!1'] = 'char:1', SULTAN -- written by a buggy caller
    DB.mileage['Q 1'] = { model = SULTAN, metres = 0 } -- linked: only the format can refuse it
    local okB = export('ChangePlate', 'Q 1', 'Q!1')
    f.format = okB == false
    writeBase('M 1', 'M 3', SULTAN)
    clock = clock + 60
    Stubs.owned['M 1'], Stubs.ownedModels['M 1'] = 'char:9', SULTAN -- given again to another sultan meanwhile
    Stubs.owned['M 1'], Stubs.ownedModels['M 1'] = nil, nil
    export('ChangePlate', 'M 1', 'M 3', v)
    Stubs.owned['M 1'], Stubs.ownedModels['M 1'] = 'char:9', SULTAN
    clock = clock + 60
    local w = Stubs.vehicle(31, { plate = 'M 1', model = joaat('sultan') })
    Stubs.player(9, { identifier = 'char:9' })
    CreateThread(function()
        ns.Keys.issue(9, w, 'export')
    end)
    Stubs.advance(250)
    Stubs.now = Stubs.now + 11000
    Stubs.call('keys:toggle', 9, 31, 'remote')
    f.newer = keyOf(9, 'M 1') ~= nil and keyOf(9, 'M 3') == nil
    Stubs.emit('onResourceStop', nil, 'disdev_vehicles')
    return f
end
local base = facts()
local all = true
for _, value in pairs(base) do
    all = all and value
end
check('mutants: base facts hold', all, json.encode(base))
local sources = {
    ['server/plate_change.lua'] = Stubs.read('server/plate_change.lua'),
}
local function mutant(name, path, from, to, fact)
    local src = sources[path]
    check('mutant pattern found: ' .. name, src:find(from, 1, true) ~= nil)
    local f = facts({ [path] = src:gsub(from:gsub('%p', '%%%0'), (to:gsub('%%', '%%%%')), 1) })
    check('mutant killed: ' .. name, f[fact] == false, json.encode(f))
end
mutant('old plate still owned accepted', 'server/plate_change.lua', 'if stillOld then', 'if false then', 'stillOwned')
mutant(
    'any text accepted',
    'server/plate_change.lua',
    "if p == '' or #p > 8 or not p:match('^[A-Z0-9 ]+$') then",
    'if false then',
    'format'
)
mutant('newer keys follow', 'server/plate_change.lua', 'or (issued and issued > m.at)', '', 'newer')

---------------------------------------------------------------- mutants of the audit of 18/12 (one per rule)

local scenarios = {}
-- M1: an unproven copy never gets proven under the new plate
function scenarios.copy(replace)
    boot(replace)
    Stubs.owned['VIC 1'], Stubs.ownedModels['VIC 1'] = 'char:1', SULTAN
    DB.mileage['VIC 1'] = { model = SULTAN, metres = 1 }
    local c = Stubs.vehicle(40, { plate = 'VIC 1', model = joaat('sultan') }) -- server-made, never proven
    writeBase('VIC 1', 'VIC 2', SULTAN)
    export('ChangePlate', 'VIC 1', 'VIC 2')
    return ns.ProvenVehicles.plateOf(c) == nil and ns.ProvenVehicles.notedPlate(c) == nil
end
-- M1: a copy made by a client never gets the new plate, even proven under the old one (a careless ProveVehicle)
function scenarios.clientcopy(replace)
    boot(replace)
    Stubs.owned['VIC 1'], Stubs.ownedModels['VIC 1'] = 'char:1', SULTAN
    DB.mileage['VIC 1'] = { model = SULTAN, metres = 1 }
    local c = Stubs.vehicle(40, { plate = 'VIC 1', model = joaat('sultan'), firstOwner = 5 })
    ns.ProvenVehicles.prove(c, 'VIC 1')
    writeBase('VIC 1', 'VIC 2', SULTAN)
    export('ChangePlate', 'VIC 1', 'VIC 2')
    Stubs.advance(100)
    return Stubs.vehicles[c].plate == 'VIC 1' and ns.ProvenVehicles.notedPlate(c) == 'VIC 1'
end
-- M2: no link = refused; a caller outside the list = refused
function scenarios.link(replace)
    boot(replace)
    Stubs.owned['VIC 1'], Stubs.ownedModels['VIC 1'] = 'char:1', SULTAN
    local a = export('ChangePlate', 'ATK 1', 'VIC 1')
    return a == false and next(DB.moves) == nil
end
function scenarios.caller(replace)
    boot(replace)
    Stubs.owned['VIC 1'], Stubs.ownedModels['VIC 1'] = 'char:1', SULTAN
    DB.mileage['OLD 9'] = { model = SULTAN, metres = 1 }
    local out
    Stubs.invoker = 'some_plate_shop'
    CreateThread(function()
        out = table.pack(Stubs.exported.ChangePlate('OLD 9', 'VIC 1'))
    end)
    Stubs.advance(250)
    Stubs.invoker = 'disdev_core'
    return out[1] == false and next(DB.moves) == nil
end
-- M3: an error of AddItem / a destination that holds things never duplicates nor removes anything
function scenarios.raise(replace)
    boot(replace)
    Stubs.owned['R 1'], Stubs.ownedModels['R 1'] = 'char:1', SULTAN
    local v = Stubs.vehicle(50, { plate = 'R 1', model = joaat('sultan') })
    ns.ProvenVehicles.prove(v, 'R 1')
    writeBase('R 1', 'R 2', SULTAN)
    stashItems[K.STASH_PREFIX .. 'R 1'] = { [1] = { name = 'water', count = 3 }, [2] = { name = 'gold', count = 1 } }
    Stubs.stashAddRaises = 'gold'
    export('ChangePlate', 'R 1', 'R 2', v)
    ns.PlateChange.retryStash('R 2')
    Stubs.stashAddRaises = nil
    return unitsIn(K.STASH_PREFIX .. 'R 1') + unitsIn(K.STASH_PREFIX .. 'R 2') == 4
end
function scenarios.full(replace)
    boot(replace)
    Stubs.owned['R 3'], Stubs.ownedModels['R 3'] = 'char:1', SULTAN
    local v = Stubs.vehicle(51, { plate = 'R 3', model = joaat('sultan') })
    ns.ProvenVehicles.prove(v, 'R 3')
    writeBase('R 3', 'R 4', SULTAN)
    stashItems[K.STASH_PREFIX .. 'R 3'] = { [1] = { name = 'water', count = 1 } }
    stashItems[K.STASH_PREFIX .. 'R 4'] = { [3] = { name = 'phone', count = 1 } }
    export('ChangePlate', 'R 3', 'R 4', v)
    local dest = stashItems[K.STASH_PREFIX .. 'R 4'] or {}
    return dest[3] ~= nil and dest[3].name == 'phone' and unitsIn(K.STASH_PREFIX .. 'R 3') == 1
end
-- M4: waiting storage kept through a restart, never opened for another vehicle
function scenarios.pending(replace)
    boot(replace)
    Stubs.player(7, { x = 300.0, y = 0.0, z = 0.0, identifier = 'char7' })
    Stubs.owned['P 1'], Stubs.ownedModels['P 1'] = 'char:1', SULTAN
    local v = Stubs.vehicle(60, { plate = 'P 1', model = joaat('sultan'), x = 900.0 })
    ns.ProvenVehicles.prove(v, 'P 1')
    stashItems[K.STASH_PREFIX .. 'P 1'] = { [1] = { name = 'gold', count = 5 } }
    Stubs.stashAddFails = 'gold'
    writeBase('P 1', 'P 2', SULTAN)
    export('ChangePlate', 'P 1', 'P 2', v)
    Stubs.emit('onResourceStop', nil, 'disdev_vehicles')
    ns = Stubs.startServer(true, replace)
    Stubs.advance(500)
    Stubs.stashAddFails = nil
    Stubs.owned['P 1'], Stubs.ownedModels['P 1'] = 'char7', joaat('adder') & 0xFFFFFFFF
    local o =
        Stubs.vehicle(61, { x = 300.5, y = 1.0, z = 0.0, lock = 1, model = joaat('adder'), plate = 'P 1', pop = 2 })
    ns.ProvenVehicles.prove(o, 'P 1')
    Stubs.now = Stubs.now + 60000
    Stubs.call('trunk:stash', 7, 61)
    local f = Stubs.forced[#Stubs.forced]
    return f ~= nil and f.id ~= K.STASH_PREFIX .. 'P 1'
end
-- minor: a loop of changes never leads a key to a wrong plate
function scenarios.loop(replace)
    boot(replace)
    Stubs.player(3, { identifier = 'char:3' })
    local function change(old, new)
        Stubs.owned[old], Stubs.ownedModels[old] = 'char:1', SULTAN
        DB.mileage[old] = { model = SULTAN, metres = 1 }
        writeBase(old, new, SULTAN)
        clock = clock + 60
        return export('ChangePlate', old, new)
    end
    -- a round trip written again: A -> B, B -> A, then A -> B again (the row of A rewritten with a later date)
    change('L A', 'L B')
    change('L B', 'L A')
    change('L A', 'L B')
    local slot = Stubs.giveKey(3, 'L A', SULTAN) -- an old key (no date: made before every change)
    Stubs.emit('disdev_core:playerLoaded', nil, 3)
    Stubs.advance(250)
    local plate = Stubs.inv[3][slot].metadata.plate
    return plate == 'L B', plate -- the car is on L B now
end
-- minor: after 90 days an old key opens nothing, even on a car of the same model that took its plate
function scenarios.void(replace)
    boot(replace)
    Stubs.player(4, { identifier = 'char:4', x = 0.0 })
    Stubs.owned['V 1'], Stubs.ownedModels['V 1'] = 'char:1', SULTAN
    DB.mileage['V 1'] = { model = SULTAN, metres = 1 }
    writeBase('V 1', 'V 2', SULTAN)
    export('ChangePlate', 'V 1', 'V 2')
    Stubs.giveKey(4, 'V 1', SULTAN) -- left in a house stash during the change, taken 91 days later
    clock = clock + (K.PLATE_MOVE_DAYS + 1) * 86400
    Stubs.owned['V 1'], Stubs.ownedModels['V 1'] = 'char:9', SULTAN -- given again to the same model
    local w = Stubs.vehicle(70, { plate = 'V 1', model = joaat('sultan'), x = 1.0 })
    ns.ProvenVehicles.prove(w, 'V 1')
    Stubs.now = Stubs.now + 11000
    local answer = Stubs.call('keys:toggle', 4, 70, 'remote')
    return answer.ok ~= true, answer.error
end

-- re-audit 1: while a move waits, the storage of the NEW plate is not opened as ours either
function scenarios.newside(replace)
    boot(replace)
    Stubs.player(7, { x = 300.0, y = 0.0, z = 0.0, identifier = 'char:1' })
    local ADDER = joaat('adder') & 0xFFFFFFFF
    Stubs.owned['N 1'], Stubs.ownedModels['N 1'] = 'char:1', ADDER
    local v =
        Stubs.vehicle(62, { x = 300.5, y = 1.0, z = 0.0, lock = 1, model = joaat('adder'), plate = 'N 1', pop = 2 })
    ns.ProvenVehicles.prove(v, 'N 1')
    stashItems[K.STASH_PREFIX .. 'N 1'] = { [1] = { name = 'gold', count = 5 } }
    Stubs.stashAddFails = 'gold'
    writeBase('N 1', 'N 2', ADDER)
    export('ChangePlate', 'N 1', 'N 2', v)
    Stubs.now = Stubs.now + 60000
    Stubs.call('trunk:stash', 7, 62) -- still failing: the new storage must not open
    Stubs.stashAddFails = nil
    local f = Stubs.forced[#Stubs.forced]
    return f ~= nil and f.id ~= K.STASH_PREFIX .. 'N 2', f and f.id
end
-- re-audit 2: source emptied but its read again fails: the copy is kept (stuck), never erased on both sides
function scenarios.reread(replace)
    boot(replace)
    Stubs.clearedIds = {}
    Stubs.owned['S 1'], Stubs.ownedModels['S 1'] = 'char:1', SULTAN
    local v = Stubs.vehicle(63, { plate = 'S 1', model = joaat('sultan') })
    ns.ProvenVehicles.prove(v, 'S 1')
    stashItems[K.STASH_PREFIX .. 'S 1'] = { [1] = { name = 'water', count = 4 } }
    Stubs.readRaisesAfterClear = K.STASH_PREFIX .. 'S 1'
    writeBase('S 1', 'S 2', SULTAN)
    export('ChangePlate', 'S 1', 'S 2', v)
    ns.PlateChange.retryStash('S 2')
    Stubs.readRaisesAfterClear = nil
    local total = unitsIn(K.STASH_PREFIX .. 'S 1') + unitsIn(K.STASH_PREFIX .. 'S 2')
    return total == 4, total
end
-- re-audit 3: a call again long after the change is not a retry: the link is proven again
function scenarios.lateretry(replace)
    boot(replace)
    Stubs.owned['T 1'], Stubs.ownedModels['T 1'] = 'char:1', SULTAN
    DB.mileage['T 1'] = { model = SULTAN, metres = 1 }
    writeBase('T 1', 'T 2', SULTAN)
    local first = export('ChangePlate', 'T 1', 'T 2') -- linked by the counter (moved to T 2 since)
    clock = clock + K.PLATE_RETRY_S + 60
    local again, code = export('ChangePlate', 'T 1', 'T 2')
    return first == true and again == false and code == 'not_linked', code
end

for name, run in pairs(scenarios) do
    local safe, detail = run()
    check('audit 18/12, base fact holds: ' .. name, safe == true, tostring(detail))
end
-- 18/12: an empty storage of ours (trunkx_<plate>, read by ox_inventory as a vehicle trunk when asked by its plain id)
-- moves without any alert
function scenarios.emptystash(replace)
    boot(replace)
    local moved, code = ns.Inv.moveStash(K.STASH_PREFIX .. 'E 1', K.STASH_PREFIX .. 'E 2', 'E 2', 10, 10000)
    return moved == true and code == nil
end
check('empty storage of ours moves without alert', scenarios.emptystash() == true)

local auditMutants = {
    { 'emptystash', 'bridge/server/inventory.lua', "GetInventory({ id = id, type = 'stash' })", 'GetInventory(id)' },
    { 'copy', 'server/plate_change.lua', 'return proven == old or (retry and proven == new)', 'return true' },
    { 'clientcopy', 'server/plate_change.lua', ' or TrunkActions.clientMade(entity) then', ' then' },
    {
        'link',
        'server/plate_change.lua',
        '    if retry then\n        return true -- this exact',
        '    if true then\n        return true -- this exact',
    },
    { 'caller', 'server/plate_change.lua', 'if not callerAllowed(by) then', 'if false then' },
    {
        'raise',
        'bridge/server/inventory.lua',
        'local fine, done = pcall(function()\n            return ox:AddItem(toId, item.name, item.count, item.metadata, item.slot)\n        end)',
        'local fine, done = true, ox:AddItem(toId, item.name, item.count, item.metadata, item.slot)',
    },
    { 'full', 'bridge/server/inventory.lua', 'if not dest or already ~= 0 then', 'if false then' },
    { 'pending', 'server/plate_change.lua', 'return pendingFrom[plate] ~= nil', 'return false' },
    { 'pending', 'server/plate_change.lua', 'if tonumber(r.p) == 1 or r.p == true then', 'if false then' },
    { 'loop', 'server/plate_change.lua', 'or m.at <= last then', 'then' },
    { 'void', 'server/plate_change.lua', 'return nil, true -- its vehicle left', 'break -- its vehicle left' },
    { 'newside', 'server/plate_change.lua', ' or stashLater[plate] ~= nil', '' },
    { 'reread', 'bridge/server/inventory.lua', 'if cleared and not checked then', 'if false then' },
    { 'lateretry', 'server/plate_change.lua', '\n            and os.time() - known.at <= K.PLATE_RETRY_S', '' },
}
for _, m in ipairs(auditMutants) do
    local name, path, from, to = m[1], m[2], m[3], m[4]
    local src = Stubs.read(path)
    local s, e = src:find(from, 1, true)
    local label = name .. ' / ' .. from:sub(1, 40):gsub('%s+', ' ')
    check('audit mutant pattern found: ' .. label, s ~= nil)
    if s then
        local safe = scenarios[name]({ [path] = src:sub(1, s - 1) .. to .. src:sub(e + 1) })
        check('audit mutant killed: ' .. label, safe ~= true)
    end
end

check('no text missing', #Stubs.missing == 0, table.concat(Stubs.missing, ','))
Stubs.finish()
