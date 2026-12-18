-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- The server decides everything. Each callback: rate limit first (1 per second per player and per name),
-- player loaded, netId of an existing automobile, same routing bucket, then its own checks read at the moment of the
-- action. Answer: true, data? | false, locale key of the refusal (the client only shows it).
local Actions = DisDev.module('TrunkActions')
local Trunks = DisDev.module('Trunks')
local Settings = DisDev.module('Settings')
local Rate = DisDev.module('Rate')
local Classes = DisDev.module('TrunkClasses')
local Fw = DisDev.module('Fw')
local Inv = DisDev.module('Inv')
local Keys = DisDev.module('Keys')
local KeysCompat = DisDev.module('KeysCompat')
local KeyRules = DisDev.module('KeyRules')
local Layouts = DisDev.module('Layouts')
local ModelClasses = DisDev.module('ModelClasses')
local ProvenVehicles = DisDev.module('ProvenVehicles')
local Doors = DisDev.module('Doors')
local K = DisDev.module('K')

local FORCED_REASONS = { gone = true, wrecked = true, water = true, dead = true }

---Common checks: the vehicle behind this netId, seen by the server, in the same instance as the player.
---@param source integer
---@param netId any
---@param name string callback name (rate limit key)
---@return table? ctx { ped, entity, netId, plate }
---@return string? err
function Actions.base(source, netId, name)
    if not DisDev.running then
        return nil, 'err_disabled' -- the resource is stopping
    end
    if not Rate.hit(source, name, 1, K.RATE_MS) then
        return nil, 'err_wait'
    end
    local ped = GetPlayerPed(source)
    if ped == 0 or not Fw.identifier(source) then
        return nil, 'err_generic'
    end
    local id = math.tointeger(netId)
    if not id or id < 1 or id > 65535 then
        return nil, 'err_generic'
    end
    local entity = NetworkGetEntityFromNetworkId(id)
    if entity == 0 or not DoesEntityExist(entity) or GetVehicleType(entity) ~= 'automobile' then
        return nil, 'err_no_trunk'
    end
    if GetPlayerRoutingBucket(source) ~= GetEntityRoutingBucket(entity) then
        return nil, 'err_too_far'
    end
    if Trunks.isForeign(entity) then
        return nil, 'err_trunk_other' -- the trunk of another resource
    end
    local plate = DisDev.trimPlate(GetVehicleNumberPlateText(entity))
    if not plate then
        return nil, 'err_no_trunk'
    end
    return { ped = ped, entity = entity, netId = id, plate = plate, firstPlate = Trunks.see(entity, plate) }
end

---After a wait (hook of server/editable.lua, owner read): the same vehicle behind the netId, same plate, same instance.
---@param source integer
---@param ctx table
---@return boolean
local function stillSame(source, ctx)
    return DoesEntityExist(ctx.entity)
        and NetworkGetEntityFromNetworkId(ctx.netId) == ctx.entity
        and DisDev.trimPlate(GetVehicleNumberPlateText(ctx.entity)) == ctx.plate
        and GetPlayerPed(source) == ctx.ped
        and GetPlayerRoutingBucket(source) == GetEntityRoutingBucket(ctx.entity)
end

---@param ctx table
---@param max number
---@return boolean
local function near(ctx, max)
    return #(GetEntityCoords(ctx.ped) - GetEntityCoords(ctx.entity)) <= max
end

---@param ctx table
---@return boolean
local function onFoot(ctx)
    return GetVehiclePedIsIn(ctx.ped, false) == 0
end

---@param entity integer
---@return boolean
local function vehicleLocked(entity)
    return not K.UNLOCKED[GetVehicleDoorLockStatus(entity)] or Keys.isLocked(entity) -- game lock or our key lock
end

---The doors keep the trunk shut: the vehicle is locked and its trunk was not broken into (server/theft.lua).
---@param entity integer
---@return boolean
local function doorsKeepTrunkShut(entity)
    return vehicleLocked(entity) and not Trunks.isForced(entity)
