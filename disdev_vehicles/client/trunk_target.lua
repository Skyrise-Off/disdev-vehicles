-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Options of the trunk on every vehicle, at each end where the layout of the model has a trunk (client/vehicle_layout.lua:
-- the back, the front of a rear engine car, both for a few models), or at the back of a van whose two rear doors are
-- its trunk. Official API of ox_target only (works with the original and with the DisDev fork, where each action has
-- a stable `actionId` the player gives the key he wants; `defaultKey`: U to lock, F to climb in, else E). Decision of
-- 13/12:
--   unlocked, closed: « Ouvrir » (lid here, rear doors of a van in client/doors.lua), « Verrouiller » (who may lock);
--   unlocked, open:   « Stockage », « Fermer »; F « Monter dans le coffre », except on a vehicle whose rear seats are
--                     reached from the back: there F lists « Place 1 », « Place 2 »… (seats.lua);
--   no lid the game can open (coquette2…): « Stockage » and « Verrouiller » at once;
--   locked:           « Déverrouiller » only (who may lock), on U like « Verrouiller ».
-- Central locking (server/trunk_actions.lua): with the key locking the doors, the trunk and the doors share one lock.
-- canInteract: display only, light (values kept per model, lock from the state bag handler). The server checks all.
local Target = DisDev.module('TrunkTarget')
local Inside = DisDev.module('TrunkInside')
local Anims = DisDev.module('TrunkAnims')
local Geometry = DisDev.module('TrunkGeometry')
local Layout = DisDev.module('VehicleLayout')
local Guard = DisDev.module('TrunkGuard')
local Doors = DisDev.module('Doors')
local Bones = DisDev.module('VehicleBones')
local TargetOptions = DisDev.module('TargetOptions')
local ClientKeys = DisDev.module('ClientKeys')
local SeatOptions = DisDev.module('SeatOptions')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')
local Marks = DisDev.module('Marks')

local ICON_LID, ICON_LOCK, ICON_UNLOCK, ICON_IN, ICON_STORAGE =
    'fa-solid fa-car-rear',
    'fa-solid fa-lock',
    'fa-solid fa-lock-open',
    'fa-solid fa-user-secret',
    'fa-solid fa-box-open'
-- offset relative to the model dimensions (ox_target): (0.5, 0, 0.5) = middle of the back, (0.5, 1, 0.5) the front.
-- ox_inventory keeps its storage open only within 1.5 m of the same point.
local OFFSETS = { rear = vec3(0.5, 0.0, 0.5), front = vec3(0.5, 1.0, 0.5) }
local DISTANCE = 2.0
local STORAGE_DISTANCE = 1.5

local owners, ownerCount = {}, 0 ---@type table<string, { value: boolean, at: integer }>, integer plate -> answer
local pendingAt = nil ---@type integer? time of the request still waiting for its answer
local lastAsk = 0 -- time of the last « am I the owner » request (all vehicles together)
local names = {} ---@type string[] options added (removed at the stop)

local plates, plateCount = {}, 0 ---@type table<integer, { plate: string, at: integer }>, integer
local PLATE_MS, MAX_PLATES = 1000, 128

---Plate of a vehicle, kept 1 s per handle (canInteract runs often).
---@param vehicle integer
---@return string
local function plateOf(vehicle)
    local now = GetGameTimer()
    local hit = plates[vehicle]
    if hit and now - hit.at < PLATE_MS then
        return hit.plate
    end
    local plate = DisDev.trimPlate(GetVehicleNumberPlateText(vehicle)) or ''
    if hit then
        hit.plate, hit.at = plate, now
    else
        plateCount = plateCount + 1
        if plateCount > MAX_PLATES then -- handles are integers (never collected): start again
            plates, plateCount = {}, 1
        end
        plates[vehicle] = { plate = plate, at = now }
    end
    return plate
end

---A trunk at this end of the vehicle (layout of the model), the player on foot and outside any trunk.
---@param vehicle integer
---@param side string
---@return boolean
local function hasTrunk(vehicle, side)
    return Layout.trunk(vehicle, side) ~= nil -- kept per model: most options leave here at once
        and not cache.vehicle
        and not Inside.active()
        and not Marks.noTrunk(vehicle) -- the trunk of another resource (client/vehicle_marks.lua)
end

---The door of the game that opens the trunk at this end, nil when there is no lid (or it was torn off).
---@param vehicle integer
---@param side string
---@return integer?
local function lidDoor(vehicle, side)
    local door = Layout.trunkDoor(vehicle, side)
    if door and GetIsDoorValid(vehicle, door) and not IsVehicleDoorDamaged(vehicle, door) then
        return door
    end
    return nil
end

---@param vehicle integer
---@param side string
---@return boolean the lid at this end is open (false when there is no lid)
local function lidOpen(vehicle, side)
    local door = lidDoor(vehicle, side)
    return door ~= nil and Bones.doorOpen(vehicle, door)
