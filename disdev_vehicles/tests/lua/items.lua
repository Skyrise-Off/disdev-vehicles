-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Install without a gesture (rule of 12/12: drop the folder + `ensure`): the key item and the key cloner install
-- themselves WITHOUT disdev_core (ESX: table `items`, the restarts left said once in the console), through disdev_core
-- when it runs (never both), QBCore + qb-inventory at runtime, a clear line where it cannot be done; the `ensure` order
-- does not matter (framework started after us: usable item set at its start). Mutants for each rule.
-- Run from the resource root: lua tests/lua/items.lua [report]
local Stubs = dofile('tests/lua/stubs.lua')
local check = Stubs.check

local lines = {}
local realPrint = print
print = function(...) -- luacheck: ignore (console lines of the resource)
    local parts = {}
    for i = 1, select('#', ...) do
        parts[i] = tostring(select(i, ...))
    end
    lines[#lines + 1] = table.concat(parts, ' ')
end

---@param pattern string plain text
---@return integer
local function said(pattern)
    local n = 0
    for _, line in ipairs(lines) do
        if line:find(pattern, 1, true) then
            n = n + 1
        end
    end
    return n
end

-- fake world: the table `items`, ox_inventory item list, ESX usable items, QBCore shared items
local db, oxItems, usableEsx, qbShared, inserts
local columns
local function reset()
    db, oxItems, usableEsx, qbShared, inserts = {}, { lockpick = { label = 'Lockpick' } }, {}, {}, 0
    columns = { { name = 'name' }, { name = 'label' }, { name = 'weight' }, { name = 'rare' }, { name = 'can_remove' } }
    lines = {}
    Stubs.registeredItems = nil
end

local oxmysql = Stubs.exports.oxmysql
local baseQuery = oxmysql.query
oxmysql.query = function(self, query, params, cb, ...)
    if query:find('information_schema', 1, true) then
        cb(columns)
        return
    end
    if query:find('INSERT IGNORE INTO `items`', 1, true) then
        inserts = inserts + 1
        local per = select(2, query:gsub('%?', '')) // select(2, query:gsub('%(%?', ''))
        local written = 0
        for i = 1, #params, per do
            if not db[params[i]] then
                db[params[i]] = { label = params[i + 1], weight = params[i + 2] }
                written = written + 1
            end
        end
        cb({ affectedRows = written })
        return
    end
    return baseQuery(self, query, params, cb, ...)
end
Stubs.exports.ox_inventory.Items = function(_, name)
    return oxItems[name]
end
Stubs.exports.es_extended = {
    getSharedObject = function()
        return {
            RegisterUsableItem = function(name, fn)
                usableEsx[name] = fn
            end,
        }
    end,
}
Stubs.exports['qb-core'] = {
    AddItem = function(_, name, item)
        if qbShared[name] then
            return false, 'item_exists'
        end
        qbShared[name] = item
        return true, 'success'
    end,
}

---ox_inventory restarted: the rows of `items` it did not know are copied (they carry the SQL keys).
local function oxRestart()
    for name, row in pairs(db) do
        if not oxItems[name] then
            oxItems[name] = { label = row.label, weight = row.weight, rare = 0, can_remove = 1 }
        end
    end
end

local SETTLE = 5100

---------------------------------------------------------------- ESX + ox_inventory, no disdev_core
reset()
local DisDev = Stubs.startServer(false)
Stubs.advance(SETTLE)
check('esx: the key item is written into the table `items` without disdev_core', db.vehicle_key ~= nil)
check(
    'esx: label and weight of the key are the ones of install/ox_items.lua',
    db.vehicle_key and db.vehicle_key.label == 'Clé de véhicule' and db.vehicle_key.weight == 10
)
check('esx: the key cloner is written too (theft on)', db.key_cloner ~= nil, tostring(db.key_cloner))
check('esx: one console line tells the owner to restart twice', said('restart the server twice') == 1, said('restart'))
check('esx: nothing is declared to disdev_core (stopped)', Stubs.registeredItems == nil)
check('esx: the key is usable through ESX', type(usableEsx.vehicle_key) == 'function')

-- more triggers in the same start: never a second line, never a write of a row that exists
DisDev.Items.sync()
Stubs.advance(SETTLE)
check('esx: a second pass writes nothing more and says nothing again', said('restart the server twice') == 1)

-- next start of ox_inventory: copied, one restart left, said once
oxRestart()
Stubs.emit('onResourceStart', nil, 'ox_inventory')
Stubs.advance(SETTLE)
check('esx: after the copy, the console says one restart is left', said('restart the server once more') == 1)
Stubs.emit('onResourceStart', nil, 'ox_inventory')
Stubs.advance(SETTLE)
check('esx: once more only once', said('restart the server once more') == 1)

-- items of data/items.lua (no SQL keys): ready, silent
oxItems.vehicle_key = { label = 'Clé de véhicule', weight = 10 }
oxItems.key_cloner = { label = 'x', weight = 250 }
lines = {}
DisDev = Stubs.startServer(false)
Stubs.advance(SETTLE)
check('esx: items already known = no write and no line', inserts == 2 and said('restart') == 0, inserts)

-- the key cloner gets its picture from our createItem hook while disdev_core is stopped
local hook
for _, h in ipairs(Stubs.hooks) do
    if h.name == 'createItem' then
        hook = h
    end
end
check(
    'pictures: one createItem hook for the cloner only',
    hook and hook.opts.itemFilter.key_cloner == true and not hook.opts.itemFilter.vehicle_key
)
local made = hook and hook.fn({ item = { name = 'key_cloner' }, metadata = {} })
check(
    'pictures: the cloner gets our picture',
    type(made) == 'table' and made.imageurl == 'nui://disdev_vehicles/install/images/key_cloner.png',
    made and made.imageurl
)

---------------------------------------------------------------- the table refuses (no table `items`)
reset()
columns = {}
DisDev = Stubs.startServer(false)
Stubs.advance(SETTLE)
check(
    'no table: nothing written, one error line naming install/ox_items.lua',
    said('install/ox_items.lua') == 1 and inserts == 0
)

---------------------------------------------------------------- disdev_core started: it does it, never both
reset()
DisDev = Stubs.startServer(true)
Stubs.advance(SETTLE)
check(
    'core: the items are declared to disdev_core',
    Stubs.registeredItems and Stubs.registeredItems[1].name == 'vehicle_key'
)
check('core: our own writer stays silent (no double install)', inserts == 0 and next(db) == nil)
-- the core stops: we take over
Stubs.started.disdev_core = nil
Stubs.emit('onResourceStop', nil, 'disdev_core')
Stubs.advance(SETTLE)
check('core stopped: our own pass installs the items', db.vehicle_key ~= nil)

---------------------------------------------------------------- `ensure` order: es_extended started after us
reset()
Stubs.started.es_extended = nil
DisDev = Stubs.startServer(false)
Stubs.advance(SETTLE)
check('order: without a framework the key is not made usable yet', usableEsx.vehicle_key == nil)
Stubs.started.es_extended = true
Stubs.emit('onResourceStart', nil, 'es_extended')
Stubs.advance(SETTLE)
check('order: es_extended started after us = key usable at its start', type(usableEsx.vehicle_key) == 'function')
check('order: and the items installed at its start', db.vehicle_key ~= nil)
-- es_extended restarted: its usable items are lost with it, ours is set again
usableEsx = {}
Stubs.emit('onResourceStart', nil, 'es_extended')
Stubs.advance(SETTLE)
check('order: es_extended restarted = key usable again', type(usableEsx.vehicle_key) == 'function')

---------------------------------------------------------------- QBCore + qb-inventory: shared items at runtime
reset()
Stubs.started.es_extended, Stubs.started['qb-core'], Stubs.started['qb-inventory'] = nil, true, true
local saveOx = Stubs.started.ox_inventory
Stubs.started.ox_inventory = nil
DisDev = Stubs.startServer(false)
DisDev.Items.declare('vehicle_key', nil) -- keys are off on qb-inventory today (porting): the path is proven alone
Stubs.advance(SETTLE)
check(
    'qbcore: the key is added to the shared items while the server runs',
    qbShared.vehicle_key and qbShared.vehicle_key.unique == true and qbShared.vehicle_key.label == 'Clé de véhicule'
)
check('qbcore: no restart asked', said('restart') == 0)

---------------------------------------------------------------- Qbox (ox_inventory reads only its file): one clear line
reset()
Stubs.started['qb-core'], Stubs.started['qb-inventory'], Stubs.started.qbx_core = nil, nil, true
Stubs.started.ox_inventory = saveOx
DisDev = Stubs.startServer(false)
Stubs.advance(SETTLE)
check('qbox: one line to add the items by hand', said('by hand (install/ox_items.lua)') == 1 and next(db) == nil)
Stubs.started.qbx_core, Stubs.started.es_extended = nil, true

---------------------------------------------------------------- mutants
local function mutate(path, from, to)
    local source = Stubs.read(path)
    local s, e = source:find(from, 1, true)
    assert(s, 'mutant anchor not found: ' .. from)
    return { [path] = source:sub(1, s - 1) .. to .. source:sub(e + 1) }
end

-- M1: the pass runs while disdev_core is started -> double install
reset()
Stubs.startServer(
    true,
    mutate('server/items.lua', 'if coreRunning() or not DisDev.running then', 'if not DisDev.running then')
)
Stubs.advance(SETTLE)
check(
    'mutant: without the core test, both installers would run (caught)',
    db.vehicle_key ~= nil and Stubs.registeredItems ~= nil
)

-- M2: the framework start does not reset the usable items -> key unusable after a restart of es_extended
reset()
Stubs.startServer(
    false,
    mutate('server/main.lua', 'usable = {} -- the usable items', 'local _ = {} -- the usable items')
)
Stubs.advance(SETTLE)
usableEsx = {}
Stubs.emit('onResourceStart', nil, 'es_extended')
Stubs.advance(SETTLE)
check(
    'mutant: without the reset at the framework start, the key would stay unusable (caught)',
    usableEsx.vehicle_key == nil
)

-- M3: the line said at each pass (no « told » memory) -> console spam
reset()
local spam =
    Stubs.startServer(false, mutate('server/items.lua', '    if told[text] then\n        return\n    end\n', ''))
Stubs.advance(SETTLE)
spam.Items.sync()
Stubs.advance(SETTLE)
check(
    'mutant: without the memory of the lines, the restart line repeats (caught)',
    said('restart the server twice') == 2
)

print = realPrint
Stubs.finish()
