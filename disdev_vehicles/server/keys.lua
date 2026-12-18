-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Vehicle keys (see docs/API-COMPAT.md). The key is an item of the inventory with
-- the plate and the model in its metadata, written by the server only. Whoever carries it has the rights: lock the
-- vehicle, lock its trunk, start the engine. The server reads the key in the inventory at every action (never a
-- cache) and compares:
--   * the plate AND the model, and the plate of the vehicle with the one noted at its first sight (forged plate);
--   * for a vehicle NOBODY owns (job, rental, mission): the opaque id of THIS entity (`vid`), made by the server at the
--     remise. A plate is not unique: a clone with the same plate and model never opens the original.
-- Owner of a plate: three states (Fw.vehicleOwner), « unknown » is always a refusal.
-- One path per action:
--   Keys.issue      every way a key is given when a vehicle comes out (export, ESX event, alias, first driver);
--   Keys.toggle     remote K, « Verrouiller » at a front door, click on the key in the inventory;
--   Keys.duplicate  a copy bought at a garage (owner only, paid by the server).
-- Server memory: created (time and first owner at creation), claimed[entity] (a key was given), locked[entity] (doors
-- locked by a key), vids[entity]. Purged on entityRemoved; bounded tables drop their oldest entry, never all at once.
local Keys = DisDev.module('Keys')
local KeyRules = DisDev.module('KeyRules')
local Makes = DisDev.module('VehicleMakes')
local ServerSettings = DisDev.module('ServerSettings')
local Payment = DisDev.module('FuelPayment')
local Trunks = DisDev.module('Trunks')
local TrunkActions = DisDev.module('TrunkActions')
local Rate = DisDev.module('Rate')
local Fw = DisDev.module('Fw')
local Inv = DisDev.module('Inv')
local PlateChange = DisDev.module('PlateChange')
local K = DisDev.module('K')

local LOCKED, UNLOCKED = 2, 1 -- eCarLock

local created = DisDev.lru(K.KEY_MAX_TRACKED) -- entity -> { at, firstOwner } (rules R2 / R4)
local keyed = DisDev.lru(K.KEY_MAX_TRACKED) -- plate -> true: a key was given for it (engine rule)
local claimed = {} ---@type table<integer, boolean> entity -> a key was handed out for it
local locked = {} ---@type table<integer, { plate: string, model: integer }> entity -> doors locked by a key
local temp = {} ---@type table<integer, { plate: string, sources: table<integer, boolean> }> keys of non-owned vehicles
local issuing = {} ---@type table<string, boolean> source|plate -> a remise is running (never two keys at once)
local lockGen = {} ---@type table<integer, integer> entity -> generation of the last lock order (older checks stop)
local vids, vidEntity = {}, {} ---@type table<integer, string>, table<string, integer> entity <-> id in its keys
local vidCount = 0

---------------------------------------------------------------- helpers

---Every vehicle entity of the server (GET_ALL_VEHICLES: a list of handles).
---@return integer[]
local function allVehicles()
    return GetAllVehicles() --[[@as integer[] ]]
end

---@return boolean our key system runs (setting on, inventory supported, no other key script)
function Keys.active()
    return ServerSettings.runtime('keysActive') == true
end

---@param source any
---@return boolean
local function isPlayer(source)
    return math.type(source) == 'integer' and source > 0 and GetPlayerPed(source) ~= 0
end

---Normalised plate of a vehicle entity, nil when unreadable.
---@param entity integer
---@return string?
local function plateOf(entity)
    return KeyRules.plate(GetVehicleNumberPlateText(entity))
end

---@param entity integer
---@return integer
local function modelOf(entity)
    return GetEntityModel(entity) & 0xFFFFFFFF
end

