-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Who is inside which trunk, which trunks are locked. Server memory only: a vehicle that comes back is
-- unlocked. State bags written here only (sv_stateBagStrictMode): vehicle K.STATE_LOCKED, player K.STATE_INSIDE.
-- One watch every K.LOOP_MS, only while somebody is inside a trunk.
-- A plate is never a key alone (lesson 04/12): the network owner of a vehicle can change it. Each vehicle keeps the
-- plate seen at its first sight (seen), each lock keeps its plate and its model (tracked), the storage hook reads both
-- the vehicle and the plate.
local Trunks = DisDev.module('Trunks')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local occupants = {} ---@type table<integer, integer> netId -> source
local insideOf = {} ---@type table<integer, table> source -> { netId, plate, entity, since, token, identifier, coords? }
local lastExit = {} ---@type table<integer, integer> source -> GetGameTimer of the last exit
local tracked = {} ---@type table<integer, table> entity -> { netId, plate, model, lockedAt? } (locked or occupied)
local lockedPlates = {} ---@type table<string, integer> plate at lock time -> netId (storage hook without netId)
local seen = DisDev.lru(K.MAX_SEEN) -- entity -> { plate, model, at }: oldest out first, never wiped at once
local lidOpened = {} ---@type table<integer, boolean> entity -> the lid was opened by this script (not closed since)
local forced = {} ---@type table<integer, boolean> entity -> its trunk was broken into (opens while the doors stay locked)
local dropped, droppedOrder = {}, {} ---@type table<string, table>, string[] identifier -> { coords, at }
local foreign = {} ---@type table<integer, string> entity -> plate: its trunk belongs to another resource (SetTrunkForeign)
local watching = false
local nextToken = 0

---@param ref any
---@return integer? source of the player behind this row of the Center
function Trunks.sourceOfRef(ref)
    for source, inside in pairs(insideOf) do
        if inside.ref == ref then
            return source
        end
    end
end

---@param source integer
---@return table?
function Trunks.inside(source)
    return insideOf[source]
end

---@param netId integer
---@return integer?
function Trunks.occupant(netId)
    return occupants[netId]
end

---@return table<integer, table> source -> inside (do not modify)
function Trunks.all()
    return insideOf
end

---@return integer
function Trunks.count()
    local n = 0
    for _ in pairs(insideOf) do
        n = n + 1
    end
    return n
end

---@param source integer
---@return integer? ms since the last exit of this player
function Trunks.sinceExit(source)
    local at = lastExit[source]
    return at and GetGameTimer() - at or nil
end

---@param entity integer
---@return boolean
function Trunks.isLocked(entity)
    -- server memory only: without sv_stateBagStrictMode the network owner can write the state bag
    local t = tracked[entity]
    return t ~= nil and t.lockedAt ~= nil
end

---A lock state bag written by someone else than this script (a client, without sv_stateBagStrictMode) gets the value
---of the server memory back. The handler runs before the new value is stored, so the fix waits one tick.
---@param bagName string
---@param value any
function Trunks.onLockBag(bagName, value)
    local entity = GetEntityFromStateBagName(bagName)
    if entity == 0 then
        return
    end
    if (value == true) == Trunks.isLocked(entity) then
        return
    end
    SetTimeout(0, function()
        if not DoesEntityExist(entity) then
            return
        end
        local want = Trunks.isLocked(entity)
        if (Entity(entity).state[K.STATE_LOCKED] == true) ~= want then
            Entity(entity).state:set(K.STATE_LOCKED, want or nil, true)
        end
    end)
end

---@param entity integer
---@return table? { netId, plate, model, lockedAt? } kept for this vehicle
function Trunks.tracked(entity)
    return tracked[entity]
end

---Is a trunk with this plate locked? Plate locked at lock time, or a locked vehicle that carries this plate now
---(ox_inventory serves `trunk<plate>` from any vehicle with that plate).
---@param plate string
---@return boolean
function Trunks.plateLocked(plate)
    if lockedPlates[plate] then
        return true
    end
    for entity, t in pairs(tracked) do
        if t.lockedAt and DoesEntityExist(entity) and DisDev.trimPlate(GetVehicleNumberPlateText(entity)) == plate then
            return true
        end
    end
    return false
end