end

---Van whose two rear doors are its trunk (no lid), seen from the back.
---@param vehicle integer
---@param side string
---@return boolean
local function hasCargo(vehicle, side)
    return side == 'rear'
        and not cache.vehicle
        and not Inside.active()
        and Doors.isCargo(vehicle)
        and not Marks.noTrunk(vehicle)
end

---A trunk at this side: a lid, or the rear doors of a van.
---@param vehicle integer
---@param side string
---@return boolean
local function hasBack(vehicle, side)
    return hasTrunk(vehicle, side) or hasCargo(vehicle, side)
end

---Is the trunk at this end open: the lid open, both rear doors of a van open, or a trunk without a lid at all.
---@param vehicle integer
---@param side string
---@return boolean
local function backOpen(vehicle, side)
    -- the shape of the van, never its options: rear doors of a loot van (disdevNoTrunk) shut = its seats out of reach
    if side == 'rear' and Doors.isCargo(vehicle) and not hasTrunk(vehicle, side) then
        return Doors.cargoOpen(vehicle)
    end
    return lidDoor(vehicle, side) == nil or lidOpen(vehicle, side)
end
Target.backOpen = backOpen -- also the seats reached from the back (client/seats.lua)

local WAIT_OPEN_MS = 1500

---Waits (at most WAIT_OPEN_MS) until the trunk shows open on this client.
---@param isOpen fun(): boolean
---@return boolean open
local function waitOpen(isOpen)
    local untilAt = GetGameTimer() + WAIT_OPEN_MS
    while not isOpen() do
        if GetGameTimer() > untilAt then
            return false
        end
        Wait(50)
    end
    Wait(200) -- the server reads the synced door state
    return true
end

---@param vehicle integer
---@return boolean
local function locked(vehicle)
    return Guard.isLocked(vehicle) -- local table of the state bag handler, no state bag read per canInteract
end

---Doors of the whole vehicle locked (8 = « boot only » counts as unlocked for the trunk).
---@param vehicle integer
---@return boolean
local function doorsLocked(vehicle)
    local status = GetVehicleDoorLockStatus(vehicle)
    return status > 1 and status ~= 8
end

---Keeps an owner answer; old answers go first when the list is full.
---@param plate string
---@param value boolean
local function keepOwner(plate, value)
    if not owners[plate] then
        ownerCount = ownerCount + 1
        if ownerCount > K.MAX_CLIENT_OWNERS then
            local now = GetGameTimer()
            for p, hit in pairs(owners) do
                if now - hit.at >= K.CLIENT_OWNER_CACHE_MS then
                    owners[p], ownerCount = nil, ownerCount - 1
                end
            end
            if ownerCount > K.MAX_CLIENT_OWNERS then
                owners, ownerCount = {}, 1
            end
        end
    end
    owners[plate] = { value = value, at = GetGameTimer() }
end

---@param plate string
local function forgetOwner(plate)
    if owners[plate] then
        owners[plate], ownerCount = nil, ownerCount - 1
    end
end

---May this player lock this trunk: the key in the cache of client/keys.lua at once, else the answer of the server
---(owner without our keys, HasVehicleAccess, key of another key script; option hidden until the server answered). Asked only within reach of the option, one
---request at a time and one per K.OWNER_ASK_MS for all vehicles together.
---@param vehicle integer
---@param distance number? distance given by ox_target to canInteract
---@return boolean
local function isOwner(vehicle, distance)
    if DisDev.C.keys and ClientKeys.hasKey(vehicle) then
        return true
    end
    local plate = plateOf(vehicle)
    local now = GetGameTimer()
    local hit = owners[plate]
    if hit and now - hit.at < K.CLIENT_OWNER_CACHE_MS then
        return hit.value
    end
    if (distance or 0.0) > DISTANCE then
        return false
    end
    if pendingAt and now - pendingAt >= K.OWNER_PENDING_MS then
        pendingAt = nil -- answer lost: ask again
    end
    if pendingAt or now - lastAsk < K.OWNER_ASK_MS then
        return false
    end
    pendingAt, lastAsk = now, now
    lib.callback(K.EVENT .. 'trunk:mayLock', false, function(answer)
        pendingAt = nil
        if answer ~= nil then -- nil = asked too fast or too far: not kept
            keepOwner(plate, answer == true)
        end
    end, NetworkGetNetworkIdFromEntity(vehicle))
    return false
end