end

---An open lid lets someone into a locked car only when this script opened it (our « Ouvrir », entry, exit) and
---nobody closed it since: a lid opened by another script or forced by the network owner does not count.
---@param entity integer
---@return boolean
local function lidOpenByUs(entity)
    return Trunks.lidOpenedByUs(entity) and GetVehicleDoorStatus(entity, K.BOOT_DOOR) > 0
end

---@param source integer
---@param ped integer
---@return boolean
local function deadOrDown(source, ped)
    local dead = Fw.isDead(source)
    if dead == nil then
        return GetEntityHealth(ped) <= 0
    end
    return dead
end

---Checks of an entry on the player himself.
---@param source integer
---@param ctx table
---@return string? err
local function enterPlayerChecks(source, ctx)
    if Trunks.inside(source) then
        return 'err_state'
    end
    local since = Trunks.sinceExit(source)
    if since and since < K.REENTER_MS then
        return 'err_wait'
    end
    if deadOrDown(source, ctx.ped) then
        return 'err_state'
    end
    if Fw.isRestrained(source) == true or GetEntityAttachedTo(ctx.ped) ~= 0 then
        return 'err_restrained' -- handcuffed, carried or attached to anything (escort, other script)
    end
    if not onFoot(ctx) then
        return 'err_in_vehicle'
    end
    if not near(ctx, K.MAX_ENTER_DISTANCE) then
        return 'err_too_far'
    end
end

---Checks of an entry on the vehicle.
---@param ctx table
---@return string? err
local function enterVehicleChecks(ctx)
    if GetEntitySpeed(ctx.entity) >= K.MAX_ENTER_SPEED then
        return 'err_moving'
    end
    local model = GetEntityModel(ctx.entity)
    if Settings.isDenied(DisDev.S, model) or Classes.refused(model, DisDev.S.Trunk.classes) then
        return 'err_no_trunk'
    end
    local line = Layouts.find(Settings.layouts(DisDev.S.Trunk.models), model)
    if line and (line.climb == false or line.trunk == 'none') then
        return 'err_no_trunk' -- too small for a person, or no trunk at all (shared/vehicle_layouts.lua)
    end
    if Trunks.isLocked(ctx.entity) then
        return 'err_locked'
    end
    if Trunks.occupant(ctx.netId) then
        return 'err_full'
    end
    if vehicleLocked(ctx.entity) and not lidOpenByUs(ctx.entity) then
        return 'err_vehicle_locked'
    end
end

---@param source integer
---@param netId any
---@return boolean ok
---@return any data { emergencyMs } | locale key
function Actions.enter(source, netId)
    local ctx, err = Actions.base(source, netId, 'enter')
    if not ctx then
        return false, err
    end
    if not DisDev.S.Trunk.enter then
        return false, 'err_disabled'
    end
    err = enterPlayerChecks(source, ctx) or enterVehicleChecks(ctx)
    if err then
        return false, err
    end
    local allowed, key = DisDev.callCanHook('CanEnterTrunk', source, ctx.netId, ctx.plate)
    if not allowed then
        return false, key -- a hook in error refuses too
    end
    -- the hook may have waited: every check is read again before the reservation
    if not stillSame(source, ctx) or not DisDev.S.Trunk.enter then
        return false, 'err_generic'
    end
    err = enterPlayerChecks(source, ctx) or enterVehicleChecks(ctx)
    if err then
        return false, err
    end
    local token = Trunks.reserve(source, ctx.entity, ctx.netId, ctx.plate)
    Trunks.setLid(ctx.entity, ctx.netId, true)
    Trunks.checkAttached(source, token)
    Fw.audit(source, 'tr_enter', { plate = ctx.plate })
    Trunks.event('enter', { source = source, netId = ctx.netId, plate = ctx.plate })
    return true, { emergencyMs = DisDev.S.Trunk.emergencyMinutes * 60000 }
end