---First sight of a vehicle: its plate is kept. A plate changed within K.PLATE_SETTLE_MS is the plate of its spawn
---(garage), later it is a change. Answer: the plate kept for this vehicle.
---@param entity integer
---@param plate string
---@return string
function Trunks.see(entity, plate)
    local now, model = GetGameTimer(), GetEntityModel(entity)
    local s = seen.get(entity)
    if s and s.model == model then
        if s.plate ~= plate and s.prev == plate and now < (s.prevUntil or 0) then
            return plate -- ChangePlate: the clients still show the old plate for a moment, it stays valid meanwhile
        end
        if s.plate ~= plate and now - s.at < K.PLATE_SETTLE_MS then
            s.plate = plate
        end
        return s.plate
    end
    seen.set(entity, { plate = plate, model = model, at = now })
    return plate
end

---ChangePlate (server/plate_change.lua): the plate noted for this vehicle becomes the new one (a legitimate change),
---the old one stays valid for K.PLATE_TRANSIT_MS while the clients receive it; its lock memories follow.
---@param entity integer
---@param old string trimmed
---@param new string trimmed
function Trunks.renote(entity, old, new)
    local s = seen.get(entity)
    seen.set(entity, {
        plate = new,
        model = GetEntityModel(entity),
        at = s and s.at or (GetGameTimer() - K.PLATE_SETTLE_MS),
        prev = old,
        prevUntil = GetGameTimer() + K.PLATE_TRANSIT_MS,
    })
    local t = tracked[entity]
    if t and t.plate == old then
        t.plate = new
        if lockedPlates[old] == t.netId then
            lockedPlates[old], lockedPlates[new] = nil, t.netId
        end
    end
    for _, inside in pairs(insideOf) do
        if inside.entity == entity and inside.plate == old then
            inside.plate = new
        end
    end
end

---A vehicle was just created (server/main.lua, after K.CREATED_READ_MS): its plate is noted at once; the settle time
---of a spawn plate (K.PLATE_SETTLE_MS) runs from its creation, not from the first action on it.
---@param entity integer
function Trunks.onCreated(entity)
    local plate = DisDev.trimPlate(GetVehicleNumberPlateText(entity))
    if plate and not seen.get(entity) then
        seen.set(entity, { plate = plate, model = GetEntityModel(entity), at = GetGameTimer() - K.CREATED_READ_MS })
    end
end

---@param inside table
---@return boolean the emergency exit is due (setting on and time spent since the entry or the last lock)
function Trunks.emergencyDue(inside)
    local minutes = DisDev.S.Trunk.emergencyMinutes
    local t = tracked[inside.entity]
    local from = math.max(inside.since, t and t.lockedAt or 0)
    return minutes > 0 and GetGameTimer() - from >= minutes * 60000
end

---Asks the network owner of the vehicle to open or close the lid (only the owner can move a door of its entity).
---@param entity integer
---@param netId integer
---@param open boolean
function Trunks.setLid(entity, netId, open)
    lidOpened[entity] = open == true or nil
    local owner = NetworkGetEntityOwner(entity)
    if math.type(owner) == 'integer' and owner > 0 then
        TriggerClientEvent(K.EVENT .. 'trunk:setLid', owner, netId, open == true)
    end
end

---The trunk of a locked vehicle was broken into (server/theft.lua): it opens and its storage serves while the doors
---stay locked, until a key locks it again (server memory; the clients see the lock status 8 « boot unlocked »).
---@param entity integer
---@param value boolean
function Trunks.setForced(entity, value)
    forced[entity] = value or nil
end

---@param entity integer
---@return boolean
function Trunks.isForced(entity)
    return forced[entity] == true
end

---Was the lid opened by this script (and not closed since)? The only open lid that lets someone into a locked car.
---@param entity integer
---@return boolean
function Trunks.lidOpenedByUs(entity)
    return lidOpened[entity] == true
end

---@param entity integer
---@param netId integer
---@param plate string
local function track(entity, netId, plate)
    local t = tracked[entity]
    if not t then
        tracked[entity] = { netId = netId, plate = plate, model = GetEntityModel(entity) }
    end
end

---@param entity integer
local function untrackIfIdle(entity)
    local t = tracked[entity]
    if t and not occupants[t.netId] and not t.lockedAt then
        tracked[entity] = nil
    end
end

