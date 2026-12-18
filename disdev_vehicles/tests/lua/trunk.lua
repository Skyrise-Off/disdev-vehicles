-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Trunk rules on the REAL files (ported from the trunk tests of the ox_target fork, audited 11/12/2026): every refusal
-- of « enter » (distance, instance, speed, cuffs, death, lock, one per trunk, delay), exit only unlocked and stopped,
-- lock only with the key of the vehicle (or a right of HasVehicleAccess in server/editable.lua), lid respects both locks, storage hooks (lock and closed
-- lid), forced exits, disconnection and return, vehicle removed, admin panel, settings of the Admin Center.
-- Run from the resource root: lua tests/lua/trunk.lua [report]
local Stubs = dofile('tests/lua/stubs.lua')
local check = Stubs.check
Stubs.coreSettings = {} -- the core answers at once (factory values)
Stubs.startServer(true)

---New values of the page /disdev › Véhicules for the trunk (keys of config/trunk.lua), then the event of the core.
---@param values table
local function center(values)
    Stubs.coreSettings = { Trunk = values }
    Stubs.emit('disdev_core:settingsChanged', '', 'vehicles')
end

local K = DisDev.K
local LOCK, INSIDE = K.STATE_LOCKED, K.STATE_INSIDE

---@param name string
---@return function? the hook of ox_inventory set under this name
local function hookOf(name)
    for _, h in ipairs(Stubs.hooks) do
        if h.name == name then
            return h.fn
        end
    end
end

local panel
for _, p in ipairs(Stubs.module.panels) do
    if p.id == 'inside' then
        panel = p
    end
end
Stubs.panel = panel
check('page « Véhicules » in the Admin Center', Stubs.module and Stubs.module.id == 'vehicles')
check('panel « Dans un coffre » registered', panel ~= nil)
check('settings published to the clients (enter allowed)', GlobalState.disdevVehicles.trunk.enter == true)
check(
    'storage hooks set on ox_inventory: opening and moving items',
    #Stubs.hooks == 2 and hookOf('openInventory') ~= nil and hookOf('swapItems') ~= nil
)
check('hooks filtered on trunk storages', Stubs.hooks[1].opts.inventoryFilter[1] == '^trunk')
center({ enter = false })
check('a value of the page reaches the clients', GlobalState.disdevVehicles.trunk.enter == false)
center({})
check('page back to the file values', GlobalState.disdevVehicles.trunk.enter == true)
Stubs.invoker = 'another_resource'
center({ enter = false })
check('settingsChanged from another resource than disdev_core ignored', GlobalState.disdevVehicles.trunk.enter == true)
local registered = Stubs.module
Stubs.module = nil
Stubs.emit('disdev_core:ready', '')
Stubs.advance(2000)
check('disdev_core:ready from another resource ignored (no new registration)', Stubs.module == nil)
Stubs.module = registered
Stubs.invoker = 'disdev_core'
center({})
-- a player at 2 m of a car, another one far
Stubs.player(1, { x = 0.0, y = -2.0 })
Stubs.player(2, { x = 0.0, y = -3.0 })
Stubs.player(3, { x = 30.0, y = 0.0 })
local car = Stubs.vehicle(10, { plate = 'ABC 123 ' })
Stubs.owned['ABC 123'] = 'char:2' -- player 2 owns it
Stubs.giveKey(2, 'ABC 123', joaat('sultan')) -- and carries its key (vehicle keys on, factory)

local function reset()
    Stubs.now = Stubs.now + 5000 -- past every rate limit and the delay after an exit
end