---@param source integer
---@param netId any
---@return boolean ok
---@return string? err
function Actions.exit(source, netId)
    if not Rate.hit(source, 'exit', 1, K.RATE_MS) then
        return false, 'err_wait'
    end
    local inside = Trunks.inside(source)
    if not inside or inside.netId ~= math.tointeger(netId) then
        return false, 'err_state'
    end
    local entity = inside.entity
    if not DoesEntityExist(entity) then
        Trunks.free(source, 'gone')
        return true
    end
    local emergency = false
    if Trunks.isLocked(entity) then
        if not Trunks.emergencyDue(inside) then
            return false, 'err_locked'
        end
        emergency = true
    end
    if GetEntitySpeed(entity) >= K.MAX_EXIT_SPEED then
        return false, 'err_moving'
    end
    Trunks.free(source, emergency and 'emergency' or 'exit')
    if not emergency then
        Trunks.setLid(entity, inside.netId, true) -- a forced lock stays shut (client/trunk_guard.lua)
    end
    Trunks.checkExit(source, entity, inside.plate)
    return true
end

---The client left the trunk by itself (vehicle gone, wrecked, in water, player dead): the place is freed; a reason the
---server can read and that does not match is written in the journal.
---@param source integer
---@param netId any
---@param reason any
---@return boolean ok
function Actions.forcedOut(source, netId, reason)
    if not Rate.hit(source, 'forcedOut', 1, K.RATE_MS) then
        return false
    end
    local inside = Trunks.inside(source)
    if not inside or inside.netId ~= math.tointeger(netId) or not FORCED_REASONS[reason] then
        return false
    end
    local entity = inside.entity
    local exists = DoesEntityExist(entity)
    local seen = true
    if reason == 'gone' then
        seen = not exists
    elseif reason == 'wrecked' then
        seen = not exists or GetEntityHealth(entity) <= 0 or GetVehicleEngineHealth(entity) <= -3999.0
    elseif reason == 'dead' then
        seen = deadOrDown(source, GetPlayerPed(source))
    elseif reason == 'water' then
        -- the server cannot read the water: a locked trunk or a vehicle standing still is the usual way to cheat out
        seen = not exists or not (Trunks.isLocked(entity) or GetEntitySpeed(entity) < K.WATER_STOPPED_SPEED)
    end
    if not seen then
        Fw.audit(source, 'tr_suspicious_exit', { plate = inside.plate, reason = reason })
    end
    Trunks.free(source, reason)
    return true
end

---Our « Ouvrir » / « Fermer » of the trunk (replaces the option of ox_target): respects both locks.
---@param source integer
---@param netId any
---@param open any
---@return boolean ok
---@return string? err
function Actions.lid(source, netId, open)
    local ctx, err = Actions.base(source, netId, 'lid')
    if not ctx then
        return false, err
    end
    if not onFoot(ctx) then
        return false, 'err_in_vehicle'
    end
    if not near(ctx, K.MAX_LID_DISTANCE) then
        return false, 'err_too_far'
    end
    if open == true then
        if Trunks.isLocked(ctx.entity) then
            return false, 'err_locked'
        end
        if doorsKeepTrunkShut(ctx.entity) then
            return false, 'err_vehicle_locked'
        end
    end
    Trunks.setLid(ctx.entity, ctx.netId, open == true)
    return true
end

---May this player lock / unlock this trunk?
---  * our keys run: the key of this vehicle (plate + model) in his inventory, or HasVehicleAccess (the owner has no
---    right of his own);
---  * another key script runs: its own HasKeys when it has one;
---  * keys off: the owner (or HasVehicleAccess), never for a car nobody owns.
---@param source integer
---@param ctx table
---@param plate string plate judged (kept at lock time for an unlock)
---@return boolean allowed
---@return string? err refusal key
function Actions.hasRight(source, ctx, plate)
    if Keys.active() then
        local p = KeyRules.plate(plate)
        if p and Keys.hasAccess(source, ctx.entity, p, 'lock_trunk') then
            return true
        end
        return false, 'err_no_key'
    end
    local other = KeysCompat.otherHasKey(source, ctx.entity, plate)
    if other ~= nil then
        return other, not other and 'err_no_key' or nil
    end
    local owner = Fw.vehicleOwner(plate)
    if owner == nil then
        return false, 'err_generic' -- owner unknown now (base busy): refused, never « nobody »
    elseif not owner then
        return false, 'err_no_owner'
    end
    if Fw.ownsVehicle(source, plate) or Keys.granted(source, ctx.entity, plate, 'lock_trunk') then
        return true
    end
    return false, 'err_not_owner'
