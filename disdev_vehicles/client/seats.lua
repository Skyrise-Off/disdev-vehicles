-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Choice of the seat: one « Monter » option per seat, at the place where you get in for that seat, shown only while
-- that seat is free. One action « seat » for the DisDev ox_target (`actionId`: the player picks its key, F by
-- default with `defaultKey`), a normal line of the ALT menu at that spot with the original. Choosing it seats the
-- player in that exact seat.
--   front seats: at the front doors (door / seat bones, like the door options: same prompt as « Ouvrir »);
--   rear left / right behind their own side door: on the bones of that door (same prompt as its « Ouvrir »), or
--   aimed at the side of the body at that seat's row;
--   other rows reached by a side door: « Monter » at that seat's bone, checked on the side of the body at its row;
--   rear seats reached from the back (vans, riot vans, stockade benches): « Place 1 », « Place 2 »… at the back of the
--   vehicle (the place of the trunk options: same prompt, F line), once the back is open (decision of 13/12) and
--   hidden while the trunk is locked.
-- Every option has a place (bones / offset), never the bare vehicle body: the DisDev ox_target shows the F line of the
-- prompt in focus only, and a body prompt loses the focus to the door prompts.
-- Turret seats and seats no door reaches never get an option. The layout of a model is read once (shared/seats.lua)
-- and canInteract reads it before any native.
-- A passenger never slides to the driver seat by himself: ped flag 184 (PreventAutoShuffleToDriversSeat), set again
-- on every new ped (outfit, respawn).
local SeatOptions = DisDev.module('SeatOptions')
local Seats = DisDev.module('Seats')
local Doors = DisDev.module('Doors')
local Guard = DisDev.module('TrunkGuard')
local TrunkTarget = DisDev.module('TrunkTarget')
local Bones = DisDev.module('VehicleBones')
local TargetOptions = DisDev.module('TargetOptions')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local ICON = 'fa-solid fa-person-walking-arrow-right'
local REACH_ROW = 0.45 -- m along the vehicle: half the gap between two rows (~0.8-1 m), so one row answers
local REACH_SIDE = 0.7 -- m across: the side of the body (mirrors and wheel arches widen the model box)
local REACH_SEAT = 0.6 -- m around the seat bone: the place the DisDev ox_target gives for the option
local OFFSET_BACK = vec3(0.5, 0.0, 0.5) -- middle of the back (ox_target offset), as the trunk options
local FLAG_NO_SHUFFLE = K.FLAG_NO_SHUFFLE
local ENTER_TIMEOUT = 10000

local layouts = {} ---@type table<integer, table> model -> layout (shared/seats.lua)
local names = {} ---@type string[]
local pedHooked = false

---Layout of the model of this vehicle (bones read once per model).
---@param entity integer
---@return table
local function layoutOf(entity)
    local model = GetEntityModel(entity)
    local layout = layouts[model]
    if not layout then
        local function seatY(index)
            return Bones.localY(entity, Seats.boneName(index))
        end
        local function doorY(bone)
            return Bones.localY(entity, bone)
        end
        local function isTurret(index)
            return IsTurretSeat(entity, index)
        end
        layout = Seats.summarise(Seats.layout(GetVehicleModelNumberOfSeats(model), seatY, doorY, isTurret))
        layout.points = {} -- index -> entry area or false, filled on first aim
        layouts[model] = layout
    end
    return layout
end

---Entry area of a rear seat with a bone in local coordinates (side band x, y, rx, ry and the seat sx, sy, reach; the
---height does not matter, so aiming at the window or at the door panel both work), false when the seat has none. Read
---once per model.
---@param entity integer
---@param layout table
---@param index integer
---@return table|false
local function entryArea(entity, layout, index)
    local area = layout.points[index]
    if area == nil then
        area = false
        local bone = Bones.position(entity, Seats.boneName(index))
        if bone then
            local min, max = GetModelDimensions(GetEntityModel(entity))
            local seat = GetOffsetFromEntityGivenWorldCoords(entity, bone.x, bone.y, bone.z)
            local x, y = Seats.entryPoint(layout, index, seat, min, max)
            if x then
                area = { x = x, y = y, rx = REACH_SIDE, ry = REACH_ROW, sx = seat.x, sy = seat.y, reach = REACH_SEAT }
            end
        end
        layout.points[index] = area
    end
    return area
end

---The player may get in this vehicle (settings, on foot, vehicle not locked).
---@param entity integer
---@return boolean
local function canUse(entity)
    return DisDev.C.seats and not cache.vehicle and GetVehicleDoorLockStatus(entity) <= 1
end

---@param entity integer
---@param index integer
local function enter(entity, index)
    if not DoesEntityExist(entity) or not IsVehicleSeatFree(entity, index) then
        Fw.notify(locale('seat_taken'), 'error')
        return
    end
    TaskEnterVehicle(cache.ped, entity, ENTER_TIMEOUT, index, 1.0, 1, 0)
end

