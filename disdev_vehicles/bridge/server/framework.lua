-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- =====================================================================================================================
-- SERVER BRIDGE — DisDev.module('Fw'). The only file that talks to a framework. Same contract whatever the server runs:
--   * disdev_core started: its bridge (ESX Legacy, QBCore, Qbox, home-made frameworks), its journal, its « À traiter »
--     lines and the access levels of the Admin Center;
--   * else a minimal detection, qbx_core > qb-core > es_extended: players and money from the framework, owners read
--     with oxmysql (owned_vehicles.owner / player_vehicles.citizenid), every query bounded to 3 s;
--   * no framework (or no oxmysql): nobody owns a vehicle (owner lock off), nobody pays (pumps refuse to sell).
-- | Function                           | Returns                                              | On failure |
-- |------------------------------------|------------------------------------------------------|------------|
-- | identifier(source)                 | string (ESX identifier, citizenid, else license)     | nil        |
-- | name(source)                       | string (RP name, else the FiveM name)                | ''         |
-- | job(source)                        | { name, onDuty } (ESX without duty = on duty)         | nil        |
-- | dutySources(jobs)                  | set source -> true of the players of these jobs on duty | {}       |
-- | money(source, account)             | integer >= 0 ('cash' | 'bank')                       | nil (unknown) |
-- | pay(source, account, amount, why)  | true | false, code (Fw.uncertain(code): the money may have moved) | false |
-- | refund(source, account, amount, why) | true | false, code (same codes as pay)               | false, code |
-- | refundOffline(identifier, amount, why) | true | false, code (bank, through disdev_core only) | false, 'unsupported' |
-- | payOffline(identifier, amount, why) | true | false, code (bank, balance checked; disdev_core only) | false, 'unsupported' |
-- | uncertain(code)                    | boolean: a failed money call whose result is unknown  | —          |
-- | vehicleOwner(plate)                | identifier of the owner; false = read, nobody owns it | nil = unknown (never cached) |
-- | ownsVehicle(source, plate)         | boolean (identifier in the query: plates are not unique) | false  |
-- | isRestrained / isDead(source)      | boolean, nil = unknown                               | nil        |
-- | sourceByIdentifier(identifier)     | source of the online player with this character      | nil        |
-- | ownedModel(source, plate)          | model hash of the owned vehicle (its saved properties) | nil      |
-- | plateOwnedWithModel(plate, model)  | boolean: some player owns this plate with this model | nil = unknown |
-- | onJobChange(fn)                    | — fn(source?) after a job or duty change (framework events) | —     |
-- | esxVehicle(plate, xVehicle)        | entity, owner of a vehicle created by ESX.CreateExtendedVehicle (ESX only) | nil |
-- | onVehicleCreated(fn)               | fn(entity, owner, plate) for a vehicle created by the framework (ESX event) | -  |
-- | hasAccess(source, level)           | boolean (Admin Center; console = true)               | false      |
-- | notify(source, text, kind?)        | —                                                    | —          |
-- | audit / log / todo / resolveTodo   | journal and « À traiter » of the Center, console lines without it | — |
-- | setCoreReady(ready)                | — (module registered / core restarted: queued lines sent)          | — |
-- | onPlayerLoaded(fn)                 | — fn(source) once a character is loaded (core, else the framework)  | — |
-- | db(query, params)                  | rows of OUR tables, reads (3 s)                       | nil        |
-- | dbAsync(query, params, done)       | true = sent; done(result | false) with the real answer, no time limit | false |
-- | ownedPlateModel(plate)             | model hash of the owned vehicle of this plate (any owner) | false = nobody, nil = unknown |
-- | forgetPlate(plate)                 | — the owner cache of this plate is dropped (ChangePlate)  | — |
-- | installItems(items)                | written, nil, later (ESX: table `items`; QBCore + qb-inventory: AddItem) | nil, code |
-- | ownedAmong(keys)                   | set of the owned plates among <= 200 keys (framework table) | nil = unknown |
-- | legacyMileagePage(after, limit)    | page of { plate, model?, km } saved by esx_hud (one-time import) | false = none, nil = unknown |
-- | otherMileageMiles(name, plate)     | miles of another running counter (relay), answered     | nil, false |
-- No security rule here: the callers check. Owners are kept K.OWNER_CACHE_MS per plate (plates trimmed).
-- =====================================================================================================================
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local MODULE_ID = 'vehicles' -- module of DisDev Vehicles in the DisDev Admin Center (server/disdev.lua)
local QUERY_TIMEOUT_MS = 3000
Fw.MODULE_ID = MODULE_ID

---A function, or a table that can be called: the methods of an object received through an export (ESX xPlayer of
---getSharedObject) are callable tables, never functions.
---@param f any
---@return boolean
local function isCallable(f)
    if type(f) == 'function' then
        return true
    end
    local meta = type(f) == 'table' and getmetatable(f)
    return type(meta) == 'table' and meta.__call ~= nil
end

---@param source any
---@return boolean
local function isSource(source)
    return math.type(source) == 'integer' and source > 0
end

---@return boolean
local function coreStarted()
    return GetResourceState('disdev_core') == 'started'
end

---Calls an export of disdev_core (nil when it is not started or failed).
---@param name string
---@return any, any, any
local function core(name, ...)
    if not coreStarted() then
        return nil
    end
    local args = table.pack(...)
    local ok, a, b, c = pcall(function()
        return exports.disdev_core[name](exports.disdev_core, table.unpack(args, 1, args.n))
    end)
    if not ok then
        return nil, 'export_error'
    end
    return a, b, c
end
Fw.core = core

---------------------------------------------------------------- framework without disdev_core

---@return string|false 'qbx' | 'qb' | 'esx' | false
local function framework()
    if GetResourceState('qbx_core') == 'started' then
        return 'qbx'
    end
    if GetResourceState('qb-core') == 'started' then
        return 'qb'
    end
    if GetResourceState('es_extended') == 'started' then
        return 'esx'
    end
    return false
end
Fw.framework = framework

local shared = {} ---@type table<string, table>

-- a framework (re)started after us: its shared object is read again (never the object of a stopped resource)
AddEventHandler('onResourceStart', function(resource)
    if resource == 'es_extended' then
        shared.esx = nil
    elseif resource == 'qb-core' then
        shared.qb = nil
    end
end)

