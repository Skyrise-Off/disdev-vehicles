-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Settings bounded again (pure, both sides). Whatever the settings file, a convar or the DisDev Admin Center gives,
-- the code only reads the table returned by Settings.bound (DisDev.S). A missing or wrong value takes its default.
-- The defaults live here (not only in config.lua): an old or broken settings file keeps working.
local Settings = DisDev.module('Settings')
local Factory = DisDev.module('Factory')
local KeyRules = DisDev.module('KeyRules')
local Layouts = DisDev.module('Layouts')
local K = DisDev.module('K')

local DEFAULTS = {
    Debug = false,
    Doors = { enabled = true, cargo = true },
    Seats = { choose = true, noShuffle = true },
    Trunk = {
        enter = true,
        autoClose = true,
        lock = true,
        lockBlocksStash = true,
        stashNeedsLid = true,
        classes = { 0, 1, 2, 3, 4, 5, 6, 7, 9, 12 },
        denied = {},
        emergencyMinutes = 0,
        models = {}, -- layout of a model (shared/vehicle_layouts.lua), over the factory table
    },
    Fuel = {
        enabled = true,
        tankMinutes = 60,
        heavyUseMore = true,
        leak = true,
        streetMin = 20,
        streetMax = 60,
        engineOff = true,
        pumpSeconds = 25,
        tearBody = 150, -- a vehicle that drives off plugged: body damage (0-1000)
        tearEngine = 50, -- and engine damage (0-1000)
        tearOutMinutes = 3, -- the pump (or charger) is out of service this long (0 = never)
        tanks = {},
    },
    Price = { litre = 2.0, kwh = 1.0, can = 150, account = 'auto', freeJobs = { 'police', 'ambulance' } },
    Stations = {
        blips = 'all',
        extraPumps = {},
        list = Factory.STATIONS,
        chargers = Factory.CHARGERS,
        extraChargers = {},
    },
    Electric = { models = Factory.ELECTRIC },
    Keys = {
        enabled = true,
        item = 'vehicle_key',
        lockVehicle = true,
        range = 25,
        engine = false, -- the key is not needed to start the engine; a server may turn it on
        giveOnSpawn = 'script',
        dropTempKeys = false,
        duplicate = true,
        duplicatePrice = 50,
        lockFx = true,
        remoteKey = 'U', -- default key of the remote (product decision 13/12); each player changes it in the FiveM settings
        classFamilies = KeyRules.CLASS_FAMILIES,
        makeImages = {},
        -- resources allowed to change a plate (export ChangePlate): the DisDev garage script by default
        plateCallers = K.PLATE_CALLERS,
    },
    Theft = {
        enabled = true,
        npc = true, -- cars of the street (no owner, no key) may be broken into
        players = true, -- vehicles of the players (owned or with a key) may be broken into
        trunk = true, -- the same methods at a locked trunk open the trunk only
        smash = true,
        pick = true,
        clone = true,
        pickItem = 'lockpick',
        clonerItem = 'key_cloner',
        pickBreak = 25,
        pickChance = 85,
        smashCooldown = 30,
        excludedModels = {},
        clonerSeconds = 10,
        clonerUsedUp = false,
        police = true,
        policeJobs = { 'police', 'sheriff' },
        alertSeconds = 120,
        tracker = true,
        trackerSpeed = 80,
        trackerMinutes = 10,
        newClasses = Factory.THEFT_NEW_CLASSES,
        newModels = {},
        oldModels = Factory.THEFT_OLD_MODELS,
    },
    Mileage = {
        enabled = true,
        source = 'disdev', -- our counter decides; another counter (esx_hud) is read once per plate (product decision 17/12)
        unit = 'auto', -- each player's game setting (km or miles)
        showOnEnter = true,
    },
    Seatbelt = {
        enabled = true,
        key = 'B', -- default key; each player changes it in the FiveM settings
        eject = true, -- unbuckled: through the windscreen on a hard crash
        ejectSpeed = 70, -- km/h forward before the crash
        ejectDrop = 45, -- % of that speed lost in one sample (0.1 s)
        ejectDamage = 25, -- health lost (never below a living ped)
        blockExit = true, -- buckled: the exit key does nothing (unfasten first)
        volume = 60, -- % loudness of the buckle sound, heard by this player only (0 = silent)
    },
    Cruise = {
        enabled = true,
        key = 'CAPITAL', -- default key (Caps Lock); each player changes it in the FiveM settings
        minSpeed = 30, -- km/h: slower, the key does nothing
        step = 5, -- km/h added or taken by the hidden keys « faster » / « slower »
    },
    Indicators = {
        enabled = true,
        keyLeft = 'LEFT', -- default keys (arrows); each player changes them in the FiveM settings
        keyRight = 'RIGHT',
        keyHazard = 'UP',
        autoCancel = true, -- a turn indicator stops by itself once the turn is taken
    },
}
Settings.DEFAULTS = DEFAULTS