-- refusals of enter ------------------------------------------------------------------------------------------------
local ok, err = Stubs.call('trunk:enter', 3, 10)
check('enter at 30 m refused (err_too_far)', ok == false and err == 'err_too_far', err)
reset()
Stubs.players[1].bucket = 4
ok, err = Stubs.call('trunk:enter', 1, 10)
check('enter from another instance refused', ok == false and err == 'err_too_far', err)
Stubs.players[1].bucket = 0
reset()
Stubs.vehicles[car].speed = 5.0
ok, err = Stubs.call('trunk:enter', 1, 10)
check('enter a moving vehicle refused (err_moving)', ok == false and err == 'err_moving', err)
Stubs.vehicles[car].speed = 0.0
reset()
Stubs.players[1].cuffed = true
ok, err = Stubs.call('trunk:enter', 1, 10)
check('enter handcuffed refused (err_restrained)', ok == false and err == 'err_restrained', err)
Stubs.players[1].cuffed = nil
reset()
Stubs.players[1].dead = true
ok, err = Stubs.call('trunk:enter', 1, 10)
check('enter dead refused (err_state)', ok == false and err == 'err_state', err)
Stubs.players[1].dead = nil
reset()
Stubs.players[1].health = 0 -- death state unknown (nil): the health of the ped decides
ok, err = Stubs.call('trunk:enter', 1, 10)
check('enter at 0 health with unknown death state refused', ok == false and err == 'err_state', err)
Stubs.players[1].health = 200
reset()
Stubs.players[1].vehicle = car
ok, err = Stubs.call('trunk:enter', 1, 10)
check('enter from inside a vehicle refused (err_in_vehicle)', ok == false and err == 'err_in_vehicle', err)
Stubs.players[1].vehicle = 0
reset()
Stubs.vehicles[car].lock = 2
ok, err = Stubs.call('trunk:enter', 1, 10)
check('enter a locked vehicle with the lid closed refused', ok == false and err == 'err_vehicle_locked', err)
Stubs.vehicles[car].lock = 1
reset()
Stubs.players[1].attached = 7777
ok, err = Stubs.call('trunk:enter', 1, 10)
check('enter while attached to something (carried, escorted) refused', ok == false and err == 'err_restrained', err)
Stubs.players[1].attached = 0
reset()
local police = Stubs.vehicle(13, { model = joaat('police') })
ok, err = Stubs.call('trunk:enter', 1, 13)
check('vanilla emergency car refused by the server (class not allowed)', ok == false and err == 'err_no_trunk', err)
Stubs.vehicles[police] = nil
reset()
Stubs.vehicles[car].lock, Stubs.vehicles[car].door = 2, 1
ok, err = Stubs.call('trunk:enter', 1, 10)
check('locked car, lid opened by another script: no entry', ok == false and err == 'err_vehicle_locked', err)
Stubs.vehicles[car].lock, Stubs.vehicles[car].door = 1, 0
reset()
ok, err = Stubs.call('trunk:enter', 1, 999)
check('enter an unknown netId refused', ok == false and err == 'err_no_trunk', err)
reset()
local bike = Stubs.vehicle(11, { type = 'bike' })
ok, err = Stubs.call('trunk:enter', 1, 11)
check('enter a motorcycle refused (never automobile)', ok == false and err == 'err_no_trunk', err)
Stubs.vehicles[bike] = nil
reset()
ok, err = Stubs.call('trunk:enter', 1, 'x')
check('enter with a forged netId refused', ok == false and err == 'err_generic', err)
reset()

-- rate limit: two calls in the same second
Stubs.vehicles[car].speed = 5.0
Stubs.call('trunk:enter', 1, 10)
ok, err = Stubs.call('trunk:enter', 1, 10)
check('one request per second per player (err_wait)', ok == false and err == 'err_wait', err)
Stubs.vehicles[car].speed = 0.0
reset()

-- the hook of server/editable.lua can only refuse
DisDev.Editable.CanEnterTrunk = function()
    return false, 'not_a_key'
end
ok, err = Stubs.call('trunk:enter', 1, 10)
check('CanEnterTrunk refusal with an unknown key = err_generic', ok == false and err == 'err_generic', err)
DisDev.Editable.CanEnterTrunk = function()
    Stubs.players[1].x = 40.0 -- the hook waited: the player walked away meanwhile
    return true
end
reset()
ok, err = Stubs.call('trunk:enter', 1, 10)
check('every check read again after the hook (player 40 m away)', ok == false and err == 'err_too_far', err)
check('nothing reserved', DisDev.Trunks.occupant(10) == nil)
Stubs.players[1].x = 0.0
DisDev.Editable.CanEnterTrunk = function()
    error('boom')
end
reset()
ok, err = Stubs.call('trunk:enter', 1, 10)
check('a hook in error refuses (lesson of 13/12)', ok == false and err == 'err_generic', err)
DisDev.Editable.CanEnterTrunk = nil
reset()

