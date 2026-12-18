-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Doors and bonnet (they replace the door options of ox_target, turned off with its convar `ox_target:defaults`):
--   one option per door at its bones (door_* / seat_*, like the original), two options per door so the label says what
--   happens (« Ouvrir » on a closed door, « Fermer » on an open one);
--   the engine lid where the layout of the model puts it (client/vehicle_layout.lua: front, or back for a rear
--   engine; the lid of a trunk at the front is in client/trunk_target.lua);
--   vans whose rear doors are doors 2 and 3 (no lid, hinges behind every seat): one option for both rear doors at
--   the middle of the back, and no door option for 2 / 3.
-- The network owner of the vehicle moves its doors; anyone else asks the server (server/doors.lua). The trunk lid is
-- in client/trunk_target.lua. Layouts are read once per model; canInteract only reads cached values and the lock.
local Doors = DisDev.module('Doors')
local Bones = DisDev.module('VehicleBones')
local Layout = DisDev.module('VehicleLayout')
local TargetOptions = DisDev.module('TargetOptions')
local TrunkGuard = DisDev.module('TrunkGuard')
local Marks = DisDev.module('Marks')
local K = DisDev.module('K')

local ICON_DOOR, ICON_BONNET, ICON_CARGO = 'fa-solid fa-car-side', 'fa-solid fa-car', 'fa-solid fa-truck-ramp-box'
local DISTANCE = 2.0
-- offsets relative to the model dimensions (ox_target): (0.5, 1, 0.5) = middle of the front, (0.5, 0, 0.5) the back
local OFFSET_FRONT, OFFSET_REAR = vec3(0.5, 1.0, 0.5), vec3(0.5, 0.0, 0.5)
local CARGO_DOORS = { K.DOOR_REAR_LEFT, K.DOOR_REAR_RIGHT }
local REAR_SEATS = { 'seat_dside_r', 'seat_pside_r' }
local REAR_HINGES = { 'door_dside_r', 'door_pside_r' }
-- like the door options of ox_target: the aimed point within 0.5 m of the door bone or 0.72 m of the seat bone, or
-- anywhere on the panel of the door (a band along the body from its hinge to its back edge, read once per model:
-- long doors of old cars and gull wings were out of reach of the two points, in-game review 13/12)
local DOOR_REACH, SEAT_REACH = 0.5, 0.72
local BAND_FRONT, BAND_INSIDE = 0.3, 0.15 -- m ahead of the hinge, m inside the seat line still on the panel
local BAND_MIN, BAND_MAX, BAND_DEFAULT = 0.8, 1.6, 1.2 -- length of a door panel (m)

local cargoModels = {} ---@type table<integer, boolean> model -> doors 2 / 3 are rear doors of a van
local bands = {} ---@type table<integer, table<integer, table|false>> model -> door -> panel band in local coordinates
local names = {} ---@type string[] options added (removed at the stop)
local DOOR_BONE, SEAT_BONE = {}, {} ---@type table<integer, string>, table<integer, string> door -> bone names
for door, suffix in pairs(K.DOOR_BONES) do
    DOOR_BONE[door], SEAT_BONE[door] = 'door_' .. suffix, 'seat_' .. suffix
end

---Are doors 2 / 3 of this model doors at the back (no lid, hinges behind every rear seat)? Kept per model.
---@param entity integer
---@return boolean
function Doors.isCargo(entity)
    local model = GetEntityModel(entity)
    local known = cargoModels[model]
    if known ~= nil then
        return known
    end
    local result = false
    local hasRearDoor = GetIsDoorValid(entity, K.DOOR_REAR_LEFT) or GetIsDoorValid(entity, K.DOOR_REAR_RIGHT)
    if not GetIsDoorValid(entity, K.BOOT_DOOR) and hasRearDoor then
        local lastSeat = math.huge -- the rear seat nearest to the back (extra rows _r1… of vans and buses count too)
        for _, seat in ipairs(REAR_SEATS) do
            for row = 0, 7 do
                local y = Bones.localY(entity, row == 0 and seat or (seat .. row))
                if y and y < lastSeat then
                    lastSeat = y
                end
            end
        end
        for _, hinge in ipairs(REAR_HINGES) do
            local y = Bones.localY(entity, hinge)
            if y and y < 0.0 and y < lastSeat then
                result = true
            end
        end
    end
    cargoModels[model] = result
    return result
