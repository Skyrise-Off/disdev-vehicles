-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Vehicles PROVEN to be the saved vehicle of their owner (lesson of 13/12: a plate-keyed storage only for such a
-- vehicle). Proven when:
--   * the framework created it for its owner (Fw.onVehicleCreated: ESX.CreateExtendedVehicle of esx_garage), the
--     owner of the event being the owner saved for that plate;
--   * the owner claimed its key and the rule R3 of server/keys.lua passed (owner, saved model = model of the entity).
-- The plate and the model are noted at that moment; any later difference = no longer proven. Forgotten when the
-- entity is removed (server handles are reused).
--   ProvenVehicles.prove(entity, plate)   notes it (callers checked the owner)
--   ProvenVehicles.plateOf(entity)        its noted plate while plate and model are unchanged, else nil
--   ProvenVehicles.forget(entity)         entityRemoved
local Proven = DisDev.module('ProvenVehicles')
local Fw = DisDev.module('Fw')

local proven = {} ---@type table<integer, { plate: string, model: integer }> removed only at entityRemoved

---@param entity integer
---@return string?
local function plateOf(entity)
    return DisDev.trimPlate(GetVehicleNumberPlateText(entity))
end

---@param entity integer
---@param plate string
function Proven.prove(entity, plate)
    local p = DisDev.trimPlate(plate)
    if p and DoesEntityExist(entity) then
        proven[entity] = { plate = p, model = GetEntityModel(entity) }
    end
end

---@param entity integer
---@return string?
function Proven.plateOf(entity)
    local entry = proven[entity]
    if not entry or not DoesEntityExist(entity) then
        return nil
    end
    if GetEntityModel(entity) ~= entry.model or plateOf(entity) ~= entry.plate then
        return nil -- plate or model changed since: never the saved vehicle again
    end
    return entry.plate
end

---@param entity integer
function Proven.forget(entity)
    proven[entity] = nil
end

-- created by the framework for its owner: proven once the owner saved for this plate is the owner of the event
Fw.onVehicleCreated(function(entity, owner, plate)
    if DisDev.running and type(owner) == 'string' and Fw.vehicleOwner(plate) == owner then
        Proven.prove(entity, plate)
    end
end)
