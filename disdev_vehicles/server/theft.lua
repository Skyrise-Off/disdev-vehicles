-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Break in of a locked vehicle (decision of 13/12). The client only asks; the server reads everything again at each
-- step (player on foot, alive, free, near, same instance, the vehicle locked and not excluded, its generation, the
-- item, the time spent) and unlocks the vehicle itself:
--   theft:begin(netId, method)   'smash': the vehicle becomes « breakable » (7) for the entry of the thief, the alarm
--                                sounds, the police is told, a new vehicle starts its tracker;
--                                'pick' / 'clone': a token for one action (one per player), ended by theft:finish;
--   theft:finish(token, won, cancelled)  lock pick: the lock game won, never faster than its rounds, then the roll of
--                                the server (Theft.pickChance); key cloned (new vehicle): unlocked (1), tracker on;
--   theft:normalise(netId)       F on a car the game left « breakable » (7): locked (2), the handle is pulled;
--   theft:glass(netId)           the window of a smash just broke on the client of the thief: the alarm sounds a moment
--                                later (never before the glass; at the latest K.THEFT_ALARM_MAX_MS after the choice).
-- part 'trunk' (Theft.trunk): the same choices at a locked trunk open the trunk only ('force' instead of 'smash': a
-- gesture, then the alarm); the doors stay locked. Theft.npc / Theft.players: which vehicles may be broken into
-- (a vehicle of a player = owned, or with a key; unknown owner = refused).
-- Beacon: the vehicle of a running tracker carries K.STATE_BEACON ('idle' / 'active', written on change only) for the
-- HUD of its occupants (display only).
-- The class of a vehicle comes from server/model_classes.lua (GetVehicleClass is a client native); an addon model is
-- « new » unless Theft.oldModels says otherwise.
-- Trackers: one per stolen new vehicle (K.TRACKERS_PER_PLAYER per thief), for Theft.trackerMinutes; every few
-- seconds, while the vehicle is slower than Theft.trackerSpeed, its position goes to the police (server/police.lua).
-- A loop runs only while a tracker runs.
local Theft = DisDev.module('Theft')
local TheftRules = DisDev.module('TheftRules')
local ModelClasses = DisDev.module('ModelClasses')
local Settings = DisDev.module('Settings')
local Keys = DisDev.module('Keys')
local KeyRules = DisDev.module('KeyRules')
local Trunks = DisDev.module('Trunks')
local Police = DisDev.module('Police')
local Rate = DisDev.module('Rate')
local Fw = DisDev.module('Fw')
local Inv = DisDev.module('Inv')
local K = DisDev.module('K')

local METHODS =
    { doors = { smash = true, pick = true, clone = true }, trunk = { force = true, pick = true, clone = true } }
local SETTING_OF = { smash = 'smash', force = 'smash', pick = 'pick', clone = 'clone' } -- method -> setting that allows it
local ITEM_SETTING = { pick = 'pickItem', clone = 'clonerItem' } -- method -> setting naming the item it needs
local MISSING_ITEM = { pick = 'theft_need_pick', clone = 'theft_need_cloner' } -- method -> refusal without the item

local tokens = {} ---@type table<string, table> token -> { source, entity, netId, method, at, generation, minMs }
local tokenOf = {} ---@type table<integer, string> source -> his open token (one at a time)
local busy = {} ---@type table<integer, integer> entity -> source breaking into it now
local smashed = {} ---@type table<integer, integer> entity -> end of its « breakable » window (game timer)
local lastSmash = {} ---@type table<integer, integer> source -> time of his last smashed window
local alarms = {} ---@type table<integer, { thief: integer, gen: integer }> entity -> alarm waiting for the glass
local alarmGen = 0
local excluded = {} ---@type table<integer, boolean> entities excluded by another resource (export SetTheftExcluded)
local trackers, trackerCount, nextTracker = {}, 0, 0 ---@type table<integer, table>, integer, integer
local looping = false

---@param source integer
---@return boolean
local function enabled(source)
    return DisDev.running and DisDev.S.Theft.enabled and math.type(source) == 'integer' and source > 0
end

---Locked by a key or by the game. The « breakable » state we set for a smash (7) is not a lock any more.
---@param entity integer
---@return boolean
local function isLocked(entity)
    if smashed[entity] then
        return false
    end
    local status = GetVehicleDoorLockStatus(entity)
    return Keys.isLocked(entity) or (status ~= 0 and status ~= K.LOCK_UNLOCKED) -- 8: the doors stay locked
