-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Settings seen by this player: the part published by the server in GlobalState (display filters only, the server
-- decides). Copied once into sets for the canInteract functions (they run every frame while targeting).
local ClientSettings = DisDev.module('ClientSettings')
local Settings = DisDev.module('Settings')
local K = DisDev.module('K')

local listeners = {} ---@type fun(c: table)[]

---@param list any
---@return table<any, true>
local function toSet(list)
    local set = {}
    for _, v in ipairs(type(list) == 'table' and list or {}) do
        set[v] = true
    end
    return set
end

---@param list any
---@return table<integer, true>
local function hashSet(list)
    local set = {}
    for _, name in ipairs(type(list) == 'table' and list or {}) do
        if type(name) == 'string' then
            set[joaat(name) & 0xFFFFFFFF] = true
        end
    end
    return set
end

---The view in force, with safe defaults before the first publication.
---@param raw any
---@return table
local function build(raw)
    local v = type(raw) == 'table' and raw or {}
    local doors = type(v.doors) == 'table' and v.doors or {}
    local seats = type(v.seats) == 'table' and v.seats or {}
    local trunk = type(v.trunk) == 'table' and v.trunk or {}
    local fuel = type(v.fuel) == 'table' and v.fuel or {}
    local keys = type(v.keys) == 'table' and v.keys or {}
    local theft = type(v.theft) == 'table' and v.theft or {}
    return {
        debug = v.debug == true,
        doors = doors.enabled ~= false,
        cargo = doors.cargo ~= false,
        seats = seats.choose ~= false,
        noShuffle = seats.noShuffle ~= false,
        enter = trunk.enter == true,
        lock = trunk.lock == true,
        storage = trunk.storage == true,
        classes = toSet(trunk.classes),
        denied = hashSet(trunk.denied),
        layouts = Settings.layouts(type(trunk.models) == 'table' and trunk.models or {}), -- factory + setting
        fuel = fuel.active == true,
        fuelOwner = fuel.owner,
        tankMinutes = tonumber(fuel.tankMinutes) or 60,
        heavyUseMore = fuel.heavyUseMore ~= false,
        leak = fuel.leak ~= false,
        engineOff = fuel.engineOff ~= false,
        litre = tonumber(fuel.litre) or 2.0,
        kwh = tonumber(fuel.kwh) or 1.0,
        cans = fuel.cans == true,
        stations = type(fuel.stations) == 'table' and fuel.stations or {},
        blips = fuel.blips ~= 'none',
        extraPumps = type(fuel.extraPumps) == 'table' and fuel.extraPumps or {},
        electric = hashSet(fuel.electric),
        keys = keys.active == true, -- our key system runs (setting on, no other key script)
        keysOwner = keys.owner,
        keyItem = type(keys.item) == 'string' and keys.item or 'vehicle_key',
        lockVehicle = keys.lockVehicle ~= false,
        keyRange = tonumber(keys.range) or 25,
        keyEngine = keys.engine ~= false,
        lockFx = keys.lockFx ~= false,
        remoteKey = type(keys.remoteKey) == 'string' and keys.remoteKey or '',
        theft = theft.enabled == true,
        theftNpc = theft.npc ~= false,
        theftPlayers = theft.players ~= false,
        theftTrunk = theft.trunk ~= false,
        smash = theft.smash ~= false,
        pick = theft.pick ~= false,
        clone = theft.clone ~= false,
        clonerSeconds = tonumber(theft.clonerSeconds) or 10,
        theftExcluded = type(theft.excludedModels) == 'table' and theft.excludedModels or {},
    }
end

DisDev.C = build(GlobalState[K.GLOBAL])

---@param fn fun(c: table)
function ClientSettings.onChange(fn)
    listeners[#listeners + 1] = fn
end

---@param model integer
---@return boolean
function ClientSettings.isElectric(model)
    return DisDev.C.electric[model & 0xFFFFFFFF] == true
end

AddStateBagChangeHandler(K.GLOBAL, 'global', function(_, _, value)
    DisDev.C = build(value)
    for i = 1, #listeners do
        local ok, err = pcall(listeners[i], DisDev.C)
        if not ok then
            DisDev.error(('settings listener failed: %s'):format(tostring(err)))
        end
    end
end)