end

---Are the rear doors of a van open (both, when it has both)?
---@param entity integer
---@return boolean
function Doors.cargoOpen(entity)
    local any, all = false, true
    for _, door in ipairs(CARGO_DOORS) do
        if GetIsDoorValid(entity, door) then
            if Bones.doorOpen(entity, door) then
                any = true
            else
                all = false
            end
        end
    end
    return any and all
end

---Lock status of the doors (eVehicleLockState). A vehicle whose doors were locked one by one (another script) reads
---« partial » (K.LOCK_PARTIAL) as a whole: the status of the driver door is the one a player meets at F then.
---@param entity integer
---@return integer
function Doors.lockStatus(entity)
    local status = GetVehicleDoorLockStatus(entity)
    if status == K.LOCK_PARTIAL then
        status = GetVehicleIndividualDoorLockStatus(entity, K.DOOR_FRONT_LEFT)
        return status > K.LOCK_UNLOCKED and status or K.LOCK_UNLOCKED
    end
    return status
end

---@param entity integer
---@return boolean
local function locked(entity)
    return Doors.lockStatus(entity) > K.LOCK_UNLOCKED
end

---Common filter of a door option: setting on, on foot, door there and whole; opening needs the vehicle unlocked,
---closing never does (a door left open on a locked car shuts with « Fermer », decision of 13/12).
---@param entity integer
---@param door integer
---@param open boolean
---@return boolean
local function usable(entity, door, open)
    return DisDev.C.doors
        and not cache.vehicle
        and GetIsDoorValid(entity, door)
        and not IsVehicleDoorDamaged(entity, door)
        and not (open and locked(entity))
end

---Local position of a bone (x across, y along the vehicle), nil when the model has none.
---@param entity integer
---@param bone string
---@return vector3?
local function localOf(entity, bone)
    local w = Bones.position(entity, bone)
    return w and GetOffsetFromEntityGivenWorldCoords(entity, w.x, w.y, w.z) or nil
end

---Panel of a door in local coordinates { side = -1 | 1, inner = |x| from which the body starts, front, back = y },
---false when the model has no bone for it. Kept per model.
---@param entity integer
---@param door integer 0-3
---@return table|false
local function bandOf(entity, door)
    local model = GetEntityModel(entity)
    local known = bands[model]
    if not known then
        known = {}
        bands[model] = known
    end
    local band = known[door]
    if band ~= nil then
        return band
    end
    band = false
    local hinge, seat = localOf(entity, DOOR_BONE[door]), localOf(entity, SEAT_BONE[door])
    if hinge then
        local x = seat and seat.x or hinge.x
        local length = BAND_DEFAULT
        if seat and seat.y < hinge.y then
            length = math.max(BAND_MIN, math.min(BAND_MAX, 2.0 * (hinge.y - seat.y) + 0.3))
        end
        local front, back = hinge.y + BAND_FRONT, hinge.y - length
        local behind = door <= K.DOOR_FRONT_RIGHT and localOf(entity, DOOR_BONE[door + 2]) or nil
        if behind and behind.y < hinge.y then
            back = math.max(back, behind.y + 0.05) -- the front door ends where the rear door begins
        end
        local ahead = door >= K.DOOR_REAR_LEFT and localOf(entity, DOOR_BONE[door - 2]) or nil
        if ahead then
            front = hinge.y + 0.05
        end
        if math.abs(x) > 0.05 then
            band = {
                side = x < 0 and -1 or 1,
                inner = math.max(0.0, math.abs(x) - BAND_INSIDE),
                front = front,
                back = back,
            }
        end
    end
    known[door] = band
    return band
end