end

---Excluded from theft: a model of Theft.excludedModels, or a vehicle marked by another resource (showroom…).
---@param entity integer
---@return boolean
function Theft.isExcluded(entity)
    if excluded[entity] or Settings.hasModel(DisDev.S.Theft.excludedModels, GetEntityModel(entity)) then
        return true
    end
    -- the state bag is trusted only when clients cannot write it (lesson of 29/11); else our table alone
    return GetConvar('sv_stateBagStrictMode', 'false') == 'true' and Entity(entity).state[K.STATE_NO_THEFT] == true
end

---The vehicle behind a netId of the client, checked against the player: alive, free, on foot, same instance, near.
---@param source integer
---@param netId any
---@param max number
---@return integer? entity
---@return string? err
local function vehicleFor(source, netId, max)
    local id = math.tointeger(netId)
    local ped = GetPlayerPed(source)
    if not id or id < 1 or id > 65535 or ped == 0 then
        return nil, 'err_generic'
    end
    local entity = NetworkGetEntityFromNetworkId(id)
    if entity == 0 or not DoesEntityExist(entity) or GetVehicleType(entity) ~= 'automobile' then
        return nil, 'err_generic'
    end
    if GetPlayerRoutingBucket(source) ~= GetEntityRoutingBucket(entity) or GetVehiclePedIsIn(ped, false) ~= 0 then
        return nil, 'err_too_far'
    end
    if #(GetEntityCoords(ped) - GetEntityCoords(entity)) > max then
        return nil, 'err_too_far'
    end
    return entity
end

---Dead, down or handcuffed: no break in (unknown = the health of the ped decides).
---@param source integer
---@return boolean
local function unable(source)
    local dead = Fw.isDead(source)
    if dead == nil then
        dead = GetEntityHealth(GetPlayerPed(source)) <= 0
    end
    return dead or Fw.isRestrained(source) == true
end

---@param entity integer
---@return string 'old' | 'new'
local function generationOf(entity)
    local model = GetEntityModel(entity)
    return TheftRules.generation(DisDev.S.Theft, model, ModelClasses.of(model))
end

---@param entity integer
---@return string
local function plateOf(entity)
    return DisDev.trimPlate(GetVehicleNumberPlateText(entity)) or '?'
end

---@param entity integer
---@return { x: number, y: number, z: number }
local function coordsOf(entity)
    local c = GetEntityCoords(entity)
    return { x = c.x + 0.0, y = c.y + 0.0, z = c.z + 0.0 }
end

---------------------------------------------------------------- trackers

---Beacon of a tracker for the HUD of the occupants (state bag written on change only, nil = no beacon).
---@param t table tracker
---@param value string? 'idle' | 'active'
local function setBeacon(t, value)
    if t.beacon == value then
        return
    end
    t.beacon = value
    if DoesEntityExist(t.entity) then
        Entity(t.entity).state:set(K.STATE_BEACON, value, true)
    end
end

---@param id integer
---@param t table
local function dropTracker(id, t)
    trackers[id], trackerCount = nil, trackerCount - 1
    setBeacon(t, nil)
    if t.shown then
        Police.tracker(id, nil, t.label, t.thief)
    end
end

local function trackerLoop()
    if looping then
        return
    end
    looping = true
    CreateThread(function()
        while next(trackers) and DisDev.running do
            Wait(K.TRACKER_TICK_MS)
            local now, limit = GetGameTimer(), DisDev.S.Theft.trackerSpeed / 3.6 -- km/h -> m/s
            for id, t in pairs(trackers) do
                if not (DoesEntityExist(t.entity) and now < t.untilAt and DisDev.S.Theft.tracker) then
                    dropTracker(id, t)
                elseif GetEntitySpeed(t.entity) < limit then
                    t.shown = true
                    setBeacon(t, 'active')
                    Police.tracker(id, coordsOf(t.entity), t.label, t.thief)
                else
                    setBeacon(t, 'idle')
                    if t.shown then
                        t.shown = false -- fast enough: the signal is lost until it slows down
                        Police.tracker(id, nil, t.label, t.thief)
                    end
                end
            end
        end
        looping = false
    end)
