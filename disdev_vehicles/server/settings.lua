-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Where the settings come from, the last one wins:
--   1. the settings file (config.lua + config/*.lua, server only);
--   2. convars `disdev_vehicles:<Section>.<key>` (switches, numbers and the two choices account / blips);
--   3. the page /disdev › Véhicules while disdev_core runs (server/disdev.lua), applied live.
-- The result is bounded again by shared/settings.lua (DisDev.S) and the client part is published in GlobalState.
local ServerSettings = DisDev.module('ServerSettings')
local Settings = DisDev.module('Settings')
local K = DisDev.module('K')

local CONVAR_PREFIX = DisDev.Resource .. ':'
local SECTIONS = {
    'Doors',
    'Seats',
    'Trunk',
    'Fuel',
    'Price',
    'Stations',
    'Electric',
    'Keys',
    'Theft',
    'Mileage',
    'Seatbelt',
    'Cruise',
    'Indicators',
}

local coreValues = nil ---@type table? values of the Admin Center (nil = not running)
local listeners = {} ---@type fun(before: table, after: table)[]
local runtime = {
    fuelActive = false,
    fuelOwner = nil,
    oxInventory = false,
    keysActive = false,
    keysOwner = nil,
    mileageActive = false,
    seatbeltActive = false,
    rev = 0,
}

---Deep copy of plain data (tables, strings, numbers, booleans); vectors become { x, y, z }.
---@param value any
---@param depth? integer
---@return any
local function copy(value, depth)
    depth = depth or 0
    local t = type(value)
    if t == 'vector3' or t == 'vector4' then
        return { x = value.x, y = value.y, z = value.z, radius = t == 'vector4' and value.w or nil }
    end
    if t ~= 'table' or depth > 6 then
        return t == 'table' and {} or value
    end
    local out = {}
    for k, v in pairs(value) do
        out[k] = copy(v, depth + 1)
    end
    return out
end
ServerSettings.copy = copy

---A convar value read as the type of its default ('' = not set).
---@param raw string
---@param default any
---@return any
local function convarValue(raw, default)
    if raw == '' then
        return nil
    end
    local t = type(default)
    if t == 'boolean' then
        if raw == 'true' or raw == '1' then
            return true
        elseif raw == 'false' or raw == '0' then
            return false
        end
        return nil
    elseif t == 'number' then
        return tonumber(raw)
    elseif t == 'string' then
        return raw
    end
    return nil
end

---Values of the settings file with the convars over them (the « factory » shown by the Admin Center).
---@return table
function ServerSettings.fileValues()
    local cfg = rawget(_G, 'Config')
    cfg = type(cfg) == 'table' and cfg or {}
    local values = { Debug = cfg.Debug == true }
    for _, name in ipairs(SECTIONS) do
        values[name] = type(cfg[name]) == 'table' and copy(cfg[name]) or {}
    end
    for _, name in ipairs(SECTIONS) do
        for key, default in pairs(Settings.DEFAULTS[name]) do
            if type(default) ~= 'table' then
                local v = convarValue(GetConvar(CONVAR_PREFIX .. name .. '.' .. key, ''), default)
                if v ~= nil then
                    values[name][key] = v
                end
            end
        end
    end
    if GetConvar(CONVAR_PREFIX .. 'Debug', '') == 'true' then
        values.Debug = true
    end
    return values
end

---The values in force: file + convars, then the Admin Center over them (section by section, key by key).
---@return table
local function effective()
    local values = ServerSettings.fileValues()
    if type(coreValues) == 'table' then
        for _, name in ipairs(SECTIONS) do
            local over = coreValues[name]
            if type(over) == 'table' then
                for key, v in pairs(over) do
                    values[name][key] = copy(v)
                end
            end
        end
    end
    return values
end

local lastPublished = nil ---@type string? the client part last sent (without its revision)

---Publishes the part the players need (GlobalState, written by the server only), only when it changed: every client
---rebuilds its blips and sets from it.
local function publish()
    local view = Settings.client(DisDev.S, runtime)
    view.rev = nil
    local key = json.encode(view)
    if key == lastPublished then
        return
    end
    lastPublished = key
    runtime.rev = runtime.rev + 1
    view.rev = runtime.rev
    GlobalState[K.GLOBAL] = view
end
ServerSettings.publish = publish

---Computes DisDev.S again and tells the modules what changed.
function ServerSettings.refresh()
    local before = DisDev.S or Settings.bound(nil)
    DisDev.S = Settings.bound(effective())
    for i = 1, #listeners do
        local ok, err = pcall(listeners[i], before, DisDev.S)
        if not ok then
            DisDev.error(('settings listener failed: %s'):format(tostring(err)))
        end
    end
    publish()
end

---@param fn fun(before: table, after: table)
function ServerSettings.onChange(fn)
    listeners[#listeners + 1] = fn
end

---Values of the Admin Center (nil = back to the file and the convars).
---@param values table?
function ServerSettings.setCore(values)
    coreValues = type(values) == 'table' and values or nil
    ServerSettings.refresh()
end

---State that is not a setting but changes what the players see (fuel owner, ox_inventory started).
---@param key string 'fuelActive' | 'fuelOwner' | 'oxInventory' | 'keysActive' | 'keysOwner' | 'mileageActive' |
---  'seatbeltActive'
---@param value any
function ServerSettings.setRuntime(key, value)
    if runtime[key] == value then
        return
    end
    runtime[key] = value
    if DisDev.S then
        publish()
    end
end

---@param key string
---@return any
function ServerSettings.runtime(key)
    return runtime[key]
end

DisDev.S = Settings.bound(effective())