---Framework player (plain table of the framework) or nil.
---@param source integer
---@return table?
local function fwPlayer(source)
    local fw = framework()
    local ok, player = pcall(function()
        if fw == 'esx' then
            shared.esx = shared.esx or exports.es_extended:getSharedObject()
            return shared.esx.GetPlayerFromId(source)
        elseif fw == 'qb' then
            shared.qb = shared.qb or exports['qb-core']:GetCoreObject()
            return shared.qb.Functions.GetPlayer(source)
        elseif fw == 'qbx' then
            return exports.qbx_core:GetPlayer(source)
        end
    end)
    return ok and type(player) == 'table' and player or nil
end

---@param source integer
---@return string?
local function fwIdentifier(source)
    local player = fwPlayer(source)
    if player then
        local id = player.identifier or (player.PlayerData and player.PlayerData.citizenid)
        return type(id) == 'string' and id or nil
    end
    if framework() then
        return nil -- framework there, character not loaded yet
    end
    return GetPlayerIdentifierByType(tostring(source), 'license') -- no framework: one key per person
end

---@param source integer
---@return string?
local function fwName(source)
    local player = fwPlayer(source)
    if not player then
        return nil
    end
    if isCallable(player.getName) then
        local ok, name = pcall(player.getName)
        if ok and type(name) == 'string' then
            return name
        end
    end
    local info = player.PlayerData and player.PlayerData.charinfo
    if type(info) == 'table' and info.firstname then
        return ('%s %s'):format(info.firstname, info.lastname or '')
    end
end

---@param source integer
---@return table?
local function fwJob(source)
    local player = fwPlayer(source)
    if not player then
        return nil
    end
    local job = player.job or (player.PlayerData and player.PlayerData.job)
    if type(job) ~= 'table' or type(job.name) ~= 'string' then
        return nil
    end
    local duty = job.onDuty
    if duty == nil then
        duty = job.onduty
    end
    return { name = job.name, onDuty = duty ~= false } -- ESX without a duty system: always on duty
end

local ESX_ACCOUNTS = { cash = 'money', bank = 'bank' }

---Balance of a framework account, nil when unknown.
---@param player table
---@param account string 'cash' | 'bank'
---@return integer?
local function fwBalance(player, account)
    local ok, value = pcall(function()
        if isCallable(player.getAccount) then
            local acc = player.getAccount(ESX_ACCOUNTS[account])
            return acc and acc.money
        end
        local money = player.PlayerData and player.PlayerData.money
        return money and money[account]
    end)
    local n = ok and tonumber(value) or nil
    return n and math.floor(n) or nil
end

---Moves money in the framework, proven by the balance read before and after (some versions return nothing).
---@param source integer
---@param account string
---@param amount integer > 0
---@param reason string
---@param add boolean
---@return boolean ok
---@return string? code
local function fwMove(source, account, amount, reason, add)
    local player = fwPlayer(source)
    if not player then
        return false, 'not_loaded'
    end
    local before = fwBalance(player, account)
    if before == nil then
        return false, 'unknown_balance'
    end
    if not add and before < amount then
        return false, 'insufficient_funds'
    end
    local fw = framework()
    local called = pcall(function()
        if fw == 'esx' then
            if add then
                player.addAccountMoney(ESX_ACCOUNTS[account], amount, reason)
            else
                player.removeAccountMoney(ESX_ACCOUNTS[account], amount, reason)
            end
        elseif fw == 'qbx' then
            if add then
                exports.qbx_core:AddMoney(source, account, amount, reason)
            else
                exports.qbx_core:RemoveMoney(source, account, amount, reason)
            end
        else
            if add then
                player.Functions.AddMoney(account, amount, reason)
            else
                player.Functions.RemoveMoney(account, amount, reason)
            end
        end
    end)
    local after = fwBalance(fwPlayer(source) or player, account)
    if after == before + (add and amount or -amount) then
        return true
    end
    if after == before then
        return false, add and 'failed' or 'refused'
    end
    return false, called and 'uncertain' or 'error'
end

---@param query string
---@param params table
---@return any
local function scalar(query, params)
    if GetResourceState('oxmysql') ~= 'started' then
        return nil
    end
    local p = promise.new()
    local done = false
    local function finish(value)
        if done then
            return -- the answer and the time limit race: the first one wins
        end
        done = true
        p:resolve(value)
    end
    local ok = pcall(function()
        exports.oxmysql:scalar(query, params, finish)
    end)
    if not ok then
        return nil
    end
    SetTimeout(QUERY_TIMEOUT_MS, function()
        finish(nil)
    end)
    return Citizen.Await(p)
end

---Rows of a query (a list, empty when nothing matches), nil when the base could not answer (stopped, error, time out):
---« nobody » and « unknown » are never mixed (lesson 12/12).
---@param query string
---@param params table
---@return table[]?
local function rows(query, params)
    if GetResourceState('oxmysql') ~= 'started' then
        return nil
    end
    local p = promise.new()
    local done = false
    local function finish(value)
        if done then
            return
        end
        done = true
        p:resolve(value)
    end
    local ok = pcall(function()
        exports.oxmysql:query(query, params, function(result)
            finish(type(result) == 'table' and result or false)
        end)
    end)
    if not ok then
        return nil
    end
    SetTimeout(QUERY_TIMEOUT_MS, function()
        finish(false)
    end)
    local result = Citizen.Await(p)
    return type(result) == 'table' and result or nil
end

---------------------------------------------------------------- our items without disdev_core

local MAX_ITEM_ROWS = 10 -- we have two items; a bound all the same