end

---@param source integer
---@param netId any
---@param locked any
---@return boolean ok
---@return any data locked state | locale key
function Actions.lock(source, netId, locked)
    local ctx, err = Actions.base(source, netId, 'lock')
    if not ctx then
        return false, err
    end
    if not DisDev.S.Trunk.lock then
        return false, 'err_disabled'
    end
    if not onFoot(ctx) then
        return false, 'err_in_vehicle'
    end
    if not near(ctx, K.MAX_LOCK_DISTANCE) then
        return false, 'err_too_far'
    end
    local want = locked == true
    -- the plate judged: the one kept at lock time for an unlock, the one of the first sight for a lock (the network
    -- owner of a car can change its plate to one he owns)
    local kept = Trunks.tracked(ctx.entity)
    local judged = (not want and kept and kept.lockedAt) and kept.plate or ctx.firstPlate
    if judged ~= ctx.plate or (not want and kept and kept.lockedAt and kept.model ~= GetEntityModel(ctx.entity)) then
        Fw.audit(source, 'tr_plate_changed', { plate = ctx.plate, kept = judged })
        return false, 'err_plate_changed'
    end
    local right, refusal = Actions.hasRight(source, ctx, judged)
    if not right then
        return false, refusal or 'err_no_key'
    end
    -- the owner read may have waited: the vehicle, the plate and the player are read again
    if not stillSame(source, ctx) or not DisDev.S.Trunk.lock then
        return false, 'err_generic'
    end
    if not onFoot(ctx) then
        return false, 'err_in_vehicle'
    end
    if not near(ctx, K.MAX_LOCK_DISTANCE) then
        return false, 'err_too_far'
    end
    Actions.applyLock(ctx.entity, ctx.netId, ctx.plate, want)
    Fw.audit(source, want and 'tr_lock' or 'tr_unlock', { plate = ctx.plate })
    Trunks.event(want and 'lock' or 'unlock', { source = source, netId = ctx.netId, plate = ctx.plate })
    -- central locking: the doors follow, with the right to lock the vehicle itself (its key gives both)
    local keyPlate = KeyRules.plate(judged)
    if
        Actions.central()
        and Keys.isLocked(ctx.entity) ~= want
        and keyPlate
        and Keys.hasAccess(source, ctx.entity, keyPlate, 'lock_vehicle')
        and stillSame(source, ctx)
    then
        Keys.setLocked(ctx.entity, want, source)
        Keys.effects(ctx.entity, want, nil) -- horn and indicators (the client of the player plays the gesture)
    end
    return true, want
end

---Central locking (decision of 13/12, « like a real car »): while the key locks the doors (Keys.lockVehicle) and the
---trunk lock is on (Trunk.lock), the doors and the trunk share one lock: locking or unlocking one does the other.
---@return boolean
function Actions.central()
    local s = DisDev.S
    return s.Trunk.lock == true and s.Keys.lockVehicle == true and Keys.active()
end

---Locks or unlocks the trunk itself (no check: the caller decided). A locked trunk is always closed.
---@param entity integer
---@param netId integer
---@param plate string plate of the vehicle now (DisDev.trimPlate)
---@param want boolean
function Actions.applyLock(entity, netId, plate, want)
    if want then
        Trunks.setLid(entity, netId, false)
        local owner = NetworkGetEntityOwner(entity)
        if Doors.bonnetIsTrunk(entity) and math.type(owner) == 'integer' and owner > 0 then
            TriggerClientEvent(K.EVENT .. 'door:apply', owner, netId, 4, false) -- lid of a trunk at the front
        end
    end
    Trunks.setLocked(entity, netId, plate, want)
