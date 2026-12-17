-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Compatibility of the keys (contract: docs/API-COMPAT.md, written from the public docs and the callers of the test
-- servers, never from the code of the GPL key scripts).
--   * Another key script runs (K.OTHER_KEYS): our keys turn themselves off and NO alias is answered; the trunk lock
--     asks its HasKeys when it has one, else the owner rule. Back by itself when it stops.
--   * Else the names other scripts call are answered (exports through the export events of FiveM, net events), each
--     only while no resource of that name is on the server. No `provide`.
--   * ESX: a vehicle created by ESX (Fw.onVehicleCreated, esx_garage) gives the key; esx_garage:giveKeys makes a duplicate.
-- Never imitated: a lock state or a key given decided by a client (qb-vehiclekeys:server:setVehLockState,
-- qb-vehiclekeys:server:GiveVehicleKeys).
local KeysCompat = DisDev.module('KeysCompat')
local Keys = DisDev.module('Keys')
local KeyRules = DisDev.module('KeyRules')
local Trunks = DisDev.module('Trunks')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local watched = {} ---@type table<string, boolean>
for _, name in ipairs(K.OTHER_KEYS) do
    watched[name] = true
end

---Name of the other key script that runs, nil when none.
---@return string?
function KeysCompat.detect()
    for _, name in ipairs(K.OTHER_KEYS) do
        local state = GetResourceState(name)
        if (state == 'started' or state == 'starting') and DisDev.resourcePresent(name) then
            return name
        end
    end
    return nil
end

---@param name string
---@return boolean
function KeysCompat.watches(name)
    return watched[name] == true
end

---------------------------------------------------------------- HasKeys of another key script (trunk lock)

---@param resource string
---@param export string
---@return boolean
local function askOther(resource, export, ...)
    if GetResourceState(resource) ~= 'started' then
        return false
    end
    local args = table.pack(...)
    local ok, value = pcall(function()
        return exports[resource][export](exports[resource], table.unpack(args, 1, args.n))
    end)
    return ok and value == true
end

local OTHER_HAS = {
    ['qb-vehiclekeys'] = function(source, _, plate)
        return askOther('qb-vehiclekeys', 'HasKeys', source, plate)
    end,
    qbx_vehiclekeys = function(source, entity)
        return askOther('qbx_vehiclekeys', 'HasKeys', source, entity)
    end,
    wasabi_carlock = function(source, _, plate)
        return askOther('wasabi_carlock', 'HasKey', source, plate)
    end,
    MrNewbVehicleKeys = function(source, _, plate)
        return askOther('MrNewbVehicleKeys', 'HasKeysByPlate', source, plate)
    end,
    ['Renewed-Vehiclekeys'] = function(source, _, plate)
        return askOther('Renewed-Vehiclekeys', 'hasKey', source, plate)
    end,
    vehicles_keys = function(source, _, plate)
        return askOther('vehicles_keys', 'isPlayerOwnerOfVehiclePlate', source, plate, false)
    end,
}

---With another key script: does it give this player the key of this vehicle? nil when it has no known server check.
---@param source integer
---@param entity integer
---@param plate string as read on the vehicle (not normalised: the other script compares its own way)
---@return boolean?
function KeysCompat.otherHasKey(source, entity, plate)
    local name = KeysCompat.detect()
    local fn = name and OTHER_HAS[name]
    if not fn then
        return nil
    end
    return fn(source, entity, plate)
end

---------------------------------------------------------------- aliases (exports and events of the key scripts)

---@param value any
---@return integer?
local function src(value)
    local n = math.tointeger(tonumber(value))
    return n and n > 0 and n or nil
end

---Exports answered for a resource name: name -> function (called with the arguments of the caller, no self).
local EXPORTS = {
    ['qb-vehiclekeys'] = {
        GiveKeys = function(id, plate)
            return (Keys.issueByPlate(src(id), plate, 'alias'))
        end,
        RemoveKeys = function(id, plate)
            return (Keys.removeOne(src(id), plate, 'alias'))
        end,
        HasKeys = function(id, plate)
            return Keys.hasPlate(src(id), plate)
        end,
    },
    qbx_vehiclekeys = {
        GiveKeys = function(id, vehicle)
            local entity = Keys.vehicleFrom(vehicle)
            return entity and Keys.issue(src(id), entity, 'alias') or nil
        end,
        RemoveKeys = function(id, vehicle)
            local entity = Keys.vehicleFrom(vehicle)
            return entity and Keys.removeOne(src(id), GetVehicleNumberPlateText(entity), 'alias') or nil
        end,
        HasKeys = function(id, vehicle)
            local entity = Keys.vehicleFrom(vehicle)
            local plate = entity and Keys.judgedPlate(entity)
            return plate ~= nil and Keys.carries(src(id) or -1, entity --[[@as integer]], plate)
        end,
        SetLockState = function(vehicle, state)
            local entity = Keys.vehicleFrom(vehicle)
            if entity and (state == 'lock' or state == 'unlock') then
                Keys.setLocked(entity, state == 'lock', nil)
            end
        end,
    },
    wasabi_carlock = {
        GiveKeys = function(id, plate)
            return Keys.issueByPlate(src(id), plate, 'alias')
        end,
        RemoveKeys = function(id, plate)
            return Keys.removeOne(src(id), plate, 'alias')
        end,
        HasKey = function(id, plate)
            return Keys.hasPlate(src(id), plate)
        end,
    },
    MrNewbVehicleKeys = {
        GiveKeys = function(id, netId)
            local entity = Keys.vehicleFrom(netId)
            return entity and Keys.issue(src(id), entity, 'alias') or nil
        end,
        GiveKeysByPlate = function(id, plate)
            return (Keys.issueByPlate(src(id), plate, 'alias'))
        end,
        RemoveKeys = function(id, netId)
            local entity = Keys.vehicleFrom(netId)
            return entity and Keys.removeOne(src(id), GetVehicleNumberPlateText(entity), 'alias') or nil
        end,
        RemoveKeysByPlate = function(id, plate)
            return (Keys.removeOne(src(id), plate, 'alias'))
        end,
        HaveKeys = function(id, netId)
            local entity = Keys.vehicleFrom(netId)
            return entity ~= nil and Keys.hasPlate(src(id), GetVehicleNumberPlateText(entity))
        end,
        HasKeysByPlate = function(id, plate)
            return Keys.hasPlate(src(id), plate)
        end,
        SetVehicleLock = function(netId, status)
            local entity = Keys.vehicleFrom(netId)
            if entity and (status == 1 or status == 2) then
                Keys.setLocked(entity, status == 2, nil)
            end
        end,
    },
    ['Renewed-Vehiclekeys'] = {
        addKey = function(id, plate)
            return (Keys.issueByPlate(src(id), plate, 'alias'))
        end,
        removeKey = function(id, plate)
            return (Keys.removeOne(src(id), plate, 'alias'))
        end,
        hasKey = function(id, plate)
            return Keys.hasPlate(src(id), plate)
        end,
    },
    vehicles_keys = {
        giveVehicleKeysToPlayerId = function(id, plate)
            return (Keys.issueByPlate(src(id), plate, 'alias'))
        end,
        removeKeysFromPlayerId = function(id, plate)
            return (Keys.removeOne(src(id), plate, 'alias'))
        end,
    },
}
-- singular names of wasabi_carlock (aliases of its plural names)
EXPORTS.wasabi_carlock.GiveKey = EXPORTS.wasabi_carlock.GiveKeys
EXPORTS.wasabi_carlock.RemoveKey = EXPORTS.wasabi_carlock.RemoveKeys