local ACCOUNTS = { auto = true, cash = true, bank = true }
local BLIPS = { all = true, none = true }
local MAX_STATIONS, MAX_PUMPS, MAX_ELECTRIC, MAX_JOBS, MAX_TANKS = 100, 30, 300, 20, 200
local GIVE_ON_SPAWN = { script = true, owned = true, none = true }
local MAX_MAKES, MAX_IMAGE_LENGTH = 200, 64
local MAX_THEFT_MODELS = 300
local MAX_PLATE_CALLERS = 20
local MILEAGE_SOURCES = { disdev = true, other = true }
local MILEAGE_UNITS = { auto = true, km = true, mi = true }

---@param value any
---@param fallback boolean
---@return boolean
local function bool(value, fallback)
    if type(value) == 'boolean' then
        return value
    end
    return fallback
end

---@param value any
---@param min integer
---@param max integer
---@param fallback integer
---@return integer
local function int(value, min, max, fallback)
    local n = math.tointeger(value) -- 3 and 3.0 give 3; 3.5 or nil give nil
    if not n or n < min or n > max then
        return fallback
    end
    return n
end
Settings.int = int

---@param value any
---@param min number
---@param max number
---@param fallback number
---@return number
local function num(value, min, max, fallback)
    if type(value) ~= 'number' or value ~= value or value < min or value > max then
        return fallback
    end
    return value
end