end

---Starts the tracker of a stolen new vehicle. A vehicle that already has one keeps it (time and thief renewed); a
---thief with K.TRACKERS_PER_PLAYER trackers loses his oldest one for this one.
---@param entity integer
---@param thief integer
function Theft.startTracker(entity, thief)
    local t = DisDev.S.Theft
    if not t.tracker then
        return
    end
    local untilAt = GetGameTimer() + t.trackerMinutes * 60000
    local oldestId, oldestAt, his = nil, math.huge, 0
    for id, tr in pairs(trackers) do
        if tr.entity == entity then
            tr.untilAt, tr.thief = untilAt, thief
            return
        end
        if tr.thief == thief then
            his = his + 1
            if tr.startedAt < oldestAt then
                oldestId, oldestAt = id, tr.startedAt
            end
        end
    end
    if his >= K.TRACKERS_PER_PLAYER and oldestId then
        dropTracker(oldestId, trackers[oldestId])
    end
    if trackerCount >= K.MAX_TRACKERS then
        return
    end
    nextTracker = nextTracker + 1
    trackers[nextTracker] = {
        entity = entity,
        thief = thief,
        startedAt = GetGameTimer(),
        untilAt = untilAt,
        label = locale('theft_tracker_label', plateOf(entity)),
        shown = false,
    }
    trackerCount = trackerCount + 1
    setBeacon(trackers[nextTracker], 'idle') -- on the HUD at once; the next pass says whether it sends
    trackerLoop()
end

---------------------------------------------------------------- break in

---Alarm for the players near the vehicle, and the police (Theft.police, at most K.THEFT_ALERTS_PER_MIN per thief).
---@param entity integer
---@param thief integer
---@param part? string 'doors' (default) | 'trunk'
local function alarm(entity, thief, part)
    local at, bucket = GetEntityCoords(entity), GetEntityRoutingBucket(entity)
    local netId = NetworkGetNetworkIdFromEntity(entity)
    local r2 = K.KEY_FX_RADIUS * K.KEY_FX_RADIUS
    for _, id in ipairs(GetPlayers()) do
        local src = math.tointeger(tonumber(id))
        local ped = src and GetPlayerPed(src) or 0
        if src and ped ~= 0 and GetPlayerRoutingBucket(src) == bucket then
            local d = GetEntityCoords(ped) - at
            if d.x * d.x + d.y * d.y + d.z * d.z <= r2 then
                TriggerClientEvent(K.EVENT .. 'theft:alarm', src, netId)
            end
        end
    end
    local t = DisDev.S.Theft
    if t.police and Rate.hit(thief, 'theft_alert', K.THEFT_ALERTS_PER_MIN, 60000) then
        local plate = plateOf(entity)
        Police.alert({
            ref = ('%d:%d'):format(netId, GetGameTimer()),
            title = locale('theft_alert_title'),
            message = locale(part == 'trunk' and 'theft_alert_trunk_text' or 'theft_alert_text', plate),
            coords = coordsOf(entity),
            plate = plate,
            seconds = t.alertSeconds,
        }, thief)
    end
end

---Waits (at most K.THEFT_STATUS_WAIT_MS) until the network owner applied the lock status.
---@param entity integer
---@param status integer
---@return boolean
local function waitStatus(entity, status)
    local untilAt = GetGameTimer() + K.THEFT_STATUS_WAIT_MS
    while GetGameTimer() < untilAt do
        if not DoesEntityExist(entity) then
            return false
        end
        if GetVehicleDoorLockStatus(entity) == status then
            return true
        end
        Wait(100)
    end
    return false
end