-- accepted entry ---------------------------------------------------------------------------------------------------
Stubs.sent = {}
ok, err = Stubs.call('trunk:enter', 1, 10)
check('enter accepted (no hook)', ok == true and type(err) == 'table' and err.emergencyMs == 0, err)
check('state bag of the player = netId of the car', Stubs.players[1].state[INSIDE] == 10)
check(
    'exports IsInTrunk / GetTrunkOccupant',
    Stubs.exported.IsInTrunk(1) == true
        and Stubs.exported.IsInTrunk(2) == false
        and Stubs.exported.GetTrunkOccupant(10) == 1
)
check(
    'lid opened by an order to the network owner only',
    #Stubs.events('disdev_vehicles:trunk:setLid', 1) == 1
        and Stubs.events('disdev_vehicles:trunk:setLid', 1)[1].args[2] == true
)
check('journal: entry', Stubs.audited('tr_enter') == 1)
reset()
ok, err = Stubs.call('trunk:enter', 2, 10)
check('one person per trunk (err_full)', ok == false and err == 'err_full', err)
Stubs.players[1].attached = car
Stubs.sent = {}
Stubs.advance(K.ATTACH_CHECK_MS)
check(
    'attached after the entry: the lid closes by itself (factory autoClose)',
    #Stubs.events('disdev_vehicles:trunk:setLid') == 1
        and Stubs.events('disdev_vehicles:trunk:setLid')[1].args[2] == false
)
check('the watch runs only while somebody is inside', Stubs.liveThreads() >= 1)

-- lock -------------------------------------------------------------------------------------------------------------
reset()
ok, err = Stubs.call('trunk:lock', 3, 10, true)
check('lock from 30 m refused', ok == false and err == 'err_too_far', err)
Stubs.players[3].x, Stubs.players[3].y = 1.0, -2.0
reset()
ok, err = Stubs.call('trunk:lock', 3, 10, true)
check(
    'without the key: no lock (err_no_key), nothing changes',
    ok == false and err == 'err_no_key' and Stubs.vehicles[car].state[LOCK] ~= true,
    err
)
DisDev.Editable.HasVehicleAccess = function(src, netId, plate, action)
    return src == 3 and netId == 10 and plate == 'ABC 123' and action == 'lock_trunk'
end
reset()
ok = Stubs.call('trunk:lock', 3, 10, true)
check('a right given by HasVehicleAccess allows the lock', ok == true and Stubs.vehicles[car].state[LOCK] == true)
check('export IsTrunkLocked while locked', Stubs.exported.IsTrunkLocked(10) == true)
DisDev.Editable.HasVehicleAccess = nil
reset()
ok = Stubs.call('trunk:lock', 2, 10, false)
check('the key holder (owner) unlocks', ok == true and Stubs.vehicles[car].state[LOCK] == nil)
-- without sv_stateBagStrictMode the network owner can write the bag: the server memory decides, and writes it back
Stubs.clientWrites(car, LOCK, true)
check('a client writes « locked »: the server still sees it unlocked', DisDev.Trunks.isLocked(car) == false)
Stubs.advance(250)
check('a client writes « locked »: the bag is given back (cleared)', Stubs.vehicles[car].state[LOCK] == nil)
reset()
Stubs.sent = {}
ok = Stubs.call('trunk:lock', 2, 10, true)
check(
    'the owner locks; the lid is closed first',
    ok == true
        and Stubs.vehicles[car].state[LOCK] == true
        and Stubs.events('disdev_vehicles:trunk:setLid')[1].args[2] == false
)
check('journal: lock', Stubs.audited('tr_lock') >= 2)

-- the network owner changes the plate: never the key alone (lesson 04/12)
Stubs.now = Stubs.now + K.PLATE_SETTLE_MS
Stubs.owned['MINE 1'] = 'char:3'
Stubs.vehicles[car].plate = 'MINE 1'
reset()
ok, err = Stubs.call('trunk:lock', 3, 10, false)
check(
    'unlock after a plate change refused (plate kept at lock time), journal',
    ok == false
        and err == 'err_plate_changed'
        and Stubs.audited('tr_plate_changed') == 1
        and Stubs.vehicles[car].state[LOCK] == true,
    err
)
allowed = nil
local openHook = hookOf('openInventory')
check(
    'storage under the new plate of a locked vehicle refused',
    openHook({ source = 3, inventoryType = 'trunk', inventoryId = 'trunkMINE 1', netId = 10 }) == false
)
Stubs.vehicles[car].plate = 'ABC 123 '