---@param list any
---@param fallback integer[]
---@return integer[]
local function classes(list, fallback)
    if type(list) ~= 'table' then
        list = fallback
    end
    local allowed = {}
    for _, class in ipairs(K.CLASSES) do
        allowed[class] = true
    end
    local out, seen = {}, {}
    for _, class in ipairs(list) do
        local n = math.tointeger(class)
        if n and allowed[n] and not seen[n] then
            seen[n] = true
            out[#out + 1] = n
        end
    end
    return out
end

---Names (models, jobs): letters, digits, _ and - only, lower case, unique, at most `max`.
---@param list any
---@param max integer
---@param fallback string[]?
---@return string[]
local function names(list, max, fallback)
    if type(list) ~= 'table' then
        list = fallback or {}
    end
    local out, seen = {}, {}
    for _, name in ipairs(list) do
        if type(name) == 'string' and #name >= 1 and #name <= 32 and name:match('^[%w_%-]+$') then
            local lower = name:lower()
            if not seen[lower] and #out < max then
                seen[lower] = true
                out[#out + 1] = lower
            end
        end
    end
    return out
end
Settings.names = names

---Stations: zones { x, y, z, radius } (vector3 or table), radius 10-80 m, at most 100. Not a list = the fallback.
---@param list any
---@param fallback table[]
---@return table[]
local function stations(list, fallback)
    local out = {}
    if type(list) ~= 'table' then
        list = fallback
    end
    for _, s in ipairs(list) do
        local t = type(s)
        if (t == 'table' or t == 'vector3' or t == 'vector4') and #out < MAX_STATIONS then
            local x, y, z = tonumber(s.x), tonumber(s.y), tonumber(s.z)
            local radius = num(tonumber(s.radius), 10, 80, 25)
            if x and y and z and math.abs(x) < 20000 and math.abs(y) < 20000 and math.abs(z) < 5000 then
                out[#out + 1] = { x = x + 0.0, y = y + 0.0, z = z + 0.0, radius = radius + 0.0 }
            end
        end
    end
    return out
end

---Charging stations placed by this resource: { x, y, z, h } (h = heading in degrees), K.MAX_CHARGERS at most.
---A position of /disdev arrives as a vector4 (w = heading) or a record { x, y, z, h }.
---@param list any
---@param fallback table
---@return table[]
local function chargers(list, fallback)
    local out = {}
    if type(list) ~= 'table' then
        list = fallback
    end
    for _, c in ipairs(list) do
        local t = type(c)
        if (t == 'table' or t == 'vector3' or t == 'vector4') and #out < K.MAX_CHARGERS then
            local x, y, z = tonumber(c.x), tonumber(c.y), tonumber(c.z)
            local h = tonumber(t == 'vector4' and c.w or c.h) or 0.0
            if x and y and z and math.abs(x) < 20000 and math.abs(y) < 20000 and math.abs(z) < 5000 and h == h then
                out[#out + 1] = { x = x + 0.0, y = y + 0.0, z = z + 0.0, h = (h % 360) + 0.0 }
            end
        end
    end
    return out
end
Settings.chargers = chargers

---Tank sizes of addon models: { model name = litres }, litres K.TANK_MIN-K.TANK_MAX, at most 200 models.
---@param map any
---@return table<string, number>
local function tanks(map)
    local out, count = {}, 0
    if type(map) ~= 'table' then
        return out
    end
    for name, litres in pairs(map) do
        if
            type(name) == 'string'
            and #name <= 32
            and name:match('^[%w_%-]+$')
            and type(litres) == 'number'
            and litres == litres
            and count < MAX_TANKS
        then
            out[name:lower()] = math.max(K.TANK_MIN, math.min(K.TANK_MAX, litres)) + 0.0
            count = count + 1
        end
    end
    return out
end

---Item name of the key: letters, digits and _ only, 1-50 characters, lower case.
---@param value any
---@param fallback string
---@return string
local function itemName(value, fallback)
    if type(value) ~= 'string' or #value < 1 or #value > 50 or not value:match('^[%w_]+$') then
        return fallback
    end
    return value:lower()
end

---Make -> image map, keys normalised (KeyRules.makeKey). Not a table = the fallback.
---@param map any
---@param fallback table
---@param value fun(v: any): any? the value kept, nil = entry dropped
---@return table<string, string>
local function makeMap(map, fallback, value)
    if type(map) ~= 'table' then
        map = fallback
    end
    local out, count = {}, 0
    for make, v in pairs(map) do
        local key, kept = KeyRules.makeKey(make), value(v)
        if key and kept and not out[key] and count < MAX_MAKES then
            out[key] = kept
            count = count + 1
        end
    end
    return out
end

---@param v any
---@return string?
local function family(v)
    return KeyRules.FAMILY_SET[v] and v or nil
end

---Image name of a server (file without .png in the images of the inventory): letters, digits, _ and - only.
---@param v any
---@return string?
local function imageName(v)
    if type(v) ~= 'string' or #v < 1 or #v > MAX_IMAGE_LENGTH or not v:match('^[%w_%-]+$') then
        return nil
    end
    return v
end

---Class -> family map (classes 0-22, as integers or numeric strings: the Admin Center gives strings).
---@param map any
---@param fallback table
---@return table<integer, string>
local function classMap(map, fallback)
    if type(map) ~= 'table' then
        map = fallback
    end
    local out = {}
    for class, v in pairs(map) do
        local n = math.tointeger(tonumber(class))
        if n and n >= 0 and n <= 22 and family(v) then
            out[n] = v
        end
    end
    return out
end

---Default key of a key mapping (RegisterKeyMapping, keyboard): letters, digits and _ only, 16 characters at most,
---upper case. '' = no default key (the player picks one in the FiveM settings).
---@param value any
---@param fallback string
---@return string
local function keyName(value, fallback)
    if type(value) ~= 'string' or #value > 16 or not value:match('^[%w_]*$') then
        return fallback
    end
    return value:upper()
end

---Layout lines of the setting Trunk.models (model name -> layout), bounded; the factory table is merged later.
---@param map any
---@return table<string, table>
local function layoutMap(map)
    local out, count = {}, 0
    if type(map) ~= 'table' then
        return out
    end
    for name, v in pairs(map) do
        local line = Layouts.clean(v)
        if type(name) == 'string' and #name <= 32 and name:match('^[%w_%-]+$') and line and count < K.MAX_LAYOUTS then
            out[name:lower()] = line
            count = count + 1
        end
    end
    return out
end

---@param t table section Theft of the values
---@param d table defaults Theft
---@return table
local function boundTheft(t, d)
    return {
        enabled = bool(t.enabled, d.enabled),
        npc = bool(t.npc, d.npc),
        players = bool(t.players, d.players),
        trunk = bool(t.trunk, d.trunk),
        smash = bool(t.smash, d.smash),
        pick = bool(t.pick, d.pick),
        clone = bool(t.clone, d.clone),
        pickItem = itemName(t.pickItem, d.pickItem),
        clonerItem = itemName(t.clonerItem, d.clonerItem),
        pickBreak = int(t.pickBreak, 0, 100, d.pickBreak),
        pickChance = int(t.pickChance, 5, 100, d.pickChance),
        smashCooldown = int(t.smashCooldown, 0, 600, d.smashCooldown),
        excludedModels = names(t.excludedModels, MAX_THEFT_MODELS),
        clonerSeconds = int(t.clonerSeconds, 3, 60, d.clonerSeconds),
        clonerUsedUp = bool(t.clonerUsedUp, d.clonerUsedUp),
        police = bool(t.police, d.police),
        policeJobs = names(t.policeJobs, MAX_JOBS, d.policeJobs),
        alertSeconds = int(t.alertSeconds, 10, 900, d.alertSeconds),
        tracker = bool(t.tracker, d.tracker),
        trackerSpeed = int(t.trackerSpeed, 10, 300, d.trackerSpeed),
        trackerMinutes = int(t.trackerMinutes, 1, 60, d.trackerMinutes),
        newClasses = classes(t.newClasses, d.newClasses),
        newModels = names(t.newModels, MAX_THEFT_MODELS),
        oldModels = names(t.oldModels, MAX_THEFT_MODELS, d.oldModels),
    }
end

---@param keys table section Keys of the values
---@param d table defaults Keys
---@return table
local function boundKeys(keys, d)
    return {
        enabled = bool(keys.enabled, d.enabled),
        item = itemName(keys.item, d.item),
        lockVehicle = bool(keys.lockVehicle, d.lockVehicle),
        range = int(keys.range, 5, 50, d.range),
        engine = bool(keys.engine, d.engine),
        giveOnSpawn = GIVE_ON_SPAWN[keys.giveOnSpawn] and keys.giveOnSpawn or d.giveOnSpawn,
        dropTempKeys = bool(keys.dropTempKeys, d.dropTempKeys),
        duplicate = bool(keys.duplicate, d.duplicate),
        duplicatePrice = int(keys.duplicatePrice, 0, 5000, d.duplicatePrice),
        lockFx = bool(keys.lockFx, d.lockFx),
        remoteKey = keyName(keys.remoteKey, d.remoteKey),
        classFamilies = classMap(keys.classFamilies, d.classFamilies),
        makeImages = makeMap(keys.makeImages, d.makeImages, imageName),
        plateCallers = names(keys.plateCallers, MAX_PLATE_CALLERS, d.plateCallers),
    }
end

---@param m table section Mileage of the values
---@param d table defaults Mileage
---@return table
local function boundMileage(m, d)
    return {
        enabled = bool(m.enabled, d.enabled),
        source = MILEAGE_SOURCES[m.source] and m.source or d.source,
        unit = MILEAGE_UNITS[m.unit] and m.unit or d.unit,
        showOnEnter = bool(m.showOnEnter, d.showOnEnter),
    }
end

---@param b table section Seatbelt of the values
---@param d table defaults Seatbelt
---@return table
local function boundSeatbelt(b, d)
    return {
        enabled = bool(b.enabled, d.enabled),
        key = keyName(b.key, d.key),
        eject = bool(b.eject, d.eject),
        ejectSpeed = int(b.ejectSpeed, 30, 200, d.ejectSpeed),
        ejectDrop = int(b.ejectDrop, 20, 90, d.ejectDrop),
        ejectDamage = int(b.ejectDamage, 0, 100, d.ejectDamage),
        blockExit = bool(b.blockExit, d.blockExit),
        volume = int(b.volume, 0, 100, d.volume),
    }
end

---@param c table section Cruise of the values
---@param d table defaults Cruise
---@return table
local function boundCruise(c, d)
    return {
        enabled = bool(c.enabled, d.enabled),
        key = keyName(c.key, d.key),
        minSpeed = int(c.minSpeed, 10, 120, d.minSpeed),
        step = int(c.step, 1, 20, d.step),
    }
end

---@param i table section Indicators of the values
---@param d table defaults Indicators
---@return table
local function boundIndicators(i, d)
    return {
        enabled = bool(i.enabled, d.enabled),
        keyLeft = keyName(i.keyLeft, d.keyLeft),
        keyRight = keyName(i.keyRight, d.keyRight),
        keyHazard = keyName(i.keyHazard, d.keyHazard),
        autoCancel = bool(i.autoCancel, d.autoCancel),
    }
end

---@param values any
---@param key string
---@return table
local function section(values, key)
    local v = type(values) == 'table' and values[key]
    return type(v) == 'table' and v or {}
end

---The values (file < convar < Admin Center), bounded again: any missing or wrong value = its default.
---@param values table?
---@return table S
function Settings.bound(values)
    local d = DEFAULTS
    local doors, seats, trunk = section(values, 'Doors'), section(values, 'Seats'), section(values, 'Trunk')
    local fuel, price = section(values, 'Fuel'), section(values, 'Price')
    local st, el = section(values, 'Stations'), section(values, 'Electric')
    local streetMin = int(fuel.streetMin, 0, 100, d.Fuel.streetMin)
    local streetMax = int(fuel.streetMax, 0, 100, d.Fuel.streetMax)
    if streetMax < streetMin then
        streetMin, streetMax = streetMax, streetMin
    end
    return {
        Debug = type(values) == 'table' and values.Debug == true,
        Doors = { enabled = bool(doors.enabled, d.Doors.enabled), cargo = bool(doors.cargo, d.Doors.cargo) },
        Seats = { choose = bool(seats.choose, d.Seats.choose), noShuffle = bool(seats.noShuffle, d.Seats.noShuffle) },
        Trunk = {
            enter = bool(trunk.enter, d.Trunk.enter),
            autoClose = bool(trunk.autoClose, d.Trunk.autoClose),
            lock = bool(trunk.lock, d.Trunk.lock),
            lockBlocksStash = bool(trunk.lockBlocksStash, d.Trunk.lockBlocksStash),
            stashNeedsLid = bool(trunk.stashNeedsLid, d.Trunk.stashNeedsLid),
            classes = classes(trunk.classes, d.Trunk.classes),
            denied = names(trunk.denied, K.MAX_DENIED),
            emergencyMinutes = int(trunk.emergencyMinutes, 0, 60, d.Trunk.emergencyMinutes),
            models = layoutMap(trunk.models),
        },
        Fuel = {
            enabled = bool(fuel.enabled, d.Fuel.enabled),
            tankMinutes = int(fuel.tankMinutes, 20, 240, d.Fuel.tankMinutes),
            heavyUseMore = bool(fuel.heavyUseMore, d.Fuel.heavyUseMore),
            leak = bool(fuel.leak, d.Fuel.leak),
            streetMin = streetMin,
            streetMax = streetMax,
            engineOff = bool(fuel.engineOff, d.Fuel.engineOff),
            pumpSeconds = int(fuel.pumpSeconds, 10, 90, d.Fuel.pumpSeconds),
            tearBody = int(fuel.tearBody, 0, 1000, d.Fuel.tearBody),
            tearEngine = int(fuel.tearEngine, 0, 1000, d.Fuel.tearEngine),
            tearOutMinutes = int(fuel.tearOutMinutes, 0, 30, d.Fuel.tearOutMinutes),
            tanks = tanks(fuel.tanks),
        },
        Price = {
            litre = num(price.litre, 0.1, 20.0, d.Price.litre),
            kwh = num(price.kwh, 0.1, 20.0, d.Price.kwh),
            can = int(price.can, 0, 5000, d.Price.can),
            account = ACCOUNTS[price.account] and price.account or d.Price.account,
            freeJobs = names(price.freeJobs, MAX_JOBS, d.Price.freeJobs),
        },
        Stations = {
            blips = BLIPS[st.blips] and st.blips or d.Stations.blips,
            extraPumps = names(st.extraPumps, MAX_PUMPS),
            chargers = chargers(st.chargers, d.Stations.chargers),
            extraChargers = names(st.extraChargers, MAX_PUMPS),
            list = stations(st.list, d.Stations.list),
        },
        Electric = { models = names(el.models, MAX_ELECTRIC, d.Electric.models) },
        Keys = boundKeys(section(values, 'Keys'), d.Keys),
        Theft = boundTheft(section(values, 'Theft'), d.Theft),
        Mileage = boundMileage(section(values, 'Mileage'), d.Mileage),
        Seatbelt = boundSeatbelt(section(values, 'Seatbelt'), d.Seatbelt),
        Cruise = boundCruise(section(values, 'Cruise'), d.Cruise),
        Indicators = boundIndicators(section(values, 'Indicators'), d.Indicators),
    }
end

-- hashes of a list of names (or of a map name -> value), built once per table of the settings (new tables at each
-- change of the settings: weak keys)
local hashSets = setmetatable({}, { __mode = 'k' })

---@param t table
---@return table<integer, any>
local function hashSet(t)
    local set = hashSets[t]
    if not set then
        set = {}
        if t[1] ~= nil then
            for i = 1, #t do
                set[joaat(t[i]) & 0xFFFFFFFF] = true
            end
        else
            for name, value in pairs(t) do
                set[joaat(name) & 0xFFFFFFFF] = value
            end
        end
        hashSets[t] = set
    end
    return set
end

---Is this model hash in a list of model names? (hashes normalised: GetEntityModel and joaat may differ in sign)
---@param list string[]
---@param model any
---@return boolean
function Settings.hasModel(list, model)
    local hash = math.tointeger(model)
    if not hash then
        return false
    end
    return hashSet(list)[hash & 0xFFFFFFFF] == true
end

---Tank size set by the server for this model (Fuel.tanks), nil when not set.
---@param s table effective settings
---@param model any
---@return number?
function Settings.tankOf(s, model)
    local hash = math.tointeger(model)
    if not hash or not next(s.Fuel.tanks) then
        return nil
    end
    return hashSet(s.Fuel.tanks)[hash & 0xFFFFFFFF]
end

---Is this model refused for « hide in the trunk » by the settings?
---@param s table
---@param model any
---@return boolean
function Settings.isDenied(s, model)
    if not math.tointeger(model) then
        return true
    end
    return Settings.hasModel(s.Trunk.denied, model)
end

---The part sent to every player (GlobalState): display filters only, never a price rule the client could decide.
---@param s table effective settings
---@param runtime table { fuelActive, fuelOwner?, oxInventory, keysActive, keysOwner?, mileageActive, seatbeltActive,
---  rev }
---@return table
function Settings.client(s, runtime)
    return {
        rev = runtime.rev,
        debug = s.Debug,
        doors = s.Doors,
        seats = s.Seats,
        trunk = {
            enter = s.Trunk.enter,
            lock = s.Trunk.lock,
            storage = runtime.oxInventory == true,
            classes = s.Trunk.classes,
            denied = s.Trunk.denied,
            models = s.Trunk.models, -- merged with the factory table by each client (shared/vehicle_layouts.lua)
        },
        fuel = {
            active = runtime.fuelActive == true,
            owner = runtime.fuelOwner,
            tankMinutes = s.Fuel.tankMinutes,
            heavyUseMore = s.Fuel.heavyUseMore,
            leak = s.Fuel.leak,
            engineOff = s.Fuel.engineOff,
            litre = s.Price.litre,
            kwh = s.Price.kwh,
            stations = s.Stations.list,
            blips = s.Stations.blips,
            extraPumps = s.Stations.extraPumps,
            chargers = s.Stations.chargers,
            extraChargers = s.Stations.extraChargers,
            electric = s.Electric.models,
            cans = runtime.oxInventory == true,
        },
        keys = {
            active = runtime.keysActive == true,
            owner = runtime.keysOwner,
            item = s.Keys.item,
            lockVehicle = s.Keys.lockVehicle,
            range = s.Keys.range,
            engine = s.Keys.engine,
            lockFx = s.Keys.lockFx,
            remoteKey = s.Keys.remoteKey,
        },
        theft = {
            enabled = s.Theft.enabled,
            npc = s.Theft.npc,
            players = s.Theft.players,
            trunk = s.Theft.trunk,
            smash = s.Theft.smash,
            pick = s.Theft.pick,
            clone = s.Theft.clone,
            clonerSeconds = s.Theft.clonerSeconds,
            excludedModels = s.Theft.excludedModels,
        },
        mileage = {
            active = runtime.mileageActive == true, -- our counter runs (on, base ready, no relay)
            unit = s.Mileage.unit,
            show = s.Mileage.showOnEnter,
        },
        seatbelt = {
            active = runtime.seatbeltActive == true, -- our seatbelt runs (setting on)
            key = s.Seatbelt.key,
            eject = s.Seatbelt.eject,
            ejectSpeed = s.Seatbelt.ejectSpeed,
            ejectDrop = s.Seatbelt.ejectDrop,
            ejectDamage = s.Seatbelt.ejectDamage,
            blockExit = s.Seatbelt.blockExit,
            volume = s.Seatbelt.volume,
        },
        cruise = { active = s.Cruise.enabled, key = s.Cruise.key, minSpeed = s.Cruise.minSpeed, step = s.Cruise.step },
        indicators = {
            active = s.Indicators.enabled,
            keyLeft = s.Indicators.keyLeft,
            keyRight = s.Indicators.keyRight,
            keyHazard = s.Indicators.keyHazard,
            autoCancel = s.Indicators.autoCancel,
        },
    }
end

local merged = setmetatable({}, { __mode = 'k' }) ---@type table<table, table<string, table>>

---The layouts in force (factory table + the lines of the setting Trunk.models), built once per table of lines.
---@param models table<string, table> Trunk.models (server) or trunk.models of the published view (client)
---@return table<string, table>
function Settings.layouts(models)
    local layouts = merged[models]
    if not layouts then
        layouts = Layouts.merge(models, K.MAX_LAYOUTS)
        merged[models] = layouts
    end
    return layouts
end
