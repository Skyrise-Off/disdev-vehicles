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
    local mileage = type(v.mileage) == 'table' and v.mileage or {}
    local belt = type(v.seatbelt) == 'table' and v.seatbelt or {}
    local cruise = type(v.cruise) == 'table' and v.cruise or {}
    local ind = type(v.indicators) == 'table' and v.indicators or {}
    local D = Settings.DEFAULTS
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
        chargers = type(fuel.chargers) == 'table' and fuel.chargers or {},
        extraChargers = type(fuel.extraChargers) == 'table' and fuel.extraChargers or {},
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
        mileage = mileage.active == true, -- our counter runs (the server writes K.STATE_MILEAGE)
        mileageUnit = (mileage.unit == 'km' or mileage.unit == 'mi') and mileage.unit or 'auto',
        mileageShow = mileage.show ~= false,
        belt = belt.active == true, -- our seatbelt runs (the server writes K.STATE_BELT)
        beltKey = type(belt.key) == 'string' and belt.key or Settings.DEFAULTS.Seatbelt.key,
        beltEject = belt.eject ~= false,
        beltEjectSpeed = tonumber(belt.ejectSpeed) or 70,
        beltEjectDrop = tonumber(belt.ejectDrop) or 45,
        beltEjectDamage = tonumber(belt.ejectDamage) or 25,
        beltBlockExit = belt.blockExit == true,
        beltVolume = math.max(0, math.min(100, tonumber(belt.volume) or Settings.DEFAULTS.Seatbelt.volume)),
        cruise = cruise.active == true, -- our cruise control runs (the server writes K.STATE_CRUISE)
        cruiseKey = type(cruise.key) == 'string' and cruise.key or D.Cruise.key,
        cruiseMin = tonumber(cruise.minSpeed) or D.Cruise.minSpeed,
        cruiseStep = tonumber(cruise.step) or D.Cruise.step,
        indicators = ind.active == true, -- our indicators run (the server writes K.STATE_INDICATORS)
        indicatorKeyLeft = type(ind.keyLeft) == 'string' and ind.keyLeft or D.Indicators.keyLeft,
        indicatorKeyRight = type(ind.keyRight) == 'string' and ind.keyRight or D.Indicators.keyRight,
        indicatorKeyHazard = type(ind.keyHazard) == 'string' and ind.keyHazard or D.Indicators.keyHazard,
        indicatorAutoCancel = ind.autoCancel ~= false,
    }
end

DisDev.C = build(GlobalState[K.GLOBAL])

---@param fn fun(c: table)
function ClientSettings.onChange(fn)
    listeners[#listeners + 1] = fn
end

-- DisDev HUD running (GlobalState written by its server at start, cleared at its stop): it shows the vehicle values
-- (seatbelt, cruise control, mileage, beacon). One display only: our own chips and notifications are kept for servers
-- without it (rule of 18/12).
local hudShown = GlobalState.disdevHudActive == true
local hudListeners = {}

---@return boolean
function ClientSettings.hudShows()
    return hudShown
end

---@param fn fun(shown: boolean)
function ClientSettings.onHud(fn)
    hudListeners[#hudListeners + 1] = fn
end

AddStateBagChangeHandler('disdevHudActive', 'global', function(_, _, value)
    hudShown = value == true -- GlobalState is updated after the handlers: the new value is passed on here
    for i = 1, #hudListeners do
        local ok, err = pcall(hudListeners[i], hudShown)
        if not ok then
            DisDev.error(('hud listener failed: %s'):format(tostring(err)))
        end
    end
end)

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