---« Briser la vitre »: the next entry of the thief smashes the window (the game does it), then the vehicle stays open.
---While the window is « breakable » the vehicle counts as open (no second smash, no second alert).
---@param source integer
---@param entity integer
local function smash(source, entity)
    smashed[entity] = GetGameTimer() + K.THEFT_SMASH_MS
    lastSmash[source] = GetGameTimer()
    Keys.forceStatus(entity, K.LOCK_BREAKABLE, source)
    waitStatus(entity, K.LOCK_BREAKABLE)
    -- the alarm sounds when the glass breaks (theft:glass from the thief), at the latest after K.THEFT_ALARM_MAX_MS: a
    -- modified client that never tells only delays it
    alarmGen = alarmGen + 1
    local gen = alarmGen
    alarms[entity] = { thief = source, gen = gen }
    SetTimeout(K.THEFT_ALARM_MAX_MS, function()
        Theft.soundAlarm(entity, gen)
    end)
    if generationOf(entity) == 'new' then
        Theft.startTracker(entity, source)
    end
    SetTimeout(K.THEFT_SMASH_MS, function()
        smashed[entity] = nil
        if DoesEntityExist(entity) and GetVehicleDoorLockStatus(entity) == K.LOCK_BREAKABLE then
            Keys.forceStatus(entity, K.LOCK_UNLOCKED, nil) -- nobody got in: the broken window leaves it open anyway
        end
    end)
end

---The alarm of a smashed window, once (gen = the smash it belongs to).
---@param entity integer
---@param gen integer
function Theft.soundAlarm(entity, gen)
    local a = alarms[entity]
    if not a or a.gen ~= gen then
        return -- already sounded, or another smash since
    end
    alarms[entity] = nil
    if DoesEntityExist(entity) and DisDev.running then
        alarm(entity, a.thief, 'doors')
    end
end

---theft:glass: the thief tells that the window just broke; the alarm follows a moment later.
---@param source integer
---@param netId any
---@return boolean
function Theft.glass(source, netId)
    if not Rate.hit(source, 'theft_glass', 2, 1000) then
        return false
    end
    local id = math.tointeger(netId)
    local entity = id and id > 0 and id <= 65535 and NetworkGetEntityFromNetworkId(id) or 0
    local a = entity ~= 0 and alarms[entity] or nil
    if not a or a.thief ~= source then
        return false
    end
    local gen = a.gen
    SetTimeout(K.THEFT_ALARM_AFTER_MS, function()
        Theft.soundAlarm(entity, gen)
    end)
    return true
end

---Which vehicles may be broken into (Theft.npc, Theft.players): a vehicle of a player is owned or has a key.
---@param entity integer
---@return string? err nil = allowed
local function categoryRefusal(entity)
    local t = DisDev.S.Theft
    if t.npc and t.players then
        return nil
    end
    local plate = KeyRules.plate(GetVehicleNumberPlateText(entity))
    local ofPlayer = false -- a plate the keys cannot read: a car of the street
    if plate then
        ofPlayer = Keys.hasKeySystem(entity, plate)
        if ofPlayer == nil then
            return 'err_generic' -- owner unknown now: refused, never « nobody »
        end
    end
    if ofPlayer then
        return not t.players and 'theft_excluded' or nil
    end
    return not t.npc and 'theft_excluded' or nil
end

---Locked for a break in: the doors (part 'doors'), or the trunk (part 'trunk': its own lock, or the doors that keep
---it shut) and not already broken into.
---@param entity integer
---@param part string
---@return boolean
local function lockedPart(entity, part)
    if part == 'trunk' then
        local bootOpen = GetVehicleDoorLockStatus(entity) == K.LOCK_BOOT_OPEN
        return not Trunks.isForced(entity) and (Trunks.isLocked(entity) or (isLocked(entity) and not bootOpen))
    end
    return isLocked(entity)
end

---Every check of a break in on the player and the vehicle (begin and finish).
---@param source integer
---@param netId any
---@param method string
---@param part string 'doors' | 'trunk'
---@return integer? entity
---@return string? err
local function checks(source, netId, method, part)
    local t = DisDev.S.Theft
    local methods = METHODS[part]
    if not methods or not methods[method] or not t[SETTING_OF[method]] or (part == 'trunk' and not t.trunk) then
        return nil, 'err_disabled'
    end
    if unable(source) then
        return nil, 'err_state'
    end
    local entity, err = vehicleFor(source, netId, K.THEFT_DISTANCE)
    if not entity then
        return nil, err
    end
    if part == 'trunk' and DisDev.module('Trunks').isForeign(entity) then
        return nil, 'err_trunk_other' -- the trunk of another resource
    end
    if Theft.isExcluded(entity) then
        return nil, 'theft_excluded'
    end
    if not lockedPart(entity, part) then
        return nil, 'theft_not_locked'
    end
    local refusal = categoryRefusal(entity)
    if refusal then
        return nil, refusal
    end
    if not DoesEntityExist(entity) then
        return nil, 'err_too_far' -- gone during the owner read
    end
    if busy[entity] and busy[entity] ~= source then
        return nil, 'theft_busy'
    end
    local fits, why = TheftRules.fits(method, generationOf(entity))
    if not fits then
        return nil, why
    end
    return entity
