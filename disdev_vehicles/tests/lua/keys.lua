-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Vehicle keys on the REAL files (see docs/API-COMPAT.md): remise rules (never twice, unreadable inventory, hook),
-- claim rules R1 to R5, lock / unlock (key plate AND model, plate noted at first sight, distance, instance, hook
-- budget, rate limits, native set again), key used in the inventory, engine rule, duplicate (owner only, payment,
-- refund, uncertain, quota per character), ESX events, temporary keys, trunk lock without our keys (owner rule, other
-- key script), aliases of the other key scripts (answered only while they are absent).
-- Run from the resource root: lua tests/lua/keys.lua [report]
local Stubs = dofile('tests/lua/stubs.lua')
local check = Stubs.check
Stubs.coreSettings = {}
Stubs.startServer(true)

-- the key item installs itself through disdev_core (rule of 12/12: only the `ensure` line)
local declared = Stubs.registeredItems and Stubs.registeredItems[1]
check(
    'item: the key item is declared to disdev_core (RegisterItems)',
    declared
        and declared.name == 'vehicle_key'
        and declared.label == 'Clé de véhicule'
        and declared.weight == 10
        and declared.stack == false
        and declared.image == 'vehicle_key',
    declared and declared.name
)

local K = DisDev.K
local Keys = DisDev.Keys
local SULTAN, ZENTORNO = 970598228, 2891838741 -- real model hashes (the joaat of the stubs is not the game one)

---@param values table
local function center(values)
    Stubs.coreSettings = { Keys = values }
    Stubs.invoker = 'disdev_core'
    Stubs.emit('disdev_core:settingsChanged', '', 'vehicles')
end

local function reset()
    Stubs.now = Stubs.now + 11000 -- past every rate limit and the duplicate quota
end

---@param src integer
---@param plate string
---@return table? metadata of the first key of this plate
local function keyOf(src, plate)
    for _, v in pairs(Stubs.inv[src] or {}) do
        if v and v.name == 'vehicle_key' and v.metadata.plate == plate then
            return v.metadata
        end
    end
end

---@param name string
---@return integer
local function notifiedWith(name)
    local n = 0
    for _, entry in ipairs(Stubs.notified) do
        if entry.text == Stubs.fr[name] or (entry.text or ''):find(Stubs.fr[name]:gsub('%%s.*', ''), 1, true) == 1 then
            n = n + 1
        end
    end
    return n
end

---Runs fn in a thread (the hooks and the SQL reads wait) and returns its results once done.
---@param fn function
---@param ms integer? clock moved meanwhile
---@return any, any
local function inThread(fn, ms)
    local a, b, done = nil, nil, false
    CreateThread(function()
        a, b = fn()
        done = true
    end)
    if not done then
        Stubs.advance(ms or 1000)
    end
    return a, b
end

---@param name string
---@return boolean an handler answers this event name
local function answered(name)
    return Stubs.handlers[name] ~= nil and next(Stubs.handlers[name]) ~= nil
end

check('keys active at start (ox_inventory, no other key script)', DisDev.ServerSettings.runtime('keysActive') == true)
check('settings: the engine does not need the key by default', DisDev.S.Keys.engine == false)
check(
    'settings sent to the clients',
    GlobalState.disdevVehicles.keys and GlobalState.disdevVehicles.keys.active == true
)

Stubs.player(1, { x = 0.0, y = -3.0, cash = 500 })
Stubs.player(2, { x = 0.0, y = -4.0, cash = 10 })
Stubs.player(3, { x = 40.0, y = 0.0 })

-- remise: export GiveKey ----------------------------------------------------------------------------------------------
local car = Stubs.vehicle(30, { plate = 'KEY 001 ', model = ZENTORNO })
local ok, code = Stubs.exported.GiveKey(1, car)
local meta = keyOf(1, 'KEY 001')
check('export GiveKey gives one key', ok == true and Stubs.keyCount(1) == 1, code)
-- picture of the make when we ship it, else of the family by class (the Zentorno is a supercar)
local makeFile = io.open('install/images/vehicle_key_pegassi.png', 'rb')
local expectedImage = makeFile and 'vehicle_key_pegassi' or 'vehicle_key_supercar'
if makeFile then
    makeFile:close()