---Writes the lock of a trunk (state bag replicated to the clients) and keeps its plate and model for the unlock and
---the storage hook.
---@param entity integer
---@param netId integer
---@param plate string
---@param locked boolean
function Trunks.setLocked(entity, netId, plate, locked)
    local t = tracked[entity]
    if locked then
        Trunks.setForced(entity, false) -- locked again with a key: the broken lock is repaired
        if t and t.lockedAt and t.plate ~= plate then
            lockedPlates[t.plate] = nil
        end
        tracked[entity] = {
            netId = netId,
            plate = plate,
            model = GetEntityModel(entity),
            lockedAt = GetGameTimer(),
        }
        lockedPlates[plate] = netId
    else
        local kept = t and t.plate or plate
        if lockedPlates[kept] == netId then
            lockedPlates[kept] = nil
        end
        if t then
            t.lockedAt = nil
        end
        untrackIfIdle(entity)
    end
    -- memory first (onLockBag compares with it); unlocked = key cleared, not replayed to clients that load the car
    Entity(entity).state:set(K.STATE_LOCKED, locked and true or nil, true)
end

---Tells the hook OnVehicleEvent of server/editable.lua (own thread, never inside a check).
---@param name string
---@param data table
local function event(name, data)
    DisDev.callHookLater('OnVehicleEvent', name, data)
end
Trunks.event = event

---Reads the place of the vehicle (restore point after a disconnection, last place when it vanishes).
---@param inside table
local function sample(inside)
    local entity = inside.entity
    if entity ~= 0 and DoesEntityExist(entity) then
        local c = GetEntityCoords(entity)
        inside.coords = { x = c.x, y = c.y, z = c.z }
        inside.heading = GetEntityHeading(entity)
    end
end

---Place on the ground behind the vehicle (heading in degrees: forward = -sin, cos).
---@param inside table
---@return { x: number, y: number, z: number }?
local function behind(inside)
    local c = inside.coords
    if not c then
        return nil
    end
    local h = math.rad(inside.heading or 0.0)
    return { x = c.x + math.sin(h) * 3.0, y = c.y - math.cos(h) * 3.0, z = c.z }
end
Trunks.behind = behind

local startWatch -- defined below

---Reserves the trunk for this player (the caller checked everything). Answer: the token of this reservation (a timer
---of an older entry never touches a newer one).
---@param source integer
---@param entity integer
---@param netId integer
---@param plate string
---@return integer token
function Trunks.reserve(source, entity, netId, plate)
    nextToken = nextToken + 1
    occupants[netId] = source
    insideOf[source] = {
        netId = netId,
        plate = plate,
        entity = entity,
        token = nextToken,
        since = GetGameTimer(),
        sinceUnix = os.time(),
        identifier = Fw.identifier(source),
        ref = ('r%x%04x'):format(GetGameTimer(), math.random(0, 0xFFFF)), -- opaque id of the row in the Center
    }
    sample(insideOf[source])
    track(entity, netId, plate)
    Player(source).state:set(K.STATE_INSIDE, netId, true)
    startWatch()
    return nextToken
end

---Frees the place of this player. reason: 'exit' or the reason of a forced exit (journal, OnVehicleEvent).
---@param source integer
---@param reason string
---@return table? inside what was freed
function Trunks.free(source, reason)
    local inside = insideOf[source]
    if not inside then
        return nil
    end
    insideOf[source] = nil
    if occupants[inside.netId] == source then
        occupants[inside.netId] = nil
    end
    lastExit[source] = GetGameTimer()
    if GetPlayerPed(source) ~= 0 then
        Player(source).state:set(K.STATE_INSIDE, false, true)
    end
    untrackIfIdle(inside.entity)
    local data = { source = source, netId = inside.netId, plate = inside.plate }
    if reason == 'exit' then
        event('exit', data)
    else
        data.reason = reason
        Fw.audit(source, 'tr_forced_out', { plate = inside.plate, reason = reason })
        event('forced_out', data)
    end
    return inside
end

---Takes a player out from the server side (admin, vehicle gone, not attached): place freed and the client ALWAYS told
---(a client that keeps believing it is inside would hide its player in a trunk the server gave to someone else).
---@param source integer
---@param reason string 'admin' | 'gone' | 'detached'
---@return boolean
function Trunks.forceOut(source, reason)
    local inside = insideOf[source]
    if not inside then
        return false
    end
    sample(inside)
    Trunks.free(source, reason)
    TriggerClientEvent(K.EVENT .. 'trunk:forceExit', source, reason, behind(inside))
    return true
end