---« Monter » at a front door.
---@param door integer 0 | 1
---@param out table[]
local function frontOption(door, out)
    local index = door == K.DOOR_FRONT_LEFT and -1 or 0
    local suffix = K.DOOR_BONES[door]
    out[#out + 1] = {
        name = ('%sseat_%d'):format(K.EVENT, index),
        label = locale('seat_enter'),
        icon = ICON,
        bones = { 'door_' .. suffix, 'seat_' .. suffix },
        distance = K.SEAT_DISTANCE,
        actionId = 'seat',
        defaultKey = 'F', -- DisDev fork: F until the player picks another key (ignored by the original)
        canInteract = function(entity, _, coords)
            return canUse(entity) and IsVehicleSeatFree(entity, index) and Doors.atDoor(entity, coords, door)
        end,
        onSelect = function(data)
            enter(data.entity, index)
        end,
    }
end

-- the two rear seats behind their own side door (rear left, rear right): « Monter » on the prompt of that door
local REAR_DOOR_OF = { [1] = K.DOOR_REAR_LEFT, [2] = K.DOOR_REAR_RIGHT }

---« Monter » for one rear seat with a bone (a model without it gets no option, not even a check): rear left / right
---on the bones of their door first (the DisDev ox_target shows it on the prompt of that door, with « Ouvrir »), the
---other rows at their seat bone.
---@param index integer 1..K.MAX_REAR_SEATS
---@param out table[]
local function rearOption(index, out)
    local door = REAR_DOOR_OF[index]
    local seatBone = Seats.boneName(index)
    out[#out + 1] = {
        name = ('%sseat_%d'):format(K.EVENT, index),
        label = locale('seat_enter'),
        icon = ICON,
        -- a list: the original ox_target accepts an aim within 1 m of one of them; a string: up to 2 m from the bone
        bones = door and { 'door_' .. K.DOOR_BONES[door], seatBone } or seatBone,
        distance = K.SEAT_DISTANCE,
        actionId = 'seat',
        defaultKey = 'F', -- DisDev fork: F until the player picks another key (ignored by the original)
        canInteract = function(entity, _, coords)
            local layout = layoutOf(entity)
            local variant = layout.variant[index]
            if variant ~= 'side' and variant ~= 'list' then
                return false -- table read only: no such seat, no door reaches it, or reached from the back
            end
            if not canUse(entity) or not IsVehicleSeatFree(entity, index) then
                return false
            end
            if not coords then
                return true
            end
            if door and Doors.atDoor(entity, coords, door) then
                return true -- the door of this seat (its prompt, or the aimed point on its panel)
            end
            local area = entryArea(entity, layout, index)
            if not area then
                return false
            end
            local aimed = GetOffsetFromEntityGivenWorldCoords(entity, coords.x, coords.y, coords.z)
            return Seats.inEntryArea(area, aimed.x, aimed.y)
        end,
        onSelect = function(data)
            enter(data.entity, index)
        end,
    }
end

---« Place N » for one rear seat reached from the back, at the back of the vehicle.
---@param index integer 1..K.MAX_BACK_SEATS
---@param out table[]
local function backOption(index, out)
    out[#out + 1] = {
        name = ('%sseat_back_%d'):format(K.EVENT, index),
        label = locale('seat_place', index),
        icon = ICON,
        offset = OFFSET_BACK,
        distance = K.SEAT_DISTANCE,
        actionId = 'seat',
        defaultKey = 'F', -- DisDev fork: F until the player picks another key (ignored by the original)
        canInteract = function(entity)
            local variant = layoutOf(entity).variant[index]
            if variant ~= 'back' and variant ~= 'bench' then
                return false -- table read only: no such seat, or not reached from the back
            end
            return canUse(entity)
                and not Guard.isLocked(entity)
                and TrunkTarget.backOpen(entity, 'rear') -- rear doors (or lid) open first
                and IsVehicleSeatFree(entity, index)
        end,
        onSelect = function(data)
            enter(data.entity, index)
        end,
    }
end

---Are rear seats of this vehicle reached from the back? (The trunk then offers them on F, not « Monter dans le
---coffre ».) A table read once the model is known.
---@param entity integer
---@return boolean
function SeatOptions.fromBack(entity)
    return layoutOf(entity).fromBack
end

---The passenger never slides to the driver seat (setting).
---@param ped integer?
function SeatOptions.applyNoShuffle(ped)
    ped = ped or cache.ped
    if ped and ped ~= 0 then
        SetPedConfigFlag(ped, FLAG_NO_SHUFFLE, DisDev.C.noShuffle == true)
    end
end

function SeatOptions.start()
    local options = {}
    frontOption(K.DOOR_FRONT_LEFT, options)
    frontOption(K.DOOR_FRONT_RIGHT, options)
    for index = 1, K.MAX_REAR_SEATS do
        rearOption(index, options)
    end
    for index = 1, K.MAX_BACK_SEATS do
        backOption(index, options)
    end
    names = TargetOptions.addVehicle(options)
    SeatOptions.applyNoShuffle()
    if not pedHooked then
        pedHooked = true -- once: start() runs again after a restart of ox_target
        lib.onCache('ped', function(ped)
            SeatOptions.applyNoShuffle(ped)
        end)
    end
end

function SeatOptions.stop()
    TargetOptions.removeVehicle(names)
    names = {}
    if cache.ped then
        SetPedConfigFlag(cache.ped, FLAG_NO_SHUFFLE, false)
    end
end
