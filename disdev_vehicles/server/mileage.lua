-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Mileage of the owned vehicles. Counted by the SERVER only: no client event, no callback.
--   * every K.MILEAGE_TICK_MS the server reads the position of each vehicle driven by a player (seat -1), spread over
--     several server ticks when there are many drivers (K.MILEAGE_SLICE_NS), and adds the straight distance since the
--     last sample. A sample is ignored (the next one starts again from there) when the vehicle changed routing bucket,
--     the last sample is too old, it is attached (flatbed, tow), it moved too fast (teleport) or barely moved (idle);
--   * the plate counted is a plate the SERVER trusts (the network owner of a vehicle can rewrite its plate text):
--     the plate of a vehicle the framework created for its owner (ProvenVehicles, esx_garage), else the first plate
--     under which the entity was counted as an owned vehicle (kept until the entity is removed). Within the settle time
--     of a spawn (K.PLATE_SETTLE_MS) a garage may still set the plate, but only a plate owned with this model is ever
--     adopted. Another plate counts nothing and is traced (once per entity);
--   * counted: owned vehicles (plate AND model of an owned vehicle, read again every K.MILEAGE_RECHECK_MS and at a new
--     handling), automobiles and motorbikes, never bicycles;
--   * metres are kept in memory per plate and ADDED to the base in batches (every K.MILEAGE_SAVE_MS and at the stop).
--     What is sent is « in flight » until the base answers: never sent twice, even when the base is slow;
--   * the driven vehicle carries K.STATE_MILEAGE (whole km, written here only, only when the kilometre changes).
-- Table disdev_vehicle_mileage created at start (no SQL to paste). At the FIRST start only, the history saved by
-- esx_hud (owned_vehicles.mileage) is imported in one batch; new plates always start from 0 afterwards (esx_hud takes
-- its values from its clients). Rows of plates nobody owns any more, untouched for K.MILEAGE_PURGE_DAYS days, are
-- deleted at start. Exports (server): GetMileage, GetMileages, SetMileage, RenamePlate.
local Mileage = DisDev.module('Mileage')
local MileageCompat = DisDev.module('MileageCompat')
local ServerSettings = DisDev.module('ServerSettings')
local Trunks = DisDev.module('Trunks')
local ProvenVehicles = DisDev.module('ProvenVehicles')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local TABLE = 'disdev_vehicle_mileage'
local CREATE = ([[CREATE TABLE IF NOT EXISTS `%s` (
    `plate` VARCHAR(16) NOT NULL,
    `model` INT UNSIGNED NOT NULL,
    `metres` BIGINT UNSIGNED NOT NULL DEFAULT 0,
    `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    PRIMARY KEY (`plate`),
    KEY `idx_updated` (`updated_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]]):format(TABLE)
local MAX_METRES = K.MILEAGE_MAX_KM * 1000
local nanotime = rawget(os, 'nanotime') -- server clock in ns (FiveM); absent = no slicing (offline tests)

local status = {
    db = nil, ---@type boolean? table ready (nil = not tried yet)
    other = nil, ---@type string? other counter running (esx_hud)
    relay = false, -- source 'other' and another counter runs: our exports read it
    active = false, -- our counter runs
    count = nil, ---@type integer? rows of the table (status card)
    purgeHeld = false, -- the purge would have removed too much: suspended, « À traiter »
    imported = 0, -- counters taken from esx_hud at the first start (status card, until the next restart)
}
---@class MileageEntry
---@field model integer
---@field saved number metres known to be in the base
---@field inFlight number metres sent, answer of the base not received yet (never sent again)
---@field pending number metres not sent yet
---@field usedAt integer
---@field verifiedAt integer? last time the plate + model was read as owned (nil = read from the table only)
local plates = {} ---@type table<string, MileageEntry>
local tracked = {} ---@type table<integer, table> driven vehicle -> sample state
local resolving = {} ---@type table<string, boolean> 'PLATE|model' being checked
local refused = {} ---@type table<string, integer> 'PLATE|model' -> time until it is asked again
local busy = {} ---@type table<string, boolean> plate locked by a correction (save skips it)
local renamed = {} ---@type table<string, string> old plate -> new plate (RenamePlate: the entity keeps counting)
local renamedCount = 0
local kept = {} ---@type table<integer, table> entity -> { plate, model, flagged }: plate it was counted under (entityRemoved)
local absent = DisDev.lru(K.MILEAGE_MAX_ABSENT) -- plate without a row -> time until it is read again
local relayCache = DisDev.lru(K.MILEAGE_MAX_RELAY) -- relay: plate -> { km, at }
local stopped = false
local flights = {} ---@type table<table, boolean> batches sent, answer not received yet
local generation = 0 -- bumped when oxmysql stops: the batches sent before can no longer be answered
local looping = false
local pass = 0
local recountAt = 0
local logged = {} ---@type table<string, boolean> errors already written once

local bicycles = {} ---@type table<integer, boolean>
for _, name in ipairs(K.BICYCLES) do
    bicycles[joaat(name) & 0xFFFFFFFF] = true
end

---@param what string
---@param detail any
local function logOnce(what, detail)
    if logged[what] then
        return
    end
    logged[what] = true
    DisDev.warn(('mileage: %s %s'):format(what, detail ~= nil and tostring(detail) or ''))
end

---Key of a plate in the table: trimmed, upper case, 1-16 characters.
---@param plate any
---@return string? key trimmed and in upper case
local function plateKey(plate)
    if type(plate) ~= 'string' then
        return nil
    end
    local p = plate:match('^%s*(.-)%s*$'):upper()
    return p ~= '' and #p <= 16 and p or nil
end
Mileage.plateKey = plateKey

---@param n integer
---@return string placeholders
local function marks(n)
    return ('?, '):rep(n - 1) .. '?'
end

---@param metres number
---@return number km with one decimal
local function kmOf(metres)
    return math.floor(metres / 100 + 0.5) / 10
end

---@param entry MileageEntry
---@return number metres in the base + in flight + not sent yet
local function total(entry)
    return entry.saved + entry.inFlight + entry.pending
end

---@param model integer
---@param metres number
---@param verified boolean
---@return MileageEntry
local function newEntry(model, metres, verified)
    local now = GetGameTimer()
    return {
        model = model,
        saved = metres,
        inFlight = 0.0,
        pending = 0.0,
        usedAt = now,
        verifiedAt = verified and now or nil,
    }
end

---Row of a plate: { model, metres }, false = no row, nil = the base could not answer.
---@param key string
---@return table|false|nil
local function readRow(key)
    local list = Fw.db(('SELECT `model`, `metres` FROM `%s` WHERE `plate` = ? LIMIT 1'):format(TABLE), { key })
    if not list then
        return nil
    end
    local row = list[1]
    if not row then
        return false
    end
    return { model = (math.tointeger(tonumber(row.model)) or 0) & 0xFFFFFFFF, metres = tonumber(row.metres) or 0 }
end

---A correction written and its REAL answer awaited (up to K.MILEAGE_FLIGHT_MAX_MS, the plates stay locked): a slow but
---successful write is never mistaken for a failure. Inside a thread only.
---@param query string
---@param params table
---@return table|false|nil result false = refused by the base, nil = no answer (state unknown)
local function writeAndWait(query, params)
    local answer
    if not Fw.dbAsync(query, params, function(result)
        answer = result
    end) then
        return false
    end
    local untilAt = GetGameTimer() + K.MILEAGE_FLIGHT_MAX_MS
    while answer == nil and GetGameTimer() < untilAt do
        Wait(50)
    end
    return answer
end

---Takes the lock of a plate (bounded wait). Inside a thread only.
---@param key string
---@return boolean
local function lock(key)
    local untilAt = GetGameTimer() + K.MILEAGE_LOCK_WAIT_MS
    while busy[key] do
        if GetGameTimer() > untilAt then
            return false
        end
        Wait(50)
    end
    busy[key] = true
    return true
end

---Drops the batches the base did not answer within K.MILEAGE_FLIGHT_MAX_MS (or sent before oxmysql stopped): their
---metres leave the memory, never counted as saved nor sent again (they may or may not be in the base). A late answer
---is ignored.
local function expireFlights()
    local now = GetGameTimer()
    for flight in pairs(flights) do
        if flight.gen ~= generation or now - flight.at > K.MILEAGE_FLIGHT_MAX_MS then
            flights[flight] = nil
            flight.closed = true
            for _, it in ipairs(flight.items) do
                it.entry.inFlight = math.max(0.0, it.entry.inFlight - it.sent)
            end
            logOnce('save not answered by the base', 'the metres of that batch are dropped (never counted twice)')
        end
    end
end

---Waits until no batch of this plate is in flight (bounded). Inside a thread only.
---@param entry MileageEntry?
---@return boolean
local function settled(entry)
    local untilAt = GetGameTimer() + K.MILEAGE_LOCK_WAIT_MS
    expireFlights()
    while entry and entry.inFlight > 0 do
        if GetGameTimer() > untilAt then
            return false
        end
        Wait(50)
        expireFlights()
    end
    return true
end

---------------------------------------------------------------- counting

---Writes the whole km on the driven vehicle, only when it changed (and never the value it already carries).
---@param vehicle integer
---@param t table tracked vehicle
---@param entry MileageEntry
local function publish(vehicle, t, entry)
    if not kept[vehicle] then
        kept[vehicle] = { plate = t.plate, model = t.model } -- counted as an owned vehicle: this plate is kept
    end
    local km = math.floor(total(entry) / 1000)
    if t.km == km then
        return
    end
    t.km = km
    local bag = Entity(vehicle).state
    if bag[K.STATE_MILEAGE] ~= km then
        bag:set(K.STATE_MILEAGE, km, true)
    end
end

---The entry of a plate was just checked: the vehicles driven with it show their value at once.
---@param key string
---@param entry MileageEntry
local function publishPlate(key, entry)
    for vehicle, t in pairs(tracked) do
        if t.plate == key and t.ok and t.model == entry.model and DoesEntityExist(vehicle) then
            publish(vehicle, t, entry)
        end
    end
end

---Creates the row of a plate seen for the first time (always 0: never a value taken from another script on the fly),
---or starts it again from 0 when the plate came back on another owned model.
---@param key string
---@param model integer
---@return boolean done false = ask again later
local function install(key, model)
    local row = readRow(key)
    if row == nil then
        return false
    end
    local current = plates[key]
    if row == false then
        local res = Fw.db(
            ('INSERT INTO `%s` (`plate`, `model`, `metres`) VALUES (?, ?, 0) '):format(TABLE)
                .. 'ON DUPLICATE KEY UPDATE `plate` = `plate`',
            { key, model }
        )
        if not res then
            return false
        end
        absent.remove(key)
        status.count = status.count and status.count + 1
        plates[key] = newEntry(model, 0, true)
        return true
    end
    if row.model == model then
        if current and current.model == model then
            current.verifiedAt = GetGameTimer() -- read from the table before: now proven
        else
            plates[key] = newEntry(model, row.metres, true)
        end
        return true
    end
    -- the plate came back on another owned model (car sold, new car): its counter starts from 0, traced
    if current and not settled(current) then
        return false
    end
    local res = Fw.db(
        ('UPDATE `%s` SET `model` = ?, `metres` = 0 WHERE `plate` = ? AND `model` = ?'):format(TABLE),
        { model, key, row.model }
    )
    if not res or (math.tointeger(tonumber(res.affectedRows)) or 0) ~= 1 then
        return false -- changed meanwhile: read again later
    end
    Fw.audit(0, 'mileage_reset', { plate = key, oldModel = row.model, newModel = model, km = kmOf(row.metres) })
    plates[key] = newEntry(model, 0, true)
    return true
end

---Checks that a plate + model is an owned vehicle, then reads (or creates) its row. Own thread.
---@param key string
---@param model integer
local function resolve(key, model)
    local rkey = key .. '|' .. model
    if resolving[rkey] then
        return
    end
    resolving[rkey] = true
    CreateThread(function()
        local locked = false
        local ok, err = pcall(function()
            local owned = Fw.plateOwnedWithModel(key, model)
            local entry = plates[key]
            if owned == nil then
                if entry and entry.model == model and entry.verifiedAt then
                    -- base slow during a periodic check: it keeps counting, asked again in K.MILEAGE_RETRY_MS
                    entry.verifiedAt =
                        math.min(entry.verifiedAt, GetGameTimer() - K.MILEAGE_RECHECK_MS + K.MILEAGE_RETRY_MS)
                    return
                end
                refused[rkey] = GetGameTimer() + K.MILEAGE_RETRY_MS
                return
            end
            if not owned then
                refused[rkey] = GetGameTimer() + K.MILEAGE_NOT_OWNED_MS -- a street car, a sold car, a copied plate
                if entry and entry.model == model then
                    entry.verifiedAt = nil -- its metres already earned are saved, then it leaves the memory
                end
                return
            end
            if entry and entry.model == model and entry.verifiedAt then
                entry.verifiedAt = GetGameTimer() -- periodic check: still owned
                return
            end
            if not status.active or not lock(key) then
                refused[rkey] = GetGameTimer() + K.MILEAGE_RETRY_MS
                return
            end
            locked = true
            if not install(key, model) then
                refused[rkey] = GetGameTimer() + K.MILEAGE_RETRY_MS
            end
        end)
        if locked then
            busy[key] = nil
        end
        resolving[rkey] = nil
        if not ok then
            logOnce('resolve failed', err)
            return
        end
        local entry = plates[key]
        if entry and entry.model == model and entry.verifiedAt then
            publishPlate(key, entry)
        end
    end)
end

---Entry counted for this plate + model: the entry, false = not counted now (+ until when), nil = being checked.
---@param key string
---@param model integer
---@param now integer
---@param fresh boolean a new handling of the vehicle
---@return MileageEntry|false|nil
---@return integer? untilAt
local function entryOf(key, model, now, fresh)
    local entry = plates[key]
    if entry and entry.model == model and entry.verifiedAt then
        local age = now - entry.verifiedAt
        if age < K.MILEAGE_RECHECK_MS and not (fresh and age > K.MILEAGE_FRESH_RECHECK_MS) then
            return entry
        end
    end
    local rkey = key .. '|' .. model
    local untilAt = refused[rkey]
    if untilAt then
        if now < untilAt then
            return false, untilAt
        end
        refused[rkey] = nil
    end
    resolve(key, model)
    if entry and entry.model == model and entry.verifiedAt then
        return entry -- checked again in the background: it keeps counting meanwhile
    end
    return nil
end

---Plate a driven vehicle is counted under: the plate of its framework spawn (proven), else the plate it was already
---counted under, else the plate noted at its first sight (Trunks.see: may still follow a garage within the settle
---time, adopted only once it is known as owned with this model). Sets t.plate and t.ok (current plate = that plate).
---@param vehicle integer
---@param t table
---@param raw any plate text of the entity now
---@param src string|integer driver (journal)
local function checkPlate(vehicle, t, raw, src)
    t.raw = raw
    local current = plateKey(raw)
    local memo = kept[vehicle] ---@type table?
    if memo and memo.model ~= t.model then
        memo, kept[vehicle] = nil, nil -- another model on a reused handle: a new vehicle
    end
    local key = plateKey(ProvenVehicles.notedPlate(vehicle))
    if not key and memo then
        key = memo.plate
    end
    if not key then
        key = plateKey(Trunks.see(vehicle, DisDev.trimPlate(raw)))
    end
    if key and renamed[key] and current == renamed[key] then
        key = current -- moved by RenamePlate: the counter follows the new plate
        if memo then
            memo.plate = current
        end
    end
    local ok = key ~= nil and current == key
    if key ~= t.plate then
        t.plate, t.km, t.buffer, t.skipUntil = key, nil, 0.0, nil
    end
    t.ok = ok
    local flags = memo or t
    if not ok and key and not flags.flagged and not ProvenVehicles.inTransit(vehicle, current) then
        flags.flagged = true -- once per entity
        Fw.audit(math.tointeger(tonumber(src)) or 0, 'mileage_plate_changed', { plate = current, kept = key })
    end
end

---ChangePlate: this vehicle is counted under its new plate from now on.
---@param entity integer
---@param new string
function Mileage.renote(entity, new)
    local key = plateKey(new)
    local memo = kept[entity]
    if memo and key then
        memo.plate = key
    end
    local t = tracked[entity]
    if t then
        t.raw = nil -- the plate is checked again at the next sample
    end
end

---entityRemoved: the plate kept for this handle is forgotten (server handles are reused).
---@param entity integer
function Mileage.onRemoved(entity)
    kept[entity] = nil
    tracked[entity] = nil
end

---One sample of a driven vehicle.
---@param vehicle integer
---@param now integer
---@param stamp integer pass of the samples
---@param src string|integer driver
local function step(vehicle, now, stamp, src)
    local raw = GetVehicleNumberPlateText(vehicle)
    local pos = GetEntityCoords(vehicle)
    local bucket = GetEntityRoutingBucket(vehicle)
    local t = tracked[vehicle]
    if not t then
        local model = GetEntityModel(vehicle) & 0xFFFFFFFF
        t = { x = pos.x, y = pos.y, z = pos.z, at = now, bucket = bucket, buffer = 0.0, model = model, seen = stamp }
        tracked[vehicle] = t
        if not K.MILEAGE_TYPES[GetVehicleType(vehicle) or ''] or bicycles[model] then
            t.skipUntil = math.huge -- boats, aircraft, bicycles: never counted
            return
        end
        checkPlate(vehicle, t, raw, src)
        if t.ok then
            local entry = entryOf(t.plate, model, now, true)
            if entry then
                publish(vehicle, t, entry)
            end
        end
        return
    end
    t.seen = stamp
    local dx, dy, dz = pos.x - t.x, pos.y - t.y, pos.z - t.z
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    local dt = now - t.at
    local sameBucket = bucket == t.bucket
    t.x, t.y, t.z, t.at, t.bucket = pos.x, pos.y, pos.z, now, bucket
    if t.skipUntil and now < t.skipUntil then
        t.buffer = 0.0
        return
    end
    if raw ~= t.raw then
        checkPlate(vehicle, t, raw, src)
    end
    if not t.ok then
        t.buffer = 0.0 -- plate changed by its owner: nothing counted, on either plate
        return
    end
    local entry, untilAt = entryOf(t.plate, t.model, now, false)
    if entry == false then
        t.buffer, t.skipUntil = 0.0, untilAt
        return
    end
    t.skipUntil = nil
    local valid = sameBucket
        and dt > 0
        and dt <= K.MILEAGE_MAX_GAP_MS
        and dist >= K.MILEAGE_MIN_STEP
        and dist / (dt / 1000) <= K.MILEAGE_MAX_SPEED
        and GetEntityAttachedTo(vehicle) == 0
    if entry == nil then
        if valid then
            t.buffer = t.buffer + dist -- being checked: added once it is known as an owned vehicle
        end
        return
    end
    if valid or t.buffer > 0 then
        local add = (valid and dist or 0.0) + t.buffer
        t.buffer = 0.0
        entry.pending = math.max(0.0, math.min(MAX_METRES - entry.saved - entry.inFlight, entry.pending + add))
        entry.usedAt = now
    end
    publish(vehicle, t, entry)
end

---Every vehicle driven by a player, spread over several server ticks when there are many (K.MILEAGE_SLICE_NS).
function Mileage.sample()
    pass = pass + 1
    local stamp = pass
    local list = GetPlayers()
    local sliceAt = nanotime and nanotime()
    for i = 1, #list do
        local src = list[i]
        local ped = GetPlayerPed(src)
        if ped ~= 0 then
            local vehicle = GetVehiclePedIsIn(ped, false)
            if vehicle ~= 0 and GetPedInVehicleSeat(vehicle, -1) == ped then
                local t = tracked[vehicle]
                if not t or t.seen ~= stamp then
                    step(vehicle, GetGameTimer(), stamp, src)
                end
            end
        end
        if sliceAt and nanotime() - sliceAt > K.MILEAGE_SLICE_NS then
            Wait(0) -- slice: the next drivers at the next server tick
            if not status.active then
                return
            end
            sliceAt = nanotime()
        end
    end
    for vehicle, t in pairs(tracked) do
        if t.seen ~= stamp then
            tracked[vehicle] = nil -- left the seat, deleted: the next driving starts again
        end
    end
end

---------------------------------------------------------------- saving

---@param items table[]
---@param from integer
---@param to integer
---@return string query
---@return table params
local function batchQuery(items, from, to)
    local params = {}
    for i = from, to do
        local it = items[i]
        params[#params + 1] = it.key
        params[#params + 1] = it.entry.model
        params[#params + 1] = it.sent
    end
    local rows = ('(?, ?, ?), '):rep(to - from) .. '(?, ?, ?)'
    -- ADDED to the base, never rewritten (a correction made meanwhile is never undone by an old total)
    local query = ('INSERT INTO `%s` (`plate`, `model`, `metres`) VALUES %s '):format(TABLE, rows)
        .. ('ON DUPLICATE KEY UPDATE `metres` = LEAST(`metres` + VALUES(`metres`), %d)'):format(MAX_METRES)
    return query, params
end

---Forgets the plates not driven for a while and fully saved, and the old refusals (bounded memory).
local function sweep()
    local now = GetGameTimer()
    local driven = {}
    for _, t in pairs(tracked) do
        if t.plate then
            driven[t.plate] = true
        end
    end
    for key, entry in pairs(plates) do
        local idle = now - entry.usedAt > K.MILEAGE_IDLE_MS or not entry.verifiedAt
        if entry.pending < 1 and entry.inFlight <= 0 and idle and not driven[key] and not busy[key] then
            plates[key] = nil
        end
    end
    for rkey, untilAt in pairs(refused) do
        if now >= untilAt then
            refused[rkey] = nil
        end
    end
end

---Sends the metres not sent yet, in batches ADDED to the base. A batch is « in flight » until the base answers:
---done = saved, refused = back to « not sent », no answer = never sent again (no double count on a slow base).
---`final` = resource or server stopping: sent once, never twice (serverShuttingDown then onResourceStop).
---@param final boolean?
function Mileage.save(final)
    if status.db ~= true or stopped then
        return
    end
    if final then
        stopped = true
    end
    expireFlights()
    local items = {}
    for key, entry in pairs(plates) do
        local sent = math.floor(entry.pending)
        if sent >= 1 and not busy[key] then
            items[#items + 1] = { key = key, entry = entry, sent = sent }
        end
    end
    for from = 1, #items, K.MILEAGE_BATCH do
        local to = math.min(#items, from + K.MILEAGE_BATCH - 1)
        local batch = table.move(items, from, to, 1, {})
        for _, it in ipairs(batch) do
            it.entry.pending = it.entry.pending - it.sent
            it.entry.inFlight = it.entry.inFlight + it.sent
        end
        local query, params = batchQuery(items, from, to)
        local flight = { items = batch, at = GetGameTimer(), gen = generation }
        flights[flight] = true
        local sent = Fw.dbAsync(query, params, function(result)
            if flight.closed then
                return -- dropped after K.MILEAGE_FLIGHT_MAX_MS: its metres already left the memory
            end
            flight.closed = true
            flights[flight] = nil
            for _, it in ipairs(batch) do
                it.entry.inFlight = math.max(0.0, it.entry.inFlight - it.sent)
                if result then
                    it.entry.saved = it.entry.saved + it.sent
                else
                    it.entry.pending = it.entry.pending + it.sent -- refused by the base: nothing written
                end
            end
            if not result then
                logOnce('save refused by the base', 'the metres stay in memory, sent at the next save')
            end
        end)
        if not sent and not flight.closed then
            flight.closed = true
            flights[flight] = nil
            for _, it in ipairs(batch) do
                it.entry.inFlight = math.max(0.0, it.entry.inFlight - it.sent)
                it.entry.pending = it.entry.pending + it.sent
            end
        end
    end
    if final then
        return
    end
    sweep()
    if coroutine.isyieldable() and GetGameTimer() >= recountAt then
        recountAt = GetGameTimer() + K.MILEAGE_RECOUNT_MS
        local list = Fw.db(('SELECT COUNT(*) AS n FROM `%s`'):format(TABLE))
        local n = list and list[1] and math.tointeger(tonumber(list[1].n))
        if n then
            status.count = n
        end
    end
end

---------------------------------------------------------------- life

local function loop()
    if looping then
        return
    end
    looping = true
    CreateThread(function()
        local nextSave = GetGameTimer() + K.MILEAGE_SAVE_MS
        while status.active do
            Wait(K.MILEAGE_TICK_MS)
            if not status.active then
                break
            end
            local ok, err = pcall(Mileage.sample)
            if not ok then
                logOnce('sample error', err)
            end
            if GetGameTimer() >= nextSave then
                nextSave = GetGameTimer() + K.MILEAGE_SAVE_MS
                CreateThread(function()
                    Mileage.save()
                end)
            end
        end
        looping = false
    end)
end

---Clears our state on the vehicles still driven (counter turned off or relayed).
local function clearTracked()
    for vehicle in pairs(tracked) do
        if DoesEntityExist(vehicle) then
            Entity(vehicle).state:set(K.STATE_MILEAGE, nil, true)
        end
    end
    tracked = {}
end

---Who counts: us (setting on, table ready, no relay), another counter (relay) or nobody. After the start, a change
---of the settings, a start or stop of oxmysql or of another counter.
function Mileage.apply()
    local s = DisDev.S.Mileage
    local was = status.active
    status.other = MileageCompat.detect()
    status.relay = s.enabled and s.source == 'other' and status.other ~= nil
    status.active = DisDev.running == true and s.enabled and status.db == true and not status.relay
    if status.active then
        stopped = false
    end
    relayCache.clear()
    ServerSettings.setRuntime('mileageActive', status.active)
    if was and not status.active then
        clearTracked()
        CreateThread(function()
            Mileage.save()
        end)
    end
    if status.active then
        loop()
    end
end

---Removes the rows of plates nobody owns any more, untouched for K.MILEAGE_PURGE_DAYS days. Ownership read in the
---framework table (the place disdev_core reads too), by batches of candidates. Nothing is deleted when it cannot be
---read, and the purge is suspended (« À traiter ») when it would remove a suspicious share of the counters.
local function purge()
    local old = Fw.db(
        ('SELECT `plate` AS p FROM `%s` WHERE `updated_at` < (NOW() - INTERVAL ? DAY) LIMIT %d'):format(
            TABLE,
            K.MILEAGE_MAX_CANDIDATES
        ),
        { K.MILEAGE_PURGE_DAYS }
    )
    if not old or not old[1] then
        return
    end
    local gone = {}
    for from = 1, #old, K.MILEAGE_BATCH do
        local keys = {}
        for i = from, math.min(#old, from + K.MILEAGE_BATCH - 1) do
            local key = plateKey(old[i].p)
            if key then
                keys[#keys + 1] = key
            end
        end
        if keys[1] then
            local owned = Fw.ownedAmong(keys)
            if not owned then
                return -- unknown: nothing is deleted
            end
            for _, key in ipairs(keys) do
                if not owned[key] then
                    gone[#gone + 1] = key
                end
            end
        end
        Wait(0) -- slice: next batch of purge candidates at the next tick
    end
    if #gone > K.MILEAGE_PURGE_GUARD and #gone > #old / 2 then
        status.purgeHeld = true
        DisDev.warn(('mileage: purge suspended (%d of %d old counters would go)'):format(#gone, #old))
        Fw.todo({
            key = 'mileage_purge_held',
            severity = 'warning',
            title = locale('todo_mileage_purge'),
            text = locale('todo_mileage_purge_text', #gone, #old),
            link = { module = Fw.MODULE_ID, section = 'mileage' },
        })
        return
    end
    status.purgeHeld = false
    Fw.resolveTodo('mileage_purge_held')
    for from = 1, #gone, K.MILEAGE_BATCH do
        local to = math.min(#gone, from + K.MILEAGE_BATCH - 1)
        local params = table.move(gone, from, to, 1, {})
        params[#params + 1] = K.MILEAGE_PURGE_DAYS
        Fw.db(
            ('DELETE FROM `%s` WHERE `plate` IN (%s) AND `updated_at` < (NOW() - INTERVAL ? DAY)'):format(
                TABLE,
                marks(to - from + 1)
            ),
            params
        )
    end
    if #gone > 0 then
        DisDev.info(('mileage: %d counters of vehicles nobody owns any more removed'):format(#gone))
    end
end

---First start of the counter only (resource KVP): the mileage esx_hud SAVED in owned_vehicles.mileage is imported in
---one batch (rows that do not exist yet only). Never again afterwards: a new plate always starts from 0.
local function importHistory()
    local mark = GetResourceKvpString(K.MILEAGE_IMPORT_KVP)
    if mark == '1' then
        return
    end
    if mark ~= 'running' then
        -- only into an EMPTY table: a server that already counted never takes values of esx_hud again
        local list = Fw.db(('SELECT COUNT(*) AS n FROM `%s`'):format(TABLE))
        local n = list and list[1] and math.tointeger(tonumber(list[1].n))
        if not n then
            return -- base error: tried again at the next start
        end
        if n > 0 then
            SetResourceKvp(K.MILEAGE_IMPORT_KVP, '1')
            return
        end
        SetResourceKvp(K.MILEAGE_IMPORT_KVP, 'running') -- an import cut by a base error goes on at the next start
    end
    local after, imported = '', 0
    while true do
        local page = Fw.legacyMileagePage(after, K.MILEAGE_BATCH)
        if page == nil then
            return -- base error: tried again at the next start
        end
        if page == false or not page[1] then
            break
        end
        local params, n = {}, 0
        for _, r in ipairs(page) do
            if r.plate and r.model and r.km then
                params[#params + 1] = r.plate
                params[#params + 1] = r.model
                params[#params + 1] = math.floor(math.min(r.km, K.MILEAGE_IMPORT_MAX_KM) * 1000)
                n = n + 1
            end
        end
        if n > 0 then
            local res = Fw.db(
                ('INSERT IGNORE INTO `%s` (`plate`, `model`, `metres`) VALUES %s'):format(
                    TABLE,
                    ('(?, ?, ?), '):rep(n - 1) .. '(?, ?, ?)'
                ),
                params
            )
            if not res then
                return
            end
            imported = imported + (math.tointeger(tonumber(res.affectedRows)) or 0)
        end
        after = page[#page].raw
        if #page < K.MILEAGE_BATCH then
            break
        end
        Wait(0) -- slice: next page of the one-time import at the next tick
    end
    SetResourceKvp(K.MILEAGE_IMPORT_KVP, '1')
    status.imported = imported
    if imported > 0 then
        DisDev.info(('mileage: %d counters saved by esx_hud taken once'):format(imported))
    end
end

---Creates the table (once), imports the history (first start), purges, counts, then starts counting. At start and
---when oxmysql starts again.
function Mileage.start()
    CreateThread(function()
        if GetResourceState('oxmysql') ~= 'started' then
            status.db = false
            DisDev.warn('mileage off: oxmysql is not started')
            Mileage.apply()
            return
        end
        local ok = Fw.db(CREATE) ~= nil
        status.db = ok
        if not ok then
            DisDev.warn(('mileage off: the table %s could not be created'):format(TABLE))
        else
            local done, err = pcall(importHistory)
            if not done then
                logOnce('import failed', err)
            end
            done, err = pcall(purge)
            if not done then
                logOnce('purge failed', err)
            end
            local list = Fw.db(('SELECT COUNT(*) AS n FROM `%s`'):format(TABLE))
            status.count = list and list[1] and math.tointeger(tonumber(list[1].n)) or nil
            recountAt = GetGameTimer() + K.MILEAGE_RECOUNT_MS
        end
        Mileage.apply()
    end)
end

---oxmysql stopped: nothing can be read or written any more (the metres stay in memory until it is back).
function Mileage.dbStopped()
    status.db = false
    generation = generation + 1
    expireFlights()
    Mileage.apply()
end

---Resource stopping: the metres not sent yet go once, without waiting.
function Mileage.stop()
    Mileage.save(true)
    status.active = false
end

---@return table { db, other, relay, active, count, purgeHeld, imported }
function Mileage.status()
    return status
end

---------------------------------------------------------------- reading and corrections (exports, admin tool)

---Value of the other counter (relay), kept K.MILEAGE_RELAY_MS per plate.
---@param key string
---@return number?
local function relayKm(key)
    local hit = relayCache.get(key)
    local now = GetGameTimer()
    if hit and now - hit.at < K.MILEAGE_RELAY_MS then
        return hit.km or nil -- false = unknown plate: absent from the answer
    end
    local km = status.other and MileageCompat.readKm(status.other, key) or nil
    relayCache.set(key, { km = km or false, at = now })
    return km
end

---@param key string
---@return boolean the base said « no row » a moment ago
local function knownAbsent(key)
    local untilAt = absent.get(key)
    return untilAt ~= nil and GetGameTimer() < untilAt
end

---km of a plate (one decimal), reading the base when it is not in memory (inside a thread only). nil = unknown.
---A row read here counts nothing by itself: the ownership is checked before a vehicle with this plate counts.
---@param plate any
---@return number?
function Mileage.read(plate)
    local key = plateKey(plate)
    if not key then
        return nil
    end
    if status.relay then
        return relayKm(key)
    end
    if status.db ~= true then
        return nil
    end
    local entry = plates[key]
    if entry then
        return kmOf(total(entry))
    end
    if knownAbsent(key) or not coroutine.isyieldable() then
        return nil
    end
    local row = readRow(key)
    if row == false then
        absent.set(key, GetGameTimer() + K.MILEAGE_ABSENT_MS)
    end
    if not row then
        return nil
    end
    entry = plates[key] or newEntry(row.model, row.metres, false)
    plates[key] = entry
    return kmOf(total(entry))
end

---Model of the counter of this plate (ChangePlate: a counter of the old plate with the same model links it to the
---new one). Inside a thread only.
---@param plate any
---@return integer|false|nil model; false = no counter; nil = unknown (base not ready, no answer)
function Mileage.modelOf(plate)
    local key = plateKey(plate)
    if not key then
        return false
    end
    local entry = plates[key]
    if entry then
        return entry.model
    end
    if status.db ~= true or not coroutine.isyieldable() then
        return nil
    end
    local row = readRow(key)
    if row == nil then
        return nil
    end
    return row and row.model or false
end

---km of up to K.MILEAGE_BATCH plates: { [plate as given] = km }, unknown plates absent. One query for those not in
---memory.
---@param list any
---@return table<string, number>
function Mileage.readMany(list)
    local out = {}
    if type(list) ~= 'table' or (status.db ~= true and not status.relay) then
        return out
    end
    local missing, asked = {}, {}
    local yieldable = coroutine.isyieldable()
    for i = 1, math.min(#list, K.MILEAGE_BATCH) do
        local given = list[i]
        local key = plateKey(given)
        if key then
            if status.relay then
                out[given] = relayKm(key)
                if yieldable and i % 25 == 0 then
                    Wait(0) -- slice: exports of another resource spread over several ticks
                end
            elseif plates[key] then
                out[given] = kmOf(total(plates[key]))
            elseif not asked[key] and not knownAbsent(key) then
                asked[key] = given
                missing[#missing + 1] = key
            end
        end
    end
    if missing[1] and not status.relay and yieldable then
        local rows = Fw.db(
            ('SELECT `plate`, `model`, `metres` FROM `%s` WHERE `plate` IN (%s)'):format(TABLE, marks(#missing)),
            missing
        )
        if rows then
            local found = {}
            for _, r in ipairs(rows) do
                local key = plateKey(r.plate)
                if key and asked[key] then
                    found[key] = true
                    local model = (math.tointeger(tonumber(r.model)) or 0) & 0xFFFFFFFF
                    local entry = plates[key] or newEntry(model, tonumber(r.metres) or 0, false)
                    plates[key] = entry
                    out[asked[key]] = kmOf(total(entry))
                end
            end
            local untilAt = GetGameTimer() + K.MILEAGE_ABSENT_MS
            for _, key in ipairs(missing) do
                if not found[key] then
                    absent.set(key, untilAt)
                end
            end
        end
    end
    return out
end

---Sets the counter of an owned vehicle (km, 0 - K.MILEAGE_MAX_KM). Traced. Inside a thread only.
---@param plate any
---@param km any
---@param by string who: the calling resource, or 'admin:<name>'
---@param actor integer? source of the admin (journal)
---@return boolean ok
---@return string? code 'off' | 'relay' | 'invalid' | 'not_owned' | 'busy' | 'unknown' | 'no_thread'
---@return number? from km before
function Mileage.set(plate, km, by, actor)
    local key = plateKey(plate)
    local value = tonumber(km)
    if not key or not value or value ~= value or value < 0 or value > K.MILEAGE_MAX_KM then
        return false, 'invalid'
    end
    if status.relay then
        return false, 'relay'
    end
    if not status.active then
        return false, 'off'
    end
    if not coroutine.isyieldable() then
        return false, 'no_thread'
    end
    local model = Fw.ownedPlateModel(key)
    if model == nil then
        return false, 'unknown'
    end
    if not model then
        return false, 'not_owned'
    end
    if not lock(key) then
        return false, 'busy'
    end
    local ok, a, b, c = pcall(function()
        local entry = plates[key]
        if not settled(entry) then
            return false, 'busy'
        end
        local from = 0
        if entry then
            from = kmOf(total(entry))
        else
            local row = readRow(key)
            from = row and kmOf(row.metres) or 0
        end
        local metres = math.floor(value * 1000 + 0.5)
        local res = writeAndWait(
            ('INSERT INTO `%s` (`plate`, `model`, `metres`) VALUES (?, ?, ?) '):format(TABLE)
                .. 'ON DUPLICATE KEY UPDATE `model` = VALUES(`model`), `metres` = VALUES(`metres`)',
            { key, model, metres }
        )
        if res == nil then
            plates[key] = nil -- no answer at all: read again from the base at the next use (never a wrong memory)
            return false, 'unknown'
        end
        if not res then
            return false, 'unknown'
        end
        plates[key] = newEntry(model, metres, true)
        absent.remove(key)
        for _, t in pairs(tracked) do
            if t.plate == key then
                t.km = nil -- the driven vehicle shows the new value at the next sample
            end
        end
        local to = kmOf(metres)
        Fw.audit(actor or 0, 'mileage_set', { plate = key, from = from, to = to, by = by })
        DisDev.callHookLater('OnVehicleEvent', 'mileage_set', { plate = key, from = from, to = to, by = by })
        return true, nil, from
    end)
    busy[key] = nil
    if not ok then
        logOnce('set failed', a)
        return false, 'unknown'
    end
    return a, b, c
end

---Moves the counter of a plate to a new plate (plate changed by another script). The new plate must be owned with the
---model of the counter and have no counter yet. Traced. Inside a thread only.
---@param oldPlate any
---@param newPlate any
---@param by string calling resource
---@param replace boolean? ChangePlate: a counter left under the new plate (a vehicle gone since) is replaced
---@return boolean ok
---@return string? code 'off' | 'invalid' | 'exists' | 'not_found' | 'not_owned' | 'busy' | 'unknown' | 'no_thread'
function Mileage.rename(oldPlate, newPlate, by, replace)
    local from, to = plateKey(oldPlate), plateKey(newPlate)
    if not from or not to or from == to then
        return false, 'invalid'
    end
    if not status.active then
        return false, 'off'
    end
    if not coroutine.isyieldable() then
        return false, 'no_thread'
    end
    if not lock(from) then
        return false, 'busy'
    end
    if not lock(to) then
        busy[from] = nil
        return false, 'busy'
    end
    local ok, a, b = pcall(function()
        local entry = plates[from]
        if not settled(entry) then
            return false, 'busy'
        end
        local target = plates[to] or readRow(to)
        if target == nil then
            return false, 'unknown'
        end
        if target and not replace then
            return false, 'exists'
        end
        local row = readRow(from)
        if row == nil then
            return false, 'unknown'
        end
        if not row then
            return false, 'not_found'
        end
        local owned = Fw.ownedPlateModel(to)
        if owned == nil then
            return false, 'unknown'
        end
        if owned ~= row.model then
            return false, 'not_owned'
        end
        -- TODO(port): QBCore plates of player_vehicles are not unique: replace only when no other owned row (other
        -- model or owner) carries the new plate
        if target then -- replace: the new plate now belongs to this vehicle, its old counter goes
            local gone = writeAndWait(('DELETE FROM `%s` WHERE `plate` = ?'):format(TABLE), { to })
            if not gone then
                plates[to] = nil
                return false, 'unknown'
            end
            plates[to] = nil
        end
        local add = entry and entry.model == row.model and math.floor(entry.pending) or 0
        local res = writeAndWait(
            ('UPDATE `%s` SET `plate` = ?, `metres` = LEAST(`metres` + ?, %d) WHERE `plate` = ?'):format(
                TABLE,
                MAX_METRES
            ),
            { to, add, from }
        )
        if res == nil then
            -- no answer at all: the rename may still land; both plates are read again from the base at the next use
            -- (their metres not sent yet are dropped: never written under a plate that may no longer exist)
            plates[from], plates[to] = nil, nil
            return false, 'unknown'
        end
        if not res then
            return false, 'unknown'
        end
        if (math.tointeger(tonumber(res.affectedRows)) or 0) < 1 then
            return false, 'not_found'
        end
        plates[from] = nil
        local moved = newEntry(row.model, math.min(MAX_METRES, row.metres + add), true)
        moved.pending = entry and entry.model == row.model and math.max(0.0, entry.pending - add) or 0.0
        plates[to] = moved
        absent.remove(to)
        refused[from .. '|' .. row.model] = GetGameTimer() + K.MILEAGE_NOT_OWNED_MS
        if renamedCount >= 500 then
            renamed, renamedCount = {}, 0 -- bounded: older renames only mattered for entities spawned before them
        end
        renamed[from], renamedCount = to, renamedCount + 1
        Fw.audit(0, 'mileage_rename', { from = from, to = to, by = by })
        DisDev.callHookLater('OnVehicleEvent', 'mileage_rename', { from = from, to = to, by = by })
        return true
    end)
    busy[from], busy[to] = nil, nil
    if not ok then
        logOnce('rename failed', a)
        return false, 'unknown'
    end
    return a, b
end

---------------------------------------------------------------- exports (docs/API-COMPAT.md › Mileage), server only

exports('GetMileage', function(plate)
    return Mileage.read(plate)
end)
exports('GetMileages', function(list)
    return Mileage.readMany(list)
end)
exports('SetMileage', function(plate, km)
    local ok, code = Mileage.set(plate, km, GetInvokingResource() or 'unknown')
    return ok, code
end)
exports('RenamePlate', function(oldPlate, newPlate)
    return Mileage.rename(oldPlate, newPlate, GetInvokingResource() or 'unknown')
end)

-- a scheduled restart or a stop of txAdmin: the metres are sent before (local events of the server only); the final
-- send happens once (serverShuttingDown, then onResourceStop sends nothing more)
AddEventHandler('txAdmin:events:scheduledRestart', function(data)
    if type(data) == 'table' and tonumber(data.secondsRemaining) == 60 then
        CreateThread(function()
            Mileage.save()
        end)
    end
end)
AddEventHandler('txAdmin:events:serverShuttingDown', function()
    Mileage.save(true)
end)