---Opens or closes the lid at this end: the « boot » through the trunk rules of the server, the bonnet of a trunk at
---the front through the door relay (client/doors.lua; the server keeps it shut while the trunk is locked).
---@param data table option data of ox_target
---@param side string
---@param open boolean
---@return boolean ok
local function lid(data, side, open)
    local door = lidDoor(data.entity, side)
    if door == K.BONNET_DOOR then
        Doors.request(data.entity, door, open)
        return true
    end
    local ok, err = lib.callback.await(K.EVENT .. 'trunk:lid', false, NetworkGetNetworkIdFromEntity(data.entity), open)
    if not ok then
        Fw.notify(DisDev.text(err), 'error')
    end
    return ok == true
end

---@param data table
---@param want boolean
local function lock(data, want)
    if not ClientKeys.claim() then
        return -- the remote on the same key took this press
    end
    local netId = NetworkGetNetworkIdFromEntity(data.entity)
    local ok, err = lib.callback.await(K.EVENT .. 'trunk:lock', false, netId, want)
    if not ok then
        Fw.notify(DisDev.text(err), 'error')
        if err == 'err_no_key' or err == 'err_not_owner' or err == 'err_no_owner' or err == 'err_plate_changed' then
            forgetOwner(plateOf(data.entity))
        end
        return
    end
    CreateThread(function()
        Anims.once(cache.ped, K.ANIM.fob, 900, 48) -- remote key gesture (upper body)
    end)
    Fw.notify(locale(want and 'ok_locked' or 'ok_unlocked'), 'success')
end

---« Stockage »: the trunk inventory of ox_inventory (its own weight and slots).
---@param entity integer
---@param door integer|integer[]
local function storage(entity, door)
    if not Fw.openTrunkStorage(entity, door) then
        DisDev.debug('storage not opened (refused by ox_inventory or our hook)')
    end
end

---« Stockage »: the storage of ox_inventory (its own inventory of the trunk, or the stash of a model the game cannot
---open, shared/vehicle_layouts.lua). The lid (or the rear doors of a van) opens first when it is closed. The server
---keeps its own rules (locked trunk, « storage only with the trunk open », the stash opened by the server only).
---@param data table option data of ox_target
---@param side string
local function openStorage(data, side)
    local entity = data.entity
    if hasCargo(entity, side) and not hasTrunk(entity, side) then
        if not Doors.cargoOpen(entity) then
            Doors.request(entity, 'cargo', true)
            waitOpen(function()
                return Doors.cargoOpen(entity)
            end)
        end
        storage(entity, { K.DOOR_REAR_LEFT, K.DOOR_REAR_RIGHT })
        return
    end
    local door = lidDoor(entity, side)
    if door and not lidOpen(entity, side) then
        if not lid(data, side, true) then
            return
        end
        waitOpen(function()
            return lidOpen(entity, side)
        end)
    end
    if Layout.of(entity).stash then
        local ok, err = lib.callback.await(K.EVENT .. 'trunk:stash', false, NetworkGetNetworkIdFromEntity(entity))
        if not ok then
            Fw.notify(DisDev.text(err), 'error')
        end
        return
    end
    storage(entity, door or K.BOOT_DOOR)
end

---@param side string 'rear' | 'front'
---@return table[] options # menu order: Ouvrir / Stockage / Fermer, Verrouiller / Déverrouiller, then F
local function optionsFor(side)
    local offset = OFFSETS[side]
    local suffix = side == 'front' and '_front' or ''
    local function base(name, label, icon, actionId, key)
        local option = { name = ('%strunk_%s%s'):format(K.EVENT, name, suffix), label = label, icon = icon }
        option.actionId = actionId -- DisDev fork: the key chosen by the player (ignored by the original)
        option.defaultKey = key -- DisDev fork: key until the player picks one, nil = E (ignored by the original)
        option.offset, option.distance = offset, DISTANCE
        return option
    end
    local open = base('open', locale('target_lid_open'), ICON_LID, 'trunk_open')
    open.canInteract = function(entity)
        return DisDev.C.doors
            and hasTrunk(entity, side)
            and lidDoor(entity, side) ~= nil
            and not locked(entity)
            and not doorsLocked(entity)
            and not lidOpen(entity, side)
    end
    open.onSelect = function(data)
        lid(data, side, true)
    end
    local store = base('storage', locale('target_storage'), ICON_STORAGE, 'trunk_storage')
    store.distance = STORAGE_DISTANCE
    store.canInteract = function(entity)
        return DisDev.C.storage
            and hasBack(entity, side)
            and not locked(entity)
            and not doorsLocked(entity)
            and backOpen(entity, side)
    end
    store.onSelect = function(data)
        openStorage(data, side)
    end
    local close = base('close', locale('target_lid_close'), ICON_LID, 'trunk_close')
    close.canInteract = function(entity)
        return DisDev.C.doors and hasTrunk(entity, side) and not locked(entity) and lidOpen(entity, side)
    end
    close.onSelect = function(data)
        lid(data, side, false)
    end
    local lockOpt = base('lock', locale('target_veh_lock'), ICON_LOCK, 'lock', 'U')
    lockOpt.canInteract = function(entity, distance)
        return DisDev.C.lock
            and hasBack(entity, side)
            and not locked(entity)
            and (not backOpen(entity, side) or lidDoor(entity, side) == nil and not hasCargo(entity, side)) -- closed
            -- (a trunk without any lid, kept in our stash: always)
            and isOwner(entity, distance)
    end
    lockOpt.onSelect = function(data)
        lock(data, true) -- the server closes the lid / the rear doors of a locked trunk
    end
    local unlock = base('unlock', locale('target_veh_unlock'), ICON_UNLOCK, 'unlock', 'U')
    unlock.canInteract = function(entity, distance)
        return DisDev.C.lock and hasBack(entity, side) and locked(entity) and isOwner(entity, distance)
    end
    unlock.onSelect = function(data)
        lock(data, false)
    end
    local getIn = base('enter', locale('target_get_in'), ICON_IN, 'trunk_climb', 'F')
    getIn.canInteract = function(entity)
        local c = DisDev.C
        return c.enter
            and hasTrunk(entity, side)
            and lidDoor(entity, side) == K.BOOT_DOOR -- a person climbs in through the « boot » lid only
            and Geometry.side(entity) == side
            and not locked(entity) -- locked: not shown at all (decision of 11/12), the server refuses anyway
            and lidOpen(entity, side) -- open first (decision of 13/12)
            and Layout.of(entity).climb -- too small for a person (shared/vehicle_layouts.lua)
            and c.classes[GetVehicleClass(entity)] == true
            and not c.denied[GetEntityModel(entity) & 0xFFFFFFFF]
            and not SeatOptions.fromBack(entity) -- rear seats reached from the back: F gives the seats there
            and not Inside.busy()
    end
    getIn.onSelect = function(data)
        Inside.enter(data.entity)
    end
    return { open, store, close, lockOpt, unlock, getIn }