---Net events (client -> server) answered for a resource name: they only ask a claim (rules R1 to R5 decide).
local NET_EVENTS = {
    ['qb-vehiclekeys'] = {
        ['qb-vehiclekeys:server:AcquireVehicleKeys'] = function(source, value)
            if type(value) == 'string' then
                Keys.claimPlate(source, value, 'alias') -- the qb bridge of qbx_vehiclekeys sends a plate
            else
                Keys.claim(source, value, 'alias') -- qb-vehiclekeys 1.6 sends a netId
            end
        end,
    },
    vehicles_keys = {
        ['vehicles_keys:selfGiveVehicleKeys'] = function(source, plate)
            Keys.claimPlate(source, plate, 'alias')
        end,
    },
}

local handlers = {} ---@type table<string, table[]> resource -> handlers of its aliases

---@param resource string
---@return table[]
local function answerFor(resource)
    local list = {}
    for name, fn in pairs(EXPORTS[resource] or {}) do
        list[#list + 1] = AddEventHandler(('__cfx_export_%s_%s'):format(resource, name), function(setCB)
            setCB(fn)
        end)
    end
    for name, fn in pairs(NET_EVENTS[resource] or {}) do
        RegisterNetEvent(name)
        list[#list + 1] = AddEventHandler(name, function(value)
            local from = source
            if math.type(from) == 'integer' and from > 0 then
                fn(from, value)
            end
        end)
    end
    return list
end

---@param resource string
local function drop(resource)
    for _, handler in ipairs(handlers[resource] or {}) do
        RemoveEventHandler(handler)
    end
    handlers[resource] = nil
end

---Answers the aliases of every key script that is not on the server, only while our keys run.
function KeysCompat.refreshAliases()
    local on = DisDev.running and Keys.active()
    local present = DisDev.resourceSet() -- one pass over the resources for every name
    for resource in pairs(EXPORTS) do
        local want = on and not present[resource]
        if want and not handlers[resource] then
            handlers[resource] = answerFor(resource)
        elseif not want and handlers[resource] then
            drop(resource)
        end
    end
end

---@param resource string
---@return boolean this resource name is imitated (a resource of that name answers itself)
function KeysCompat.aliasName(resource)
    return EXPORTS[resource] ~= nil
end

---@param resource string
---@return boolean the aliases of this resource name are answered now
function KeysCompat.aliased(resource)
    return handlers[resource] ~= nil
end

---------------------------------------------------------------- ESX (es_extended, esx_garage)

-- ESX.CreateExtendedVehicle (esx_garage of the test server): the owner online receives the key of his car
Fw.onVehicleCreated(function(entity, owner, plate)
    if not DisDev.running or not Keys.active() or DisDev.S.Keys.giveOnSpawn == 'none' then
        return
    end
    local target = Fw.sourceByIdentifier(owner)
    if not target or Fw.vehicleOwner(plate) ~= owner then
        return -- owner offline, or the identifier of the event is not the owner saved for this plate
    end
    local trimmed = DisDev.trimPlate(plate)
    if trimmed then
        Trunks.see(entity, trimmed) -- the saved plate is the plate of its first sight
    end
    Keys.issue(target, entity, 'spawn', plate)
end)

-- esx_garage « Donner les clés » (Config.Settings.vehicleKeys = true): it checked the owner, we check it again
AddEventHandler('esx_garage:giveKeys', function(target, plate)
    if GetInvokingResource() ~= 'esx_garage' then
        return
    end
    local id = math.tointeger(target)
    if not id or id <= 0 or type(plate) ~= 'string' then
        return
    end
    CreateThread(function()
        Keys.duplicate(id, plate, 'esx_garage')
    end)
end)