---Squared distance (no square root in the loops over every vehicle).
---@param a vector3
---@param b vector3
---@return number
local function dist2(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return dx * dx + dy * dy + dz * dz
end

---A vehicle entity from an entity handle or a network id (exports of other scripts accept both).
---@param value any
---@return integer? entity
local function vehicleFrom(value)
    local n = math.tointeger(value)
    if not n or n == 0 then
        return nil
    end
    if DoesEntityExist(n) and GetEntityType(n) == 2 then
        return n
    end
    if n > 0 and n <= 65535 then
        local entity = NetworkGetEntityFromNetworkId(n)
        if entity ~= 0 and DoesEntityExist(entity) and GetEntityType(entity) == 2 then
            return entity
        end
    end
    return nil
end
Keys.vehicleFrom = vehicleFrom

---The plate judged for this vehicle: the one noted at its first sight (Trunks.see). nil = the plate changed since.
---@param entity integer
---@return string? plate
local function judgedPlate(entity)
    local raw = DisDev.trimPlate(GetVehicleNumberPlateText(entity))
    local plate = KeyRules.plate(raw)
    if not raw or not plate then
        return nil
    end
    if KeyRules.plate(Trunks.see(entity, raw)) ~= plate then
        return nil
    end
    return plate
end
Keys.judgedPlate = judgedPlate

---Runs a hook of server/editable.lua with a time budget (K.KEY_HOOK_MS): the hook may wait, the action never waits
---longer. Answer: called (false on error or absent), value, late (answered too late = the caller refuses).
---@param name string
---@return boolean called
---@return any value
---@return boolean late
local function askHook(name, ...)
    if type(DisDev.Editable[name]) ~= 'function' then
        return false, nil, false
    end
    local p, done = promise.new(), false
    local args = table.pack(...)
    CreateThread(function()
        local called, value = DisDev.callHook(name, table.unpack(args, 1, args.n))
        if not done then
            done = true
            p:resolve({ called, value, false })
        end
    end)
    if not done then
        SetTimeout(K.KEY_HOOK_MS, function()
            if not done then
                done = true
                p:resolve({ false, nil, true })
            end
        end)
    end
    local r = Citizen.Await(p)
    return r[1] == true, r[2], r[3] == true
end

---A hook that can only GRANT (HasVehicleAccess): only `true` in time counts.
---@param name string
---@return boolean
local function grantedBy(name, ...)
    local called, value = askHook(name, ...)
    return called and value == true
end

---Tells the hook OnVehicleEvent (own thread) and the other resources (local event, after the action).
---@param name string
---@param data table
local function event(name, data)
    DisDev.callHookLater('OnVehicleEvent', name, data)
end

---------------------------------------------------------------- id of the entity (vehicles nobody owns)

local function strictBags()
    return GetConvar('sv_stateBagStrictMode', 'false') == 'true'
end

---Id written in the keys of this entity (nil when no key was ever made for it). Kept in the server memory and, with
---sv_stateBagStrictMode, in a server-only state bag of the entity (a restart of the resource keeps the keys valid).
---@param entity integer
---@return string?
function Keys.vidOf(entity)
    local vid = vids[entity]
    if vid or not strictBags() then
        return vid
    end
    vid = Entity(entity).state[K.STATE_VID]
    if type(vid) == 'string' and #vid == 16 then
        vids[entity], vidEntity[vid] = vid, entity
        return vid
    end
    return nil
end

---The id of this entity, made now when it has none: 16 hexadecimal characters, random and counted (opaque, never
---derived from the plate).
---@param entity integer
---@return string
local function makeVid(entity)
    local vid = Keys.vidOf(entity)
    if vid then
        return vid
    end
    vidCount = vidCount + 1
    vid = ('%08x%06x%02x'):format(math.random(0, 0x7fffffff), vidCount & 0xffffff, math.random(0, 255))
    vids[entity], vidEntity[vid] = vid, entity
    Entity(entity).state:set(K.STATE_VID, vid, false) -- server only (not replicated to the players)
    return vid
end

---The vehicle that carries this id now, nil when gone.
---@param vid any
---@return integer?
local function entityOfVid(vid)
    local entity = type(vid) == 'string' and vidEntity[vid] or nil
    if entity and DoesEntityExist(entity) and vids[entity] == vid then
        return entity
    end
    return nil
end

---------------------------------------------------------------- what opens a vehicle

---What opens this vehicle: plate, model and, for a vehicle nobody owns, the id of this entity. nil = nothing can open
---it with a key (owner unknown now, or a vehicle nobody owns for which no key was ever made).
---@param entity integer
---@param plate string judged plate
---@return { plate: string, model: integer, vid: string? }?
function Keys.lockOf(entity, plate)
    local text, model = GetVehicleNumberPlateText(entity), modelOf(entity)
    local owner = Fw.vehicleOwner(plate) -- may wait (SQL, cached)
    if owner == nil or not DoesEntityExist(entity) then
        return nil -- unknown, or the vehicle went away during the wait
    end
    if GetVehicleNumberPlateText(entity) ~= text or modelOf(entity) ~= model then
        return nil -- the handle was given to another vehicle during the wait (server handles are reused)
    end
    local lock = { plate = plate, model = modelOf(entity) }
    if owner == false then
        lock.vid = Keys.vidOf(entity)
        if not lock.vid then
            return nil
        end
    end
    return lock
end

---@param slots table[]? key slots of one plate
---@param lock table
---@return boolean
local function opens(slots, lock)
    for _, slot in ipairs(slots or {}) do
        if slot.count == 1 and KeyRules.fits(slot.metadata, lock.plate, lock.model, lock.vid) then
            return true
        end
    end
    return false
end

---Key slots of this player, by plate (one inventory read). nil = inventory unreadable (the caller refuses).
---@param source integer
---@return table<string, table[]>?
function Keys.slotsByPlate(source)
    local slots = Inv.itemSlots(source, DisDev.S.Keys.item)
    if not slots then
        return nil
    end
    local byPlate = {}
    for _, slot in ipairs(slots) do
        -- a key of a plate changed since (ChangePlate) carries the new plate from now on; too old = opens nothing
        local void = Keys.follow(source, slot)
        local p = not void and slot.count == 1 and KeyRules.plate(slot.metadata.plate)
        if p then
            byPlate[p] = byPlate[p] or {}
            byPlate[p][#byPlate[p] + 1] = slot
        end
    end
    return byPlate
end

---A key made before a plate change of its vehicle (ChangePlate, same model) gets the new plate in its metadata, written
---by the server (the inventory first; the slot is only read as moved once written). Keys of a vehicle nobody owns
---(vid) never follow.
---@param source integer
---@param slot table { slot, count, metadata }
---@return boolean void true = a key of a vehicle that left its plate more than K.PLATE_MOVE_DAYS ago: opens nothing
function Keys.follow(source, slot)
    local meta = slot.metadata
    if not PlateChange.any() or type(meta) ~= 'table' or meta.vid ~= nil or slot.count ~= 1 then
        return false -- no plate change recorded: nothing to follow (the usual case, no work per key)
    end
    local plate, model = KeyRules.plate(meta.plate), KeyRules.model(meta.model)
    if not plate or not model then
        return false
    end
    local new, void = PlateChange.follow(plate, model, math.tointeger(tonumber(meta.issued)))
    if void then
        return true
    end
    if not new then
        return false
    end
    local moved = Keys.metadata(new, model, nil)
    moved.issued = meta.issued -- still a key made before any later change of this plate
    if Inv.setMetadata(source, slot.slot, moved) then
        slot.metadata = moved
        Fw.log('info', 'key_followed_plate', { source = source, from = plate, to = new })
    end
    return false
end

---Key slots of this player for this plate (any model). nil = inventory unreadable.
---@param source integer
---@param plate string normalised
---@return table[]?
function Keys.keysOf(source, plate)
    local byPlate = Keys.slotsByPlate(source)
    return byPlate and (byPlate[plate] or {}) or nil
end

---Does this player carry the key of this vehicle? Unreadable inventory or unknown owner = no.
---@param source integer
---@param entity integer
---@param plate string judged plate
---@param byPlate? table<string, table[]> slots already read in this action
---@return boolean
function Keys.carries(source, entity, plate, byPlate)
    byPlate = byPlate or Keys.slotsByPlate(source)
    local slots = byPlate and byPlate[plate]
    if not slots or not slots[1] then
        return false -- no key of this plate: no base read
    end
    local lock = Keys.lockOf(entity, plate)
    return lock ~= nil and opens(slots, lock)
end

---A right given by the hook HasVehicleAccess of server/editable.lua (shared vehicles of a gang, a company…).
---@param source integer
---@param entity integer
---@param plate string
---@param action string
---@return boolean
function Keys.granted(source, entity, plate, action)
    return grantedBy('HasVehicleAccess', source, NetworkGetNetworkIdFromEntity(entity), plate, action)
end

---May this player act on this vehicle: his key, or a right given by HasVehicleAccess (shared vehicles of a gang…).
---@param source integer
---@param entity integer
---@param plate string
---@param action string 'lock_vehicle' | 'lock_trunk' | 'engine'
---@param byPlate? table<string, table[]>
---@return boolean
function Keys.hasAccess(source, entity, plate, action, byPlate)
    if Keys.carries(source, entity, plate, byPlate) then
        return true
    end
    return Keys.granted(source, entity, plate, action)
end

---Does this vehicle have a key system at all? (a key was given for it, it is locked by a key, or its plate is owned)
---NPC cars of the street never do: the game keeps its behaviour. nil = cannot tell now (owner unknown).
---@param entity integer
---@param plate string
---@return boolean?
function Keys.hasKeySystem(entity, plate)
    if claimed[entity] or locked[entity] or keyed.get(plate) or vids[entity] then
        return true
    end
    local owner = Fw.vehicleOwner(plate)
    if owner == nil then
        return nil
    end
    return owner ~= false
end

---A key exists for this plate (memory of this session, oldest out first): its vehicle needs the key to start.
---@param plate string
function Keys.noteKeyed(plate)
    keyed.set(plate, true)
end

---------------------------------------------------------------- vehicles noted at their creation (rules R2 / R4)

---A vehicle was created (entityCreated): its time and its first network owner (the client that created it).
---@param entity integer
function Keys.onCreated(entity)
    if not DoesEntityExist(entity) or GetEntityType(entity) ~= 2 then
        return
    end
    local owner = NetworkGetFirstEntityOwner(entity)
    created.set(entity, { at = GetGameTimer(), firstOwner = math.tointeger(owner) or -1 })
end

---@param entity integer
---@return table?
function Keys.created(entity)
    return created.get(entity)
end

---A vehicle was removed: everything noted about it is forgotten (its temporary keys go if the setting says so).
---@param entity integer
function Keys.onRemoved(entity)
    created.remove(entity)
    claimed[entity], locked[entity], lockGen[entity] = nil, nil, nil
    local vid = vids[entity]
    if vid then
        vids[entity], vidEntity[vid] = nil, nil
    end
    local t = temp[entity]
    temp[entity] = nil
    if t and DisDev.S.Keys.dropTempKeys and Keys.active() then
        CreateThread(function()
            for src in pairs(t.sources) do
                if isPlayer(src) then
                    Keys.removeOne(src, t.plate, 'gone', vid)
                end
            end
        end)
    end
end

---------------------------------------------------------------- give a key

---Metadata of a key (written by the server only): plate, model, label and image from the server list of the game,
---and the id of the entity for a vehicle nobody owns.
---@param plate string normalised
---@param model integer normalised
---@param vid? string
---@return table
function Keys.metadata(plate, model, vid)
    local info = Makes.LIST and Makes.LIST[model]
    local make, name, class = nil, nil, nil
    if info then
        make, name, class = info[1], info[2], info[3]
    end
    local label
    if make and make ~= '' and name and name ~= '' then
        label = locale('item_label', make, name, plate)
    elseif name and name ~= '' then
        label = locale('item_label_name', name, plate)
    else
        label = locale('item_label_plate', plate)
    end
    -- picture of its make and kind when we ship it, else of its family by class, else the plain key (never a broken
    -- picture); imageurl = our own file, read first by the ox_inventory UI (nothing to copy into ox_inventory)
    local image = KeyRules.image(DisDev.S.Keys, make, class)
    local url = Inv.imageUrl(image)
    if not url then
        image = KeyRules.image(DisDev.S.Keys, nil, class)
        url = Inv.imageUrl(image)
    end
    if not url then
        image = KeyRules.IMAGE.standard
        url = Inv.imageUrl(image)
    end
    return {
        plate = plate,
        model = model,
        vid = vid,
        issued = os.time(), -- a key made after a plate change never follows that change (ChangePlate)
        label = label,
        image = image,
        imageurl = url,
        description = locale('item_desc'),
    }
end

---Gives one key and tells everything (notification, journal, hook, event). The caller checked the rules.
---@param source integer
---@param lock table { plate, model, vid? }
---@param origin string
---@return boolean ok
---@return string code 'given' | 'no_room' | 'error' | 'unknown_item'
local function hand(source, lock, origin)
    local plate = lock.plate
    local result, code = Inv.giveItem(source, DisDev.S.Keys.item, Keys.metadata(plate, lock.model, lock.vid))
    if result == 'not_given' then
        if code == 'no_room' then
            Fw.notify(source, locale('key_no_room'), 'error')
        end
        Fw.log('warn', 'key_not_given', { source = source, plate = plate, code = code })
        return false, code or 'error'
    end
    -- 'uncertain' (AddItem raised, count unclear) counts as given: never a second key nor a refund (lesson 05/12)
    if result == 'given' then
        Fw.notify(source, locale('key_received', plate), 'success')
    end
    Keys.noteKeyed(plate)
    Fw.audit(source, 'key_issued', { plate = plate, origin = origin, uncertain = result == 'uncertain' or nil })
    event('key_issued', { source = source, plate = plate, origin = origin })
    TriggerEvent('disdev_vehicles:keyIssued', source, plate, origin)
    return true, 'given'
end

---Rule of every remise: the player receives a key only if he carries none that opens this vehicle. A key is never
---taken back. Unreadable inventory = nothing given (fail closed). CanIssueKey has a time budget; the inventory is read
---again after it.
---@param source integer
---@param lock table { plate, model, vid? }
---@param origin string 'export' | 'spawn' | 'alias' | 'drive'
---@return boolean ok
---@return string code 'given' | 'already' | 'disabled' | 'not_loaded' | 'unreadable' | 'refused' | 'busy' | …
function Keys.issueFor(source, lock, origin)
    if not DisDev.running or not Keys.active() then
        return false, 'disabled'
    end
    if not isPlayer(source) or not Fw.identifier(source) then
        return false, 'not_loaded'
    end
    local lockKey = source .. '|' .. lock.plate
    if issuing[lockKey] then
        return false, 'busy'
    end
    issuing[lockKey] = true
    local ok, a, b = pcall(function()
        local slots = Keys.keysOf(source, lock.plate)
        if not slots then
            return false, 'unreadable'
        end
        if opens(slots, lock) then
            return true, 'already'
        end
        local called, allowed, late = askHook('CanIssueKey', source, lock.plate, origin)
        if late or (called and allowed == false) then
            return false, 'refused'
        end
        slots = Keys.keysOf(source, lock.plate) -- read again: the hook may have waited
        if not slots then
            return false, 'unreadable'
        end
        if opens(slots, lock) then
            return true, 'already'
        end
        return hand(source, lock, origin)
    end)
    issuing[lockKey] = nil
    if not ok then
        DisDev.error(('key remise failed: %s'):format(tostring(a)))
        return false, 'error'
    end
    return a, b
end

---Gives the key of this vehicle entity (path A: trusted server caller; path B: ESX event). The plate is noted as its
---first sight (R5). A vehicle nobody owns gets its id; owner unknown = nothing given.
---@param source integer
---@param entity integer
---@param origin string
---@param plate? string plate given by a trusted server source (ESX: saved plate, already noted by the caller)
---@return boolean ok
---@return string code
function Keys.issue(source, entity, origin, plate)
    if not DoesEntityExist(entity) or GetEntityType(entity) ~= 2 then
        return false, 'no_vehicle'
    end
    local p = plate and KeyRules.plate(plate) or judgedPlate(entity)
    if not p then
        return false, 'no_plate'
    end
    local owner = Fw.vehicleOwner(p)
    if owner == nil then
        return false, 'unknown_owner'
    end
    if not DoesEntityExist(entity) then
        return false, 'no_vehicle'
    end
    local lock = { plate = p, model = modelOf(entity) }
    if owner == false then
        lock.vid = makeVid(entity)
    end
    local ok, code = Keys.issueFor(source, lock, origin)
    if ok then
        claimed[entity] = true
        if owner == false then
            local t = temp[entity] or { plate = p, sources = {} }
            t.sources[source] = true
            temp[entity] = t
        end
    end
    return ok, code
end

---The vehicle of this plate nearest to a player, within `radius` (same instance), nil when none. Instance, then
---distance, then plate (the plate is only read for the vehicles within reach).
---@param source integer
---@param plate string normalised
---@param radius number
---@return integer?
function Keys.findByPlate(source, plate, radius)
    local ped = GetPlayerPed(source)
    if ped == 0 then
        return nil
    end
    local here, bucket = GetEntityCoords(ped), GetPlayerRoutingBucket(source)
    local best, bestD2 = nil, radius * radius
    for _, vehicle in ipairs(allVehicles()) do
        if GetEntityRoutingBucket(vehicle) == bucket then
            local d2 = dist2(GetEntityCoords(vehicle), here)
            if d2 <= bestD2 and plateOf(vehicle) == plate then
                best, bestD2 = vehicle, d2
            end
        end
    end
    return best
end

---A key by plate (server alias of another key script, trusted caller): the vehicle of that plate near the player,
---else the saved model of a vehicle he owns.
---@param source integer
---@param plate any
---@param origin string
---@return boolean ok
---@return string code
function Keys.issueByPlate(source, plate, origin)
    local p = KeyRules.plate(plate)
    if not p or not isPlayer(source) then
        return false, 'invalid'
    end
    local entity = Keys.findByPlate(source, p, K.KEY_FIND_RADIUS)
    if entity then
        return Keys.issue(source, entity, origin)
    end
    local model = type(Fw.vehicleOwner(p)) == 'string' and Fw.ownedModel(source, p) or nil
    if not model then
        return false, 'no_vehicle'
    end
    return Keys.issueFor(source, { plate = p, model = model }, origin)
end

---Removes ONE key of this plate from a player (explicit call of a server script, or a temporary key whose vehicle
---is gone). Never our own « take back »: a key given stays.
---@param source integer
---@param plate any
---@param reason string
---@param vid? string only the key of this entity
---@return boolean ok
---@return string code
function Keys.removeOne(source, plate, reason, vid)
    local p = KeyRules.plate(plate)
    if not p or not isPlayer(source) then
        return false, 'invalid'
    end
    local slots = Keys.keysOf(source, p)
    if not slots then
        return false, 'unreadable'
    end
    local target
    for _, slot in ipairs(slots) do
        if not vid or slot.metadata.vid == vid then
            target = slot
            break
        end
    end
    if not target then
        return false, 'missing_key'
    end
    if not Inv.removeSlot(source, DisDev.S.Keys.item, target.slot) then
        return false, 'error'
    end
    Fw.audit(source, 'key_removed', { plate = p, reason = reason })
    return true, 'removed'
end

---Does this player carry a valid key for this plate? (exports of the other scripts, by plate only). A key of a vehicle
---nobody owns counts only while its entity exists.
---@param source any
---@param plate any
---@return boolean
function Keys.hasPlate(source, plate)
    local p = KeyRules.plate(plate)
    if not p or not isPlayer(source) then
        return false
    end
    for _, slot in ipairs(Keys.keysOf(source, p) or {}) do
        local vid = slot.metadata.vid
        if vid == nil or entityOfVid(vid) then
            return true
        end
    end
    return false
end

---------------------------------------------------------------- claim (client paths C and D, rules R1 to R5)

---@param source integer
---@param ped integer
---@param entity integer
---@return boolean
local function r1(source, ped, entity)
    if GetPlayerRoutingBucket(source) ~= GetEntityRoutingBucket(entity) then
        return false
    end
    return GetVehiclePedIsIn(ped, false) == entity
        or #(GetEntityCoords(ped) - GetEntityCoords(entity)) <= K.KEY_CLAIM_RADIUS
end

---@param entity integer
---@return boolean recent and created by a script (never a car of the street or a car parked for long)
local function r2(entity)
    local c = created.get(entity)
    if not c or GetGameTimer() - c.at > K.KEY_RECENT_MS then
        return false
    end
    return GetEntityPopulationType(entity) == K.KEY_POPULATION_SCRIPT
end

---Another existing vehicle carries this plate (a clone, or the original of a clone): no key on request.
---@param entity integer
---@param plate string
---@return boolean
local function plateElsewhere(entity, plate)
    for _, vehicle in ipairs(allVehicles()) do
        if vehicle ~= entity and plateOf(vehicle) == plate then
            return true
        end
    end
    return false
end

---R4 for a vehicle nobody owns: its first network owner only; a vehicle created by the server, its driver only. Never
---when another vehicle carries the same plate.
---@param source integer
---@param ped integer
---@param entity integer
---@param plate string
---@return boolean
local function r4(source, ped, entity, plate)
    local c = created.get(entity)
    local first = c and c.firstOwner or -1
    local mine
    if first > 0 then
        mine = first == source
    else
        mine = GetPedInVehicleSeat(entity, -1) == ped
    end
    return mine and not plateElsewhere(entity, plate)
end

---R3 for an owned vehicle: its owner only, and the model of the entity is the saved one (QBCore plates are not unique).
---@param source integer
---@param entity integer
---@param plate string
---@return boolean
local function r3(source, entity, plate)
    if not Fw.ownsVehicle(source, plate) then
        return false
    end
    local saved = Fw.ownedModel(source, plate)
    return saved ~= nil and DoesEntityExist(entity) and saved == modelOf(entity)
end

---A client asks for the key of a vehicle that just came out (alias of a key script, or the first driver). A refusal
---by the rules is silent (same answer); only « asked too fast » says so (`wait`: the client asks once more).
---@param source integer
---@param netId any
---@param origin any 'alias' | 'drive'
---@return table { ok = true, wait? = true }
function Keys.claim(source, netId, origin)
    local answer = { ok = true }
    if not DisDev.running or not Keys.active() or DisDev.S.Keys.giveOnSpawn == 'none' then
        return answer
    end
    if not Rate.hit(source, 'key_claim', 1, 1000) then
        return { ok = true, wait = true }
    end
    local why = origin == 'drive' and 'drive' or 'alias'
    local entity = vehicleFrom(netId)
    local ped = GetPlayerPed(source)
    if not entity or ped == 0 or claimed[entity] or not Fw.identifier(source) then
        return answer
    end
    if not r1(source, ped, entity) or not r2(entity) then
        return answer
    end
    -- the global cap counts only the claims that passed R1 and R2 (a flood of junk cannot fill it)
    if not Rate.global('key_claim', K.KEY_CLAIM_GLOBAL, 1000) then
        return { ok = true, wait = true }
    end
    local plate = judgedPlate(entity)
    if not plate then
        Fw.audit(source, 'key_plate_changed', { plate = plateOf(entity) })
        event('key_plate_changed', { source = source, plate = plateOf(entity) })
        return answer
    end
    local owner = Fw.vehicleOwner(plate) -- may wait (SQL): everything is read again after
    if owner == nil then
        return answer -- unknown: never « nobody »
    elseif owner then
        if not r3(source, entity, plate) then
            return answer
        end
        DisDev.module('ProvenVehicles').prove(entity, plate) -- owner and saved model checked: his saved vehicle
    elseif DisDev.S.Keys.giveOnSpawn == 'owned' or not r4(source, ped, entity, plate) then
        return answer
    end
    if
        not DoesEntityExist(entity)
        or claimed[entity]
        or judgedPlate(entity) ~= plate
        or not r1(source, ped, entity)
    then
        return answer
    end
    Keys.issue(source, entity, why, plate)
    return answer
end

---Claim by plate (client alias that only knows a plate): the vehicle of that plate near the player.
---@param source integer
---@param plate any
---@param origin string
---@return table
function Keys.claimPlate(source, plate, origin)
    local p = KeyRules.plate(plate)
    local entity = p and Keys.findByPlate(source, p, K.KEY_CLAIM_RADIUS)
    if not entity then
        return { ok = true }
    end
    return Keys.claim(source, NetworkGetNetworkIdFromEntity(entity), origin)
end

---------------------------------------------------------------- lock of the doors

---ChangePlate: the lock memory of this vehicle carries its new plate.
---@param entity integer
---@param new string normalised
function Keys.renote(entity, new)
    local l = locked[entity]
    if l then
        l.plate = new
    end
    local t = temp[entity]
    if t then
        t.plate = new
    end
end

---@param entity integer
---@return boolean
function Keys.isLocked(entity)
    return locked[entity] ~= nil
end

---Sets the door lock (server native, a RPC run by the network owner: read again and set again, 3 times at most).
---@param entity integer
---@param want boolean
---@param status? integer explicit eCarLock (break in: 7 lets the window be smashed); default 2 / 1 from want
local function applyLock(entity, want, status)
    status = status or (want and LOCKED or UNLOCKED)
    local gen = (lockGen[entity] or 0) + 1
    lockGen[entity] = gen
    SetVehicleDoorsLocked(entity, status)
    local tries = 0
    local function check()
        tries = tries + 1
        if lockGen[entity] ~= gen or not DoesEntityExist(entity) then
            return -- gone, or another order since
        end
        local now = GetVehicleDoorLockStatus(entity)
        if now ~= status and not (status == UNLOCKED and now == 0) then -- the server reads « unlocked » as 0
            SetVehicleDoorsLocked(entity, status)
            if tries < 3 then
                SetTimeout(K.KEY_LOCK_CHECK_MS, check)
            end
        end
    end
    SetTimeout(K.KEY_LOCK_CHECK_MS, check)
end

---Locks or unlocks the doors of a vehicle (memory first, then the native, then the display state bag).
---@param entity integer
---@param want boolean
---@param by integer? source of the player, nil for a server script
function Keys.setLocked(entity, want, by)
    if want then
        Trunks.setForced(entity, false) -- locked again with the key: a trunk broken into shuts again
        locked[entity] = { plate = plateOf(entity) or '', model = modelOf(entity) }
    else
        locked[entity] = nil
    end
    applyLock(entity, want)
    Entity(entity).state:set(K.STATE_VEH_LOCKED, want or nil, true)
    local netId = NetworkGetNetworkIdFromEntity(entity)
    TriggerEvent('disdev_vehicles:lockChanged', netId, want, by)
    event(want and 'veh_lock' or 'veh_unlock', { source = by, netId = netId, plate = plateOf(entity) })
end

---A trunk broken into (server/theft.lua): the doors stay locked by the key (memory kept), with this exact lock
---status (8: the trunk opens). The next lock or unlock with the key sets the usual status again.
---@param entity integer
---@param status integer eCarLock
function Keys.setStatus(entity, status)
    if locked[entity] then
        applyLock(entity, true, status)
    end
end

---A break in (server/theft.lua): the key lock is forgotten and the doors get this exact lock status (7 = the next
---entry smashes the window, 1 = open). The display state bag and the lock memory follow: the vehicle is no longer
---locked by a key.
---@param entity integer
---@param status integer eCarLock
---@param by integer? source of the thief
function Keys.forceStatus(entity, status, by)
    local was = locked[entity] ~= nil
    locked[entity] = nil
    applyLock(entity, false, status)
    if was then
        Entity(entity).state:set(K.STATE_VEH_LOCKED, nil, true)
        local netId = NetworkGetNetworkIdFromEntity(entity)
        TriggerEvent('disdev_vehicles:lockChanged', netId, false, by)
        event('veh_unlock', { source = by, netId = netId, plate = plateOf(entity) })
    end
end

---A display state bag written by someone else than this script (server without sv_stateBagStrictMode) gets the value
---of the server memory back (one tick later: the handler runs before the value is stored).
---@param bagName string
---@param value any
function Keys.onLockBag(bagName, value)
    local entity = GetEntityFromStateBagName(bagName)
    if entity == 0 or (value == true) == Keys.isLocked(entity) then
        return
    end
    SetTimeout(0, function()
        if DoesEntityExist(entity) and (Entity(entity).state[K.STATE_VEH_LOCKED] == true) ~= Keys.isLocked(entity) then
            Entity(entity).state:set(K.STATE_VEH_LOCKED, Keys.isLocked(entity) or nil, true)
        end
    end)
end

---Lock effects (gesture, horn, indicators) for the players near the vehicle only.
---@param entity integer
---@param want boolean
---@param actor integer? source who used the key (plays the gesture)
local function effects(entity, want, actor)
    local at, bucket = GetEntityCoords(entity), GetEntityRoutingBucket(entity)
    local netId = NetworkGetNetworkIdFromEntity(entity)
    local r2max = K.KEY_FX_RADIUS * K.KEY_FX_RADIUS
    for _, id in ipairs(GetPlayers()) do
        local src = math.tointeger(tonumber(id))
        local ped = src and GetPlayerPed(src) or 0
        if src and ped ~= 0 and GetPlayerRoutingBucket(src) == bucket and dist2(GetEntityCoords(ped), at) <= r2max then
            TriggerClientEvent(K.EVENT .. 'keys:fx', src, netId, want, actor)
        end
    end
end
Keys.effects = effects -- also the trunk lock when the doors follow it (server/trunk_actions.lua)

---The nearest vehicle within `range` that a key of this player opens (no aimed hint, or a hint refused). Instance,
---then distance, then plate; the base is asked only for the plates of his keys.
---@param source integer
---@param ped integer
---@param range number
---@param byPlate table<string, table[]>
---@return integer?
local function nearestKeyed(source, ped, range, byPlate)
    if not next(byPlate) then
        return nil
    end
    local here, bucket = GetEntityCoords(ped), GetPlayerRoutingBucket(source)
    local best, bestD2 = nil, range * range
    local waited = false
    for _, vehicle in ipairs(allVehicles()) do
        -- Keys.lockOf may wait (SQL): a vehicle further in the list can be gone by then (checked only after a wait)
        if (not waited or DoesEntityExist(vehicle)) and GetEntityRoutingBucket(vehicle) == bucket then
            local d2 = dist2(GetEntityCoords(vehicle), here)
            local p = d2 <= bestD2 and plateOf(vehicle)
            if p and byPlate[p] then
                waited = true
                local lock = Keys.lockOf(vehicle, p)
                if lock and opens(byPlate[p], lock) then
                    best, bestD2 = vehicle, d2
                end
            end
        end
    end
    return best
end

---Checks of one candidate vehicle: instance, distance of the way used, plate noted, key or granted right.
---@param source integer
---@param ped integer
---@param entity integer
---@param via string 'remote' | 'door' | 'item'
---@param byPlate table<string, table[]>
---@return string? plate the plate judged when allowed
---@return string? err
local function lockCandidate(source, ped, entity, via, byPlate)
    if not DoesEntityExist(entity) then
        return nil, 'key_none_near' -- gone during an earlier wait of this action
    end
    if GetPlayerRoutingBucket(source) ~= GetEntityRoutingBucket(entity) then
        return nil, 'key_too_far'
    end
    local distance = #(GetEntityCoords(ped) - GetEntityCoords(entity))
    if via == 'door' then
        if distance > K.KEY_DOOR_RADIUS or GetVehiclePedIsIn(ped, false) ~= 0 then
            return nil, 'err_too_far'
        end
    elseif distance > DisDev.S.Keys.range then
        return nil, 'key_too_far'
    end
    local plate = judgedPlate(entity)
    if not plate then
        Fw.audit(source, 'key_plate_changed', { plate = plateOf(entity) })
        event('key_plate_changed', { source = source, plate = plateOf(entity) })
        return nil, 'key_plate_mismatch'
    end
    if not Keys.hasAccess(source, entity, plate, 'lock_vehicle', byPlate) then
        return nil, via == 'remote' and 'key_none_near' or 'err_no_key'
    end
    return plate
end

---One lock / unlock, whatever the way (remote K, front door option, key used in the inventory).
---@param source integer
---@param hint any netId aimed by the client (a hint only: checked, never believed)
---@param via any 'remote' | 'door' | 'item'
---@return table { ok, locked?, error? }
function Keys.toggle(source, hint, via)
    if not DisDev.running or not Keys.active() or not DisDev.S.Keys.lockVehicle then
        return { ok = false, error = 'err_disabled' }
    end
    if not Rate.hit(source, 'key_toggle', 2, 1000) or not Rate.global('key_toggle', 60, 1000) then
        return { ok = false, error = 'err_wait' }
    end
    via = (via == 'door' or via == 'item') and via or 'remote'
    local ped = GetPlayerPed(source)
    if ped == 0 or not Fw.identifier(source) then
        return { ok = false, error = 'err_generic' }
    end
    local byPlate = Keys.slotsByPlate(source) or {} -- one inventory read for the whole action (unreadable = no key)
    local entity, plate, err = vehicleFrom(hint), nil, nil
    if entity then
        plate, err = lockCandidate(source, ped, entity, via, byPlate)
    end
    if not plate and via == 'remote' then
        local nearest = nearestKeyed(source, ped, DisDev.S.Keys.range, byPlate)
        if nearest then
            entity = nearest
            plate, err = lockCandidate(source, ped, nearest, via, byPlate)
        else
            err = 'key_none_near'
        end
    end
    if not plate or not entity then
        return { ok = false, error = err or 'key_none_near' }
    end
    -- the hook or the base may have waited: the same vehicle, plate and player
    if not DoesEntityExist(entity) or plateOf(entity) ~= plate or GetPlayerPed(source) ~= ped then
        return { ok = false, error = 'err_generic' }
    end
    local want = not Keys.isLocked(entity)
    Keys.setLocked(entity, want, source)
    TrunkActions.followDoors(entity, want, source) -- central locking: the trunk follows the doors
    effects(entity, want, source) -- gesture always; horn and indicators when Keys.lockFx (client)
    Fw.audit(source, want and 'veh_lock' or 'veh_unlock', { plate = plate, via = via })
    return { ok = true, locked = want, netId = NetworkGetNetworkIdFromEntity(entity) }
end

---The vehicle a key in the inventory points at, within reach: its own entity (key of a vehicle nobody owns), else the
---nearest vehicle of its plate. Second answer: the vehicle exists somewhere (too far) or not (gone).
---@param source integer
---@param plate string
---@param vid any
---@return integer? entity
---@return boolean exists
local function keyTarget(source, plate, vid)
    local own = entityOfVid(vid)
    if own then
        local ped = GetPlayerPed(source)
        local range = DisDev.S.Keys.range
        local near = GetEntityRoutingBucket(own) == GetPlayerRoutingBucket(source)
            and dist2(GetEntityCoords(own), GetEntityCoords(ped)) <= range * range
        return near and own or nil, true
    end
    if vid ~= nil then
        return nil, false -- its entity is gone
    end
    local entity = Keys.findByPlate(source, plate, DisDev.S.Keys.range)
    if entity then
        return entity, true
    end
    return nil, type(Fw.vehicleOwner(plate)) == 'string' -- an owned vehicle may be out of reach or in its garage
end

---The key in this slot was used in the inventory: toggles the vehicle of its plate if it is within reach.
---@param source integer
---@param slot any
function Keys.useSlot(source, slot)
    if not DisDev.running or not Keys.active() or not isPlayer(source) then
        return
    end
    if not Rate.hit(source, 'key_use', 2, 1000) or not Rate.global('key_use', K.KEY_USE_GLOBAL, 1000) then
        return
    end
    local item = Inv.slotItem(source, slot)
    if not item or item.name ~= DisDev.S.Keys.item or item.count ~= 1 then
        return
    end
    if Keys.follow(source, item) then
        return Fw.notify(source, locale('key_void'), 'error') -- its vehicle left this plate long ago
    end
    local plate, model = KeyRules.plate(item.metadata.plate), KeyRules.model(item.metadata.model)
    if not plate or not model then
        return Fw.notify(source, locale('key_blank'), 'error')
    end
    if not DisDev.S.Keys.lockVehicle then
        return Fw.notify(source, locale('err_disabled'), 'error')
    end
    local entity, exists = keyTarget(source, plate, item.metadata.vid)
    if not entity then
        return Fw.notify(source, locale(exists and 'key_too_far' or 'key_dead'), 'error')
    end
    if modelOf(entity) ~= model then
        return Fw.notify(source, locale('key_plate_mismatch'), 'error')
    end
    local result = Keys.toggle(source, NetworkGetNetworkIdFromEntity(entity), 'item')
    if result.ok then
        Fw.notify(source, locale(result.locked and 'veh_locked' or 'veh_unlocked'), 'success')
    elseif result.error ~= 'err_wait' then
        Fw.notify(source, DisDev.text(result.error), 'error')
    end
end

---------------------------------------------------------------- engine

---May this player start the engine of this vehicle? A vehicle with a key system needs the key (setting on).
---This is a comfort rule applied by the client (it keeps the engine off): never a security boundary.
---@param source integer
---@param netId any
---@return table { allowed: boolean, retry?: boolean }
function Keys.engine(source, netId)
    if not DisDev.running or not Keys.active() or not DisDev.S.Keys.engine then
        return { allowed = true }
    end
    if not Rate.hit(source, 'key_engine', 3, 1000) then
        return { allowed = false, retry = true }
    end
    local entity = vehicleFrom(netId)
    local ped = GetPlayerPed(source)
    if not entity or ped == 0 or GetVehiclePedIsIn(ped, false) ~= entity then
        return { allowed = true } -- not seated in it: nothing to decide (the client asks again when it is)
    end
    local plate = plateOf(entity)
    if not plate then
        return { allowed = true }
    end
    local system = Keys.hasKeySystem(entity, plate)
    if system == nil then
        return { allowed = false, retry = true } -- owner unknown now: asked again
    end
    if not system then
        return { allowed = true }
    end
    if not DoesEntityExist(entity) then
        return { allowed = true } -- gone during the owner read
    end
    local judged = judgedPlate(entity)
    return { allowed = judged ~= nil and Keys.hasAccess(source, entity, judged, 'engine') }
end

---Export CanStartEngine (HUDs, engine scripts): our engine rule for this player and vehicle, wherever he sits.
---Setting « key needed to start the engine » off (factory) or our keys off = always true. On: a vehicle with a key
---system needs his key (or a right of HasVehicleAccess); a car of the street never does. Inside a thread when on (the
---owner may be read in the base); outside a thread or unknown = false.
---@param source any
---@param netId any network id or entity of the vehicle
---@return boolean
function Keys.canStartEngine(source, netId)
    if not DisDev.running or not Keys.active() or not DisDev.S.Keys.engine then
        return true
    end
    local src = math.tointeger(tonumber(source))
    local entity = vehicleFrom(netId)
    if not src or not isPlayer(src) or not entity or not coroutine.isyieldable() then
        return false
    end
    local plate = plateOf(entity)
    if not plate then
        return true -- no plate: no key system
    end
    local system = Keys.hasKeySystem(entity, plate)
    if system == nil or not DoesEntityExist(entity) then
        return false
    end
    if not system then
        return true
    end
    local judged = judgedPlate(entity)
    return judged ~= nil and Keys.hasAccess(src, entity, judged, 'engine') == true
end

---Export ToggleEngine: starts or stops the engine of the vehicle this player drives, like our own engine rule does
---(the native runs on his client: SetVehicleEngineOn). Starting follows Keys.canStartEngine; stopping is always allowed.
---@param source any
---@param netId any network id or entity of the vehicle
---@param on any boolean
---@return boolean ok
---@return string? code 'invalid' | 'not_driver' | 'no_key'
function Keys.toggleEngine(source, netId, on)
    local src = math.tointeger(tonumber(source))
    local entity = vehicleFrom(netId)
    if type(on) ~= 'boolean' or not src or not isPlayer(src) or not entity or not DisDev.running then
        return false, 'invalid'
    end
    if GetPedInVehicleSeat(entity, -1) ~= GetPlayerPed(src) then
        return false, 'not_driver'
    end
    if on and not Keys.canStartEngine(src, entity) then
        return false, 'no_key'
    end
    TriggerClientEvent(K.EVENT .. 'keys:setEngine', src, NetworkGetNetworkIdFromEntity(entity), on)
    return true
end

---------------------------------------------------------------- duplicate

---A copy of the key, bought at a garage: the owner only (a key holder cannot), paid in advance, refunded if the key
---could not be given. One per character every 10 s. CanIssueKey has a time budget; ownership and room are read again
---after it.
---@param source integer
---@param plate any
---@param origin string
---@return boolean ok
---@return string code
function Keys.duplicate(source, plate, origin)
    local s = DisDev.S.Keys
    if not DisDev.running or not Keys.active() or not s.duplicate then
        return false, 'disabled'
    end
    local p = KeyRules.plate(plate)
    local id = isPlayer(source) and Fw.identifier(source)
    if not p or not id then
        return false, 'invalid'
    end
    if not Rate.hit('dup:' .. id, 'duplicate', 1, K.KEY_DUPLICATE_MS) then
        Fw.notify(source, locale('err_wait'), 'error')
        return false, 'rate'
    end
    if not Fw.ownsVehicle(source, p) then
        Fw.notify(source, locale('key_dup_not_owner'), 'error')
        return false, 'not_owner'
    end
    local model = Fw.ownedModel(source, p)
    if not model then
        local entity = Keys.findByPlate(source, p, K.KEY_FIND_RADIUS)
        model = entity and modelOf(entity) or nil
    end
    if not model then
        Fw.notify(source, locale('err_generic'), 'error')
        return false, 'unknown_model'
    end
    if not Inv.canCarry(source, s.item) then
        Fw.notify(source, locale('key_no_room'), 'error')
        return false, 'no_room'
    end
    local called, allowed, late = askHook('CanIssueKey', source, p, 'duplicate')
    if late or (called and allowed == false) then
        return false, 'refused'
    end
    -- read again after the hook (it may have waited): still the owner, still room
    if not isPlayer(source) or Fw.identifier(source) ~= id or not Fw.ownsVehicle(source, p) then
        Fw.notify(source, locale('key_dup_not_owner'), 'error')
        return false, 'not_owner'
    end
    if not Inv.canCarry(source, s.item) then
        Fw.notify(source, locale('key_no_room'), 'error')
        return false, 'no_room'
    end
    local price, account = s.duplicatePrice, nil
    if price > 0 then
        local balance
        account, balance = Payment.chooseAccount(source, price)
        if not account then
            Fw.notify(source, locale('err_generic'), 'error')
            return false, 'unknown_balance'
        end
        if balance < price then
            Fw.notify(source, locale('key_dup_no_money', ('%d $'):format(price)), 'error')
            return false, 'insufficient_funds'
        end
        local paid, code = Fw.pay(source, account, price, locale('reason_duplicate'))
        if not paid then
            if Fw.uncertain(code) then
                Fw.notify(source, locale('key_dup_uncertain'), 'error')
                Fw.log('warn', 'key_dup_pay_uncertain', { source = source, plate = p, price = price, code = code })
                return false, 'payment_uncertain'
            end
            Fw.notify(source, locale('key_dup_no_money', ('%d $'):format(price)), 'error')
            return false, code or 'refused'
        end
    end
    local result, code = Inv.giveItem(source, s.item, Keys.metadata(p, model))
    if result == 'not_given' then
        if account then
            local back, backCode = Fw.refund(source, account, price, locale('reason_duplicate_refund'))
            if not back then
                Fw.log('warn', 'key_dup_refund_failed', { source = source, plate = p, price = price, code = backCode })
            end
        end
        Fw.notify(source, locale('key_no_room'), 'error')
        return false, code or 'error'
    end
    Keys.noteKeyed(p)
    Fw.notify(source, locale('key_duplicated', p, ('%d $'):format(price)), 'success')
    Fw.audit(source, 'key_duplicated', { plate = p, price = price, origin = origin })
    event('key_duplicated', { source = source, plate = p, price = price })
    TriggerEvent('disdev_vehicles:keyIssued', source, p, 'duplicate')
    return true, 'given'
end

---------------------------------------------------------------- life

---Our keys turned off (setting, other key script): every door lock of ours is released.
function Keys.unlockAll()
    for entity in pairs(locked) do
        if DoesEntityExist(entity) then
            Keys.setLocked(entity, false, nil)
        end
    end
    locked = {}
end

---Resource stop: display state bags cleared (the doors stay as they are: a car locked stays locked). The ids of the
---entities stay in their server-only state bags (sv_stateBagStrictMode): keys still valid after a restart.
function Keys.stopAll()
    for entity in pairs(locked) do
        if DoesEntityExist(entity) then
            Entity(entity).state:set(K.STATE_VEH_LOCKED, nil, true)
        end
    end
    locked, claimed, temp, issuing, lockGen, vids, vidEntity = {}, {}, {}, {}, {}, {}, {}
    created.clear()
    keyed.clear()
end

local registered = false

---Callbacks registered once (Keys.active() refuses while the system is off or the resource stops).
function Keys.register()
    if registered then
        return
    end
    registered = true
    lib.callback.register(K.EVENT .. 'keys:toggle', Keys.toggle)
    lib.callback.register(K.EVENT .. 'keys:claim', Keys.claim)
    lib.callback.register(K.EVENT .. 'keys:engine', Keys.engine)
end