-- exit while locked, storage hook --------------------------------------------------------------------------------
reset()
ok, err = Stubs.call('trunk:exit', 1, 10)
check('no exit while the trunk is locked', ok == false and err == 'err_locked', err)
Stubs.clientWrites(car, LOCK, false)
reset()
ok, err = Stubs.call('trunk:exit', 1, 10)
check('a client writes « unlocked »: still no exit (server memory)', ok == false and err == 'err_locked', err)
Stubs.advance(250)
check('a client writes « unlocked »: the bag is locked again', Stubs.vehicles[car].state[LOCK] == true)
local allowed =
    hookOf('openInventory')({ source = 2, inventoryType = 'trunk', inventoryId = 'trunkABC 123', netId = 10 })
check('storage of a locked trunk refused, owner included', allowed == false)
allowed = hookOf('openInventory')({ source = 2, inventoryType = 'trunk', inventoryId = 'trunkABC 123' })
check('storage refused also when ox_inventory gives no netId (plate)', allowed == false)
allowed = hookOf('openInventory')({ source = 2, inventoryType = 'glovebox', inventoryId = 'gloveABC 123', netId = 10 })
check('glovebox never touched', allowed == true)

-- same plate on another vehicle: ox_inventory serves trunk<plate> from any of them
local twin = Stubs.vehicle(20, { plate = 'ABC 123', x = 40.0 })
allowed = hookOf('openInventory')({ source = 3, inventoryType = 'trunk', inventoryId = 'trunkABC 123', netId = 20 })
check('two vehicles, same plate, one locked: storage refused from the other one', allowed == false)
allowed = hookOf('openInventory')({ source = 3, inventoryType = 'trunk', netId = 20 })
check('trunk storage without a readable plate refused (fail closed)', allowed == false)
local swap = hookOf('swapItems')
check(
    'item taken from a locked trunk storage refused',
    swap({ source = 2, fromInventory = 'trunkABC 123', toInventory = 2 }) == false
)
check(
    'item put into a locked trunk storage refused',
    swap({ source = 2, fromInventory = 2, toInventory = 'trunkABC 123' }) == false
)
check(
    'moves with an unlocked trunk storage untouched',
    swap({ source = 2, fromInventory = 2, toInventory = 'trunkXYZ' }) == true
)
Stubs.vehicles[twin] = nil
Stubs.emit('entityRemoved', nil, twin)
reset()
ok, err = Stubs.call('trunk:enter', 2, 10)
check('enter a locked trunk refused', ok == false and (err == 'err_locked' or err == 'err_full'), err)

-- unlock then exit -------------------------------------------------------------------------------------------------
reset()
Stubs.call('trunk:lock', 2, 10, false)
Stubs.vehicles[car].door = 1 -- lid open (storage only with the lid open, 12/12)
allowed = hookOf('openInventory')({ source = 2, inventoryType = 'trunk', inventoryId = 'trunkABC 123', netId = 10 })
Stubs.vehicles[car].door = 0
check('storage opens again once unlocked', allowed == true)
Stubs.vehicles[car].plate = 'MINE 1'
reset()
ok, err = Stubs.call('trunk:lock', 3, 10, true)
check('lock under a plate changed after the first sight refused', ok == false and err == 'err_plate_changed', err)
Stubs.vehicles[car].plate = 'ABC 123 '
reset()
Stubs.vehicles[car].speed = 3.0
ok, err = Stubs.call('trunk:exit', 1, 10)
check('no exit while the car moves (> 2 m/s)', ok == false and err == 'err_moving', err)
Stubs.vehicles[car].speed = 0.0
reset()
ok, err = Stubs.call('trunk:exit', 2, 10)
check('exit refused to a player who is not inside', ok == false and err == 'err_state', err)
reset()
ok = Stubs.call('trunk:exit', 1, 10)
check(
    'exit accepted: place free, state bag false',
    ok == true and Stubs.players[1].state[INSIDE] == false and DisDev.Trunks.occupant(10) == nil
)
ok, err = Stubs.call('trunk:enter', 1, 10)
check('3 s between an exit and a new entry (err_wait)', ok == false and err == 'err_wait', err)
Stubs.players[1].attached = 0
Stubs.players[1].x, Stubs.players[1].y = 50.0, 0.0
Stubs.advance(K.EXIT_CHECK_MS)
check(
    'far from the car after an exit: « position suspecte » in the journal',
    Stubs.audited('tr_suspicious_exit') == 1
)
Stubs.players[1].x, Stubs.players[1].y = 0.0, -2.0
Stubs.advance(K.LOOP_MS + 500)
-- left: the rate sweep of server/main.lua and the mileage samples (server/mileage.lua)
check('the watch stops when nobody is inside', Stubs.liveThreads() == 2, Stubs.liveThreads())