---After an entry (K.ATTACH_CHECK_MS): the player must be attached to the vehicle, else the place is freed.
---@param source integer
---@param token integer reservation checked (an older timer does nothing after a new entry)
function Trunks.checkAttached(source, token)
    SetTimeout(K.ATTACH_CHECK_MS, function()
        local inside = insideOf[source]
        if not inside or inside.token ~= token then
            return
        end
        local ped = GetPlayerPed(source)
        if ped == 0 or GetEntityAttachedTo(ped) ~= inside.entity then
            Fw.log('warn', 'tr_not_attached', { source = source, plate = inside.plate })
            Trunks.forceOut(source, 'detached')
            return
        end
        if DisDev.S.Trunk.autoClose and DoesEntityExist(inside.entity) then
            Trunks.setLid(inside.entity, inside.netId, false) -- the passenger pulls the lid on himself
        end
    end)
end

---After an exit (K.EXIT_CHECK_MS): the player stands near the vehicle, else a line « position suspecte ».
---@param source integer
---@param entity integer
---@param plate string
function Trunks.checkExit(source, entity, plate)
    SetTimeout(K.EXIT_CHECK_MS, function()
        local ped = GetPlayerPed(source)
        if ped == 0 or not DoesEntityExist(entity) then
            return
        end
        if #(GetEntityCoords(ped) - GetEntityCoords(entity)) > K.MAX_EXIT_DISTANCE then
            Fw.audit(source, 'tr_suspicious_exit', { plate = plate })
        end
    end)
end

---One pass of the watch: vehicle gone, player no longer attached, place sampled.
function Trunks.watchPass()
    for source, inside in pairs(insideOf) do
        local entity = NetworkGetEntityFromNetworkId(inside.netId)
        if entity == 0 or entity ~= inside.entity or not DoesEntityExist(entity) then
            Trunks.forceOut(source, 'gone')
        else
            sample(inside)
            local ped = GetPlayerPed(source)
            local late = GetGameTimer() - inside.since > K.ATTACH_CHECK_MS
            if late and (ped == 0 or GetEntityAttachedTo(ped) ~= entity) then
                Fw.log('warn', 'tr_not_attached', { source = source, plate = inside.plate })
                Trunks.forceOut(source, 'detached')
            end
        end
    end
end

---Starts the watch when the first player gets in; it stops by itself when nobody is inside any more.
startWatch = function()
    if watching then
        return
    end
    watching = true
    CreateThread(function()
        while next(insideOf) do
            Wait(K.LOOP_MS)
            Trunks.watchPass()
        end
        watching = false
    end)
end

---Export SetTrunkForeign(vehicle, foreign): the trunk of this vehicle belongs to another resource (loot of a mission):
---every trunk option of ours is hidden and refused, ox_inventory storage included. vehicle = entity or network id. The
---server memory decides; the state bag K.STATE_NO_TRUNK only shows it to the clients.
---@param vehicle any
---@param value any
---@return boolean done
function Trunks.setForeign(vehicle, value)
    local entity = DisDev.module('Keys').vehicleFrom(vehicle)
    if not entity then
        return false
    end
    for other in pairs(foreign) do
        if not DoesEntityExist(other) then
            foreign[other] = nil
        end
    end
    foreign[entity] = value == true and (DisDev.trimPlate(GetVehicleNumberPlateText(entity)) or '') or nil
    Entity(entity).state:set(K.STATE_NO_TRUNK, value == true or nil, true)
    return true
end

---Is the trunk of this vehicle another resource's: our memory, or the state bag only when clients cannot write it
---(sv_stateBagStrictMode; the server of the other resource wrote it).
---@param entity integer
---@return boolean
function Trunks.isForeign(entity)
    if foreign[entity] then
        return true
    end
    return GetConvar('sv_stateBagStrictMode', 'false') == 'true' and Entity(entity).state[K.STATE_NO_TRUNK] == true
end

---A storage asked by plate only (no vehicle): refused when a foreign trunk carries this plate.
---@param plate string?
---@return boolean
function Trunks.plateForeign(plate)
    if not plate then
        return false
    end
    for entity, p in pairs(foreign) do
        if p == plate and DoesEntityExist(entity) then
            return true
        end
    end
    return false
end

