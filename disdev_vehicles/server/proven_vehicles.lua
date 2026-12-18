-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Vehicles PROVEN to be the saved vehicle of their owner (lesson of 13/12: a plate-keyed storage only for such a
-- vehicle). Proven when:
--   * the framework created it for its owner (Fw.onVehicleCreated: ESX.CreateExtendedVehicle of esx_garage), the
--     owner of the event being the owner saved for that plate;
--   * the owner claimed its key and the rule R3 of server/keys.lua passed (owner, saved model = model of the entity);
--   * another garage script called our server export ProveVehicle(entity, plate) when it spawned it (plate of the
--     entity, owned with the model of the entity).
-- The plate and the model are noted at that moment; any later difference = no longer proven. Forgotten when the
-- entity is removed (server handles are reused).
--   ProvenVehicles.prove(entity, plate)   notes it (callers checked the owner)
--   ProvenVehicles.plateOf(entity)        its noted plate while plate and model are unchanged, else nil
--   ProvenVehicles.notedPlate(entity)     its noted plate while the model is unchanged, even if the plate text changed
--                                         since (the mileage counts only under it)
--   ProvenVehicles.forget(entity)         entityRemoved
local Proven = DisDev.module('ProvenVehicles')
local Fw = DisDev.module('Fw')

local KeyRules = DisDev.module('KeyRules')
local K = DisDev.module('K')

local proven = {} ---@type table<integer, { plate: string, model: integer }> removed only at entityRemoved
local transit = {} ---@type table<integer, { plate: string?, untilAt: integer }> ChangePlate in progress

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
---@return string? the plate noted when it was proven (model unchanged), whatever its plate text is now
function Proven.notedPlate(entity)
    local entry = proven[entity]
    if not entry or GetEntityModel(entity) ~= entry.model then
        return nil
    end
    return entry.plate
end

---@param entity integer
function Proven.forget(entity)
    proven[entity] = nil
    transit[entity] = nil
end

---ChangePlate: for K.PLATE_TRANSIT_MS the old plate is still what the server reads (the clients apply the new one).
---@param entity integer
---@param old string
function Proven.setTransit(entity, old)
    transit[entity] = { plate = KeyRules.plate(old), untilAt = GetGameTimer() + K.PLATE_TRANSIT_MS }
end

---@param entity integer
---@param plate any plate read on the entity now
---@return boolean the old plate of a change still on its way to the clients
function Proven.inTransit(entity, plate)
    local t = transit[entity]
    if not t then
        return false
    end
    if GetGameTimer() >= t.untilAt then
        transit[entity] = nil
        return false
    end
    return KeyRules.plate(plate) == t.plate
end

-- created by the framework for its owner: proven once the owner saved for this plate is the owner of the event
Fw.onVehicleCreated(function(entity, owner, plate)
    if DisDev.running and type(owner) == 'string' and Fw.vehicleOwner(plate) == owner then
        Proven.prove(entity, plate)
    end
end)

---Server export for garage scripts without the ESX event (jg, okok...): the vehicle they just spawned for its owner.
---Checked here: called by a resource, the entity is a vehicle with this plate, the plate is owned with its model.
---@param entity any
---@param plate any
---@return boolean ok
---@return string? code 'invalid' | 'plate_mismatch' | 'not_owned' | 'unknown' | 'no_thread'
function Proven.proveFromExport(entity, plate)
    if not GetInvokingResource() then
        return false, 'invalid'
    end
    local handle, p = math.tointeger(tonumber(entity)), DisDev.trimPlate(plate)
    if not handle or not p or not DoesEntityExist(handle) or GetEntityType(handle) ~= 2 then
        return false, 'invalid'
    end
    if plateOf(handle) ~= p then
        return false, 'plate_mismatch'
    end
    if not coroutine.isyieldable() then
        return false, 'no_thread'
    end
    local owned = Fw.plateOwnedWithModel(p, GetEntityModel(handle))
    if owned == nil then
        return false, 'unknown'
    end
    if not owned or not DoesEntityExist(handle) or plateOf(handle) ~= p then
        return false, 'not_owned'
    end
    Proven.prove(handle, p)
    return true
end

exports('ProveVehicle', function(entity, plate)
    return Proven.proveFromExport(entity, plate)
end)