end

---Item a method needs (nil for a smash).
---@param method string
---@return string?
local function itemOf(method)
    local setting = ITEM_SETTING[method]
    return setting and DisDev.S.Theft[setting] or nil
end

---Refusal key when the player lacks the item of this method (nil: he has it, or the method needs none).
---@param source integer
---@param method string
---@return string? err
local function missingItem(source, method)
    local item = itemOf(method)
    if not item then
        return nil
    end
    local count = Inv.count(source, item)
    if not count or count < 1 then
        return MISSING_ITEM[method]
    end
end

---A break in succeeded: audit line and hook OnVehicleEvent.
---@param source integer
---@param entity integer
---@param method string
local function succeeded(source, entity, method)
    local plate = plateOf(entity)
    Fw.audit(source, 'veh_theft_' .. method, { plate = plate })
    DisDev.callHookLater('OnVehicleEvent', 'theft', { source = source, plate = plate, method = method })
end

---Last word of the hook CanStealVehicle (a hook in error refuses), then the checks again (the hook may have waited).
---@param source integer
---@param entity integer
---@param method string
---@return string? err
local function askHook(source, entity, method, part)
    local netId = NetworkGetNetworkIdFromEntity(entity)
    local allowed, key = DisDev.callCanHook('CanStealVehicle', source, netId, plateOf(entity), method)
    if not allowed then
        return key
    end
    local again, err = checks(source, netId, method, part)
    if again ~= entity then
        return err or 'err_generic'
    end
end

---@param source integer
---@param token string
local function release(source, token)
    local entry = tokens[token]
    tokens[token] = nil
    if tokenOf[source] == token then
        tokenOf[source] = nil
    end
    if entry and busy[entry.entity] == entry.source then
        busy[entry.entity] = nil
    end
end

---Opens the token of a lock pick or a cloning; the vehicle stays held for this thief until theft:finish.
---@param source integer
---@param entity integer
---@param method string 'pick' | 'clone' | 'force'
---@param part string
---@return table { ok, token, ms, rounds }
local function openToken(source, entity, method, part)
    local t = DisDev.S.Theft
    local token = ('%d:%d:%d'):format(source, GetGameTimer(), math.random(100000, 999999))
    tokens[token] = {
        source = source,
        entity = entity,
        netId = NetworkGetNetworkIdFromEntity(entity),
        method = method,
        part = part,
        at = GetGameTimer(),
        generation = generationOf(entity),
        -- never faster than the rounds of the lock game, the cloning or the forcing (minus a margin for the network)
        minMs = method == 'pick' and K.THEFT_PICK_ROUNDS * K.THEFT_PICK_ROUND_MIN_MS
            or ((method == 'force' and K.THEFT_FORCE_MS or t.clonerSeconds * 1000) - 500),
    }
    tokenOf[source], busy[entity] = token, source
    local ms = method == 'force' and K.THEFT_FORCE_MS or t.clonerSeconds * 1000
    return { ok = true, token = token, ms = ms, rounds = K.THEFT_PICK_ROUNDS }
end

---@param source integer
---@param netId any
---@param method any 'smash' | 'pick' | 'clone' | 'force'
---@param part any 'doors' (default) | 'trunk'
---@return table { ok, error?, token?, ms?, rounds? }
function Theft.begin(source, netId, method, part)
    part = part == 'trunk' and 'trunk' or 'doors'
    if not enabled(source) then
        return { ok = false, error = 'err_disabled' }
    end
    if not Rate.hit(source, 'theft', 1, K.THEFT_RATE_MS) or not Rate.global('theft', K.THEFT_GLOBAL, 1000) then
        return { ok = false, error = 'err_wait' }
    end
    if tokenOf[source] then
        release(source, tokenOf[source]) -- a new action ends the one left open
    end
    local t = DisDev.S.Theft
    local brutal = method == 'smash' or method == 'force'
    if brutal and lastSmash[source] and GetGameTimer() - lastSmash[source] < t.smashCooldown * 1000 then
        return { ok = false, error = 'err_wait' }
    end
    local entity, err = checks(source, netId, method, part)
    if not entity then
        return { ok = false, error = err }
    end
    err = missingItem(source, method)
    if err then
        return { ok = false, error = err }
    end
    busy[entity] = source -- held during the hook: nobody else starts on it meanwhile
    err = askHook(source, entity, method, part)
    if busy[entity] == source then
        busy[entity] = nil
    end
    if not err and not DoesEntityExist(entity) then
        err = 'err_too_far' -- gone while the hook answered
    end
    if err then
        return { ok = false, error = err }
    end
    if method == 'smash' then
        smash(source, entity)
        succeeded(source, entity, method)
        return { ok = true }
    end
    return openToken(source, entity, method, part)
