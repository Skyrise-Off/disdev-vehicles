-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Fuel exports for the other scripts (contract: docs/API-COMPAT.md), level 0-100:
--   exports['disdev_vehicles']:GetFuel(vehicle) / :SetFuel(vehicle, level)
--   exports['LegacyFuel']:GetFuel / :SetFuel (fxmanifest `provide 'LegacyFuel'` + the export events of FiveM)
--   the same names for cdn-fuel, ps-fuel, lj-fuel, qb-fuel and lc_fuel, only while no resource of that name exists.
-- Our fuel off because another fuel script runs: relay (native of the game; the state `fuel` too with ox_fuel).
-- SetFuel of a client is a request: the server bounds it, limits its rate and writes a big raise in its journal.
local FuelExports = DisDev.module('FuelExports')
local FuelClient = DisDev.module('FuelClient')
local Rules = DisDev.module('FuelRules')
local K = DisDev.module('K')

local aliasHandlers = {} ---@type table<string, table[]> resource -> event handlers

---@param vehicle any
---@return boolean
local function isVehicle(vehicle)
    return math.type(vehicle) == 'integer' and vehicle ~= 0 and DoesEntityExist(vehicle) and GetEntityType(vehicle) == 2
end

---@param vehicle integer
---@return number level 0-100
local function getFuel(vehicle)
    if not isVehicle(vehicle) then
        return 0.0
    end
    if DisDev.C.fuel then
        return FuelClient.level(vehicle)
    end
    local state = Entity(vehicle).state[K.STATE_FUEL]
    if DisDev.C.fuelOwner == 'ox_fuel' and type(state) == 'number' then
        return Rules.clamp(state)
    end
    return Rules.clamp(GetVehicleFuelLevel(vehicle))
end

---@param vehicle integer
---@param level number
local function setFuel(vehicle, level)
    if not isVehicle(vehicle) or type(level) ~= 'number' or level ~= level then
        return
    end
    local value = Rules.clamp(level)
    SetVehicleFuelLevel(vehicle, value + 0.0) -- at once on this client; the server level follows if it accepts
    if (DisDev.C.fuel or DisDev.C.fuelOwner == 'ox_fuel') and NetworkGetEntityIsNetworked(vehicle) then
        lib.callback(K.EVENT .. 'fuel:set', false, function() end, NetworkGetNetworkIdFromEntity(vehicle), value)
    end
end

FuelExports.getFuel, FuelExports.setFuel = getFuel, setFuel

exports('GetFuel', getFuel)
exports('SetFuel', setFuel)

---Answers the exports of another resource name (FiveM calls `__cfx_export_<resource>_<name>` to find them).
---@param resource string
---@return table[] handlers
local function answerFor(resource)
    return {
        AddEventHandler(('__cfx_export_%s_GetFuel'):format(resource), function(setCB)
            setCB(getFuel)
        end),
        AddEventHandler(('__cfx_export_%s_SetFuel'):format(resource), function(setCB)
            setCB(setFuel)
        end),
    }
end

local ALIASES = { 'LegacyFuel' }
for _, name in ipairs(K.FUEL_ALIASES) do
    ALIASES[#ALIASES + 1] = name
end

---@param name string
---@return boolean this resource name is imitated (its start or stop changes the aliases)
function FuelExports.watches(name)
    for _, alias in ipairs(ALIASES) do
        if alias == name then
            return true
        end
    end
    return false
end

---LegacyFuel (provided by our manifest) and the aliases of its family: answered only while no real resource of that
---name is on the server (a real one answers itself, and stops our fuel: server/fuel_compat.lua).
function FuelExports.refreshAliases()
    local present = DisDev.resourceSet() -- one pass over the resources for every name
    for _, name in ipairs(ALIASES) do
        local missing = not present[name]
        if missing and not aliasHandlers[name] then
            aliasHandlers[name] = answerFor(name)
        elseif not missing and aliasHandlers[name] then
            for _, handler in ipairs(aliasHandlers[name]) do
                RemoveEventHandler(handler)
            end
            aliasHandlers[name] = nil
        end
    end
end