end

---The doors were locked or unlocked with the key (server/keys.lua): the trunk follows (central locking).
---@param entity integer
---@param want boolean
---@param source integer? player who used the key
function Actions.followDoors(entity, want, source)
    if not Actions.central() or GetVehicleType(entity) ~= 'automobile' or Trunks.isLocked(entity) == want then
        return
    end
    local plate = DisDev.trimPlate(GetVehicleNumberPlateText(entity))
    if not plate then
        return
    end
    Trunks.see(entity, plate)
    local netId = NetworkGetNetworkIdFromEntity(entity)
    Actions.applyLock(entity, netId, plate, want)
    Trunks.event(want and 'lock' or 'unlock', { source = source, netId = netId, plate = plate })
end

---Display comfort only: may this player see « Verrouiller le coffre »? Never an identifier sent to the client.
---@param source integer
---@param netId any
---@return boolean? nil = not answered now (asked too fast or too far): the client keeps nothing, asks again later
function Actions.mayLock(source, netId)
    local ctx, err = Actions.base(source, netId, 'mayLock')
    if err == 'err_wait' or err == 'err_too_far' then
        return nil
    end
    if not ctx then
        return false
    end
    if not near(ctx, K.MAX_OWNER_DISTANCE) then
        return nil -- too far: not an answer the client keeps
    end
    if ctx.firstPlate ~= ctx.plate then
        return false
    end
    return (Actions.hasRight(source, ctx, ctx.plate)) == true
end

---Is the storage of this vehicle open? The bonnet (4) only for the models ox_inventory serves from the front, else
---the boot lid (5) or both rear doors of a van (2 and 3), read by the server (synced door ratio).
---@param entity integer
---@return boolean
local function storageOpen(entity)
    if Inv.frontStorage(GetEntityModel(entity)) then
        return GetVehicleDoorStatus(entity, K.BONNET_DOOR) > 0
    end
    if GetVehicleDoorStatus(entity, K.BOOT_DOOR) > 0 then
        return true
    end
    if Trunks.lidOpenedByUs(entity) then
        return true -- opened by our « Ouvrir »: the synced status can stay at 0 on an open lid (Sultan RS, 16/12)
    end
    return GetVehicleDoorStatus(entity, K.DOOR_REAR_LEFT) > 0 and GetVehicleDoorStatus(entity, K.DOOR_REAR_RIGHT) > 0
end
Actions.storageOpen = storageOpen

---Does this vehicle keep its things in a stash of ours (a model of the layouts table with a trunk)?
---@param entity integer
---@return boolean
local function usesStash(entity)
    return Layouts.usesStash(Settings.layouts(DisDev.S.Trunk.models), GetEntityModel(entity))
end

local grants = {} ---@type table<integer, { id: string, entity: integer, plate: string, at: integer }> source -> stash
local tempIds = {} ---@type table<integer, string> entity -> its temporary stash (removed with the entity)

---Created by the script of a client (population « mission » and a player as first network owner): a cheater could
---give it any plate and model, so it never gets a storage of ours.
---@param entity integer
---@return boolean
local function clientMade(entity)
    local first = math.tointeger(NetworkGetFirstEntityOwner(entity)) or -1 -- read live (handles are reused)
    return GetEntityPopulationType(entity) == K.KEY_POPULATION_SCRIPT and first > 0
end
Actions.clientMade = clientMade

---Another existing vehicle carries this plate (a copy of the plate, or the original of a copy).
---@param entity integer
---@param plate string
---@return boolean
local function plateElsewhere(entity, plate)
    for _, vehicle in
        ipairs(GetAllVehicles() --[[@as integer[] ]])
    do
        if vehicle ~= entity and DisDev.trimPlate(GetVehicleNumberPlateText(vehicle)) == plate then
            return true
        end
    end
    return false