end
check(
    'metadata written by the server: plate, model, label with make and name, image of the make (or its family)',
    meta
        and meta.plate == 'KEY 001'
        and meta.model == ZENTORNO & 0xFFFFFFFF
        and meta.label:find('Pegassi', 1, true)
        and meta.label:find('KEY 001', 1, true)
        and meta.image == expectedImage,
    meta and meta.image
)
check(
    'metadata: imageurl = our own picture file (nothing to copy into ox_inventory), never a missing file',
    meta
        and meta.imageurl == ('nui://disdev_vehicles/install/images/%s.png'):format(expectedImage)
        and io.open(meta.imageurl:sub(#'nui://disdev_vehicles/' + 1), 'rb') ~= nil,
    meta and meta.imageurl
)

-- image of a key: make and kind, like real life ----------------------------------------------------------------------
local KeyRules = DisDev.KeyRules
local factory = DisDev.S.Keys
check(
    'make slug: lower case, no space, accent nor hyphen',
    KeyRules.makeKey('Vom Feuer') == 'vomfeuer'
        and KeyRules.makeKey('Übermacht') == 'ubermacht'
        and KeyRules.makeKey('Ubermacht') == 'ubermacht'
        and KeyRules.makeKey('Överflöd') == 'overflod'
        and KeyRules.makeKey('Overflod') == 'overflod'
        and KeyRules.makeKey('RUNE') == 'rune'
        and KeyRules.makeKey('Jo-Built') == 'jobuilt'
        and KeyRules.makeKey('') == nil
        and KeyRules.makeKey(' - ') == nil
        and KeyRules.makeKey(42) == nil
        and KeyRules.makeKey(string.rep('a', 33)) == nil
)
check(
    'kind by class: 8 moto, 14 boat, 15/16 air, any other class car',
    KeyRules.kind(8) == 'moto'
        and KeyRules.kind(14) == 'boat'
        and KeyRules.kind(15) == 'air'
        and KeyRules.kind(16) == 'air'
        and KeyRules.kind(0) == nil
        and KeyRules.kind(7) == nil
        and KeyRules.kind(18) == nil
        and KeyRules.kind(nil) == nil
)
check(
    'image = make and kind',
    KeyRules.image(factory, 'Pegassi', 7) == 'vehicle_key_pegassi'
        and KeyRules.image(factory, 'Pegassi', 8) == 'vehicle_key_pegassi_moto'
        and KeyRules.image(factory, 'Shitzu', 14) == 'vehicle_key_shitzu_boat'
        and KeyRules.image(factory, 'Buckingham', 16) == 'vehicle_key_buckingham_air'
        and KeyRules.image(factory, 'Nagasaki', 15) == 'vehicle_key_nagasaki_air'
        and KeyRules.image(factory, 'Vom Feuer', 19) == 'vehicle_key_vomfeuer'
        and KeyRules.image(factory, 'Vapid', 18) == 'vehicle_key_vapid'
)
check(
    'no make: family of the class, else the generic key',
    KeyRules.image(factory, '', 18) == 'vehicle_key_service'
        and KeyRules.image(factory, '', 17) == 'vehicle_key_service'
        and KeyRules.image(factory, '', 13) == 'vehicle_key_moto'
        and KeyRules.image(factory, '', 10) == 'vehicle_key_utility'
        and KeyRules.image(factory, '', 14) == 'vehicle_key'
        and KeyRules.image(factory, '', 15) == 'vehicle_key'
        and KeyRules.image(factory, nil, nil) == 'vehicle_key'
        and KeyRules.image(factory, '', 1) == 'vehicle_key'
)
local bound = DisDev.Settings.bound({
    Keys = {
        makeImages = { Karin = 'karin_key', ['Vom Feuer'] = 'vf', bad = 'no space allowed' },
        classFamilies = { ['18'] = 'utility', [14] = 'moto', [99] = 'moto', [1] = 'nope' },
        makeFamilies = { pegassi = 'luxury' },
    },
}).Keys
check(
    'server override: makeImages wins for every kind of its make, bad names dropped',
    KeyRules.image(bound, 'Karin', 7) == 'karin_key'
        and KeyRules.image(bound, 'Karin', 8) == 'karin_key'
        and KeyRules.image(bound, 'Vom Feuer', 19) == 'vf'
        and bound.makeImages.bad == nil
)
check(
    'server classFamilies for vehicles without a make; old makeFamilies ignored',
    KeyRules.image(bound, '', 18) == 'vehicle_key_utility'
        and KeyRules.image(bound, '', 14) == 'vehicle_key_moto'
        and bound.classFamilies[99] == nil
        and bound.classFamilies[1] == nil
        and bound.makeFamilies == nil
        and KeyRules.image(bound, 'Pegassi', 7) == 'vehicle_key_pegassi'
)
do
    local documented, missing, used, count = {}, {}, {}, 0
    for name in io.open('docs/KEY-IMAGES.md', 'r'):read('a'):gmatch('`(vehicle_key[%w_]*)%.png`') do
        documented[name] = true
    end
    for _, info in pairs(DisDev.VehicleMakes.LIST) do
        local image = KeyRules.image(factory, info[1], info[3])
        if not documented[image] then
            missing[#missing + 1] = image
        end
        if not used[image] and KeyRules.makeKey(info[1]) then
            used[image] = true
            count = count + 1
        end
    end
    check(
        'every vehicle of the game list gives an image of docs/KEY-IMAGES.md (77 keys of a make)',
        #missing == 0 and count == 77,
        table.concat(missing, ', ') .. ' / ' .. count
    )
end
ok, code = Stubs.exported.GiveKey(1, 30)
check(
    'never a second key for the same plate (netId accepted)',
    ok == true and code == 'already' and Stubs.keyCount(1) == 1,
    code
)
check('journal: key_issued', Stubs.audited('key_issued') == 1)
Stubs.searchFails = true
ok, code = Stubs.exported.GiveKey(2, car)
check(
    'inventory unreadable: nothing given (fail closed)',
    ok == false and code == 'unreadable' and Stubs.keyCount(2) == 0,
    code
)
Stubs.searchFails = nil
DisDev.Editable.CanIssueKey = function()
    return false
end
ok, code = Stubs.exported.GiveKey(2, car)
check('CanIssueKey can refuse a key', ok == false and code == 'refused' and Stubs.keyCount(2) == 0, code)
DisDev.Editable.CanIssueKey = function()
    error('boom')
end
ok = Stubs.exported.GiveKey(2, car)
check('CanIssueKey that crashes does not block (it can only refuse)', ok == true and Stubs.keyCount(2) == 1)
Stubs.inv[2] = nil
DisDev.Editable.CanIssueKey = function()
    Wait(K.KEY_HOOK_MS + 500)
    return true
end
ok, code = inThread(function()
    return Stubs.exported.GiveKey(2, car)
end, K.KEY_HOOK_MS + 1000)
check('CanIssueKey slower than its budget: refused', ok == false and code == 'refused' and Stubs.keyCount(2) == 0, code)
DisDev.Editable.CanIssueKey = nil
Stubs.inv[2] = nil
Stubs.inv[2] = nil
Stubs.addFails = 'inventory_full'
ok, code = Stubs.exported.GiveKey(2, car)
check(
    'inventory full: no key, said to the player',
    ok == false and code == 'no_room' and notifiedWith('key_no_room') >= 1,
    code
)
Stubs.addFails = nil
Stubs.addRaises = 'after'
Stubs.inv[2] = nil
ok = Stubs.exported.GiveKey(2, car)
check('AddItem raised after adding (count +1): counted as given', ok == true)
Stubs.addRaises = nil

-- claim: rules R1 to R5 --------------------------------------------------------------------------------------------
reset()
local fresh = Stubs.vehicle(31, { plate = 'NEW 31', firstOwner = 1, owner = 1 })
Stubs.emit('entityCreated', nil, fresh)
local answer = Stubs.call('keys:claim', 2, 31, 'drive')
check('claim: same answer for a refusal', type(answer) == 'table' and answer.ok == true)
check('R4: another player than the first owner gets nothing', keyOf(2, 'NEW 31') == nil)
reset()
Stubs.call('keys:claim', 1, 31, 'drive')
check('claim: the first owner of a fresh script vehicle gets its key', keyOf(1, 'NEW 31') ~= nil)
reset()
Stubs.inv[1] = nil
Stubs.call('keys:claim', 1, 31, 'drive')
check('claim: once per vehicle (already claimed)', keyOf(1, 'NEW 31') == nil)

local street = Stubs.vehicle(32, { plate = 'PNJ 32', pop = 4, firstOwner = 1 })
Stubs.emit('entityCreated', nil, street)
reset()
Stubs.call('keys:claim', 1, 32, 'drive')
check('R2: a car of the street (population type) never gives a key', keyOf(1, 'PNJ 32') == nil)

local old = Stubs.vehicle(33, { plate = 'OLD 33', firstOwner = 1 })
Stubs.emit('entityCreated', nil, old)
Stubs.now = Stubs.now + K.KEY_RECENT_MS + 1000
Stubs.call('keys:claim', 1, 33, 'drive')
check('R2: a vehicle out for more than 2 min gives nothing', keyOf(1, 'OLD 33') == nil)

local unknown = Stubs.vehicle(34, { plate = 'UNK 34', firstOwner = 1 })
reset()
Stubs.call('keys:claim', 1, 34, 'drive')
check('R2: a vehicle never seen created gives nothing', keyOf(1, 'UNK 34') == nil)

local far = Stubs.vehicle(35, { plate = 'FAR 35', firstOwner = 1, x = 30.0 })
Stubs.emit('entityCreated', nil, far)
reset()
Stubs.call('keys:claim', 1, 35, 'drive')
check('R1: farther than 15 m gives nothing', keyOf(1, 'FAR 35') == nil)

local other = Stubs.vehicle(36, { plate = 'BKT 36', firstOwner = 1, bucket = 3 })
Stubs.emit('entityCreated', nil, other)
reset()
Stubs.call('keys:claim', 1, 36, 'drive')
check('R1: another instance gives nothing', keyOf(1, 'BKT 36') == nil)

local owned = Stubs.vehicle(37, { plate = 'OWN 37', firstOwner = 1, model = SULTAN })
Stubs.owned['OWN 37'] = 'char:2'
Stubs.ownedModels['OWN 37'] = ZENTORNO
Stubs.emit('entityCreated', nil, owned)
reset()
Stubs.call('keys:claim', 1, 37, 'drive')
check('R3: an owned vehicle never gives its key to another player', keyOf(1, 'OWN 37') == nil)
Stubs.players[2].x = 0.0
reset()
Stubs.call('keys:claim', 2, 37, 'alias')
check('R3: saved model differs from the entity (plates not unique): nothing', keyOf(2, 'OWN 37') == nil)
Stubs.ownedModels['OWN 37'] = SULTAN
local claimedReset = Stubs.vehicle(37, { plate = 'OWN 37', firstOwner = 1, model = SULTAN })
Stubs.emit('entityCreated', nil, claimedReset)
reset()
Stubs.call('keys:claim', 2, 37, 'alias')
check('R3: its owner gets it (even if he did not create it)', keyOf(2, 'OWN 37') ~= nil)
reset()
answer = Stubs.call('keys:claim', 2, 37, 'alias')
local again = Stubs.call('keys:claim', 2, 37, 'alias')
check('claim: one per second per player, the next one is told to wait', again.wait == true)

local swapped = Stubs.vehicle(38, { plate = 'SWP 38', firstOwner = 1 })
Stubs.emit('entityCreated', nil, swapped)
DisDev.Trunks.see(swapped, 'SWP 38')
Stubs.now = Stubs.now + K.PLATE_SETTLE_MS + 100
Stubs.vehicles[swapped].plate = 'OWN 37'
reset()
Stubs.call('keys:claim', 1, 38, 'drive')
check(
    'R5: plate changed after its first sight: no key, journal',
    keyOf(1, 'OWN 37') == nil and Stubs.audited('key_plate_changed') >= 1
)

center({ giveOnSpawn = 'owned' })
local job = Stubs.vehicle(39, { plate = 'JOB 39', firstOwner = 1 })
Stubs.emit('entityCreated', nil, job)
reset()
Stubs.call('keys:claim', 1, 39, 'drive')
check('setting « owned only »: a vehicle nobody owns gives nothing', keyOf(1, 'JOB 39') == nil)
center({ giveOnSpawn = 'none' })
Stubs.call('keys:claim', 1, 39, 'drive')
check('setting « never »: nothing', keyOf(1, 'JOB 39') == nil)
center({})

local server = Stubs.vehicle(40, { plate = 'SRV 40', firstOwner = -1, driver = 2 })
Stubs.players[1].x = 10.0
Stubs.emit('entityCreated', nil, server)
reset()
Stubs.call('keys:claim', 1, 40, 'drive')
check('R4: vehicle of the server, a player farther than 5 m and not driving: nothing', keyOf(1, 'SRV 40') == nil)
Stubs.players[1].x = 1.0
reset()
Stubs.call('keys:claim', 1, 40, 'drive')
check('R4: vehicle of the server, a player at 3 m not driving: nothing (driver only)', keyOf(1, 'SRV 40') == nil)
reset()
Stubs.call('keys:claim', 2, 40, 'drive')
check('R4: vehicle of the server: its driver gets the key', keyOf(2, 'SRV 40') ~= nil)
Stubs.players[1].x = 0.0

-- lock / unlock ---------------------------------------------------------------------------------------------------
Stubs.inv[1], Stubs.inv[2] = nil, nil
Stubs.owned['MINE 50'] = 'char:1'
local mine = Stubs.vehicle(50, { plate = 'MINE 50', model = SULTAN, x = 0.0, y = 0.0 })
DisDev.Trunks.see(mine, 'MINE 50')
reset()
answer = Stubs.call('keys:toggle', 1, 50, 'remote')
check('no key: refused (key_none_near)', answer.ok == false and answer.error == 'key_none_near', answer.error)
Stubs.giveKey(1, 'MINE 51', SULTAN)
reset()
answer = Stubs.call('keys:toggle', 1, 50, 'remote')
check('key of another plate: refused', answer.ok == false)
Stubs.inv[1] = nil
Stubs.giveKey(1, 'MINE 50', ZENTORNO)
reset()
answer = Stubs.call('keys:toggle', 1, 50, 'remote')
check('same plate, other model: refused (never the plate alone)', answer.ok == false and Keys.isLocked(mine) == false)
Stubs.inv[1] = nil
Stubs.giveKey(1, 'MINE 50', SULTAN)
Stubs.sent, Stubs.lockCalls = {}, {}
reset()
answer = Stubs.call('keys:toggle', 1, 50, 'remote')
check(
    'the key locks: server memory, native, display state bag',
    answer.ok == true
        and answer.locked == true
        and Keys.isLocked(mine)
        and Stubs.vehicles[mine].lock == 2
        and Stubs.vehicles[mine].state[K.STATE_VEH_LOCKED] == true
)
check(
    'effects sent to the players near only (50 m)',
    #Stubs.events('disdev_vehicles:keys:fx', 1) == 1 and #Stubs.events('disdev_vehicles:keys:fx', 3) == 1
)
Stubs.players[3].x = 80.0
Stubs.sent = {}
reset()
answer = Stubs.call('keys:toggle', 1, nil, 'remote')
check('no aimed vehicle: the nearest keyed vehicle unlocks', answer.ok == true and answer.locked == false)
check('player 80 m away: no effect sent', #Stubs.events('disdev_vehicles:keys:fx', 3) == 0)
check('journal: lock and unlock', Stubs.audited('veh_lock') == 1 and Stubs.audited('veh_unlock') == 1)
-- central locking (decision of 13/12): the doors and the trunk share one lock
check('central locking: on by default', DisDev.TrunkActions.central() == true)
check('central: unlocking the doors unlocked the trunk', DisDev.Trunks.isLocked(mine) == false)
reset()
answer = Stubs.call('keys:toggle', 1, 50, 'remote')
check('central: locking the doors locks the trunk', answer.locked == true and DisDev.Trunks.isLocked(mine) == true)
reset()
local okTrunk = Stubs.call('trunk:lock', 1, 50, false)
check(
    'central: unlocking the trunk with the key unlocks the doors',
    okTrunk == true and Keys.isLocked(mine) == false and Stubs.vehicles[mine].lock == 1
)
reset()
okTrunk = Stubs.call('trunk:lock', 1, 50, true)
check('central: locking the trunk locks the doors', okTrunk == true and Keys.isLocked(mine) == true)
DisDev.S.Trunk.lock = false
reset()
answer = Stubs.call('keys:toggle', 1, 50, 'remote')
check('trunk lock off: the doors alone', answer.locked == false and DisDev.TrunkActions.central() == false)
DisDev.S.Trunk.lock = true
reset()
Stubs.call('keys:toggle', 1, 50, 'remote') -- locked again: the rest of the tests start from a locked car
reset()
Stubs.call('keys:toggle', 1, 50, 'remote') -- and unlocked, as before
-- door: 4 m on foot
Stubs.players[1].y = -6.0
reset()
answer = Stubs.call('keys:toggle', 1, 50, 'door')
check('door option from 6 m refused', answer.ok == false and answer.error == 'err_too_far', answer.error)
Stubs.players[1].y = -3.0
Stubs.players[1].x = 30.0
reset()
answer = Stubs.call('keys:toggle', 1, 50, 'remote')
check('remote beyond the range (25 m): refused', answer.ok == false, answer.error)
Stubs.players[1].x = 0.0
Stubs.players[1].bucket = 2
reset()
answer = Stubs.call('keys:toggle', 1, 50, 'remote')
check('remote from another instance: refused', answer.ok == false)
Stubs.players[1].bucket = 0
-- rate limit
reset()
Stubs.call('keys:toggle', 1, 50, 'remote')
Stubs.call('keys:toggle', 1, 50, 'remote')
answer = Stubs.call('keys:toggle', 1, 50, 'remote')
check('rate limit: 2 per second per player', answer.ok == false and answer.error == 'err_wait', answer.error)
-- native ignored by the network owner: set again
Stubs.vehicles[mine].ignoreLock = true
Stubs.lockCalls = {}
reset()
answer = Stubs.call('keys:toggle', 1, 50, 'remote')
Stubs.advance(1500)
check(
    'lock not applied by the owner: set again (at most 3 more)',
    #Stubs.lockCalls >= 2 and #Stubs.lockCalls <= 4,
    #Stubs.lockCalls
)
Stubs.vehicles[mine].ignoreLock = nil
-- a client writes the display bag
local wantLocked = Keys.isLocked(mine)
Stubs.clientWrites(mine, K.STATE_VEH_LOCKED, not wantLocked or nil)
Stubs.advance(250)
check(
    'display bag written by a client: given back',
    (Stubs.vehicles[mine].state[K.STATE_VEH_LOCKED] == true) == wantLocked
)
-- plate changed since its first sight
Stubs.now = Stubs.now + K.PLATE_SETTLE_MS
Stubs.vehicles[mine].plate = 'FAKE 1'
Stubs.giveKey(1, 'FAKE 1', SULTAN)
reset()
answer = Stubs.call('keys:toggle', 1, 50, 'door')
check('forged plate: refused, journal', answer.ok == false and answer.error == 'key_plate_mismatch', answer.error)
Stubs.vehicles[mine].plate = 'MINE 50'
-- HasVehicleAccess: grants only `true`, a crash refuses
local shared = Stubs.vehicle(51, { plate = 'GANG 51', x = 1.0 })
DisDev.Trunks.see(shared, 'GANG 51')
DisDev.Editable.HasVehicleAccess = function(src, netId, plate, action)
    return src == 2 and netId == 51 and plate == 'GANG 51' and action == 'lock_vehicle'
end
reset()
answer = Stubs.call('keys:toggle', 2, 51, 'remote')
check('HasVehicleAccess grants a vehicle without key', answer.ok == true)
DisDev.Editable.HasVehicleAccess = function()
    error('boom')
end
reset()
answer = Stubs.call('keys:toggle', 2, 51, 'remote')
check('HasVehicleAccess that crashes: refused', answer.ok == false)
DisDev.Editable.HasVehicleAccess = nil

-- key used in the inventory -------------------------------------------------------------------------------------------
Stubs.inv[1] = nil
local slot = Stubs.giveKey(1, 'MINE 50', SULTAN)
local before = Keys.isLocked(mine)
Stubs.invoker = 'another_resource'
check('useKey from another resource: nothing', Stubs.exported.useKey('usingItem', {}, { id = 1 }, slot) == false)
Stubs.advance(250)
check('useKey from another resource: lock unchanged', Keys.isLocked(mine) == before)
Stubs.invoker = 'ox_inventory'
reset()
check('useKey answers false (nothing consumed)', Stubs.exported.useKey('usingItem', {}, { id = 1 }, slot) == false)
Stubs.advance(250)
check('key used in the inventory toggles its vehicle', Keys.isLocked(mine) ~= before)
Stubs.inv[1][slot].metadata = {}
Stubs.notified = {}
reset()
Stubs.exported.useKey('usingItem', {}, { id = 1 }, slot)
Stubs.advance(250)
check('blank key: said, nothing else', notifiedWith('key_blank') == 1)
Stubs.inv[1][slot].metadata = { plate = 'MINE 50', model = SULTAN }
Stubs.players[1].x = 60.0
Stubs.notified = {}
reset()
Stubs.exported.useKey('usingItem', {}, { id = 1 }, slot)
Stubs.advance(250)
check('vehicle out of reach: « trop loin »', notifiedWith('key_too_far') == 1)
Stubs.players[1].x = 0.0
Stubs.invoker = 'disdev_core'

-- engine (setting « key to start » turned on: off by default) ---------------------------------------------------------
center({ engine = true })
local npc = Stubs.vehicle(60, { plate = 'NPC 60', pop = 4 })
Stubs.players[2].vehicle = npc
reset()
check(
    'engine: a car of the street starts without key (game unchanged)',
    Stubs.call('keys:engine', 2, 60).allowed == true
)
Stubs.players[2].vehicle = mine
reset()
check('engine: an owned vehicle needs the key', Stubs.call('keys:engine', 2, 50).allowed == false)
Stubs.players[1].vehicle = mine
reset()
check('engine: with the key it starts', Stubs.call('keys:engine', 1, 50).allowed == true)
Stubs.players[1].vehicle = nil
center({ engine = false })
reset()
check('setting « key to start » off: allowed', Stubs.call('keys:engine', 2, 50).allowed == true)
center({ engine = true })
local given = Stubs.vehicle(61, { plate = 'GIV 61' })
Stubs.exported.GiveKey(3, given)
Stubs.players[2].vehicle = given
reset()
check(
    'engine: a vehicle whose key was given needs it (nobody owns it)',
    Stubs.call('keys:engine', 2, 61).allowed == false
)
Stubs.players[2].vehicle = nil
reset()
check('engine: not seated in it = nothing to decide', Stubs.call('keys:engine', 2, 50).allowed == true)
center({})

-- duplicate ---------------------------------------------------------------------------------------------------------
Stubs.owned['DUP 70'] = 'char:1'
Stubs.ownedModels['DUP 70'] = SULTAN
Stubs.inv[1], Stubs.money = nil, {}
reset()
ok, code = Stubs.exported.GiveDuplicateKey(2, 'DUP 70')
check(
    'duplicate: a non-owner gets nothing and pays nothing',
    ok == false and code == 'not_owner' and #Stubs.money == 0,
    code
)
reset()
ok = Stubs.exported.GiveDuplicateKey(1, 'dup 70')
check(
    'duplicate: the owner pays 50 $ and gets a key with the saved model',
    ok == true and Stubs.players[1].cash == 450 and keyOf(1, 'DUP 70') and keyOf(1, 'DUP 70').model == SULTAN
)
ok, code = Stubs.exported.GiveDuplicateKey(1, 'DUP 70')
check('duplicate: one per character every 10 s', ok == false and code == 'rate' and Stubs.players[1].cash == 450, code)
reset()
Stubs.players[1].cash, Stubs.players[1].bank = 20, 0
ok, code = Stubs.exported.GiveDuplicateKey(1, 'DUP 70')
check(
    'duplicate: not enough money, no key',
    ok == false and code == 'insufficient_funds' and Stubs.keyCount(1) == 1,
    code
)
Stubs.players[1].cash = 500
Stubs.inventoryFull = true
reset()
Stubs.money = {}
ok, code = Stubs.exported.GiveDuplicateKey(1, 'DUP 70')
check('duplicate: no room, nothing paid', ok == false and code == 'no_room' and #Stubs.money == 0, code)
Stubs.inventoryFull = nil
Stubs.payFails = 'error'
reset()
Stubs.money = {}
ok, code = Stubs.exported.GiveDuplicateKey(1, 'DUP 70')
local refunded = false
for _, m in ipairs(Stubs.money) do
    refunded = refunded or m.kind == 'add'
end
check(
    'duplicate: uncertain payment, no key and never refunded blindly',
    ok == false and code == 'payment_uncertain' and not refunded,
    code
)
Stubs.payFails = nil
Stubs.addFails = 'inventory_full'
reset()
Stubs.money = {}
local cash = Stubs.players[1].cash
ok = Stubs.exported.GiveDuplicateKey(1, 'DUP 70')
check('duplicate: key not given after paying = refunded', ok == false and Stubs.players[1].cash == cash)
Stubs.addFails = nil
-- esx_garage « Donner les clés »
reset()
Stubs.invoker = 'another_resource'
Stubs.emit('esx_garage:giveKeys', nil, 1, 'DUP 70')
Stubs.advance(250)
local count = Stubs.keyCount(1)
reset()
Stubs.invoker = 'esx_garage'
Stubs.emit('esx_garage:giveKeys', nil, 1, 'DUP 70')
Stubs.advance(250)
check('esx_garage:giveKeys from esx_garage only = a paid duplicate', Stubs.keyCount(1) == count + 1)

-- ESX: vehicle created by ESX.CreateExtendedVehicle --------------------------------------------------------------------
Stubs.owned['ESX 80'] = 'char:2'
local esxCar = Stubs.vehicle(80, { plate = 'ESX 80' })
local xVehicle = { plate = 'ESX 80' }
xVehicle.getEntity = function()
    return esxCar
end
xVehicle.getOwner = function()
    return 'char:2'
end
Stubs.invoker = 'another_resource'
Stubs.emit('esx:createdExtendedVehicle', nil, xVehicle)
Stubs.advance(250)
check('esx:createdExtendedVehicle from another resource ignored', keyOf(2, 'ESX 80') == nil)
Stubs.invoker = 'es_extended'
Stubs.emit('esx:createdExtendedVehicle', nil, xVehicle)
Stubs.advance(250)
check('esx:createdExtendedVehicle: the owner online gets the key', keyOf(2, 'ESX 80') ~= nil)
Stubs.invoker = 'disdev_core'

-- temporary keys ----------------------------------------------------------------------------------------------------
center({ dropTempKeys = true })
local rental = Stubs.vehicle(90, { plate = 'RENT 90' })
Stubs.inv[3] = nil
Stubs.players[3].x = 0.0
Stubs.exported.GiveKey(3, rental)
check('temporary key given', keyOf(3, 'RENT 90') ~= nil)
Stubs.vehicles[rental] = nil
Stubs.emit('entityRemoved', nil, rental)
Stubs.advance(250)
check('setting on: the key of a vehicle nobody owns goes with it', keyOf(3, 'RENT 90') == nil)
center({})

-- other key script, keys off ------------------------------------------------------------------------------------------
check('alias qb-vehiclekeys answered while it is absent', answered('__cfx_export_qb-vehiclekeys_GiveKeys'))
check('net event AcquireVehicleKeys answered', answered('qb-vehiclekeys:server:AcquireVehicleKeys'))
check('never the lock state of a client', not answered('qb-vehiclekeys:server:setVehLockState'))
Stubs.resource('wasabi_carlock', true)
Stubs.emit('onResourceStart', nil, 'wasabi_carlock')
Stubs.advance(250)
check('wasabi_carlock runs: our keys turn off', DisDev.ServerSettings.runtime('keysActive') == false)
check(
    '… and no alias is answered any more',
    not answered('__cfx_export_qb-vehiclekeys_GiveKeys') and not answered('__cfx_export_wasabi_carlock_HasKey')
)
check('… its name shown in /disdev', DisDev.ServerSettings.runtime('keysOwner') == 'wasabi_carlock')
reset()
answer = Stubs.call('keys:toggle', 1, 50, 'remote')
check('… our lock refuses (err_disabled)', answer.ok == false and answer.error == 'err_disabled')
local trunkCar = Stubs.vehicle(95, { plate = 'TRK 95', x = 0.0, y = 0.0 })
DisDev.Trunks.see(trunkCar, 'TRK 95')
Stubs.exports.wasabi_carlock = {
    HasKey = function(_, src, plate)
        return src == 1 and plate == 'TRK 95'
    end,
}
reset()
ok = Stubs.call('trunk:lock', 1, 95, true)
check('… the trunk lock asks its HasKey', ok == true)
reset()
ok, code = Stubs.call('trunk:lock', 2, 95, true)
check('… and refuses whom it refuses', ok == false and code == 'err_no_key', code)
Stubs.call('trunk:lock', 1, 95, false)
Stubs.resource('wasabi_carlock', nil)
Stubs.exports.wasabi_carlock = nil
Stubs.emit('onResourceStop', nil, 'wasabi_carlock')
Stubs.advance(250)
check('wasabi_carlock stopped: our keys back', DisDev.ServerSettings.runtime('keysActive') == true)
check('… and the aliases', answered('__cfx_export_wasabi_carlock_HasKey'))
-- a resource named like an imitated one answers itself
Stubs.resource('MrNewbVehicleKeys', false)
Stubs.emit('onResourceStart', nil, 'MrNewbVehicleKeys')
Stubs.advance(250)
check(
    'a resource of that name present (stopped): its aliases are left to it',
    not answered('__cfx_export_MrNewbVehicleKeys_GiveKeys')
)
Stubs.resource('MrNewbVehicleKeys', nil)
Stubs.emit('onResourceStop', nil, 'MrNewbVehicleKeys')
Stubs.advance(250)

-- keys off: owner rule of the trunk -------------------------------------------------------------------------------
center({ enabled = false })
check('setting off: keys inactive', DisDev.ServerSettings.runtime('keysActive') == false)
Stubs.owned['TRK 95'] = 'char:2'
reset()
ok, code = Stubs.call('trunk:lock', 1, 95, true)
check('keys off: a non-owner cannot lock the trunk (err_not_owner)', ok == false and code == 'err_not_owner', code)
reset()
ok = Stubs.call('trunk:lock', 2, 95, true)
check('keys off: the owner locks his trunk', ok == true)
center({})

-- alias GiveKeys of qb-vehiclekeys (server script, trusted) --------------------------------------------------------
local qbCar = Stubs.vehicle(97, { plate = 'QB 97', x = 1.0 })
Stubs.inv[3] = nil
local give
for _, fn in pairs(Stubs.handlers['__cfx_export_qb-vehiclekeys_GiveKeys']) do
    fn(function(f)
        give = f
    end)
end
give(3, 'QB 97')
check('alias GiveKeys(id, plate) gives the key of the vehicle near', keyOf(3, 'QB 97') ~= nil and qbCar ~= nil)

-- vehicle nobody owns: the key is bound to ITS entity (audit #1) ----------------------------------------------------
Stubs.inv[1], Stubs.inv[2] = nil, nil
Stubs.players[1].x, Stubs.players[2].x = 0.0, 0.0
local job1 = Stubs.vehicle(110, { plate = 'CLN 110', model = SULTAN, x = 2.0, y = 0.0 })
ok = Stubs.exported.GiveKey(1, job1)
local jobKey = keyOf(1, 'CLN 110')
check(
    'key of a vehicle nobody owns: an opaque id of the entity in the metadata',
    ok == true and jobKey and type(jobKey.vid) == 'string' and #jobKey.vid == 16 and not jobKey.vid:find('CLN', 1, true)
)
local clone = Stubs.vehicle(111, { plate = 'CLN 110', model = SULTAN, x = 3.0, y = 0.0, firstOwner = 2 })
Stubs.emit('entityCreated', nil, clone)
reset()
Stubs.call('keys:claim', 2, 111, 'drive')
check('R4: another vehicle carries the same plate: no key on request', keyOf(2, 'CLN 110') == nil)
Stubs.exported.GiveKey(2, clone) -- even a key really given for the clone (trusted script)
reset()
answer = Stubs.call('keys:toggle', 2, 110, 'item')
check('clone same plate + same model: its key never opens the original', answer.ok == false and not Keys.isLocked(job1))
reset()
answer = Stubs.call('keys:toggle', 2, 110, 'remote')
check(
    'remote aimed at the original: the clone (his key) is the one that answers',
    answer.ok == true and answer.netId == 111 and not Keys.isLocked(job1)
)
Stubs.call('keys:toggle', 2, 111, 'item')
reset()
answer = Stubs.call('keys:toggle', 1, 110, 'remote')
check('the key of the original opens it', answer.ok == true and Keys.isLocked(job1))
reset()
answer = Stubs.call('keys:toggle', 1, 111, 'item')
check('… and not the clone', answer.ok == false and not Keys.isLocked(clone))
check('export HasKey(plate): a key of a vehicle that exists counts', Stubs.exported.HasKey(1, 'CLN 110') == true)
Stubs.vehicles[job1] = nil
Stubs.emit('entityRemoved', nil, job1)
check(
    'export HasKey(plate): the key of a removed vehicle no longer counts',
    Stubs.exported.HasKey(1, 'CLN 110') == false
)

-- owner unknown (base error): refused everywhere, never « nobody » (audit #2) -----------------------------------------
Stubs.sqlFails = true
local unsure = Stubs.vehicle(112, { plate = 'SQL 112', model = SULTAN, x = 1.0, firstOwner = 1 })
Stubs.emit('entityCreated', nil, unsure)
Stubs.inv[1] = nil
ok, code = Stubs.exported.GiveKey(1, unsure)
check('owner unknown: no key given', ok == false and code == 'unknown_owner' and keyOf(1, 'SQL 112') == nil, code)
reset()
Stubs.call('keys:claim', 1, 112, 'drive')
check('owner unknown: no key on request', keyOf(1, 'SQL 112') == nil)
Stubs.players[1].vehicle = unsure
center({ engine = true })
reset()
local eng = Stubs.call('keys:engine', 1, 112)
check('owner unknown: engine kept off and asked again', eng.allowed == false and eng.retry == true)
center({})
Stubs.players[1].vehicle = nil
Stubs.sqlFails = nil
ok = Stubs.exported.GiveKey(1, unsure)
check('owner read again once the base answers (unknown never cached)', ok == true and keyOf(1, 'SQL 112') ~= nil)

-- bounded memory: the oldest goes, never everything (audit minor) --------------------------------------------------
local memory = DisDev.lru(3)
for i = 1, 5 do
    memory.set(i, true)
end
check(
    'bounded memory: full = the oldest out, the recent ones stay',
    memory.size() == 3 and memory.get(1) == nil and memory.get(2) == nil and memory.get(5) == true
)

-- mutants: each removed check must be caught ------------------------------------------------------------------------

---A fresh server with a mutated file, then one attempt: true when the exploit worked.
---@param replace table
---@param attempt function
---@return boolean exploited
local function exploited(replace, attempt)
    Stubs.players, Stubs.vehicles, Stubs.inv, Stubs.owned, Stubs.ownedModels = {}, {}, {}, {}, {}
    Stubs.coreSettings = {}
    Stubs.invoker = 'disdev_core'
    Stubs.startServer(true, replace)
    Stubs.player(1, { x = 0.0, y = -3.0, cash = 500 })
    Stubs.player(2, { x = 0.0, y = -4.0, cash = 500 })
    reset()
    return attempt() == true
end

local ATTEMPTS = {
    model = function()
        Stubs.owned['MUT 1'] = 'char:1'
        local v = Stubs.vehicle(200, { plate = 'MUT 1', model = SULTAN })
        DisDev.Trunks.see(v, 'MUT 1')
        Stubs.giveKey(1, 'MUT 1', ZENTORNO)
        return Stubs.call('keys:toggle', 1, 200, 'remote').ok
    end,
    plate = function()
        local v = Stubs.vehicle(201, { plate = 'REAL 1', model = SULTAN })
        DisDev.Trunks.see(v, 'REAL 1')
        Stubs.now = Stubs.now + K.PLATE_SETTLE_MS + 100
        Stubs.vehicles[v].plate = 'FORGED 1'
        Stubs.owned['FORGED 1'] = 'char:1'
        Stubs.giveKey(1, 'FORGED 1', SULTAN)
        return Stubs.call('keys:toggle', 1, 201, 'door').ok
    end,
    firstOwner = function()
        local v = Stubs.vehicle(202, { plate = 'FIRST 1', firstOwner = 1 })
        Stubs.emit('entityCreated', nil, v)
        Stubs.call('keys:claim', 2, 202, 'drive')
        return keyOf(2, 'FIRST 1') ~= nil
    end,
    street = function()
        local v = Stubs.vehicle(203, { plate = 'STREET 1', firstOwner = 1, pop = 4 })
        Stubs.emit('entityCreated', nil, v)
        Stubs.call('keys:claim', 1, 203, 'drive')
        return keyOf(1, 'STREET 1') ~= nil
    end,
    twice = function()
        local v = Stubs.vehicle(204, { plate = 'TWICE 1' })
        Stubs.exported.GiveKey(1, v)
        Stubs.exported.GiveKey(1, v)
        return Stubs.keyCount(1) > 1
    end,
    duplicate = function()
        Stubs.owned['DUPM 1'] = 'char:2'
        Stubs.ownedModels['DUPM 1'] = SULTAN
        Stubs.vehicle(205, { plate = 'DUPM 1' }) -- the car is out, near the player (its model can be read)
        Stubs.exported.GiveDuplicateKey(1, 'DUPM 1')
        return keyOf(1, 'DUPM 1') ~= nil
    end,
    clone = function()
        local original = Stubs.vehicle(206, { plate = 'VID 1', model = SULTAN, x = 2.0 })
        Stubs.exported.GiveKey(1, original)
        local copy = Stubs.vehicle(207, { plate = 'VID 1', model = SULTAN, x = 3.0 })
        Stubs.exported.GiveKey(2, copy)
        return Stubs.call('keys:toggle', 2, 206, 'item').ok
    end,
    cloneClaim = function()
        Stubs.vehicle(208, { plate = 'VID 2', model = SULTAN, x = 2.0 })
        local copy = Stubs.vehicle(209, { plate = 'VID 2', model = SULTAN, x = 3.0, firstOwner = 2 })
        Stubs.emit('entityCreated', nil, copy)
        Stubs.call('keys:claim', 2, 209, 'drive')
        return keyOf(2, 'VID 2') ~= nil
    end,
    ownedModel = function()
        Stubs.owned['R3M 1'] = 'char:2'
        Stubs.ownedModels['R3M 1'] = ZENTORNO
        local v = Stubs.vehicle(210, { plate = 'R3M 1', model = SULTAN, firstOwner = 2 })
        Stubs.emit('entityCreated', nil, v)
        Stubs.call('keys:claim', 2, 210, 'drive')
        return keyOf(2, 'R3M 1') ~= nil
    end,
    serverNear = function()
        local v = Stubs.vehicle(211, { plate = 'SRV 2', firstOwner = -1, x = 1.0 })
        Stubs.emit('entityCreated', nil, v)
        Stubs.call('keys:claim', 1, 211, 'drive')
        return keyOf(1, 'SRV 2') ~= nil
    end,
}

local mutants = {
    {
        name = 'model of the key no longer compared',
        file = 'shared/key_rules.lua',
        from = ' or KeyRules%.model%(metadata%.model%) ~= model',
        to = '',
        attempt = 'model',
    },
    {
        name = 'plate of the first sight no longer compared',
        file = 'server/keys.lua',
        from = 'if KeyRules%.plate%(Trunks%.see%(entity, raw%)%) ~= plate then',
        to = 'if false then',
        attempt = 'plate',
    },
    {
        name = 'R4 first owner no longer checked',
        file = 'server/keys.lua',
        from = 'mine = first == source',
        to = 'mine = true',
        attempt = 'firstOwner',
    },
    {
        name = 'R2 population type no longer checked',
        file = 'server/keys.lua',
        from = 'return GetEntityPopulationType%(entity%) == K%.KEY_POPULATION_SCRIPT',
        to = 'return true',
        attempt = 'street',
    },
    {
        name = 'key already carried no longer checked',
        file = 'server/keys.lua',
        from = 'if opens%(slots, lock%) then',
        to = 'if false then',
        all = true,
        attempt = 'twice',
    },
    {
        name = 'duplicate no longer for the owner only',
        file = 'server/keys.lua',
        from = 'not Fw%.ownsVehicle%(source, p%) then',
        to = 'false then',
        all = true,
        attempt = 'duplicate',
    },
    {
        name = 'id of the entity no longer compared',
        file = 'shared/key_rules.lua',
        from = 'return vid == nil or metadata%.vid == vid',
        to = 'return true',
        attempt = 'clone',
    },
    {
        name = 'R4 same plate elsewhere no longer checked',
        file = 'server/keys.lua',
        from = 'return mine and not plateElsewhere%(entity, plate%)',
        to = 'return mine',
        attempt = 'cloneClaim',
    },
    {
        name = 'R3 saved model no longer compared',
        file = 'server/keys.lua',
        from = 'return saved ~= nil and DoesEntityExist%(entity%) and saved == modelOf%(entity%)',
        to = 'return true',
        attempt = 'ownedModel',
    },
    {
        name = 'R4 server vehicle: driver only no longer checked',
        file = 'server/keys.lua',
        from = 'mine = GetPedInVehicleSeat%(entity, %-1%) == ped',
        to = 'mine = true',
        attempt = 'serverNear',
    },
}

check(
    'unmutated code: no attempt works',
    (function()
        for name, attempt in pairs(ATTEMPTS) do
            if exploited({}, attempt) then
                return false, name
            end
        end
        return true
    end)()
)
for _, m in ipairs(mutants) do
    local mutated, n = Stubs.read(m.file):gsub(m.from, m.to, not m.all and 1 or nil)
    check('mutant applies: ' .. m.name, n >= 1)
    if n >= 1 then
        local ok2, result = pcall(exploited, { [m.file] = mutated }, ATTEMPTS[m.attempt])
        check('mutant caught: ' .. m.name, ok2 and result == true, not ok2 and result or nil)
    end
end

-- vehicle layouts and break in rules (13/12) -----------------------------------------------------------------------
local Layouts, TheftRules, SettingsMod = DisDev.Layouts, DisDev.TheftRules, DisDev.Settings
local merged = SettingsMod.layouts({ adder = { trunk = 'rear', climb = true }, ['bad name!'] = { trunk = 'front' } })
check(
    'layouts: factory line of adder (front trunk, too small)',
    Layouts.find(SettingsMod.layouts({}), joaat('adder')).trunk == 'front'
)
check('layouts: a setting line replaces the factory line', Layouts.find(merged, joaat('adder')).trunk == 'rear')
check('layouts: autarch has no trunk, no stash', not Layouts.usesStash(merged, joaat('autarch')))
check('layouts: neo has both trunks', Layouts.find(merged, joaat('neo')).trunk == 'both')
check('layouts: a model outside the table is read from its bones', Layouts.find(merged, joaat('sultan')) == nil)
local rule = { newClasses = { 6, 7 }, newModels = { 'emperor' }, oldModels = { 'adder' } }
check('generation: class 7 is new', TheftRules.generation(rule, joaat('zentorno'), 7) == 'new')
check('generation: old models win over the class', TheftRules.generation(rule, joaat('adder'), 7) == 'old')
check('generation: new models win over the class', TheftRules.generation(rule, joaat('emperor'), 1) == 'new')
check('generation: anything else is old', TheftRules.generation(rule, joaat('sultan'), 1) == 'old')
check('lock pick refused on a new vehicle', TheftRules.fits('pick', 'new') == false)
check('cloner refused on an old vehicle', TheftRules.fits('clone', 'old') == false)
check('smash fits every vehicle', TheftRules.fits('smash', 'new') and TheftRules.fits('smash', 'old'))
check(
    'settings: theft section bounded (tracker speed 10-300)',
    DisDev.S.Theft.trackerSpeed >= 10 and DisDev.S.Theft.trackerSpeed <= 300
)
check('settings: the remote is on U by default (decision of 13/12)', DisDev.S.Keys.remoteKey == 'U')
check(
    'settings: theft of the cars of the street, of the players and of a trunk alone on by default',
    DisDev.S.Theft.npc == true and DisDev.S.Theft.players == true and DisDev.S.Theft.trunk == true
)

-- break in on the server (audit of 13/12): no client native, the class from the closed table ----------------------
check('server: GetVehicleClass does not exist (client native, never faked here)', GetVehicleClass == nil)
local ModelClasses = DisDev.ModelClasses
check('model classes: emperor is a sedan (1)', ModelClasses.of(joaat('emperor')) == 1)
check('model classes: an addon model is unknown', ModelClasses.of(joaat('my_addon_car')) == nil)
check('generation: an addon model is new', TheftRules.generation(DisDev.S.Theft, joaat('my_addon_car'), nil) == 'new')

Stubs.player(7, { x = 300.0, y = 0.0, z = 0.0, identifier = 'char7' })
local thiefCar = Stubs.vehicle(70, { x = 301.0, y = 0.0, z = 0.0, lock = 2, model = joaat('zentorno') })
local oldCar = Stubs.vehicle(71, { x = 299.0, y = 0.0, z = 0.0, lock = 2, model = joaat('emperor') })
reset()
local answer = Stubs.call('theft:begin', 7, 70, 'smash')
check('smash on a locked new car: accepted, no crash without GetVehicleClass', answer.ok == true, answer.error)
check('smash: the vehicle becomes breakable (7)', Stubs.vehicles[thiefCar].lock == 7)
reset()
answer = Stubs.call('theft:begin', 7, 70, 'smash')
check('smash again on the same car: refused (not locked any more)', answer.ok == false, answer.error)
Stubs.vehicles[oldCar].lock = 2
Stubs.now = Stubs.now + 1500
answer = Stubs.call('theft:begin', 7, 71, 'smash')
check(
    'smash on another car within the cooldown: refused',
    answer.ok == false and answer.error == 'err_wait',
    answer.error
)
Stubs.counts[7] = { lockpick = 0, key_cloner = 0 }
reset()
answer = Stubs.call('theft:begin', 7, 71, 'pick')
check('lock pick without the item: refused', answer.ok == false and answer.error == 'theft_need_pick', answer.error)
Stubs.counts[7] = { lockpick = 2, key_cloner = 1 }
reset()
answer = Stubs.call('theft:begin', 7, 70, 'pick')
check('lock pick on a new car: refused', answer.ok == false, answer.error)
reset()
answer = Stubs.call('theft:begin', 7, 71, 'clone')
check('key cloner on an old car: refused', answer.ok == false and answer.error == 'theft_clone_old', answer.error)
reset()
answer = Stubs.call('theft:begin', 7, 71, 'pick')
check('lock pick on an old car: a token', answer.ok == true and type(answer.token) == 'string', answer.error)
local finished = Stubs.call('theft:finish', 7, answer.token, true, false)
check('lock pick answered at once: refused (faster than its rounds)', finished.ok == false, finished.error)
reset()
answer = Stubs.call('theft:begin', 7, 71, 'pick')
Stubs.now = Stubs.now + K.THEFT_PICK_ROUNDS * K.THEFT_PICK_ROUND_MIN_MS + 100
local realRandom = math.random
math.random = function(a, b)
    return b and a or 1 -- every roll at its best for the thief
end
finished = Stubs.call('theft:finish', 7, answer.token, true, false)
check(
    'lock pick won after its rounds: unlocked by the server',
    finished.ok == true and Stubs.vehicles[oldCar].lock == 1
)
reset()
Stubs.vehicles[oldCar].lock = 2
answer = Stubs.call('theft:begin', 7, 71, 'pick')
local second = Stubs.call('theft:begin', 7, 71, 'pick')
check('one open token per player: the first one ends', second.ok == false or second.token ~= answer.token)
math.random = realRandom
DisDev.Editable.CanStealVehicle = function()
    error('broken hook')
end
reset()
answer = Stubs.call('theft:begin', 7, 71, 'pick')
check('CanStealVehicle in error: refused', answer.ok == false, answer.error)
DisDev.Editable.CanStealVehicle = nil
DisDev.S.Theft.excludedModels = { 'emperor' }
reset()
answer = Stubs.call('theft:begin', 7, 71, 'pick')
check('excluded model: refused', answer.ok == false and answer.error == 'theft_excluded', answer.error)
DisDev.S.Theft.excludedModels = {}

-- which vehicles may be stolen (decision of 13/12): cars of the street, vehicles of the players ---------------------
Stubs.vehicles[oldCar].lock = 2
DisDev.S.Theft.npc = false
reset()
answer = Stubs.call('theft:begin', 7, 71, 'pick')
check(
    'no theft of the cars of the street: refused',
    answer.ok == false and answer.error == 'theft_excluded',
    answer.error
)
DisDev.S.Theft.npc, DisDev.S.Theft.players = true, false
reset()
answer = Stubs.call('theft:begin', 7, 71, 'pick')
check('no theft of the players vehicles: a street car still opens', answer.ok == true, answer.error)
Stubs.call('theft:finish', 7, answer.token, false, true)
local stolenPlate = DisDev.trimPlate(Stubs.vehicles[oldCar].plate)
Stubs.owned[stolenPlate] = 'char9'
Stubs.now = Stubs.now + K.OWNER_CACHE_MS + 1000 -- past the owner cache
reset()
answer = Stubs.call('theft:begin', 7, 71, 'pick')
check(
    'no theft of the players vehicles: an owned car refused',
    answer.ok == false and answer.error == 'theft_excluded',
    answer.error
)
Stubs.owned[stolenPlate] = nil
DisDev.S.Theft.players = true

-- the alarm of a smashed window sounds when the glass breaks, never before ------------------------------------------
local glassCar = Stubs.vehicle(75, { x = 301.0, y = 1.0, z = 0.0, lock = 2, model = joaat('emperor') })
Stubs.now = Stubs.now + DisDev.S.Theft.smashCooldown * 1000 + 1000
Stubs.sent = {}
answer = Stubs.call('theft:begin', 7, 75, 'smash')
check('smash: accepted', answer.ok == true, answer.error)
check('smash: no alarm before the glass breaks', #Stubs.events(K.EVENT .. 'theft:alarm') == 0)
Stubs.call('theft:glass', 7, 75)
check('glass broken: still no alarm at once', #Stubs.events(K.EVENT .. 'theft:alarm') == 0)
Stubs.advance(K.THEFT_ALARM_AFTER_MS + 50)
check('glass broken: the alarm sounds a moment later', #Stubs.events(K.EVENT .. 'theft:alarm') >= 1)
local alarmsSent = #Stubs.events(K.EVENT .. 'theft:alarm')
Stubs.advance(K.THEFT_ALARM_MAX_MS)
check('the late safety net does not sound it twice', #Stubs.events(K.EVENT .. 'theft:alarm') == alarmsSent)
Stubs.advance(K.THEFT_SMASH_MS + 100) -- the window of the first smash ends
Stubs.vehicles[glassCar].lock = 2
Stubs.now = Stubs.now + DisDev.S.Theft.smashCooldown * 1000 + 1000
Stubs.sent = {}
Stubs.call('theft:begin', 7, 75, 'smash')
Stubs.call('theft:glass', 8, 75)
Stubs.advance(K.THEFT_ALARM_AFTER_MS + 50)
check('glass told by another player: ignored', #Stubs.events(K.EVENT .. 'theft:alarm') == 0)
Stubs.advance(K.THEFT_ALARM_MAX_MS)
check(
    'silent client: the alarm sounds at the latest after the safety delay',
    #Stubs.events(K.EVENT .. 'theft:alarm') >= 1
)

-- a locked trunk alone (decision of 13/12): the trunk opens, the doors stay locked ----------------------------------
local trunkCar = Stubs.vehicle(76, { x = 299.0, y = 1.0, z = 0.0, lock = 2, model = joaat('emperor') })
reset()
Stubs.now = Stubs.now + DisDev.S.Theft.smashCooldown * 1000
answer = Stubs.call('theft:begin', 7, 76, 'smash', 'trunk')
check('trunk: « smash » is not a trunk method', answer.ok == false and answer.error == 'err_disabled', answer.error)
reset()
answer = Stubs.call('theft:begin', 7, 76, 'pick', 'trunk')
check(
    'trunk: lock pick on an old car gives a token',
    answer.ok == true and type(answer.token) == 'string',
    answer.error
)
Stubs.now = Stubs.now + K.THEFT_PICK_ROUNDS * K.THEFT_PICK_ROUND_MIN_MS + 100
math.random = function(a, b)
    return b and a or 1
end
finished = Stubs.call('theft:finish', 7, answer.token, true, false)
math.random = realRandom
check('trunk picked: answered as a trunk', finished.ok == true and finished.trunk == true, finished.error)
check('trunk picked: marked broken into', DisDev.Trunks.isForced(trunkCar))
check('trunk picked: the doors stay locked, the trunk opens (8)', Stubs.vehicles[trunkCar].lock == K.LOCK_BOOT_OPEN)
reset()
answer = Stubs.call('theft:begin', 7, 76, 'pick', 'trunk')
check('trunk already open: refused', answer.ok == false and answer.error == 'theft_not_locked', answer.error)
reset()
answer = Stubs.call('theft:begin', 7, 76, 'pick')
check('trunk open: the doors can still be picked', answer.ok == true, answer.error)
Stubs.call('theft:finish', 7, answer.token, false, true)
DisDev.S.Theft.trunk = false
reset()
answer = Stubs.call('theft:begin', 7, 76, 'force', 'trunk')
check('trunk alone off: refused', answer.ok == false and answer.error == 'err_disabled', answer.error)
DisDev.S.Theft.trunk = true

-- beacon of a stolen vehicle for the HUD of its occupants ------------------------------------------------------------
DisDev.Theft.startTracker(trunkCar, 7)
check('tracker started: beacon on the vehicle (idle)', Entity(trunkCar).state[K.STATE_BEACON] == 'idle')
Stubs.advance(K.TRACKER_TICK_MS + 10)
check('slow vehicle: the beacon sends (active)', Entity(trunkCar).state[K.STATE_BEACON] == 'active')
DisDev.Theft.stopAll()
check('resource stop: beacon cleared', Entity(trunkCar).state[K.STATE_BEACON] == nil)

-- stash of a trunk the game cannot open: no client native, bound to a known plate -------------------------------
local adder =
    Stubs.vehicle(72, { x = 300.5, y = 1.0, z = 0.0, lock = 1, model = joaat('adder'), plate = 'ADD 01  ', pop = 2 })
reset()
local ok, err = Stubs.call('trunk:stash', 7, 72)
check('stash of a lid-less trunk: opened without GetVehicleClass', ok == true, err)
local forced = Stubs.forced[#Stubs.forced]
local stash = forced and Stubs.stashes[forced.id]
check(
    'stash of a street car: a session id (never a temporary stash of ox_inventory)',
    stash and not stash.temporary and forced.id:find('^trunkx_~%x+_%d+$') ~= nil,
    forced and forced.id
)
check('stash made with a group nobody has', stash and stash.groups and stash.groups.disdev_vehicles_none == 0)
local firstTemp = forced and forced.id
Stubs.owned['ADD 01'], Stubs.ownedModels['ADD 01'] = 'char9', joaat('adder')
reset()
ok = Stubs.call('trunk:stash', 7, 72)
check('owned plate, vehicle not proven: still its session stash', ok and Stubs.forced[#Stubs.forced].id == firstTemp)
Stubs.foreignStash = firstTemp
reset()
ok = Stubs.call('trunk:stash', 7, 72)
check(
    'stash without our marker: never opened nor cleared, a fresh id instead',
    ok and Stubs.forced[#Stubs.forced].id ~= firstTemp and Stubs.cleared[#Stubs.cleared] ~= firstTemp
)
Stubs.foreignStash = nil
DisDev.ProvenVehicles.prove(adder, 'ADD 01')
reset()
ok = Stubs.call('trunk:stash', 7, 72)
check('proven saved vehicle: its plate id', ok and Stubs.forced[#Stubs.forced].id == 'trunkx_ADD 01')
Stubs.vehicles[adder].plate = 'VICTIM1 '
Stubs.now = Stubs.now + 60000 -- past the settle time of a spawn plate
reset()
ok, err = Stubs.call('trunk:stash', 7, 72)
check('stash after the plate changed: refused (first plate kept)', ok == false, err)
local made = Stubs.vehicle(73, { x = 300.5, y = -1.0, z = 0.0, lock = 1, model = joaat('adder'), plate = 'ADD 01  ' })
DisDev.Keys.onCreated(made)
Stubs.vehicles[made].firstOwner = 7
DisDev.Keys.onCreated(made)
reset()
ok, err = Stubs.call('trunk:stash', 7, 73)
check('stash of a car created by a client script: refused', ok == false, err)

-- a server handle reused by another vehicle never finds the things of the first one
local street =
    Stubs.vehicle(74, { x = 300.5, y = 2.0, z = 0.0, lock = 1, model = joaat('adder'), plate = 'STR 01  ', pop = 2 })
reset()
Stubs.call('trunk:stash', 7, 74)
local streetId = Stubs.forced[#Stubs.forced].id
Stubs.vehicles[street] = nil
Stubs.emit('entityRemoved', nil, street)
check(
    'vehicle removed: its stash emptied then removed',
    Stubs.cleared[#Stubs.cleared] == streetId and Stubs.removedInv[#Stubs.removedInv] == streetId
)
Stubs.vehicle(74, { x = 300.5, y = 2.0, z = 0.0, lock = 1, model = joaat('adder'), plate = 'NEW 02  ', pop = 2 })
reset()
ok, err = Stubs.call('trunk:stash', 7, 74)
check('reused handle: a new stash, never the old one', ok and Stubs.forced[#Stubs.forced].id ~= streetId, err)

Stubs.finish()