---The state bag K.STATE_NO_TRUNK written by a client (servers without sv_stateBagStrictMode): the server memory wins.
---@param bagName string
---@param value any
function Trunks.onForeignBag(bagName, value)
    if GetConvar('sv_stateBagStrictMode', 'false') == 'true' then
        return -- only servers write state bags: a resource of this server set it
    end
    local entity = GetEntityFromStateBagName(bagName)
    if entity == 0 or (value == true) == (foreign[entity] ~= nil) then
        return
    end
    SetTimeout(0, function()
        if DoesEntityExist(entity) and (Entity(entity).state[K.STATE_NO_TRUNK] == true) ~= (foreign[entity] ~= nil) then
            Entity(entity).state:set(K.STATE_NO_TRUNK, foreign[entity] ~= nil or nil, true)
        end
    end)
end

---A vehicle was removed (garage, /dv, cleanup): its passenger is put outside, its lock and plate forgotten.
---@param entity integer
function Trunks.onEntityRemoved(entity)
    seen.remove(entity)
    lidOpened[entity], forced[entity], foreign[entity] = nil, nil, nil
    local t = tracked[entity]
    if not t then
        return
    end
    tracked[entity] = nil
    if lockedPlates[t.plate] == t.netId then
        lockedPlates[t.plate] = nil
    end
    local source = occupants[t.netId]
    if source then
        Trunks.forceOut(source, 'gone')
    end
end

---A player left the game inside a trunk: place freed, restore point kept 30 min.
---@param source integer
function Trunks.onDropped(source)
    local inside = insideOf[source]
    if not inside then
        lastExit[source] = nil
        return
    end
    sample(inside)
    local point = behind(inside)
    Trunks.free(source, 'dropped')
    lastExit[source] = nil
    local id = inside.identifier
    if not id or not point then
        return
    end
    if not dropped[id] then
        droppedOrder[#droppedOrder + 1] = id
        if #droppedOrder > K.MAX_RESTORE then
            dropped[table.remove(droppedOrder, 1)] = nil
        end
    end
    dropped[id] = { coords = point, at = GetGameTimer() }
end

---@param source integer
---@return vector3? place of the ped once spawned (nil while it stands at the origin of the map)
local function spawnedAt(source)
    local ped = GetPlayerPed(source)
    if ped == 0 then
        return nil
    end
    local c = GetEntityCoords(ped)
    return (math.abs(c.x) > 1.0 or math.abs(c.y) > 1.0) and c or nil
end

---A player is loaded: back from a disconnection inside a trunk = put at the noted place behind the vehicle, only if
---the framework spawned him near it (never undo a jail, a hospital or an admin teleport).
---@param source integer
function Trunks.onLoaded(source)
    local id = Fw.identifier(source)
    local entry = id and dropped[id]
    if not entry then
        return
    end
    dropped[id] = nil
    for i = #droppedOrder, 1, -1 do
        if droppedOrder[i] == id then
            table.remove(droppedOrder, i)
        end
    end
    if GetGameTimer() - entry.at > K.RESTORE_MS then
        return
    end
    CreateThread(function()
        local at = spawnedAt(source)
        for _ = 1, 20 do -- the framework places the ped a moment after the load (10 s at most)
            if at then
                break
            end
            Wait(500)
            at = spawnedAt(source)
        end
        local c = entry.coords
        if at and #(at - vector3(c.x, c.y, c.z)) <= K.RESTORE_RADIUS then
            TriggerClientEvent(K.EVENT .. 'trunk:restore', source, c)
        else
            Fw.log('info', 'tr_restore_skipped', { source = source })
        end
    end)
end

---The lock setting was turned off: every trunk is unlocked.
function Trunks.unlockAll()
    for entity, t in pairs(tracked) do
        if t.lockedAt and DoesEntityExist(entity) then
            Trunks.setLocked(entity, t.netId, t.plate, false)
        end
    end
    lockedPlates = {}
end

---Resource stop: every state bag written by the script is cleared (the clients take their player out themselves).
function Trunks.stopAll()
    for source in pairs(insideOf) do
        if GetPlayerPed(source) ~= 0 then
            Player(source).state:set(K.STATE_INSIDE, false, true)
        end
    end
    for entity, t in pairs(tracked) do
        if t.lockedAt and DoesEntityExist(entity) then
            Entity(entity).state:set(K.STATE_LOCKED, nil, true)
        end
    end
    occupants, insideOf, tracked, lockedPlates, lidOpened, forced = {}, {}, {}, {}, {}, {}
end