---Is a point (local coordinates) on the panel of a door? (false: the model has no panel for it)
---@param band table|false
---@param aimed vector3
---@return boolean
local function onPanel(band, aimed)
    return band ~= false and aimed.x * band.side >= band.inner and aimed.y <= band.front and aimed.y >= band.back
end

---Is the aimed point at this door? (no point given: yes)
---@param entity integer
---@param coords vector3?
---@param door integer 0-3
---@return boolean
function Doors.atDoor(entity, coords, door)
    if not coords then
        return true
    end
    local doorAt = Bones.position(entity, DOOR_BONE[door])
    if not doorAt then
        return false
    end
    if #(coords - doorAt) < DOOR_REACH then
        return true
    end
    local aimed = GetOffsetFromEntityGivenWorldCoords(entity, coords.x, coords.y, coords.z)
    -- on the panel of the other door of this side (the rear door, just behind the front seat): that door only
    local other = door <= K.DOOR_FRONT_RIGHT and door + 2 or door - 2
    if GetIsDoorValid(entity, other) and onPanel(bandOf(entity, other), aimed) then
        return false
    end
    local seatAt = Bones.position(entity, SEAT_BONE[door])
    if seatAt ~= nil and #(coords - seatAt) < SEAT_REACH then
        return true
    end
    return onPanel(bandOf(entity, door), aimed)
end

---The rear doors of a van are its trunk: a locked trunk never opens them, both at once or one by one.
---@param entity integer
---@param door integer|string 0-4 or 'cargo'
---@param open boolean
---@return boolean
local function trunkKeepsShut(entity, door, open)
    if not open then
        return false
    end
    local rearDoor = door == K.DOOR_REAR_LEFT or door == K.DOOR_REAR_RIGHT
    local cargo = door == 'cargo' or (rearDoor and Doors.isCargo(entity))
    -- the bonnet of a car whose trunk is behind it (frunk of adder, torero…) is a trunk lid too
    local frunk = door == K.BONNET_DOOR
        and (Layout.trunkDoor(entity, 'front') == K.BONNET_DOOR or Layout.trunkDoor(entity, 'rear') == K.BONNET_DOOR)
    return (cargo or frunk) and TrunkGuard.isLocked(entity)
end

---Moves doors on this client (network owner only).
---@param entity integer
---@param doors integer[]
---@param open boolean
local function move(entity, doors, open)
    for _, door in ipairs(doors) do
        if GetIsDoorValid(entity, door) then
            if open then
                SetVehicleDoorOpen(entity, door, false, false)
            else
                SetVehicleDoorShut(entity, door, false)
            end
        end
    end
end

---Opens or closes: at once when this client owns the vehicle, else through the server.
---@param entity integer
---@param door integer|string 0-4 or 'cargo'
---@param open boolean
local function request(entity, door, open)
    if door == K.BOOT_DOOR then -- the « boot » lid always goes through the trunk rules of the server
        lib.callback(K.EVENT .. 'trunk:lid', false, function() end, NetworkGetNetworkIdFromEntity(entity), open)
        return
    end
    if NetworkGetEntityOwner(entity) == cache.playerId then
        if not (open and locked(entity)) and not trunkKeepsShut(entity, door, open) then
            move(entity, door == 'cargo' and CARGO_DOORS or { door }, open)
        end
        return
    end
    lib.callback(K.EVENT .. 'door:toggle', false, function() end, NetworkGetNetworkIdFromEntity(entity), door, open)
end
Doors.request = request -- also « Stockage » of a van (client/trunk_target.lua)

---Order of the server to the network owner: move this door.
---@param netId any
---@param door any
---@param open any
function Doors.onApply(netId, door, open)
    local id = math.tointeger(netId)
    if not id or not NetworkDoesNetworkIdExist(id) or type(open) ~= 'boolean' then
        return
    end
    local entity = NetToVeh(id)
    if entity == 0 or not DoesEntityExist(entity) or (open and locked(entity)) then
        return -- a locked vehicle never opens a door; closing is always allowed
    end
    if door == 'cargo' then
        if Doors.isCargo(entity) and not trunkKeepsShut(entity, door, open) then
            move(entity, CARGO_DOORS, open)
        end
        return
    end
    local index = math.tointeger(door)
    if not index or index < 0 or index > K.BONNET_DOOR or trunkKeepsShut(entity, index, open) then
        return
    end
    move(entity, { index }, open)