end

---The trunk of a locked vehicle was broken into: unlocked (its own lock), marked forced (opens while the doors stay
---locked) and its lid opened. Forcing it sounds the alarm.
---@param source integer
---@param entity integer
---@param method string
local function openTrunk(source, entity, method)
    local netId, plate = NetworkGetNetworkIdFromEntity(entity), DisDev.trimPlate(GetVehicleNumberPlateText(entity))
    if Trunks.isLocked(entity) and plate then
        Trunks.setLocked(entity, netId, plate, false)
    end
    Trunks.setForced(entity, true)
    -- the doors stay locked, the trunk opens: lock status 8 (ox_inventory serves a trunk at 8, our options too)
    if Keys.isLocked(entity) then
        Keys.setStatus(entity, K.LOCK_BOOT_OPEN)
    elseif GetVehicleDoorLockStatus(entity) > K.LOCK_UNLOCKED then
        SetVehicleDoorsLocked(entity, K.LOCK_BOOT_OPEN)
    end
    Trunks.setLid(entity, netId, true)
    if method == 'force' then
        lastSmash[source] = GetGameTimer()
        alarm(entity, source, 'trunk')
    end
end

---End of a lock pick or a cloning (the vehicle stays held by this thief until the answer).
---@param source integer
---@param entry table
---@param won any
---@param cancelled any
---@return table { ok, error? }
local function finishHeld(source, entry, won, cancelled)
    if not enabled(source) then
        return { ok = false, error = 'err_disabled' }
    end
    if cancelled == true then
        return { ok = false, error = 'theft_cancelled' }
    end
    local elapsed = GetGameTimer() - entry.at
    if elapsed < entry.minMs or elapsed > K.THEFT_TOKEN_MAX_MS then
        return { ok = false, error = 'err_generic' } -- too fast (forged answer) or too late
    end
    local entity, err = checks(source, entry.netId, entry.method, entry.part)
    if not entity or entity ~= entry.entity then
        return { ok = false, error = err or 'err_too_far' }
    end
    err = missingItem(source, entry.method) or askHook(source, entity, entry.method, entry.part)
    if not err and not DoesEntityExist(entity) then
        err = 'err_too_far' -- gone while the hook answered
    end
    if err then
        return { ok = false, error = err }
    end
    local t, item = DisDev.S.Theft, itemOf(entry.method)
    if entry.method == 'pick' and (won ~= true or math.random(1, 100) > t.pickChance) then
        if math.random(1, 100) <= t.pickBreak and Inv.removeOne(source, item) then
            return { ok = false, error = 'theft_pick_broke' }
        end
        return { ok = false, error = 'theft_pick_failed' }
    end
    if entry.method == 'clone' and t.clonerUsedUp and not Inv.removeOne(source, item) then
        return { ok = false, error = 'theft_need_cloner' }
    end
    if entry.part == 'trunk' then
        openTrunk(source, entity, entry.method)
        succeeded(source, entity, entry.method)
        return { ok = true, trunk = true }
    end
    Keys.forceStatus(entity, K.LOCK_UNLOCKED, source)
    if entry.generation == 'new' then
        Theft.startTracker(entity, source) -- a cloned key opens without the alarm, the tracker still runs
    end
    succeeded(source, entity, entry.method)
    return { ok = true }
end

