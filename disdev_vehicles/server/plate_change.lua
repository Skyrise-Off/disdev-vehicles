-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- A plate changed by another resource (docs/API-COMPAT.md › Plate change). Server export
-- ChangePlate(oldPlate, newPlate, vehicle?) is called AFTER the change is written in the framework table: the new plate
-- is owned with the model, the old one no longer is. Only the resources of the setting Keys.plateCallers may call it
-- (/disdev, the DisDev garage script by default), and the change must be LINKED to the old plate (audit 18/12): a vehicle proven
-- under the old plate, a counter of the old plate with the same model, or the same owner as the old plate had just
-- before; else 'not_linked'. Everything of ours follows, in this order:
--   1. the move is recorded (table disdev_vehicle_plate_moves: old plate + model -> new plate, date, caller, storage
--      still to move);
--   2. the live vehicle, only when it is PROVEN under the old plate (given, else the only such vehicle): proven under
--      its new plate, noted plate, lock memories and mileage memory moved, then its plate is set by the server. The old
--      plate stays valid K.PLATE_TRANSIT_MS while the clients receive the new one: nothing is flagged as a forged plate.
--      A copy that was never proven gets nothing (the change in the base still follows);
--   3. the mileage counter moves (logic of RenamePlate, journal line mileage_rename);
--   4. the trunk storage of ours (trunkx_<plate>) moves, all or nothing (Inv.moveStash). Until it has moved, the move
--      waits IN THE BASE (stash_pending, tried again at start and at each opening of the new storage) and the storage
--      of the old plate is never given to another vehicle. Not moved for sure = an « À traiter » line for the staff;
--   5. the keys: those of the connected players at once, the others (offline, stash, ground) at their first use or at
--      the connection of their player. Only keys of THAT model made BEFORE the move follow (metadata `issued`), along
--      changes of strictly increasing dates (never a loop). After K.PLATE_MOVE_DAYS an old key no longer follows and
--      opens nothing (the mark of the move is kept K.PLATE_MARK_DAYS). IsPlateRetired(plate, model) tells another
--      resource that an old plate still has keys that may follow (do not give it to that model for 90 days).
-- TODO(port): qb-inventory (keys metadata and storage move) answers 'unsupported' until the port.
local PlateChange = DisDev.module('PlateChange')
local Keys = DisDev.module('Keys')
local KeyRules = DisDev.module('KeyRules')
local Mileage = DisDev.module('Mileage')
local Trunks = DisDev.module('Trunks')
local TrunkActions = DisDev.module('TrunkActions')
local ProvenVehicles = DisDev.module('ProvenVehicles')
local Fw = DisDev.module('Fw')
local Inv = DisDev.module('Inv')
local K = DisDev.module('K')