end

---Two options (open / close) for a side door.
---@param door integer
---@param out table[]
local function doorOptions(door, out)
    local bones = { DOOR_BONE[door], SEAT_BONE[door] }
    local rear = door >= K.DOOR_REAR_LEFT
    for _, open in ipairs({ true, false }) do
        out[#out + 1] = {
            name = ('%sdoor_%s_%d'):format(K.EVENT, open and 'open' or 'close', door),
            actionId = open and 'door_open' or 'door_close', -- DisDev fork: the key chosen by the player
            label = locale(open and 'target_door_open' or 'target_door_close'),
            icon = ICON_DOOR,
            bones = bones,
            distance = DISTANCE,
            canInteract = function(entity, _, coords)
                return not (rear and DisDev.C.cargo and Doors.isCargo(entity)) -- cached per model: first
                    and usable(entity, door, open)
                    and Bones.doorOpen(entity, door) ~= open
                    and Doors.atDoor(entity, coords, door)
            end,
            onSelect = function(data)
                request(data.entity, door, open)
            end,
        }
    end
end

---Engine lid options, at the front or at the back (the layout of the model gives the end and the door of the game).
---@param side string 'front' | 'rear'
---@param out table[]
local function bonnetOptions(side, out)
    local suffix = side == 'rear' and '_rear' or ''
    for _, open in ipairs({ true, false }) do
        out[#out + 1] = {
            name = ('%shood_%s%s'):format(K.EVENT, open and 'open' or 'close', suffix),
            actionId = open and 'hood_open' or 'hood_close',
            label = locale(open and 'target_hood_open' or 'target_hood_close'),
            icon = ICON_BONNET,
            offset = side == 'rear' and OFFSET_REAR or OFFSET_FRONT,
            distance = DISTANCE,
            canInteract = function(entity)
                local door = Layout.hoodDoor(entity, side) -- kept per model: most options leave here
                return door ~= nil and usable(entity, door, open) and Bones.doorOpen(entity, door) ~= open
            end,
            onSelect = function(data)
                local door = Layout.hoodDoor(data.entity, side)
                if door then
                    request(data.entity, door, open)
                end
            end,
        }
    end
end

---Rear doors of a van (both at once).
---@param out table[]
local function cargoOptions(out)
    for _, open in ipairs({ true, false }) do
        out[#out + 1] = {
            name = ('%scargo_%s'):format(K.EVENT, open and 'open' or 'close'),
            actionId = open and 'trunk_open' or 'trunk_close', -- the rear doors of a van are its trunk
            label = locale(open and 'target_cargo_open' or 'target_cargo_close'),
            icon = ICON_CARGO,
            offset = OFFSET_REAR,
            distance = DISTANCE,
            canInteract = function(entity)
                local c = DisDev.C
                return c.doors
                    and c.cargo
                    and not cache.vehicle
                    and not (open and locked(entity))
                    and Doors.isCargo(entity)
                    and not Marks.noTrunk(entity) -- the rear doors of a van are its trunk: another resource's (loot)
                    and not trunkKeepsShut(entity, 'cargo', open)
                    and Doors.cargoOpen(entity) ~= open
            end,
            onSelect = function(data)
                request(data.entity, 'cargo', open)
            end,
        }
    end
end

function Doors.start()
    local options = {}
    for door = K.DOOR_FRONT_LEFT, K.DOOR_REAR_RIGHT do
        doorOptions(door, options)
    end
    bonnetOptions('front', options)
    bonnetOptions('rear', options)
    cargoOptions(options)
    names = TargetOptions.addVehicle(options)
end

function Doors.stop()
    TargetOptions.removeVehicle(names)
    names = {}
end
