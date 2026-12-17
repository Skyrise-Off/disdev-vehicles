-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Where is the trunk of a vehicle: at the back (most cars) or at the front (rear engine), from the hinge of its lid
-- (bone « boot », kept per model). Also the place the hidden passenger is held (K.HOLD) and the place to stand after
-- an exit.
local Geometry = DisDev.module('TrunkGeometry')
local Bones = DisDev.module('VehicleBones')
local K = DisDev.module('K')

---@param vehicle integer
---@return string|false 'rear' | 'front' | false (no boot bone)
function Geometry.side(vehicle)
    return Bones.side(vehicle, K.BOOT_BONE)
end

---Where the hidden passenger is held: offset from the root of the vehicle, toward the trunk (K.HOLD).
---@param vehicle integer
---@return number y
---@return number z
function Geometry.hold(vehicle)
    local y = Geometry.side(vehicle) == 'front' and K.HOLD.y or -K.HOLD.y
    return y, K.HOLD.z
end

---A free place on the ground near the trunk: behind it, else on the side.
---@param vehicle integer
---@param ped integer
---@return vector3
function Geometry.standPoint(vehicle, ped)
    local min, max = GetModelDimensions(GetEntityModel(vehicle))
    local front = Geometry.side(vehicle) == 'front'
    local y = front and max.y + 0.6 or min.y - 0.6
    local candidates = {
        GetOffsetFromEntityInWorldCoords(vehicle, 0.0, y, 0.0),
        GetOffsetFromEntityInWorldCoords(vehicle, max.x + 0.7, front and max.y - 0.8 or min.y + 0.8, 0.0),
        GetOffsetFromEntityInWorldCoords(vehicle, min.x - 0.7, front and max.y - 0.8 or min.y + 0.8, 0.0),
    }
    for _, p in ipairs(candidates) do
        if not IsPositionOccupied(p.x, p.y, p.z, 0.45, false, true, true, false, false, ped, false) then
            return p
        end
    end
    return candidates[1]
end

---Puts the ped standing on the ground at this point (ground searched from 2 m above).
---@param ped integer
---@param point { x: number, y: number, z: number }
function Geometry.place(ped, point)
    local found, groundZ = GetGroundZFor_3dCoord(point.x, point.y, point.z + 2.0, false)
    local z = found and groundZ or point.z
    SetEntityCoords(ped, point.x, point.y, z, false, false, false, false)
end