end

---The storage of this vehicle (lessons of 13/12: a plate can be changed, server handles are reused):
---  * `trunkx_<plate>` (kept in the database) only for a vehicle PROVEN to be the saved vehicle of its owner
---    (server/proven_vehicles.lua: created by the framework, or key claimed by its owner), plate and model unchanged
---    since, owned in the database with this model, carried by no other vehicle;
---  * else a stash with an id unique to this session, made for this entity, emptied and removed with it;
---  * nil for a vehicle created by a client script, or when the database cannot be read.
---@param ctx table
---@return string? id nil = refused
---@return boolean? temporary
local function stashOf(ctx)
    if ctx.firstPlate ~= ctx.plate or clientMade(ctx.entity) then
        return nil
    end
    if ProvenVehicles.plateOf(ctx.entity) == ctx.plate then
        local PlateChange = DisDev.module('PlateChange')
        PlateChange.retryStash(ctx.plate) -- a storage that could not follow a plate change yet
        if PlateChange.stashBlocked(ctx.plate) then
            return tempIds[ctx.entity], true -- the storage of this old plate still waits to follow its vehicle
        end
        local owned = Fw.plateOwnedWithModel(ctx.plate, GetEntityModel(ctx.entity))
        if owned == nil then
            return nil
        end
        if owned and not plateElsewhere(ctx.entity, ctx.plate) then
            return K.STASH_PREFIX .. ctx.plate, false
        end
    end
    return tempIds[ctx.entity], true
end

---Why the stash of this vehicle cannot be opened now (nil: it can): a model with a stash, the player on foot and
---near, the trunk and the doors unlocked.
---@param ctx table
---@return string? err
local function stashRefusal(ctx)
    if not usesStash(ctx.entity) then
        return 'err_no_trunk'
    end
    if not onFoot(ctx) then
        return 'err_in_vehicle'
    end
    if not near(ctx, K.MAX_LID_DISTANCE) then
        return 'err_too_far'
    end
    if Trunks.isLocked(ctx.entity) then
        return 'err_locked'
    end
    if doorsKeepTrunkShut(ctx.entity) then
        return 'err_vehicle_locked'
    end
end

---A new session stash for this entity (emptied and removed with it).
---@param entity integer
---@return string id
local function newSessionStash(entity)
    local id = Inv.newVehicleStashId()
    tempIds[entity] = id
    return id
end

---Notes the grant of this player on the stash, then opens it for him (size of a trunk of the class of the vehicle).
---@param source integer
---@param ctx table
---@param id string
---@return boolean opened
local function grantAndOpen(source, ctx, id)
    grants[source] = { id = id, entity = ctx.entity, plate = ctx.plate, at = GetGameTimer() }
    local size = K.STASH_SIZE[ModelClasses.of(GetEntityModel(ctx.entity)) or -1] or K.STASH_DEFAULT_SIZE
    local label = locale('stash_label', ctx.plate)
    return Inv.openStash(source, id, label, size[1], size[2], GetEntityCoords(ctx.entity))
end

---« Stockage » of a model whose trunk the game cannot open (shared/vehicle_layouts.lua): the server opens our stash
---for this player (size of a trunk of its class, read by the server: server/model_classes.lua). Same rules as a trunk:
---on foot, near, the doors and the trunk unlocked; the storage hook must be in place (it guards every later move).
---@param source integer
---@param netId any
---@return boolean ok
---@return string? err
function Actions.stash(source, netId)
    local ctx, err = Actions.base(source, netId, 'stash')
    if not ctx then
        return false, err
    end
    if not Inv.trunkStashHooked() then
        return false, 'err_disabled'
    end
    err = stashRefusal(ctx)
    if err then
        return false, err
    end
    local id, temporary = stashOf(ctx)
    if temporary == nil or not stillSame(source, ctx) then
        return false, 'err_no_trunk'
    end
    if temporary and not id then
        id = newSessionStash(ctx.entity)
    end
    ---@cast id string
    local opened = grantAndOpen(source, ctx, id)
    if not opened and temporary then -- not ours (marker missing): a fresh id, the other inventory left untouched
        Inv.forgetStash(id)
        opened = grantAndOpen(source, ctx, newSessionStash(ctx.entity))
    end
    if not opened then
        grants[source] = nil
        return false, 'err_generic'
    end
    Trunks.event('stash', { source = source, netId = ctx.netId, plate = ctx.plate })
    return true
