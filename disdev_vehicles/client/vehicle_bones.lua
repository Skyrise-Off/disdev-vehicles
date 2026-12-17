-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Bones and doors of a vehicle, shared by the doors, the seats, the trunk and the filler cap. What depends only on the
-- model (bone index, front or back) is read once per model: the canInteract functions of ox_target run every frame
-- while the player aims, so they only read these cached values and cheap natives.
local Bones = DisDev.module('VehicleBones')
local K = DisDev.module('K')

local indexes = {} ---@type table<integer, table<string, integer>> model -> bone name -> index (-1 = no such bone)
local sides = {} ---@type table<integer, table<string, string|false>> model -> bone name -> 'front' | 'rear' | false

---Index of a bone of this vehicle's model, -1 when the model has none. Kept per model.
---@param entity integer
---@param name string
---@return integer
function Bones.index(entity, name)
    local model = GetEntityModel(entity)
    local ids = indexes[model]
    if not ids then
        ids = {}
        indexes[model] = ids
    end
    local id = ids[name]
    if not id then
        id = GetEntityBoneIndexByName(entity, name)
        ids[name] = id
    end
    return id
end

---Has the model of this vehicle this bone?
---@param entity integer
---@param name string
---@return boolean
function Bones.has(entity, name)
    return Bones.index(entity, name) ~= -1
end

---World position of a bone, nil when the model has none.
---@param entity integer
---@param name string
---@return vector3?
function Bones.position(entity, name)
    local id = Bones.index(entity, name)
    if id == -1 then
        return nil
    end
    return GetEntityBonePosition_2(entity, id)
end

---Local y of a bone (positive = toward the front of the vehicle), nil when the model has none.
---@param entity integer
---@param name string
---@return number?
function Bones.localY(entity, name)
    local w = Bones.position(entity, name)
    if not w then
        return nil
    end
    return GetOffsetFromEntityGivenWorldCoords(entity, w.x, w.y, w.z).y
end

---Is this bone in the front or in the back half of the vehicle? ('boot' at the front = trunk of a rear engine car,
---'bonnet' at the back = engine at the rear.) false when the model has no such bone. Kept per model.
---@param entity integer
---@param name string
---@return string|false 'front' | 'rear' | false
function Bones.side(entity, name)
    local model = GetEntityModel(entity)
    local known = sides[model]
    if not known then
        known = {}
        sides[model] = known
    end
    local side = known[name]
    if side == nil then
        local y = Bones.localY(entity, name)
        side = y and (y > 0.0 and 'front' or 'rear') or false
        known[name] = side
    end
    return side
end

---Is this door open (more than K.LID_OPEN of its travel)?
---@param entity integer
---@param door integer 0-5
---@return boolean
function Bones.doorOpen(entity, door)
    return GetVehicleDoorAngleRatio(entity, door) > K.LID_OPEN
end