-- not attached after the entry = place freed -----------------------------------------------------------------------
reset()
Stubs.sent = {}
ok = Stubs.call('trunk:enter', 1, 10)
Stubs.advance(K.ATTACH_CHECK_MS)
check(
    'not attached after the entry: place freed and the client told (detached)',
    ok == true
        and DisDev.Trunks.occupant(10) == nil
        and Stubs.events('disdev_vehicles:trunk:forceExit', 1)[1]
        and Stubs.events('disdev_vehicles:trunk:forceExit', 1)[1].args[1] == 'detached'
)

-- reservation token: the timer of an older entry never frees a newer one
reset()
Stubs.call('trunk:enter', 1, 10)
Stubs.players[1].attached = car
Stubs.advance(1000)
Stubs.call('trunk:exit', 1, 10)
Stubs.players[1].attached = 0
Stubs.advance(K.REENTER_MS + 250)
ok = Stubs.call('trunk:enter', 1, 10)
Stubs.advance(K.ATTACH_CHECK_MS - K.REENTER_MS) -- the timer of the first entry is due, the new one is not
check('the timer of an older entry does nothing after a re-entry', ok == true and DisDev.Trunks.occupant(10) == 1)
Stubs.players[1].attached = car
reset()
Stubs.call('trunk:exit', 1, 10)
Stubs.players[1].attached = 0

-- vehicle removed while somebody is inside -------------------------------------------------------------------------
reset()
Stubs.call('trunk:enter', 1, 10)
Stubs.players[1].attached = car
Stubs.sent = {}
Stubs.vehicles[car] = nil
Stubs.emit('entityRemoved', nil, car)
check(
    'vehicle removed: the passenger is told to leave (gone) with a place',
    #Stubs.events('disdev_vehicles:trunk:forceExit', 1) == 1
        and Stubs.events('disdev_vehicles:trunk:forceExit', 1)[1].args[1] == 'gone'
        and type(Stubs.events('disdev_vehicles:trunk:forceExit', 1)[1].args[2]) == 'table'
)
check('vehicle removed: place freed', DisDev.Trunks.inside(1) == nil)

-- forced exit told by the client ----------------------------------------------------------------------------------
car = Stubs.vehicle(10, { plate = 'ABC 123 ' })
Stubs.players[1].attached = 0
reset()
Stubs.call('trunk:enter', 1, 10)
reset()
ok = Stubs.call('trunk:forcedOut', 1, 10, 'gone')
check(
    'client says « gone » while the car exists: freed, journal suspicious',
    ok == true and DisDev.Trunks.inside(1) == nil and Stubs.audited('tr_suspicious_exit') == 2
)
reset()
ok = Stubs.call('trunk:forcedOut', 1, 10, 'teleport')
check('unknown reason refused', ok == false)
reset()
Stubs.call('trunk:enter', 1, 10)
reset()
local suspicious = Stubs.audited('tr_suspicious_exit')
ok = Stubs.call('trunk:forcedOut', 1, 10, 'water')
check(
    '« water » told while the vehicle stands still: freed, journal suspicious',
    ok == true and Stubs.audited('tr_suspicious_exit') == suspicious + 1
)