end

---Is this opening / move of our stash the one the server opened for this player, still near and unlocked?
---@param source integer
---@param inventoryId string
---@return integer? entity
---@return string? err
local function granted(source, inventoryId)
    local g = grants[source]
    if not g or g.id ~= inventoryId or GetGameTimer() - g.at > K.STASH_GRANT_MS then
        return nil, 'err_generic'
    end
    local e, ped = g.entity, GetPlayerPed(source)
    if not DoesEntityExist(e) or ped == 0 or DisDev.trimPlate(GetVehicleNumberPlateText(e)) ~= g.plate then
        return nil, 'err_too_far'
    end
    if Trunks.see(e, g.plate) ~= g.plate or GetPlayerRoutingBucket(source) ~= GetEntityRoutingBucket(e) then
        return nil, 'err_too_far'
    end
    if #(GetEntityCoords(ped) - GetEntityCoords(e)) > K.MAX_LID_DISTANCE then
        return nil, 'err_too_far'
    end
    if doorsKeepTrunkShut(e) then
        return nil, 'err_vehicle_locked'
    end
    return e
end

---ChangePlate: the storage kept under the old plate moves to the new one (all or nothing). The players who had it open
---lose it (their screen closes): nobody moves an item of it meanwhile.
---@param old string
---@param new string
---@param model integer
---@return boolean? moved nil = ox_inventory could not answer (tried again at the next opening)
function Actions.movePlate(old, new, model)
    local from, to = K.STASH_PREFIX .. old, K.STASH_PREFIX .. new
    for src, g in pairs(grants) do
        if g.id == from then
            grants[src] = nil
            Inv.closeFor(src)
        end
    end
    local size = K.STASH_SIZE[ModelClasses.of(model) or -1] or K.STASH_DEFAULT_SIZE
    return Inv.moveStash(from, to, locale('stash_label', new), size[1], size[2])
end

---A vehicle was removed: its temporary stash goes with it (the handle may be given to another vehicle later), and
---every grant on it ends.
---@param entity integer
function Actions.onRemoved(entity)
    local id = tempIds[entity]
    tempIds[entity] = nil
    if id then
        Inv.removeStash(id)
    end
    for src, g in pairs(grants) do
        if g.entity == entity then
            grants[src] = nil
        end
    end
end

---A player left: his stash grant goes (nothing to close).
---@param source integer
function Actions.forgetGrant(source)
    grants[source] = nil
end

---Resource stopping: our stashes close (nobody keeps one open without the hooks).
function Actions.closeStashes()
    for src in pairs(grants) do
        grants[src] = nil
        Inv.closeFor(src)
    end
    for entity, id in pairs(tempIds) do
        tempIds[entity] = nil
        Inv.removeStash(id) -- never kept by a resource that forgot them
    end
end

---Refuses a storage, with a message to the player (none for a call without a player).
---@param source any
---@param key string locale key
---@return false
local function refuse(source, key)
    if math.type(source) == 'integer' and source > 0 then
        Fw.notify(source, locale(key), 'error')
    end
    return false
end