local TABLE = 'disdev_vehicle_plate_moves'
local CREATE = ([[CREATE TABLE IF NOT EXISTS `%s` (
    `old_plate` VARCHAR(16) NOT NULL,
    `model` INT UNSIGNED NOT NULL,
    `new_plate` VARCHAR(16) NOT NULL,
    `moved_at` INT UNSIGNED NOT NULL,
    `by_resource` VARCHAR(64) NOT NULL DEFAULT '',
    `stash_pending` TINYINT(1) NOT NULL DEFAULT 0,
    PRIMARY KEY (`old_plate`, `model`),
    KEY `idx_moved` (`moved_at`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4]]):format(TABLE)
local DAY_S = 86400
local SWEEP_S = 3600 -- marks older than K.PLATE_MARK_DAYS leave the memory at most once an hour
local TODO_STASH = 'plate_stash_not_moved'

local ready = false
local moves = {} ---@type table<string, { to: string, at: integer }> 'OLD|model' -> new plate, unix time of the move
local count = 0
local busy = {} ---@type table<string, boolean> plate being changed
-- storages still to move (in the base too): new plate -> { from, model, stuck? }; old plate -> new plate
local stashLater = {} ---@type table<string, { from: string, model: integer, failed: boolean?, stuck: boolean?, code: string? }>
local pendingFrom = {} ---@type table<string, string>
local pendingCount = 0
local sweptAt = 0
local following, followAgain = false, false

---@param plate string
---@param model integer
---@return string
local function moveKey(plate, model)
    return plate .. '|' .. model
end

---@return integer
local function maxAge()
    return K.PLATE_MOVE_DAYS * DAY_S
end

---@return integer
local function markAge()
    return K.PLATE_MARK_DAYS * DAY_S
end

---A new plate as a plate change may set it: trimmed, upper case, single spaces, 1 to 8 characters among A-Z, 0-9 and
---space. nil = refused (never converted: accents and symbols are the job of the input field).
---@param plate any
---@return string?
function PlateChange.newPlate(plate)
    if type(plate) ~= 'string' or #plate > 32 then
        return nil
    end
    local p = plate:upper():gsub('^%s+', ''):gsub('%s+$', ''):gsub(' +', ' ')
    if p == '' or #p > 8 or not p:match('^[A-Z0-9 ]+$') then
        return nil
    end
    return p
end

---Is there any plate change to follow or mark? (Keys.follow: no work per key in the usual case)
---@return boolean
function PlateChange.any()
    return count > 0
end

---The plate a key of (plate, model) made at `issued` carries now. Successive changes are followed only along strictly
---increasing dates and never twice through the same plate (a loop or a rewritten round trip stops the chain).
---@param plate string normalised
---@param model integer normalised
---@param issued integer? unix time the key was made (nil = a key older than this feature)
---@return string? plate the new plate, nil when it does not move
---@return boolean? void true = a change of its vehicle is older than K.PLATE_MOVE_DAYS: this old key opens nothing
function PlateChange.follow(plate, model, issued)
    if count == 0 then
        return nil
    end
    local now, current, last = os.time(), plate, math.mininteger
    local seen = { [plate] = true }
    for _ = 1, K.PLATE_MOVE_MAX_HOPS do
        local m = moves[moveKey(current, model)]
        if not m or (issued and issued > m.at) or m.at <= last then
            break -- no move, a key made after it (another vehicle took the plate), or dates going back
        end
        if now - m.at > maxAge() then
            return nil, true -- its vehicle left this plate long ago: never the vehicle that took it since
        end
        current, last = m.to, m.at
        if seen[current] then
            break -- back on a plate already passed (a round trip): the dates already stop any loop, kept as a guard
        end
        seen[current] = true
    end
    return current ~= plate and current or nil
end

---Export IsPlateRetired(plate, model): this old plate still has keys of this model that may follow its change.
---@param plate any
---@param model any
---@return boolean
function PlateChange.isRetired(plate, model)
    local p, m = KeyRules.plate(plate), KeyRules.model(model)
    local entry = p and m and moves[moveKey(p, m)]
    return entry ~= nil and os.time() - entry.at <= maxAge()
end

---Is the storage of this plate part of a move still waiting? (old or new plate: never opened as ours meanwhile)
---@param plate string
---@return boolean
function PlateChange.stashBlocked(plate)
    -- both sides wait: the old storage (its things) and the new one (nothing may be put in before the move)
    return pendingFrom[plate] ~= nil or stashLater[plate] ~= nil
end

---@param plate string
---@return boolean
local function lock(plate)
    if busy[plate] then
        return false
    end
    busy[plate] = true
    return true
end

---May this resource change plates? (setting Keys.plateCallers, closed list)
---@param by string
---@return boolean
local function callerAllowed(by)
    local name = by:lower()
    for _, allowed in ipairs(DisDev.S.Keys.plateCallers or {}) do
        if allowed == name then
            return true
        end
    end
    return false
end

---The live vehicle of this change, only when it is PROVEN under the old plate (or, for a retry of a change already
---recorded, under the new one), of this model and not made by a client: the one given, else the only one out.
---@param given any entity or network id (nil = search)
---@param old string
---@param new string
---@param model integer
---@param retry boolean this exact change is already recorded
---@return integer|false|nil entity; false = the given value is not a vehicle; nil = no proven vehicle out
local function vehicleOf(given, old, new, model, retry)
    local function fits(entity)
        if (GetEntityModel(entity) & 0xFFFFFFFF) ~= model or TrunkActions.clientMade(entity) then
            return false
        end
        local proven = ProvenVehicles.plateOf(entity)
        return proven == old or (retry and proven == new)
    end
    if given ~= nil then
        local entity = Keys.vehicleFrom(given)
        if not entity then
            return false
        end
        return fits(entity) and entity or nil -- a copy that was never proven gets nothing
    end
    local found
    for _, vehicle in
        ipairs(GetAllVehicles() --[[@as integer[] ]])
    do
        if DoesEntityExist(vehicle) and fits(vehicle) then
            if found then
                return nil -- two proven vehicles: none is trusted
            end
            found = vehicle
        end
    end
    return found
end

---Proof that the new plate is the vehicle of the old one (audit 18/12, never only « the old plate is free »).
---@param old string
---@param new string
---@param model integer
---@param entity integer? vehicle proven under the old plate (vehicleOf)
---@param oldOwner string? owner the cache read for the old plate just before the change (Fw.forgetPlate)
---@param retry boolean
---@return boolean linked
---@return string? code 'not_linked' | 'unknown'
local function linkOf(old, new, model, entity, oldOwner, retry)
    if retry then
        return true -- this exact change was linked when it was recorded
    end
    local counter = Mileage.modelOf(old)
    if counter and counter ~= model and not entity then
        return false, 'not_linked' -- the counter of the old plate is another vehicle
    end
    if entity or (counter and counter == model) then
        return true
    end
    local unknown = counter == nil
    if oldOwner then
        local newOwner = Fw.vehicleOwner(new)
        if newOwner == oldOwner then
            return true
        end
        unknown = unknown or newOwner == nil
    end
    return false, unknown and 'unknown' or 'not_linked'
end

---One line for the staff while storages could not follow their vehicle (ids in the console).
local function updateTodo()
    local waiting = 0
    for _, later in pairs(stashLater) do
        if later.failed then
            waiting = waiting + 1
        end
    end
    if waiting == 0 then
        Fw.resolveTodo(TODO_STASH)
        return
    end
    Fw.todo({
        key = TODO_STASH,
        severity = 'warning',
        title = locale('todo_plate_stash'),
        text = locale('todo_plate_stash_text', waiting),
        link = { module = Fw.MODULE_ID, section = 'keys' },
    })
end

---@param old string
---@param new string
---@param model integer
local function forgetPending(old, new, model)
    if stashLater[new] then
        stashLater[new] = nil
        pendingCount = pendingCount - 1
    end
    if pendingFrom[old] == new then
        pendingFrom[old] = nil
    end
    Fw.dbAsync(
        ('UPDATE `%s` SET `stash_pending` = 0 WHERE `old_plate` = ? AND `model` = ?'):format(TABLE),
        { old, model }
    )
end

---@param old string
---@param new string
---@param model integer
local function keepPending(old, new, model)
    if not stashLater[new] then
        pendingCount = pendingCount + 1
    end
    stashLater[new] = stashLater[new] or { from = old, model = model }
    pendingFrom[old] = new
end

---Moves the trunk storage of ours. Not moved = kept waiting (in the base too); 'stuck' (the undo of a failed move
---failed) is never tried again by itself.
---@param old string
---@param new string
---@param model integer
local function moveStash(old, new, model)
    local moved, code = TrunkActions.movePlate(old, new, model)
    if moved == true then
        forgetPending(old, new, model)
        updateTodo()
        return
    end
    keepPending(old, new, model)
    if moved == false then
        local later = stashLater[new]
        local again = later.failed and later.code == code
        later.failed, later.stuck, later.code = true, code == 'stuck', code
        if again then
            return -- already said (console and « À traiter »): never a line at each opening
        end
        Fw.log('warn', 'plate_stash_not_moved', {
            from = K.STASH_PREFIX .. old,
            to = K.STASH_PREFIX .. new,
            model = model,
            owner = Fw.vehicleOwner(new) or nil,
            code = code,
        })
        updateTodo()
    end
end

---Opening of the storage of a vehicle with this plate: a move that could not be done yet is tried now.
---@param plate string
function PlateChange.retryStash(plate)
    local later = stashLater[plate]
    if later and not later.stuck then
        moveStash(later.from, plate, later.model)
    end
end

---The keys of the connected players follow at once (spread over ticks). One pass at a time: a change during a pass
---asks for one more pass after it.
local function followOnline()
    if not Keys.active() then
        return
    end
    if following then
        followAgain = true
        return
    end
    following = true
    CreateThread(function()
        repeat
            followAgain = false
            for i, src in ipairs(GetPlayers()) do
                if not DisDev.running then
                    break
                end
                local id = math.tointeger(tonumber(src))
                if id and GetPlayerPed(id) ~= 0 then
                    Keys.slotsByPlate(id) -- reads the keys: those of a moved plate are rewritten
                end
                if i % K.PLATE_FOLLOW_BATCH == 0 then
                    Wait(0) -- slice: next players of a finished list at the next tick
                end
            end
        until not followAgain or not DisDev.running
        following = false
    end)
end

---ox_inventory (re)started: the storages still to move are tried again.
function PlateChange.retryAll()
    for new, later in pairs(stashLater) do
        if not later.stuck then
            moveStash(later.from, new, later.model)
        end
    end
end

---A character was loaded: his keys of a moved plate follow.
---@param source integer
function PlateChange.onLoaded(source)
    if count > 0 and Keys.active() then
        CreateThread(function()
            Keys.slotsByPlate(source)
        end)
    end
end

---Export ChangePlate. Inside a thread only (the base is read).
---@param oldPlate any
---@param newPlate any
---@param vehicle any entity or network id of the vehicle out, nil = searched
---@param by string? calling resource
---@return boolean ok
---@return string? code 'invalid' | 'not_allowed' | 'not_owned' | 'not_linked' | 'busy' | 'off' | 'unknown' |
---'unsupported' | 'no_thread'
function PlateChange.change(oldPlate, newPlate, vehicle, by)
    local old, new = KeyRules.plate(oldPlate), PlateChange.newPlate(newPlate)
    if type(by) ~= 'string' or not old or not new or old == new then
        return false, 'invalid'
    end
    if vehicle ~= nil and not math.tointeger(vehicle) then
        return false, 'invalid'
    end
    if not DisDev.running then
        return false, 'off'
    end
    if not callerAllowed(by) then
        Fw.audit(0, 'plate_change_refused', { by = by, from = old, to = new })
        return false, 'not_allowed'
    end
    if not Inv.plateMoveSupported() then
        return false, 'unsupported'
    end
    if not coroutine.isyieldable() then
        return false, 'no_thread'
    end
    if not ready then
        return false, 'unknown'
    end
    if pendingCount >= K.PLATE_STASH_PENDING_MAX then
        DisDev.warn(('plate change refused: %d trunk storages still wait to be moved'):format(pendingCount))
        return false, 'busy'
    end
    if not lock(old) then
        return false, 'busy'
    end
    if not lock(new) then
        busy[old] = nil
        return false, 'busy'
    end
    local ok, a, b = pcall(function()
        -- the change must be in the base already: new plate owned with its model, old plate owned by nobody
        local oldOwner = Fw.forgetPlate(old) -- what the cache knew of the old plate just before
        Fw.forgetPlate(new)
        local model = Fw.ownedPlateModel(new)
        if model == nil then
            return false, 'unknown'
        end
        if not model then
            return false, 'not_owned'
        end
        local stillOld = Fw.ownedPlateModel(old)
        if stillOld == nil then
            return false, 'unknown'
        end
        if stillOld then
            return false, 'not_owned' -- the old plate is still a saved vehicle: nothing moved in the base
        end
        model = model & 0xFFFFFFFF
        -- a retry of this exact change (a step answered busy / unknown), never a new change after a round trip
        local known, back = moves[moveKey(old, model)], moves[moveKey(new, model)]
        -- (only shortly after it: later, the link is proven again)
        local retry = known ~= nil
            and known.to == new
            and not (back and back.at > known.at)
            and os.time() - known.at <= K.PLATE_RETRY_S
        local entity = vehicleOf(vehicle, old, new, model, retry)
        if entity == false then
            return false, 'invalid'
        end
        local linked, why = linkOf(old, new, model, entity, oldOwner, retry)
        if not linked then
            if why == 'not_linked' then
                Fw.audit(0, 'plate_change_refused', { by = by, from = old, to = new, code = why })
            end
            return false, why
        end
        local now = retry and known.at or os.time()
        local saved = Fw.db(
            ('INSERT INTO `%s` (`old_plate`, `model`, `new_plate`, `moved_at`, `by_resource`, `stash_pending`) '):format(
                TABLE
            )
                .. 'VALUES (?, ?, ?, ?, ?, 1) ON DUPLICATE KEY UPDATE `new_plate` = VALUES(`new_plate`), '
                .. '`moved_at` = VALUES(`moved_at`), `by_resource` = VALUES(`by_resource`), `stash_pending` = 1',
            { old, model, new, now, by:sub(1, 64) }
        )
        if not saved then
            return false, 'unknown'
        end
        if not moves[moveKey(old, model)] then
            count = count + 1
        end
        moves[moveKey(old, model)] = { to = new, at = now }
        keepPending(old, new, model)
        if entity then
            entity = vehicleOf(entity, old, new, model, true) or nil -- read again after the write (gone, handle reused)
        end
        -- the vehicle out: every memory first, then its plate (the clients receive it a moment later)
        if entity then
            ProvenVehicles.setTransit(entity, old)
            ProvenVehicles.prove(entity, new)
            Trunks.renote(entity, old, new)
            Keys.renote(entity, new)
            Mileage.renote(entity, new)
            SetVehicleNumberPlateText(entity, new)
        end
        moveStash(old, new, model)
        local mok, mcode = Mileage.rename(old, new, by, true)
        if not mok and (mcode == 'busy' or mcode == 'unknown') then
            Fw.log('warn', 'plate_mileage_not_moved', { from = old, to = new, code = mcode })
            return false, mcode -- the caller tries again: every step above is idempotent
        end
        followOnline()
        Fw.audit(0, 'plate_changed', { from = old, to = new, model = model, by = by })
        DisDev.callHookLater('OnVehicleEvent', 'plate_changed', { old = old, new = new, model = model })
        TriggerEvent('disdev_vehicles:plateChanged', old, new, model)
        return true
    end)
    busy[old], busy[new] = nil, nil
    if not ok then
        Fw.log('warn', 'plate_change_failed', { error = tostring(a) })
        return false, 'unknown'
    end
    return a, b
end

---Marks older than K.PLATE_MARK_DAYS leave the memory (main SWEEP, at most once an hour).
function PlateChange.sweep()
    local now = os.time()
    if now - sweptAt < SWEEP_S then
        return
    end
    sweptAt = now
    for key, m in pairs(moves) do
        if now - m.at > markAge() then
            moves[key] = nil
            count = count - 1
        end
    end
end

---Creates the table (once), forgets the marks older than K.PLATE_MARK_DAYS (never a storage still to move) and loads
---the others, newest first. At start and when oxmysql starts again.
function PlateChange.start()
    CreateThread(function()
        if GetResourceState('oxmysql') ~= 'started' or Fw.db(CREATE) == nil then
            ready = false
            return
        end
        local since = os.time() - markAge()
        Fw.db(('DELETE FROM `%s` WHERE `moved_at` < ? AND `stash_pending` = 0'):format(TABLE), { since })
        local list = Fw.db(
            ('SELECT `old_plate` AS o, `model` AS m, `new_plate` AS n, `moved_at` AS a, `stash_pending` AS p FROM `%s` '):format(
                TABLE
            ) .. 'WHERE `moved_at` >= ? OR `stash_pending` = 1 ORDER BY `moved_at` DESC LIMIT ?',
            { since, K.PLATE_MOVES_MAX }
        )
        if not list then
            ready = false
            return
        end
        if #list >= K.PLATE_MOVES_MAX then
            DisDev.warn(('plate changes: only the newest %d are kept in memory'):format(K.PLATE_MOVES_MAX))
        end
        moves, count, stashLater, pendingFrom, pendingCount = {}, 0, {}, {}, 0
        for _, r in ipairs(list) do
            local o, m, n = KeyRules.plate(r.o), KeyRules.model(r.m), KeyRules.plate(r.n)
            local at = math.tointeger(tonumber(r.a))
            if o and m and n and at then
                if not moves[moveKey(o, m)] then
                    count = count + 1
                end
                moves[moveKey(o, m)] = { to = n, at = at }
                if tonumber(r.p) == 1 or r.p == true then
                    keepPending(o, n, m)
                end
            end
        end
        sweptAt = os.time()
        ready = true
        PlateChange.retryAll() -- storages that could not follow before the restart
    end)
end

---oxmysql stopped: no change can be recorded until it is back (the moves already loaded still apply).
function PlateChange.dbStopped()
    ready = false
end

---------------------------------------------------------------- exports (docs/API-COMPAT.md › Plate change), server only

exports('ChangePlate', function(oldPlate, newPlate, vehicle)
    return PlateChange.change(oldPlate, newPlate, vehicle, GetInvokingResource())
end)
exports('IsPlateRetired', function(plate, model)
    return PlateChange.isRetired(plate, model)
end)