end

-- The storage option of ox_inventory (same inventory as ours, but shown on a closed lid) is hidden with the
-- display-only export hideOption of the DisDev ox_target fork (showOption gives it back). The original ox_target has no
-- such export: the pcall fails silently and its option stays visible (the server still refuses a closed or locked
-- trunk). The fork releases our rule when this resource stops and forgets it when it restarts (Target.start hides the
-- option again).
local OX_STORAGE = { resource = 'ox_inventory', icon = 'fas fa-truck-ramp-box' } -- ox_inventory 2.48.2
local hiddenId = nil ---@type integer?

---Hides the storage option of ox_inventory while ours is on, shows it again when ours is off.
function Target.refreshOxStorage()
    local want = DisDev.C.storage == true and GetResourceState('ox_target') == 'started'
    if want and not hiddenId then
        local ok, id = pcall(function()
            return exports.ox_target:hideOption('vehicle', OX_STORAGE)
        end)
        hiddenId = ok and math.type(id) == 'integer' and id or nil
    elseif not want and hiddenId then
        local id = hiddenId
        hiddenId = nil
        pcall(function()
            return exports.ox_target:showOption(id)
        end)
    end
end

---Adds our options (official API: exports.ox_target:addGlobalVehicle).
function Target.start()
    local options = {}
    for _, side in ipairs({ 'rear', 'front' }) do
        for _, option in ipairs(optionsFor(side)) do
            options[#options + 1] = option
        end
    end
    names = TargetOptions.addVehicle(options)
    hiddenId = nil -- a restart of ox_target forgot the rule
    Target.refreshOxStorage()
end

---Our options removed (ox_target also forgets them by itself when this resource stops).
function Target.stop()
    if hiddenId and GetResourceState('ox_target') == 'started' then
        local id = hiddenId
        pcall(function()
            return exports.ox_target:showOption(id)
        end)
    end
    hiddenId = nil
    TargetOptions.removeVehicle(names)
    names = {}
end

---Order of the server to the network owner of the vehicle: open or close its lid.
---@param netId any
---@param open any
function Target.onSetLid(netId, open)
    local id = math.tointeger(netId)
    if not id or not NetworkDoesNetworkIdExist(id) then
        return
    end
    local vehicle = NetToVeh(id)
    if vehicle == 0 or not DoesEntityExist(vehicle) then
        return
    end
    if not GetIsDoorValid(vehicle, K.BOOT_DOOR) then
        if open ~= true and Doors.isCargo(vehicle) then
            -- a van locked: its rear doors are its trunk and close too
            SetVehicleDoorShut(vehicle, K.DOOR_REAR_LEFT, false)
            SetVehicleDoorShut(vehicle, K.DOOR_REAR_RIGHT, false)
        end
        return
    end
    if open == true then
        SetVehicleDoorOpen(vehicle, K.BOOT_DOOR, false, false)
    else
        SetVehicleDoorShut(vehicle, K.BOOT_DOOR, false)
    end
end