---One of our stashes: `trunkx_<plate>` of a proven vehicle, or a session stash.
---@param inventoryId any
---@return boolean
local function isOurStash(inventoryId)
    return type(inventoryId) == 'string'
        and (inventoryId:sub(1, #K.STASH_PREFIX) == K.STASH_PREFIX or Inv.isTempStash(inventoryId))
end

---Our stash: only the one the server opened for this player (see granted), and closed while its trunk is locked when
---the setting says so.
---@param source any
---@param inventoryId string
---@return boolean
local function ourStashAllowed(source, inventoryId)
    if not (math.type(source) == 'integer' and source > 0) then
        return false
    end
    local entity, why = granted(source, inventoryId)
    if not entity then
        return refuse(source, why or 'err_generic')
    end
    local t = DisDev.S.Trunk
    if t.lock and t.lockBlocksStash and Trunks.isLocked(entity) then
        return refuse(source, 'err_locked')
    end
    return true
end

---Storage hook (ox_inventory), whatever opened it (our « Stockage » or the vehicle option of ox_inventory itself):
---  * a locked trunk keeps its storage closed, owner included, when the setting says so. ox_inventory serves
---    `trunk<plate>` from ANY vehicle with that plate: the vehicle AND the plate are read, and a storage whose plate
---    cannot be read is refused (fail closed);
---  * « storage only with the lid open » (setting): the opening is refused while the lid is closed. ox_inventory opens
---    the lid itself only AFTER its opening succeeded, so its own option does nothing on a closed lid (message).
---  * our stash of a trunk the game cannot open (`trunkx_…`): only the one the server opened for this player, its
---    vehicle still near, same plate, unlocked; refused while this resource stops; the trunk storage of ox_inventory
---    of such a model is refused (one storage per vehicle).
---@param source integer
---@param netId integer? nil for a move of items (swapItems)
---@param plate string? plate taken from the inventory id
---@param inventoryId string? id of the inventory (trunk<plate> or trunkx_<plate>)
---@return boolean allowed
function Actions.stashAllowed(source, netId, plate, inventoryId)
    local ours = isOurStash(inventoryId)
    if not DisDev.running then
        return not ours
    end
    if ours then
        return ourStashAllowed(source, inventoryId --[[@as string]])
    end
    local entity = netId and NetworkGetEntityFromNetworkId(netId) or 0
    if entity ~= 0 and not DoesEntityExist(entity) then
        entity = 0
    end
    if entity ~= 0 and usesStash(entity) then
        return false -- this model keeps its things in our stash: never a second storage
    end
    local t, p = DisDev.S.Trunk, DisDev.trimPlate(plate)
    if (entity ~= 0 and Trunks.isForeign(entity)) or (entity == 0 and Trunks.plateForeign(p)) then
        return refuse(source, 'err_trunk_other') -- the trunk of another resource (its loot opens by its own options)
    end
    if t.lock and t.lockBlocksStash then
        if p == nil or Trunks.plateLocked(p) or (entity ~= 0 and Trunks.isLocked(entity)) then
            return refuse(source, 'err_locked')
        end
    end
    if t.stashNeedsLid and netId ~= nil and (entity == 0 or not storageOpen(entity)) then
        DisDev.debug(
            'storage refused, lid closed: netId %s entity %s boot status %s',
            tostring(netId),
            tostring(entity),
            entity ~= 0 and tostring(GetVehicleDoorStatus(entity, K.BOOT_DOOR)) or '-'
        )
        return refuse(source, 'err_lid_closed')
    end
    return true
end

-- The source of every callback is the one of ox_lib, never a value of the client.
local registered = false

---Registers the callbacks once (ox_lib cannot remove them: Actions.base refuses while the resource stops).
function Actions.register()
    if registered then
        return
    end
    registered = true
    lib.callback.register(K.EVENT .. 'trunk:enter', Actions.enter)
    lib.callback.register(K.EVENT .. 'trunk:exit', Actions.exit)
    lib.callback.register(K.EVENT .. 'trunk:forcedOut', Actions.forcedOut)
    lib.callback.register(K.EVENT .. 'trunk:lid', Actions.lid)
    lib.callback.register(K.EVENT .. 'trunk:lock', Actions.lock)
    lib.callback.register(K.EVENT .. 'trunk:mayLock', Actions.mayLock)
    lib.callback.register(K.EVENT .. 'trunk:stash', Actions.stash)
end