---@param source integer
---@param token any
---@param won any
---@param cancelled any
---@return table { ok, error? }
function Theft.finish(source, token, won, cancelled)
    local entry = type(token) == 'string' and tokens[token] or nil
    if not entry or entry.source ~= source then
        return { ok = false, error = 'err_generic' }
    end
    tokens[token], tokenOf[source] = nil, nil -- used once; the vehicle stays held until the answer
    local ok, answer = pcall(finishHeld, source, entry, won, cancelled)
    if busy[entry.entity] == source then
        busy[entry.entity] = nil
    end
    if not ok then
        DisDev.error(('theft finish failed: %s'):format(tostring(answer)))
        return { ok = false, error = 'err_generic' }
    end
    return answer
end

---A vehicle was just created (server/main.lua, after K.CREATED_READ_MS): a car of the street the game left
---« breakable » (lock 7) becomes locked (2), so a modified client cannot smash it silently with F either.
---@param entity integer
function Theft.onCreated(entity)
    if not DisDev.S.Theft.enabled or GetVehicleType(entity) ~= 'automobile' then
        return
    end
    local population = GetEntityPopulationType(entity)
    if
        population ~= 0
        and population ~= K.KEY_POPULATION_SCRIPT
        and GetVehicleDoorLockStatus(entity) == K.LOCK_BREAKABLE
    then
        SetVehicleDoorsLocked(entity, K.LOCK_LOCKED)
    end
end

---A vehicle was removed: its marks go (server handles are reused).
---@param entity integer
function Theft.onRemoved(entity)
    busy[entity], smashed[entity], excluded[entity], alarms[entity] = nil, nil, nil, nil
end

---F on a car the game left « breakable »: locked for everybody (the handle is pulled, the window stays whole).
---@param source integer
---@param netId any
---@return boolean
function Theft.normalise(source, netId)
    if not enabled(source) or not Rate.hit(source, 'theft_normalise', 2, 1000) then
        return false
    end
    local entity = vehicleFor(source, netId, K.THEFT_NORMALISE_DISTANCE)
    if not entity or busy[entity] or smashed[entity] then
        return false -- a break in runs on it
    end
    if GetVehicleDoorLockStatus(entity) ~= K.LOCK_BREAKABLE then
        return false
    end
    SetVehicleDoorsLocked(entity, K.LOCK_LOCKED)
    return true
end

---Export SetTheftExcluded(vehicle, excluded): a vehicle of another resource (showroom, mission) that nobody may break
---into. vehicle = entity or network id; the mark is a server-only state bag (kept if this resource restarts).
---@param vehicle any
---@param value any
---@return boolean done
function Theft.setExcluded(vehicle, value)
    local entity = Keys.vehicleFrom(vehicle)
    if not entity then
        return false
    end
    excluded[entity] = value == true or nil
    Entity(entity).state:set(K.STATE_NO_THEFT, value == true or nil, true)
    return true
end

---Memory bound: tokens never finished, marks of vehicles gone (every minute, from server/main.lua).
function Theft.sweep()
    local now = GetGameTimer()
    for token, entry in pairs(tokens) do
        if now - entry.at > K.THEFT_TOKEN_MAX_MS then
            release(entry.source, token)
        end
    end
    for entity in pairs(busy) do
        if not DoesEntityExist(entity) then
            busy[entity] = nil
        end
    end
    for entity in pairs(excluded) do
        if not DoesEntityExist(entity) then
            excluded[entity] = nil
        end
    end
    local cooldown = DisDev.S.Theft.smashCooldown * 1000
    for src, at in pairs(lastSmash) do
        if now - at > cooldown then
            lastSmash[src] = nil
        end
    end
end

---A player left: his actions end.
---@param source integer
function Theft.onDropped(source)
    if tokenOf[source] then
        release(source, tokenOf[source])
    end
    lastSmash[source] = nil
end

function Theft.register()
    lib.callback.register(K.EVENT .. 'theft:begin', Theft.begin)
    lib.callback.register(K.EVENT .. 'theft:finish', Theft.finish)
    lib.callback.register(K.EVENT .. 'theft:normalise', Theft.normalise)
    lib.callback.register(K.EVENT .. 'theft:glass', Theft.glass)
end

---Resource stop: the beacons written on the vehicles are cleared (the HUD of the occupants goes).
function Theft.stopAll()
    for id, t in pairs(trackers) do
        setBeacon(t, nil)
        trackers[id] = nil
    end
    trackerCount, alarms = 0, {}
end

exports('SetTheftExcluded', Theft.setExcluded)