-- disconnection and return -----------------------------------------------------------------------------------------
reset()
Stubs.vehicles[car].x, Stubs.vehicles[car].y, Stubs.vehicles[car].heading = 100.0, 100.0, 0.0
Stubs.players[1].x, Stubs.players[1].y = 100.0, 98.0
Stubs.call('trunk:enter', 1, 10)
Stubs.emit('playerDropped', 1)
check('disconnection inside: place freed', DisDev.Trunks.occupant(10) == nil)
Stubs.sent = {}
Stubs.emit('disdev_core:playerLoaded', nil, 1)
local restore = Stubs.events('disdev_vehicles:trunk:restore', 1)[1]
check(
    'back within 30 min: put behind the car (3 m behind, heading 0 = south)',
    restore and math.abs(restore.args[1].y - 97.0) < 0.01 and math.abs(restore.args[1].x - 100.0) < 0.01
)
Stubs.sent = {}
Stubs.emit('disdev_core:playerLoaded', nil, 1)
check('restored once only', #Stubs.events('disdev_vehicles:trunk:restore', 1) == 0)
reset()
Stubs.players[1].x, Stubs.players[1].y = 100.0, 98.0
Stubs.call('trunk:enter', 1, 10)
Stubs.emit('playerDropped', 1)
Stubs.players[1].x, Stubs.players[1].y = 1700.0, 2600.0 -- the framework spawned him in jail
Stubs.sent = {}
Stubs.emit('disdev_core:playerLoaded', nil, 1)
check(
    'back far from the noted place (jail, hospital): never moved',
    #Stubs.events('disdev_vehicles:trunk:restore', 1) == 0
)

Stubs.vehicles[car].x, Stubs.vehicles[car].y = 0.0, 0.0

-- admin panel ------------------------------------------------------------------------------------------------------
Stubs.players[1].x, Stubs.players[1].y = 0.0, -2.0
reset()
Stubs.call('trunk:enter', 1, 10)
local view = Stubs.panel.fetch({ source = 9 })
local list = view.blocks[2]
check(
    'panel lists the passenger with an opaque row id',
    #list.rows == 1
        and type(list.rows[1].id) == 'string'
        and list.rows[1].id ~= '1'
        and list.rows[1].cells.plate == 'ABC 123'
)
local res = Stubs.panel.action({ source = 9 }, 'free', { rowId = list.rows[1].id })
check('« Faire sortir » without the edit right refused', res.ok == false and res.error == 'no_right')
Stubs.access[9] = 'edit'
Stubs.sent = {}
res = Stubs.panel.action({ source = 9 }, 'free', { rowId = list.rows[1].id })
check(
    '« Faire sortir » frees the passenger, client told (admin), journal',
    res.ok == true
        and DisDev.Trunks.inside(1) == nil
        and Stubs.events('disdev_vehicles:trunk:forceExit', 1)[1].args[1] == 'admin'
        and Stubs.audited('tr_admin_free') == 1
)
res = Stubs.panel.action({ source = 9 }, 'free', { rowId = 'nope' })
check('unknown row refused', res.ok == false)
view = Stubs.panel.fetch({ source = 9 })
check('empty state text', #view.blocks[2].rows == 0 and view.blocks[2].empty == Stubs.fr.cfg_panel_empty)

-- emergency exit ---------------------------------------------------------------------------------------------------
center({ emergencyMinutes = 5 })
check('settings applied live (emergency 5 min)', DisDev.S.Trunk.emergencyMinutes == 5)
reset()
Stubs.call('trunk:enter', 1, 10)
Stubs.players[1].attached = car
reset()
Stubs.call('trunk:lock', 2, 10, true)
reset()
ok = Stubs.call('trunk:exit', 1, 10)
check('locked, emergency not due: no exit', ok == false)
Stubs.advance(5 * 60000)
Stubs.sent = {}
ok = Stubs.call('trunk:exit', 1, 10)
check('locked, after 5 min: the emergency exit opens', ok == true and DisDev.Trunks.inside(1) == nil)
check('emergency exit: a locked lid stays shut', #Stubs.events('disdev_vehicles:trunk:setLid') == 0)
reset()
Stubs.call('trunk:lock', 2, 10, false)
reset()
Stubs.call('trunk:exit', 1, 10)
Stubs.players[1].attached = 0

-- settings: lock turned off = every trunk unlocked -----------------------------------------------------------------
reset()
Stubs.call('trunk:lock', 2, 10, true)
local hooksBefore = #Stubs.hooks
center({ lock = false, stashNeedsLid = false })
check(
    'lock setting off: trunks unlocked, one set of storage hooks kept (stashes of lid-less trunks)',
    Stubs.vehicles[car].state[LOCK] == nil and #Stubs.hooks == hooksBefore and hooksBefore > 0,
    hooksBefore .. ' -> ' .. #Stubs.hooks
)
reset()
ok, err = Stubs.call('trunk:lock', 2, 10, true)
check('lock refused while the setting is off', ok == false and err == 'err_disabled', err)
center({ classes = { 1, 99, 'x' }, denied = { 'Sultan', 'bad name!' } })
check(
    'settings bounded again (unknown class and bad model dropped)',
    #DisDev.S.Trunk.classes == 1 and #DisDev.S.Trunk.denied == 1 and DisDev.S.Trunk.lock == true
)
reset()
ok, err = Stubs.call('trunk:enter', 1, 10)
check('refused model (sultan): no entry', ok == false and err == 'err_no_trunk', err)
center({})

-- storage only with the lid open (choice of 12/12) ----------------------------------------------------------------
local open = hookOf('openInventory')
Stubs.vehicles[car].lock, Stubs.vehicles[car].door = 1, 0
Stubs.vehicles[car].doors = {}
Stubs.notified = {}
local allowed = open({ source = 2, inventoryId = 'trunkABC 123', inventoryType = 'trunk', netId = 10 })
check('storage refused while the lid is closed (also the option of ox_inventory)', allowed == false)
check('the player is told to open the lid', Stubs.notified[1] and Stubs.notified[1].text == Stubs.fr.err_lid_closed)
Stubs.vehicles[car].doors = { [5] = 1 }
check(
    'storage allowed once the lid is open',
    open({ source = 2, inventoryId = 'trunkABC 123', inventoryType = 'trunk', netId = 10 }) == true
)
-- the trunk of another resource (export SetTrunkForeign, contract of DisDev Convoy Heist, 13/12)
-- without sv_stateBagStrictMode a client can write the bag: it hides nothing on the server and is put back
Stubs.clientWrites(car, 'disdevNoTrunk', true)
check(
    'client-written bag: the storage stays reachable',
    open({ source = 2, inventoryId = 'trunkABC 123', inventoryType = 'trunk', netId = 10 }) == true
)
Stubs.advance(250)
check('client-written bag: put back by the server', Stubs.vehicles[car].state.disdevNoTrunk == nil)
check('the export marks the vehicle', Stubs.exported.SetTrunkForeign(10, true) == true)
check('the export shows it to the clients', Stubs.vehicles[car].state.disdevNoTrunk == true)
Stubs.notified = {}
check(
    'foreign trunk: the storage is refused, even lid open',
    open({ source = 2, inventoryId = 'trunkABC 123', inventoryType = 'trunk', netId = 10 }) == false
        and Stubs.notified[1]
        and Stubs.notified[1].text == Stubs.fr.err_trunk_other
)
check(
    'foreign trunk: refused by its plate alone (no vehicle given)',
    open({ source = 2, inventoryId = 'trunkABC 123', inventoryType = 'trunk' }) == false
)
reset()
ok, err = Stubs.call('trunk:lid', 2, 10, false)
check('foreign trunk: the lid is refused', ok == false and err == 'err_trunk_other', err)
Stubs.exported.SetTrunkForeign(10, false)
check('the export clears it', Stubs.vehicles[car].state.disdevNoTrunk == nil)
reset()
Stubs.vehicles[car].doors = { [2] = 1, [3] = 1 }
check(
    'van: both rear doors open count',
    open({ source = 2, inventoryId = 'trunkABC 123', inventoryType = 'trunk', netId = 10 }) == true
)
Stubs.vehicles[car].doors = { [2] = 1 }
check(
    'van: one rear door open is not enough',
    open({ source = 2, inventoryId = 'trunkABC 123', inventoryType = 'trunk', netId = 10 }) == false
)
local swap = hookOf('swapItems')
check(
    'moving items in an open storage is never refused by the lid rule',
    swap({ source = 2, fromInventory = 'trunkABC 123', toInventory = 2 }) == true
)
Stubs.vehicles[car].doors = {}
center({ stashNeedsLid = false })
check(
    'setting off: storage with the lid closed allowed',
    hookOf('openInventory')({ source = 2, inventoryId = 'trunkABC 123', inventoryType = 'trunk', netId = 10 }) == true
)
center({})

-- mayLock: display comfort, nil when asked too fast ---------------------------------------------------------------
reset()
check('mayLock true for the key holder', Stubs.call('trunk:mayLock', 2, 10) == true)
check('mayLock asked again in the same second = nil (asked later)', Stubs.call('trunk:mayLock', 2, 10) == nil)
reset()
check('mayLock false for another player', Stubs.call('trunk:mayLock', 1, 10) == false)
reset()
Stubs.players[3].x, Stubs.players[3].y = 30.0, 0.0
check('mayLock from 30 m = nil (never kept by the client)', Stubs.call('trunk:mayLock', 3, 10) == nil)
local pnj = Stubs.vehicle(12, { plate = 'PNJ 1' })
Stubs.players[2].x, Stubs.players[2].y = 0.0, -3.0
reset()
ok, err = Stubs.call('trunk:lock', 2, 12, true)
check('a car without its key cannot be locked (err_no_key)', ok == false and err == 'err_no_key', err)

-- lid --------------------------------------------------------------------------------------------------------------
reset()
Stubs.vehicles[pnj].lock = 2
ok, err = Stubs.call('trunk:lid', 2, 12, true)
check('open the lid of a locked vehicle refused', ok == false and err == 'err_vehicle_locked', err)
reset()
ok = Stubs.call('trunk:lid', 2, 12, false)
check('close the lid always allowed', ok == true)

-- storage hooks refused by ox_inventory ------------------------------------------------------------------------------
Stubs.hookFails = true
Stubs.emit('onResourceStart', nil, 'ox_inventory')
check(
    'storage hooks refused by ox_inventory: urgent line in « À traiter »',
    Stubs.todos.trunk_stash_hook ~= nil and Stubs.todos.trunk_stash_hook.severity == 'urgent'
)
Stubs.hookFails = nil
Stubs.emit('onResourceStart', nil, 'ox_inventory')
check('hooks set again: the line is resolved', Stubs.todos.trunk_stash_hook == nil and #Stubs.hooks == 2)

-- disdev_core stopped, resource stop ---------------------------------------------------------------------------------
center({ enter = false })
Stubs.emit('onResourceStop', nil, 'disdev_core')
check('disdev_core stopped: back to the settings file', DisDev.S.Trunk.enter == true)
Stubs.vehicles[pnj].lock = 1
Stubs.vehicles[pnj].door = 1
Stubs.players[1].x, Stubs.players[1].y = 0.0, -2.0
reset()
ok = Stubs.call('trunk:enter', 1, 12)
Stubs.emit('onResourceStop', nil, 'disdev_vehicles')
check('resource stop: state bags cleared', ok == true and Stubs.players[1].state[INSIDE] == false)
check('resource stop: convar of ox_target put back', Stubs.convars['ox_target:defaults'] == '1')
DisDev.TargetDefaults.apply(true)
Stubs.stateOf.ox_target = 'stopping' -- `restart ox_target` stops its dependents first
DisDev.TargetDefaults.stop()
Stubs.stateOf.ox_target = nil
check(
    'stop caused by ox_target stopping: convar kept at 0 (its clients read it again when it starts)',
    Stubs.convars['ox_target:defaults'] == '0'
)
DisDev.TargetDefaults.apply(true) -- our next start finds '0': ours (server convar), not the owner's
DisDev.TargetDefaults.stop()
check('next stop with ox_target running: convar put back', Stubs.convars['ox_target:defaults'] == '1')
Stubs.convars['ox_target:defaults'] = '0' -- set to 0 by the server owner, not by us
DisDev.TargetDefaults.apply(true)
DisDev.TargetDefaults.stop()
check('convar 0 of the server owner left as is', Stubs.convars['ox_target:defaults'] == '0')

for i = #Stubs.missing, 1, -1 do
    if Stubs.missing[i] == 'not_a_key' then
        table.remove(Stubs.missing, i) -- the key of the test hook, looked up on purpose
    end
end
check('no missing text in fr.json', #Stubs.missing == 0, table.concat(Stubs.missing, ', '))
Stubs.finish()