---ESX: rows added to the framework table `items` (INSERT IGNORE: a row that exists is never changed). ox_inventory on
---ESX copies every row it does not know into its data/items.lua at its next start (ox_inventory 2.48.2,
---modules/items/server.lua). Same writer as disdev_core (bridge/server/esx_items.lua): the schema is never altered,
---`stackable` / `closeonuse` only when the server already has those columns.
---@param items { name: string, label: string, weight: integer, stack: boolean, close: boolean }[]
---@return integer? written
---@return string? code
local function esxInstallItems(items)
    local columns = rows(
        'SELECT `COLUMN_NAME` AS `name` FROM `information_schema`.`COLUMNS` WHERE `TABLE_SCHEMA` = DATABASE() AND `TABLE_NAME` = ?',
        { 'items' }
    )
    if not columns then
        return nil, 'failed'
    end
    local set = {}
    for i = 1, #columns do
        if type(columns[i].name) == 'string' then
            set[columns[i].name:lower()] = true
        end
    end
    if not (set.name and set.label and set.weight) then
        return nil, 'no_table'
    end
    local names = { '`name`', '`label`', '`weight`' }
    if set.stackable then
        names[#names + 1] = '`stackable`'
    end
    if set.closeonuse then
        names[#names + 1] = '`closeonuse`'
    end
    local marks = ('(%s)'):format(('?, '):rep(#names - 1) .. '?')
    local values, params = {}, {}
    for i = 1, math.min(#items, MAX_ITEM_ROWS) do
        local item = items[i]
        values[#values + 1] = marks
        params[#params + 1] = item.name
        params[#params + 1] = item.label
        params[#params + 1] = item.weight
        if set.stackable then
            params[#params + 1] = item.stack and 1 or 0
        end
        if set.closeonuse then
            params[#params + 1] = item.close and 1 or 0
        end
    end
    if #values == 0 then
        return 0
    end
    -- an INSERT answers { affectedRows } through the same oxmysql query
    local result = rows(
        ('INSERT IGNORE INTO `items` (%s) VALUES %s'):format(table.concat(names, ', '), table.concat(values, ', ')),
        params
    ) --[[@as { affectedRows: integer? }?]]
    local written = type(result) == 'table' and math.tointeger(result.affectedRows) or nil
    if not written then
        return nil, 'failed'
    end
    return written
end

---QBCore + qb-inventory: shared items added while the server runs (exports['qb-core']:AddItem, qb-core
---server/exports.lua: false, 'item_exists' when the name is known). TODO(port): checked in game during the porting.
---@param items { name: string, label: string, weight: integer, stack: boolean, close: boolean, image: string }[]
---@return integer? written
---@return string? code
local function qbInstallItems(items)
    local written = 0
    for i = 1, math.min(#items, MAX_ITEM_ROWS) do
        local item = items[i]
        local ok, added = pcall(function()
            return exports['qb-core']:AddItem(item.name, {
                name = item.name,
                label = item.label,
                weight = item.weight,
                type = 'item',
                image = item.image .. '.png',
                unique = not item.stack,
                useable = true,
                shouldClose = item.close,
                description = '',
            })
        end)
        if not ok then
            return nil, 'failed'
        end
        if added == true then
            written = written + 1
        end
    end
    return written
end

---Adds our items the inventory does not know yet (only used while disdev_core is stopped: it does the same for every
---DisDev script). `later` = true when the inventory reads them at its next start (ESX table `items`).
---@param items table[] validated by server/items.lua (our two items)
---@return integer? written rows or items added now (0 = all were known)
---@return string? code 'unsupported' (this framework / inventory: by hand, install/), 'no_table', 'failed'
---@return boolean? later
function Fw.installItems(items)
    if type(items) ~= 'table' then
        return nil, 'failed'
    end
    local fw = framework()
    if fw == 'esx' then
        local written, code = esxInstallItems(items)
        return written, code, true
    end
    if fw == 'qb' and GetResourceState('qb-inventory') == 'started' then
        return qbInstallItems(items)
    end
    -- Qbox / QBCore with ox_inventory: ox_inventory reads only its data/items.lua there (TODO(port))
    return nil, 'unsupported'
end

---Owner of a plate without disdev_core. The plate is tried trimmed and padded to 8 characters (both are saved).
---@param plate string
---@return string|false|nil owner; false = read, nobody; nil = unknown (no framework table, base error)
local function fwOwner(plate)
    local fw = framework()
    local padded = ('%-8s'):format(plate)
    local list
    if fw == 'esx' then
        list = rows('SELECT `owner` AS o FROM `owned_vehicles` WHERE `plate` IN (?, ?) LIMIT 1', { plate, padded })
    elseif fw == 'qb' or fw == 'qbx' then
        list = rows('SELECT `citizenid` AS o FROM `player_vehicles` WHERE `plate` IN (?, ?) LIMIT 1', { plate, padded })
    else
        return false -- no framework: no owned vehicle exists
    end
    if not list then
        return nil
    end
    local value = list[1] and list[1].o
    return type(value) == 'string' and value ~= '' and value or false
end

---Does this identifier own this plate, without disdev_core? The identifier is in the query: plates are not unique.
---@param plate string
---@param id string
---@return boolean? nil = unknown (oxmysql stopped)
local function fwOwns(plate, id)
    local fw = framework()
    local padded = ('%-8s'):format(plate)
    local value
    if fw == 'esx' then
        value = scalar(
            'SELECT 1 FROM `owned_vehicles` WHERE `plate` IN (?, ?) AND `owner` = ? LIMIT 1',
            { plate, padded, id }
        )
    elseif fw == 'qb' or fw == 'qbx' then
        value = scalar(
            'SELECT 1 FROM `player_vehicles` WHERE `plate` IN (?, ?) AND `citizenid` = ? LIMIT 1',
            { plate, padded, id }
        )
    end
    if value == nil and GetResourceState('oxmysql') ~= 'started' then
        return nil -- unknown: never cached
    end
    return value ~= nil and value ~= false
end

---------------------------------------------------------------- players

---@param source integer
---@return string?
function Fw.identifier(source)
    if not isSource(source) then
        return nil
    end
    local id
    if coreStarted() then
        id = core('GetIdentifier', source)
    else
        id = fwIdentifier(source)
    end
    return type(id) == 'string' and id ~= '' and #id <= 128 and id or nil
end

---@param source integer
---@return string
function Fw.name(source)
    if not isSource(source) then
        return ''
    end
    local name
    if coreStarted() then
        name = core('GetName', source)
    else
        name = fwName(source)
    end
    if type(name) == 'string' and name ~= '' then
        return name
    end
    return GetPlayerName(tostring(source)) or ''
end

---@param source integer
---@return { name: string, onDuty: boolean }?
function Fw.job(source)
    if not isSource(source) then
        return nil
    end
    if coreStarted() then
        local job = core('GetJob', source)
        if type(job) ~= 'table' or type(job.name) ~= 'string' then
            return nil
        end
        return { name = job.name, onDuty = job.onDuty ~= false }
    end
    return fwJob(source)
end

---Players of these jobs who are on duty (set source -> true). disdev_core: its GetPlayersByJob (on duty only); else
---one read of the job of each connected player (call it rarely: server/police.lua keeps the answer 15 s).
---@param jobs string[]
---@return table<integer, boolean>
function Fw.dutySources(jobs)
    local out, wanted = {}, {}
    for _, name in ipairs(jobs) do
        wanted[name] = true
    end
    if coreStarted() then
        for _, name in ipairs(jobs) do
            local list = core('GetPlayersByJob', name, true)
            for _, src in ipairs(type(list) == 'table' and list or {}) do
                if isSource(src) then
                    out[src] = true
                end
            end
        end
        return out
    end
    for _, id in ipairs(GetPlayers()) do
        local src = math.tointeger(tonumber(id))
        local job = src and fwJob(src)
        if src and job and wanted[job.name] and job.onDuty then
            out[src] = true
        end
    end
    return out
end

---------------------------------------------------------------- money

---@param account any
---@return boolean
local function validAccount(account)
    return account == 'cash' or account == 'bank'
end

---Balance of an account ('cash' | 'bank'), nil when it cannot be read.
---@param source integer
---@param account string
---@return integer?
function Fw.money(source, account)
    if not isSource(source) or not validAccount(account) then
        return nil
    end
    if coreStarted() then
        local value = core('GetMoney', source, account)
        local n = tonumber(value)
        return n and math.max(0, math.floor(n)) or nil
    end
    local player = fwPlayer(source)
    return player and fwBalance(player, account) or nil
end

-- codes of a failed money call that say for sure that nothing moved (anything else: the money may have moved)
local CERTAIN = {
    payload_invalid = true,
    insufficient_funds = true,
    not_loaded = true,
    player_not_found = true,
    no_framework = true,
    unknown_balance = true,
    unsupported = true,
    not_found = true,
    player_online = true,
    timeout = true,
    refused = true,
    failed = true, -- fwMove: balance unchanged after the call
}

---Code of a failed money export of disdev_core: 'failed' is certain only with the detail 'refused' (API 1.12).
---@param code any
---@param detail any
---@return string
local function coreCode(code, detail)
    if code == 'failed' and detail ~= 'refused' then
        return 'error' -- the framework raised: the money may have moved
    end
    return type(code) == 'string' and code or 'export_error'
end

---Is this failure code uncertain (the money may have moved: never retry nor refund blindly)?
---@param code any
---@return boolean
function Fw.uncertain(code)
    return not CERTAIN[code]
end

---Takes money (balance checked first). On failure, Fw.uncertain(code) tells whether the money may have moved.
---@param source integer
---@param account string
---@param amount integer
---@param reason string
---@return boolean ok
---@return string? code
function Fw.pay(source, account, amount, reason)
    if not isSource(source) or not validAccount(account) or math.type(amount) ~= 'integer' or amount <= 0 then
        return false, 'payload_invalid'
    end
    if coreStarted() then
        local ok, code, detail = core('RemoveMoney', source, account, amount, reason)
        if ok == true then
            return true
        end
        return false, coreCode(code, detail)
    end
    if not framework() then
        return false, 'no_framework'
    end
    return fwMove(source, account, amount, reason, false)
end

---Gives money back (refund of fuel not poured) to a player online with this character.
---@param source integer
---@param account string
---@param amount integer
---@param reason string
---@return boolean ok
---@return string? code
function Fw.refund(source, account, amount, reason)
    if not isSource(source) or not validAccount(account) or math.type(amount) ~= 'integer' or amount <= 0 then
        return false, 'payload_invalid'
    end
    if coreStarted() then
        local ok, code, detail = core('AddMoney', source, account, amount, reason)
        if ok == true then
            return true
        end
        return false, coreCode(code, detail)
    end
    if not framework() then
        return false, 'no_framework'
    end
    return fwMove(source, account, amount, reason, true)
end

---Gives money back to a character who is not online any more (left, or another character on the same client). Bank
---only, through disdev_core (offline money of its bridge); 'unsupported' without it.
---@param identifier string
---@param amount integer
---@param reason string
---@return boolean ok
---@return string? code
function Fw.refundOffline(identifier, amount, reason)
    if type(identifier) ~= 'string' or identifier == '' or math.type(amount) ~= 'integer' or amount <= 0 then
        return false, 'payload_invalid'
    end
    if not coreStarted() then
        return false, 'unsupported'
    end
    local ok, code, detail = core('AddOfflineMoney', identifier, 'bank', amount, reason)
    if ok == true then
        return true
    end
    return false, coreCode(code, detail)
end

---Takes money from a character who is not online any more (fuel served before he left). Bank only, balance checked in
---the same write, through disdev_core (offline money of its bridge); 'unsupported' without it. 'player_online' = the
---character is still being saved: ask again in a moment.
---@param identifier string
---@param amount integer
---@param reason string
---@return boolean ok
---@return string? code
function Fw.payOffline(identifier, amount, reason)
    if type(identifier) ~= 'string' or identifier == '' or math.type(amount) ~= 'integer' or amount <= 0 then
        return false, 'payload_invalid'
    end
    if not coreStarted() then
        return false, 'unsupported'
    end
    local ok, code, detail = core('RemoveOfflineMoney', identifier, 'bank', amount, reason)
    if ok == true then
        return true
    end
    return false, coreCode(code, detail)
end

---------------------------------------------------------------- owners (cache by key, oldest out first)

local cache, cacheOrder = {}, {} ---@type table<string, { value: any, at: integer }>, string[]

---@param key string
---@param read fun(): any
---@return any
local function cached(key, read)
    local now = GetGameTimer()
    local hit = cache[key]
    if hit and now - hit.at < K.OWNER_CACHE_MS then
        return hit.value
    end
    local value = read()
    if value == nil then
        return nil -- unknown (base error, time out): asked again next time, never cached
    end
    if not hit then
        cacheOrder[#cacheOrder + 1] = key
        if #cacheOrder > K.MAX_OWNER_CACHE then
            cache[table.remove(cacheOrder, 1)] = nil
        end
    end
    cache[key] = { value = value, at = GetGameTimer() }
    return value
end

---@param plate any
---@return string?
local function cleanPlate(plate)
    if type(plate) ~= 'string' then
        return nil
    end
    local trimmed = plate:match('^%s*(.-)%s*$')
    return trimmed ~= '' and #trimmed <= 16 and trimmed or nil
end

---Identifier of the owner of this plate. Three states (lesson 12/12): a string = the owner; false = read, nobody owns
---it; nil = unknown (base error, time out, export failed), never cached: every caller REFUSES on nil.
---disdev_core answers nil both for « no row » and for an error: a nil of the core is read again in the framework
---table (ESX, QBCore, Qbox); a custom framework of the core without such table counts as « nobody ».
---@param plate string
---@return string|false|nil
function Fw.vehicleOwner(plate)
    local p = cleanPlate(plate)
    if not p then
        return false
    end
    return cached('o:' .. p, function()
        if coreStarted() then
            local row, err = core('GetOwnedVehicle', p)
            if type(row) == 'table' and type(row.owner) == 'string' then
                return row.owner
            end
            if err then
                return nil -- the export failed
            end
            if not framework() then
                return false
            end
        end
        return fwOwner(p)
    end)
end

---ChangePlate: what the cache knows about this plate is dropped (its owner changed in the base).
---@param plate any
---@return string? owner the owner the cache read for this plate less than K.PLATE_OWNER_PROOF_MS ago (before the
---change), nil = not known
function Fw.forgetPlate(plate)
    local p = cleanPlate(plate)
    if not p then
        return nil
    end
    local ownerKey, prefix = 'o:' .. p, 'p:' .. p .. '|'
    local known = cache[ownerKey]
    local fresh = known and GetGameTimer() - known.at < K.PLATE_OWNER_PROOF_MS
    local owner = fresh and type(known.value) == 'string' and known.value or nil
    for i = #cacheOrder, 1, -1 do
        local key = cacheOrder[i]
        if key == ownerKey or key:sub(1, #prefix) == prefix then
            cache[key] = nil
            table.remove(cacheOrder, i)
        end
    end
    return owner
end

---Does this player own this plate? (with his identifier: QBCore plates are not always unique)
---@param source integer
---@param plate string
---@return boolean
function Fw.ownsVehicle(source, plate)
    local id, p = Fw.identifier(source), cleanPlate(plate)
    if not id or not p then
        return false
    end
    return cached('p:' .. p .. '|' .. id, function()
        if coreStarted() then
            return type(core('GetOwnedVehicle', p, id)) == 'table'
        end
        return fwOwns(p, id)
    end) == true
end

---------------------------------------------------------------- keys (online player, model of an owned vehicle)

---Source of the online player who plays this character (ESX identifier, citizenid), nil when offline.
---@param identifier any
---@return integer?
function Fw.sourceByIdentifier(identifier)
    if type(identifier) ~= 'string' or identifier == '' or #identifier > 128 then
        return nil
    end
    local src
    if coreStarted() then
        src = core('GetSourceByIdentifier', identifier)
    else
        local fw = framework()
        local ok, value = pcall(function()
            if fw == 'esx' then
                shared.esx = shared.esx or exports.es_extended:getSharedObject()
                local player = shared.esx.GetPlayerFromIdentifier(identifier)
                return player and player.source
            elseif fw == 'qb' then
                shared.qb = shared.qb or exports['qb-core']:GetCoreObject()
                local player = shared.qb.Functions.GetPlayerByCitizenId(identifier)
                return player and player.PlayerData and player.PlayerData.source
            elseif fw == 'qbx' then
                local player = exports.qbx_core:GetPlayerByCitizenId(identifier)
                return player and player.PlayerData and player.PlayerData.source
            end
        end)
        src = ok and value or nil
    end
    src = math.tointeger(src)
    return src and src > 0 and src or nil
end

---Model hash of a vehicle owned by this player (its saved properties), nil when not owned or unreadable.
---@param source integer
---@param plate string
---@return integer?
function Fw.ownedModel(source, plate)
    local id, p = Fw.identifier(source), cleanPlate(plate)
    if not id or not p then
        return nil
    end
    local value
    if coreStarted() then
        local row = core('GetOwnedVehicle', p, id)
        local props = type(row) == 'table' and row.props
        value = type(props) == 'table' and props.model or nil
    else
        local fw = framework()
        local padded = ('%-8s'):format(p)
        if fw == 'esx' then
            local raw = scalar(
                'SELECT `vehicle` FROM `owned_vehicles` WHERE `plate` IN (?, ?) AND `owner` = ? LIMIT 1',
                { p, padded, id }
            )
            local ok, props = pcall(json.decode, type(raw) == 'string' and raw or '')
            value = ok and type(props) == 'table' and props.model or nil
        elseif fw == 'qb' or fw == 'qbx' then
            value = scalar(
                'SELECT `hash` FROM `player_vehicles` WHERE `plate` IN (?, ?) AND `citizenid` = ? LIMIT 1',
                { p, padded, id }
            )
        end
    end
    if type(value) == 'string' and not tonumber(value) then
        value = joaat(value) -- a model name
    end
    local hash = math.tointeger(tonumber(value))
    return hash and hash & 0xFFFFFFFF or nil
end

---@param value any model in saved properties or a hash column
---@return integer?
local function modelHash(value)
    if type(value) == 'string' and not tonumber(value) then
        value = joaat(value) -- a model name
    end
    local hash = math.tointeger(tonumber(value))
    return hash and hash & 0xFFFFFFFF or nil
end

---Does some player own a vehicle with this plate AND this model? (stash of a trunk: a plate copied on another model is
---not that vehicle; QBCore plates are not always unique, every row is read)
---@param plate string
---@param model integer
---@return boolean? nil = unknown (database or core unreadable)
function Fw.plateOwnedWithModel(plate, model)
    local p, want = cleanPlate(plate), math.tointeger(model)
    if not p or not want then
        return false
    end
    want = want & 0xFFFFFFFF
    if coreStarted() then
        local row, err = core('GetOwnedVehicle', p)
        if err then
            return nil
        end
        local props = type(row) == 'table' and row.props
        return type(props) == 'table' and modelHash(props.model) == want
    end
    local fw, padded, list = framework(), ('%-8s'):format(p), nil
    if fw == 'esx' then
        list = rows('SELECT `vehicle` AS v FROM `owned_vehicles` WHERE `plate` IN (?, ?) LIMIT 20', { p, padded })
        for _, r in ipairs(list or {}) do
            local ok, props = pcall(json.decode, type(r.v) == 'string' and r.v or '')
            if ok and type(props) == 'table' and modelHash(props.model) == want then
                return true
            end
        end
    elseif fw == 'qb' or fw == 'qbx' then -- TODO port: checked on QBCore during the port
        list = rows('SELECT `hash` AS v FROM `player_vehicles` WHERE `plate` IN (?, ?) LIMIT 20', { p, padded })
        for _, r in ipairs(list or {}) do
            if modelHash(r.v) == want then
                return true
            end
        end
    else
        return false
    end
    if not list then
        return nil
    end
    return false
end

---Calls a method of an object received from ESX (callable tables through the exports), nil on any failure.
---@param object table
---@param name string
---@return any
local function method(object, name)
    local fn = type(object) == 'table' and object[name]
    if not isCallable(fn) then
        return nil
    end
    local ok, value = pcall(fn --[[@as function]], object)
    return ok and value or nil
end

---Entity and owner of a vehicle created by ESX.CreateExtendedVehicle (event esx:createdExtendedVehicle). The object
---of the event is asked first, then ESX by its plate, then the entities whose server state carries this plate.
---@param plate string plate saved by ESX (owned_vehicles)
---@param xVehicle any object of the event
---@return integer? entity
---@return string? owner identifier
function Fw.esxVehicle(plate, xVehicle)
    if framework() ~= 'esx' or type(plate) ~= 'string' then
        return nil
    end
    local entity, owner = method(xVehicle, 'getEntity'), method(xVehicle, 'getOwner')
    if not entity then
        local ok, found = pcall(function()
            shared.esx = shared.esx or exports.es_extended:getSharedObject()
            return shared.esx.GetExtendedVehicleFromPlate(plate)
        end)
        if ok and found then
            entity, owner = method(found, 'getEntity'), owner or method(found, 'getOwner')
        end
    end
    -- state bags of the entities: only trusted with sv_stateBagStrictMode (else a client can write them, lesson 11)
    local strict = GetConvar('sv_stateBagStrictMode', 'false') == 'true'
    entity = math.tointeger(entity)
    if (not entity or entity <= 0 or not DoesEntityExist(entity)) and strict then
        entity = nil
        for _, vehicle in
            ipairs(GetAllVehicles() --[[@as integer[] ]])
        do
            local state = Entity(vehicle).state
            if state.plate == plate and type(state.owner) == 'string' then
                entity, owner = vehicle, owner or state.owner
                break
            end
        end
    end
    if not entity or entity <= 0 or not DoesEntityExist(entity) then
        return nil
    end
    if type(owner) ~= 'string' and strict then
        owner = Entity(entity).state.owner
    end
    return entity, type(owner) == 'string' and owner or nil
end

---------------------------------------------------------------- database of the resource and mileage

---A query on the tables of this resource (oxmysql, bounded to 3 s): the rows or the result header of a write, nil
---when the base could not answer (stopped, error, time out). Inside a thread only. Reads only: a write whose answer
---comes after the time limit may still have run (use Fw.dbAsync for writes that must never run twice).
---@param query string
---@param params table?
---@return table?
function Fw.db(query, params)
    return rows(query, params or {})
end

---Sends a write and calls `done(result)` with its REAL answer (no time limit): a table = done, false = refused by the
---base (SQL error: oxmysql calls back on an error only in its promise mode, asked here). Never called when oxmysql never
---answers: the caller keeps what it sent as « in flight », never sends it again, and gives it a maximum age.
---@param query string
---@param params table?
---@param done fun(result: table|false)?
---@return boolean sent false = not sent (oxmysql stopped, export error): nothing ran
function Fw.dbAsync(query, params, done)
    if GetResourceState('oxmysql') ~= 'started' then
        return false
    end
    return pcall(function()
        -- isPromise = true: on an SQL error oxmysql calls cb(nil, message) instead of only printing it
        exports.oxmysql:query(query, params or {}, function(result)
            if done then
                done(type(result) == 'table' and result or false)
            end
        end, GetCurrentResourceName(), true)
    end) == true
end

---@param plate any
---@return string? key of the mileage table: trimmed and in upper case
local function plateKey(plate)
    local p = cleanPlate(plate)
    return p and p:upper() or nil
end

---Model hash of the owned vehicle of this plate, whoever owns it (SetMileage of a plate never driven since the start).
---@param plate string
---@return integer|false|nil hash; false = read, nobody owns it; nil = unknown
function Fw.ownedPlateModel(plate)
    local p = cleanPlate(plate)
    if not p then
        return false
    end
    if coreStarted() then
        local row, err = core('GetOwnedVehicle', p)
        if err then
            return nil
        end
        if type(row) == 'table' then
            local props = type(row.props) == 'table' and row.props or {}
            return modelHash(props.model) -- a saved vehicle without a readable model = unknown, never « nobody »
        end
        if not framework() then
            return false
        end
    end
    local fw, padded, list = framework(), ('%-8s'):format(p), nil
    if fw == 'esx' then
        list = rows('SELECT `vehicle` AS v FROM `owned_vehicles` WHERE `plate` IN (?, ?) LIMIT 1', { p, padded })
        if list then
            if not list[1] then
                return false
            end
            local raw = list[1].v
            local ok, props = pcall(json.decode, type(raw) == 'string' and raw or '')
            -- a row whose properties cannot be read = unknown, never « nobody » (lesson 146)
            return ok and type(props) == 'table' and modelHash(props.model) or nil
        end
    elseif fw == 'qb' or fw == 'qbx' then
        -- TODO(port): plates of player_vehicles are not unique on QBCore (LIMIT 1 reads one of them): ChangePlate and
        -- Mileage.rename(replace) must check that NO other owned row carries the new plate before the port is done.
        list = rows('SELECT `hash` AS v FROM `player_vehicles` WHERE `plate` IN (?, ?) LIMIT 1', { p, padded })
        if list then
            return list[1] and modelHash(list[1].v) or false
        end
    else
        return false
    end
    return nil
end

---Which of these plates (keys: trimmed, upper case, at most 200) are owned, read in the SAME place as the ownership
---of the counter (the framework table that disdev_core also reads). nil = unknown (no framework table: a custom
---framework of disdev_core, base error): the caller deletes nothing.
---@param keys string[]
---@return table<string, boolean>?
function Fw.ownedAmong(keys)
    local fw = framework()
    local tableName = fw == 'esx' and 'owned_vehicles' or (fw == 'qb' or fw == 'qbx') and 'player_vehicles' or nil
    if not tableName or type(keys) ~= 'table' or #keys == 0 or #keys > 200 then
        return nil -- TODO port: player_vehicles checked on QBCore and Qbox during the port
    end
    local params = {}
    for _, key in ipairs(keys) do
        params[#params + 1] = key
        params[#params + 1] = ('%-8s'):format(key)
    end
    local list = rows(
        ('SELECT `plate` AS p FROM `%s` WHERE `plate` IN (%s)'):format(tableName, ('?, '):rep(#params - 1) .. '?'),
        params
    )
    if not list then
        return nil
    end
    local set = {}
    for _, r in ipairs(list) do
        local key = plateKey(r.p)
        if key then
            set[key] = true
        end
    end
    return set
end

---Does the framework table hold the mileage of another counter? ESX: the column owned_vehicles.mileage that esx_hud
---adds (miles). nil = unknown (base error).
---@return boolean?
local function legacyColumn()
    local found = rows(
        'SELECT 1 AS c FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() '
            .. "AND TABLE_NAME = 'owned_vehicles' AND COLUMN_NAME = 'mileage' LIMIT 1",
        {}
    )
    if not found then
        return nil
    end
    return found[1] ~= nil
end

---One page of the mileage another counter SAVED in the framework table (one-time import at the first start of our
---counter, in plate order): { { plate = key, model = hash?, km = number } }. false = nothing to import (no such column,
---QBCore / Qbox until the port: drivingdistance, unit and writer to confirm), nil = unknown (base error).
---@param after string last plate of the previous page ('' for the first)
---@param limit integer
---@return table[]|false|nil
function Fw.legacyMileagePage(after, limit)
    if framework() ~= 'esx' then
        return false -- TODO port: QBCore / Qbox drivingdistance
    end
    local column = legacyColumn()
    if column == nil then
        return nil
    end
    if not column then
        return false
    end
    local list = rows(
        'SELECT `plate` AS p, `vehicle` AS v, `mileage` AS m FROM `owned_vehicles` '
            .. 'WHERE `mileage` > 0 AND `plate` > ? ORDER BY `plate` LIMIT ?',
        { after, limit }
    )
    if not list then
        return nil
    end
    local out = {}
    for _, r in ipairs(list) do
        local key, miles = plateKey(r.p), tonumber(r.m)
        local ok, props = pcall(json.decode, type(r.v) == 'string' and r.v or '')
        out[#out + 1] = {
            raw = r.p,
            plate = key,
            model = ok and type(props) == 'table' and modelHash(props.model) or nil,
            km = miles and miles == miles and miles > 0 and miles ~= math.huge and miles * K.MILES_KM or nil,
        }
    end
    return out
end

---Value of another running counter for a plate (its server export GetMileage, in miles; relay mode only).
---@param name string resource of the other counter (K.OTHER_MILEAGE)
---@param plate string
---@return number? miles
---@return boolean answered false = no such export (its vehicle part is off) or error
function Fw.otherMileageMiles(name, plate)
    if GetResourceState(name) ~= 'started' then
        return nil, false
    end
    local ok, value = pcall(function()
        return exports[name]:GetMileage(plate)
    end)
    if not ok then
        return nil, false
    end
    local miles = tonumber(value)
    if not miles or miles ~= miles or miles < 0 or miles == math.huge then
        return nil, true
    end
    return miles, true
end

---------------------------------------------------------------- player state

---@param source integer
---@param coreName string 'IsRestrained' | 'IsDead'
---@param keys string[] metadata keys of QBCore / Qbox
---@return boolean?
local function playerState(source, coreName, keys)
    if not isSource(source) then
        return nil
    end
    if coreStarted() then
        local value = core(coreName, source)
        if type(value) == 'boolean' then
            return value
        end
        return nil
    end
    local player = fwPlayer(source)
    local meta = player and player.PlayerData and player.PlayerData.metadata
    if type(meta) ~= 'table' then
        return nil -- ESX: no common death / handcuff state
    end
    for _, key in ipairs(keys) do
        if meta[key] == true then
            return true
        end
    end
    return false
end

---@param source integer
---@return boolean?
function Fw.isRestrained(source)
    return playerState(source, 'IsRestrained', { 'ishandcuffed' })
end

---@param source integer
---@return boolean?
function Fw.isDead(source)
    return playerState(source, 'IsDead', { 'isdead', 'inlaststand' })
end

---------------------------------------------------------------- Admin Center, journal, notifications

---Access level of the Admin Center on this module (0 = console). Without disdev_core: console only.
---@param source integer
---@param level string 'view' | 'edit' | 'owner'
---@return boolean
function Fw.hasAccess(source, level)
    if source == 0 then
        return true
    end
    return core('HasAccess', source, level, MODULE_ID) == true
end

---@param source integer
---@param text string
---@param kind? string 'success' | 'error' | 'inform'
function Fw.notify(source, text, kind)
    if coreStarted() and core('Notify', source, text, kind or 'inform') then
        return
    end
    TriggerClientEvent('ox_lib:notify', source, { description = text, type = kind or 'inform' })
end

local SUSPICIOUS = {
    tr_suspicious_exit = true,
    tr_plate_changed = true,
    tr_admin_free = true,
    fuel_set_jump = true,
    mileage_set = true, -- a counter corrected (export SetMileage or the admin tool): always in the console
    mileage_rename = true, -- a counter moved to another plate (export RenamePlate)
    mileage_reset = true, -- a plate came back on another owned model: its counter started from 0 (the admin can restore it)
    mileage_plate_changed = true, -- the plate of a driven vehicle was rewritten by its owner: nothing counted
    plate_changed = true, -- a plate changed by another resource (ChangePlate): the identity of a vehicle
    plate_change_refused = true, -- ChangePlate from a resource not allowed, or without a link to the old plate
}

---Journal of the Admin Center (Historique); a console line without it (warning for the suspicious actions).
---@param actor integer? source, 0 = the server
---@param action string
---@param data table?
function Fw.audit(actor, action, data)
    if coreStarted() then
        core('Audit', { actor = actor ~= 0 and actor or nil, action = action, data = data })
        if not SUSPICIOUS[action] then
            return
        end
    end
    local line = ('%s player=%s %s'):format(action, tostring(actor), data and json.encode(data) or '')
    if SUSPICIOUS[action] then
        DisDev.warn(line) -- security trace: always in the console, never a debug line
    else
        DisDev.debug(line)
    end
end

---@param level string 'debug' | 'info' | 'warn' | 'error'
---@param event string
---@param data table?
function Fw.log(level, event, data)
    if coreStarted() then
        core('Log', level, event, data)
        return
    end
    if level == 'warn' or level == 'error' then
        DisDev.warn(('%s %s'):format(event, data and json.encode(data) or ''))
    else
        DisDev.debug(event)
    end
end

---------------------------------------------------------------- « À traiter » lines of the Admin Center

local coreReady = false
local pendingTodos, pendingOrder = {}, {} ---@type table<string, { add: boolean, def: table? }>, string[]

---@param key string
---@param add boolean
---@param def table?
local function queueTodo(key, add, def)
    if not pendingTodos[key] then
        pendingOrder[#pendingOrder + 1] = key
    end
    pendingTodos[key] = { add = add, def = def }
end

---@param key string
---@param add boolean
---@param def table?
local function sendTodo(key, add, def)
    local ok, code
    if add then
        ok, code = core('AddTodo', def)
    else
        ok, code = core('ResolveTodo', key)
    end
    if ok ~= true and (code == 'not_ready' or code == 'unknown_module') then
        coreReady = false -- the core restarted: wait for the next confirmation
        queueTodo(key, add, def)
    end
end

---The module is registered (true) or the core restarted (false). Sends what waited.
---@param ready boolean
function Fw.setCoreReady(ready)
    coreReady = ready
    if not ready then
        return
    end
    local order, todos = pendingOrder, pendingTodos
    pendingOrder, pendingTodos = {}, {}
    for i = 1, #order do
        local t = todos[order[i]]
        sendTodo(order[i], t.add, t.def)
    end
end

---« À traiter » line; a console line without disdev_core.
---@param def table { key, severity?, title, text?, link? }
function Fw.todo(def)
    if not coreStarted() then
        DisDev.warn(('%s: %s'):format(def.title, def.text or ''))
        return
    end
    if not coreReady then
        return queueTodo(def.key, true, def)
    end
    sendTodo(def.key, true, def)
end

---@param key string
function Fw.resolveTodo(key)
    if not coreStarted() then
        return
    end
    if not coreReady then
        return queueTodo(key, false, nil)
    end
    sendTodo(key, false, nil)
end

---------------------------------------------------------------- player loaded

local loadedHandlers = {} ---@type function[]

---@param fn fun(source: integer)
function Fw.onPlayerLoaded(fn)
    loadedHandlers[#loadedHandlers + 1] = fn
end

---@param src any
local function loaded(src)
    if math.type(src) ~= 'integer' or src <= 0 then
        return
    end
    for i = 1, #loadedHandlers do
        local ok, err = pcall(loadedHandlers[i], src)
        if not ok then
            DisDev.error(('player loaded handler failed: %s'):format(tostring(err)))
        end
    end
end

-- the DisDev Admin Center when it runs (any framework), else the framework itself
AddEventHandler('disdev_core:playerLoaded', function(src)
    if GetInvokingResource() ~= 'disdev_core' then
        return -- only disdev_core (never a client nor another resource)
    end
    loaded(src)
end)
AddEventHandler('esx:playerLoaded', function(src)
    if not coreStarted() then
        loaded(src)
    end
end)
AddEventHandler('QBCore:Server:PlayerLoaded', function(player)
    if not coreStarted() and type(player) == 'table' and type(player.PlayerData) == 'table' then
        loaded(player.PlayerData.source)
    end
end)

---A job or a duty changed: fn(source?) (nil when the event does not say who). ESX: esx:setJob (fired by es_extended);
---QBCore / Qbox (TODO port: names and arguments checked then): QBCore:Server:OnJobUpdate, QBCore:Server:SetDuty.
---@param fn fun(source: integer?)
function Fw.onJobChange(fn)
    local function call(src)
        fn(math.type(src) == 'integer' and src > 0 and src or nil)
    end
    AddEventHandler('esx:setJob', function(src)
        call(src)
    end)
    AddEventHandler('QBCore:Server:OnJobUpdate', function(src)
        call(src)
    end)
    AddEventHandler('QBCore:Server:SetDuty', function(src)
        call(src)
    end)
end

---A vehicle created by the framework for its owner: fn(entity, ownerIdentifier, plate), in its own thread.
---ESX: esx:createdExtendedVehicle fired by es_extended (ESX.CreateExtendedVehicle, used by esx_garage).
---QBCore / Qbox (TODO port): no such event, their garages call the key exports (aliases of server/keys_compat.lua).
---@param fn fun(entity: integer, owner: string, plate: string)
function Fw.onVehicleCreated(fn)
    AddEventHandler('esx:createdExtendedVehicle', function(xVehicle)
        if GetInvokingResource() ~= 'es_extended' then
            return
        end
        local plate = type(xVehicle) == 'table' and type(xVehicle.plate) == 'string' and xVehicle.plate or nil
        if not plate then
            return
        end
        CreateThread(function()
            local entity, owner = Fw.esxVehicle(plate, xVehicle)
            if entity and type(owner) == 'string' then
                fn(entity, owner, plate)
            end
        end)
    end)
end
