-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Optional page /disdev › Véhicules of the DisDev Admin Center (free resource disdev_core). Used only while
-- disdev_core is started: without it nothing here runs and the settings file + convars are the settings.
-- The values saved in the Center replace the file values live (server/settings.lua); the factory shown by the Center
-- is the settings file with its convars. Texts: our locales (fr, en when translated). Everything the Center gives is
-- bounded again by shared/settings.lua.
local Center = DisDev.module('Center')
local ServerSettings = DisDev.module('ServerSettings')
local Settings = DisDev.module('Settings')
local TrunkPanel = DisDev.module('TrunkPanel')
local MileagePanel = DisDev.module('MileagePanel')
local Mileage = DisDev.module('Mileage')
local TargetDefaults = DisDev.module('TargetDefaults')
local Fw = DisDev.module('Fw')
local KeyRules = DisDev.module('KeyRules')
local ServerTakeover = DisDev.module('ServerTakeover')
local K = DisDev.module('K')

local CORE = 'disdev_core'
local VERSION = GetResourceMetadata(DisDev.Resource, 'version', 0) or '0.0.0'

local registered = false
local waiting = false
local texts = {} ---@type table<string, table<string, string>>

---Texts of a language from our locales (cached), {} when the file is missing.
---@param lang string
---@return table<string, string>
local function textsOf(lang)
    if not texts[lang] then
        local raw = LoadResourceFile(DisDev.Resource, ('locales/%s.json'):format(lang))
        local ok, data = pcall(json.decode, raw or '')
        texts[lang] = ok and type(data) == 'table' and data or {}
    end
    return texts[lang]
end

---{ fr, en } of a locale key (English falls back to French until the translation).
---@param key string
---@return table
local function T(key)
    local fr, en = textsOf('fr'), textsOf('en')
    local text = fr[key] or en[key] or key
    return { fr = text, en = en[key] or text }
end

---@param id string field id (locale keys cfg_f_<id> and cfg_f_<id>_help)
---@param section string
---@param path string
---@param kind string
---@param extra table?
---@return table
local function field(id, section, path, kind, extra)
    local f = { id = id, section = section, path = path, type = kind, label = T('cfg_f_' .. id) }
    f.help = T('cfg_f_' .. id .. '_help')
    for k, v in pairs(extra or {}) do
        f[k] = v
    end
    return f
end

---@return table[]
local function sections()
    return {
        { id = 'doors', icon = 'door', order = 10, label = T('cfg_s_doors') },
        { id = 'keys', icon = 'key', order = 15, label = T('cfg_s_keys') },
        { id = 'theft', icon = 'shield', order = 17, label = T('cfg_s_theft') },
        { id = 'trunk', icon = 'package', order = 20, label = T('cfg_s_trunk') },
        { id = 'inside', icon = 'users', order = 25, label = T('cfg_s_inside'), panel = 'inside' },
        { id = 'fuel', icon = 'lightning', order = 30, label = T('cfg_s_fuel') },
        { id = 'price', icon = 'banknote', order = 40, label = T('cfg_s_price') },
        { id = 'stations', icon = 'map-pin', order = 50, label = T('cfg_s_stations') },
        { id = 'mileage', icon = 'activity', order = 60, label = T('cfg_s_mileage') },
        { id = 'mileage_fix', icon = 'wrench', order = 65, label = T('cfg_s_mileage_fix'), panel = 'mileage_fix' },
        { id = 'seatbelt', icon = 'shield-check', order = 70, label = T('cfg_s_seatbelt') },
        { id = 'cruise', icon = 'navigation', order = 75, label = T('cfg_s_cruise') },
        { id = 'indicators', icon = 'arrows-left-right', order = 80, label = T('cfg_s_indicators') },
    }
end

---@return table[]
local function fields()
    local classes = {}
    for _, class in ipairs(K.CLASSES) do
        classes[#classes + 1] = { value = class, label = T('cfg_o_tr_class_' .. class) }
    end
    local function opts(prefix, values)
        local out = {}
        for i, v in ipairs(values) do
            out[i] = { value = v, label = T(prefix .. v) }
        end
        return out
    end
    local fuelOn = { path = 'Fuel.enabled', equals = true }
    local keysOn = { path = 'Keys.enabled', equals = true }
    local theftOn = { path = 'Theft.enabled', equals = true }
    local mileageOn = { path = 'Mileage.enabled', equals = true }
    local beltOn = { path = 'Seatbelt.enabled', equals = true }
    local ejectOn = { path = 'Seatbelt.eject', equals = true }
    local cruiseOn = { path = 'Cruise.enabled', equals = true }
    local indicatorsOn = { path = 'Indicators.enabled', equals = true }
    local families = opts('cfg_o_key_family_', KeyRules.FAMILIES)
    return {
        field('keys_enabled', 'keys', 'Keys.enabled', 'boolean'),
        field('keys_lock', 'keys', 'Keys.lockVehicle', 'boolean', { visibleIf = keysOn }),
        field('keys_range', 'keys', 'Keys.range', 'integer', { min = 5, max = 50, unit = 'm', visibleIf = keysOn }),
        field('keys_engine', 'keys', 'Keys.engine', 'boolean', { visibleIf = keysOn }),
        field('keys_give', 'keys', 'Keys.giveOnSpawn', 'enum', {
            options = opts('cfg_o_key_give_', { 'script', 'owned', 'none' }),
            visibleIf = keysOn,
        }),
        field('keys_drop_temp', 'keys', 'Keys.dropTempKeys', 'boolean', { visibleIf = keysOn }),
        field('keys_duplicate', 'keys', 'Keys.duplicate', 'boolean', { visibleIf = keysOn }),
        field('keys_duplicate_price', 'keys', 'Keys.duplicatePrice', 'integer', {
            min = 0,
            max = 5000,
            unit = '$',
            visibleIf = { path = 'Keys.duplicate', equals = true },
        }),
        field('keys_fx', 'keys', 'Keys.lockFx', 'boolean', { visibleIf = keysOn }),
        field('keys_remote', 'keys', 'Keys.remoteKey', 'string', { maxLength = 16, visibleIf = keysOn }),
        field('keys_item', 'keys', 'Keys.item', 'string', { format = 'key', maxLength = 50, visibleIf = keysOn }),
        field('keys_class_families', 'keys', 'Keys.classFamilies', 'map', {
            intKeys = true,
            maxItems = 23,
            item = { type = 'enum', options = families },
            visibleIf = keysOn,
        }),
        field('keys_make_images', 'keys', 'Keys.makeImages', 'map', {
            keyFormat = 'key',
            maxItems = 200,
            item = { type = 'string', format = 'item', maxLength = 64 },
            visibleIf = keysOn,
        }),
        field('keys_plate_callers', 'keys', 'Keys.plateCallers', 'list', {
            item = { type = 'string', format = 'resource', maxLength = 32 },
            unique = true,
            maxItems = 20,
        }),

        field('theft_enabled', 'theft', 'Theft.enabled', 'boolean'),
        field('theft_npc', 'theft', 'Theft.npc', 'boolean', { visibleIf = theftOn }),
        field('theft_players', 'theft', 'Theft.players', 'boolean', { visibleIf = theftOn }),
        field('theft_trunk', 'theft', 'Theft.trunk', 'boolean', { visibleIf = theftOn }),
        field('theft_smash', 'theft', 'Theft.smash', 'boolean', { visibleIf = theftOn }),
        field('theft_pick', 'theft', 'Theft.pick', 'boolean', { visibleIf = theftOn }),
        field('theft_clone', 'theft', 'Theft.clone', 'boolean', { visibleIf = theftOn }),
        field('theft_pick_item', 'theft', 'Theft.pickItem', 'string', {
            format = 'key',
            maxLength = 50,
            visibleIf = { path = 'Theft.pick', equals = true },
        }),
        field('theft_pick_break', 'theft', 'Theft.pickBreak', 'integer', {
            min = 0,
            max = 100,
            unit = '%',
            visibleIf = { path = 'Theft.pick', equals = true },
        }),
        field('theft_pick_chance', 'theft', 'Theft.pickChance', 'integer', {
            min = 5,
            max = 100,
            unit = '%',
            visibleIf = { path = 'Theft.pick', equals = true },
        }),
        field('theft_smash_cooldown', 'theft', 'Theft.smashCooldown', 'integer', {
            min = 0,
            max = 600,
            unit = 's',
            visibleIf = { path = 'Theft.smash', equals = true },
        }),
        field('theft_cloner_item', 'theft', 'Theft.clonerItem', 'string', {
            format = 'key',
            maxLength = 50,
            visibleIf = { path = 'Theft.clone', equals = true },
        }),
        field('theft_cloner_seconds', 'theft', 'Theft.clonerSeconds', 'integer', {
            min = 3,
            max = 60,
            unit = 's',
            visibleIf = { path = 'Theft.clone', equals = true },
        }),
        field('theft_cloner_used', 'theft', 'Theft.clonerUsedUp', 'boolean', {
            visibleIf = { path = 'Theft.clone', equals = true },
        }),
        field('theft_police', 'theft', 'Theft.police', 'boolean', { visibleIf = theftOn }),
        field('theft_police_jobs', 'theft', 'Theft.policeJobs', 'list', {
            item = { type = 'job' },
            unique = true,
            maxItems = 20,
            visibleIf = theftOn,
        }),
        field('theft_alert_seconds', 'theft', 'Theft.alertSeconds', 'integer', {
            min = 10,
            max = 900,
            unit = 's',
            visibleIf = { path = 'Theft.police', equals = true },
        }),
        field('theft_tracker', 'theft', 'Theft.tracker', 'boolean', { visibleIf = theftOn }),
        field('theft_tracker_speed', 'theft', 'Theft.trackerSpeed', 'integer', {
            min = 10,
            max = 300,
            visibleIf = { path = 'Theft.tracker', equals = true },
        }),
        field('theft_tracker_minutes', 'theft', 'Theft.trackerMinutes', 'integer', {
            min = 1,
            max = 60,
            unit = 'min',
            visibleIf = { path = 'Theft.tracker', equals = true },
        }),
        field('theft_new_classes', 'theft', 'Theft.newClasses', 'list', {
            item = { type = 'enum', options = classes },
            unique = true,
            maxItems = #K.CLASSES,
            widget = 'multiselect',
            visibleIf = theftOn,
        }),
        field('theft_new_models', 'theft', 'Theft.newModels', 'list', {
            item = { type = 'model' },
            unique = true,
            maxItems = 300,
            visibleIf = theftOn,
        }),
        field('theft_old_models', 'theft', 'Theft.oldModels', 'list', {
            item = { type = 'model' },
            unique = true,
            maxItems = 300,
            visibleIf = theftOn,
        }),
        field('theft_excluded', 'theft', 'Theft.excludedModels', 'list', {
            item = { type = 'model' },
            unique = true,
            maxItems = 300,
            visibleIf = theftOn,
        }),

        field('doors_enabled', 'doors', 'Doors.enabled', 'boolean'),
        field(
            'doors_cargo',
            'doors',
            'Doors.cargo',
            'boolean',
            { visibleIf = { path = 'Doors.enabled', equals = true } }
        ),
        field('seats_choose', 'doors', 'Seats.choose', 'boolean'),
        field('seats_noshuffle', 'doors', 'Seats.noShuffle', 'boolean'),

        field('tr_enter', 'trunk', 'Trunk.enter', 'boolean'),
        field('tr_autoclose', 'trunk', 'Trunk.autoClose', 'boolean'),
        field('tr_lock', 'trunk', 'Trunk.lock', 'boolean'),
        field(
            'tr_stash',
            'trunk',
            'Trunk.lockBlocksStash',
            'boolean',
            { visibleIf = { path = 'Trunk.lock', equals = true } }
        ),
        field('tr_stash_lid', 'trunk', 'Trunk.stashNeedsLid', 'boolean'),
        field('tr_classes', 'trunk', 'Trunk.classes', 'list', {
            item = { type = 'enum', options = classes },
            unique = true,
            maxItems = #K.CLASSES,
            widget = 'multiselect',
        }),
        field('tr_denied', 'trunk', 'Trunk.denied', 'list', {
            item = { type = 'model' },
            unique = true,
            maxItems = K.MAX_DENIED,
        }),
        field('tr_emergency', 'trunk', 'Trunk.emergencyMinutes', 'integer', {
            min = 0,
            max = 60,
            unit = 'min',
            zeroText = textsOf('fr').cfg_tr_never or 'Jamais',
        }),

        field('fuel_enabled', 'fuel', 'Fuel.enabled', 'boolean'),
        field(
            'fuel_minutes',
            'fuel',
            'Fuel.tankMinutes',
            'integer',
            { min = 20, max = 240, unit = 'min', visibleIf = fuelOn }
        ),
        field('fuel_heavy', 'fuel', 'Fuel.heavyUseMore', 'boolean', { visibleIf = fuelOn }),
        field('fuel_leak', 'fuel', 'Fuel.leak', 'boolean', { visibleIf = fuelOn }),
        field(
            'fuel_street_min',
            'fuel',
            'Fuel.streetMin',
            'integer',
            { min = 0, max = 100, unit = '%', visibleIf = fuelOn }
        ),
        field(
            'fuel_street_max',
            'fuel',
            'Fuel.streetMax',
            'integer',
            { min = 0, max = 100, unit = '%', visibleIf = fuelOn }
        ),
        field('fuel_engine_off', 'fuel', 'Fuel.engineOff', 'boolean', { visibleIf = fuelOn }),
        field(
            'fuel_pump_seconds',
            'fuel',
            'Fuel.pumpSeconds',
            'integer',
            { min = 10, max = 90, unit = 's', visibleIf = fuelOn }
        ),
        field('fuel_tear_body', 'fuel', 'Fuel.tearBody', 'integer', { min = 0, max = 1000, visibleIf = fuelOn }),
        field('fuel_tear_engine', 'fuel', 'Fuel.tearEngine', 'integer', { min = 0, max = 1000, visibleIf = fuelOn }),
        field(
            'fuel_tear_out_minutes',
            'fuel',
            'Fuel.tearOutMinutes',
            'integer',
            { min = 0, max = 30, unit = 'min', visibleIf = fuelOn }
        ),
        field('fuel_tanks', 'fuel', 'Fuel.tanks', 'map', {
            keyFormat = 'model',
            maxItems = 200,
            item = { type = 'number', min = K.TANK_MIN, max = K.TANK_MAX, step = 1, unit = 'L' },
            visibleIf = fuelOn,
        }),

        field('price_litre', 'price', 'Price.litre', 'number', { min = 0.1, max = 20, step = 0.01, unit = '$' }),
        field('price_kwh', 'price', 'Price.kwh', 'number', { min = 0.1, max = 20, step = 0.01, unit = '$' }),
        field('price_can', 'price', 'Price.can', 'integer', { min = 0, max = 5000, unit = '$' }),
        field(
            'price_account',
            'price',
            'Price.account',
            'enum',
            { options = opts('cfg_o_account_', { 'auto', 'cash', 'bank' }) }
        ),
        field(
            'price_free_jobs',
            'price',
            'Price.freeJobs',
            'list',
            { item = { type = 'job' }, unique = true, maxItems = 20 }
        ),

        field('stations_list', 'stations', 'Stations.list', 'list', {
            item = { type = 'zone', placement = { maxRadius = 80 } },
            maxItems = 100,
        }),
        field(
            'stations_blips',
            'stations',
            'Stations.blips',
            'enum',
            { options = opts('cfg_o_blips_', { 'all', 'none' }) }
        ),
        field(
            'stations_pumps',
            'stations',
            'Stations.extraPumps',
            'list',
            { item = { type = 'model' }, unique = true, maxItems = 30 }
        ),
        field('stations_chargers', 'stations', 'Stations.chargers', 'list', {
            item = { type = 'position', placement = { kind = 'point' } },
            maxItems = K.MAX_CHARGERS,
        }),
        field(
            'stations_charger_models',
            'stations',
            'Stations.extraChargers',
            'list',
            { item = { type = 'model' }, unique = true, maxItems = 30 }
        ),
        field('mileage_enabled', 'mileage', 'Mileage.enabled', 'boolean'),
        field('mileage_source', 'mileage', 'Mileage.source', 'enum', {
            options = opts('cfg_o_mileage_source_', { 'disdev', 'other' }),
            visibleIf = mileageOn,
        }),
        field('mileage_unit', 'mileage', 'Mileage.unit', 'enum', {
            options = opts('cfg_o_mileage_unit_', { 'auto', 'km', 'mi' }),
            visibleIf = mileageOn,
        }),
        field('mileage_show', 'mileage', 'Mileage.showOnEnter', 'boolean', { visibleIf = mileageOn }),
        field('belt_enabled', 'seatbelt', 'Seatbelt.enabled', 'boolean'),
        field('belt_key', 'seatbelt', 'Seatbelt.key', 'string', { maxLength = 16, visibleIf = beltOn }),
        field('belt_block_exit', 'seatbelt', 'Seatbelt.blockExit', 'boolean', { visibleIf = beltOn }),
        field('belt_volume', 'seatbelt', 'Seatbelt.volume', 'integer', {
            min = 0,
            max = 100,
            unit = '%',
            visibleIf = beltOn,
        }),
        field('belt_eject', 'seatbelt', 'Seatbelt.eject', 'boolean', { visibleIf = beltOn }),
        field('belt_eject_speed', 'seatbelt', 'Seatbelt.ejectSpeed', 'integer', {
            min = 30,
            max = 200,
            visibleIf = ejectOn,
        }),
        field('belt_eject_drop', 'seatbelt', 'Seatbelt.ejectDrop', 'integer', {
            min = 20,
            max = 90,
            unit = '%',
            visibleIf = ejectOn,
        }),
        field('belt_eject_damage', 'seatbelt', 'Seatbelt.ejectDamage', 'integer', {
            min = 0,
            max = 100,
            visibleIf = ejectOn,
        }),
        field('cruise_enabled', 'cruise', 'Cruise.enabled', 'boolean'),
        field('cruise_key', 'cruise', 'Cruise.key', 'string', { maxLength = 16, visibleIf = cruiseOn }),
        field('cruise_min_speed', 'cruise', 'Cruise.minSpeed', 'integer', {
            min = 10,
            max = 120,
            visibleIf = cruiseOn,
        }),
        field('cruise_step', 'cruise', 'Cruise.step', 'integer', { min = 1, max = 20, visibleIf = cruiseOn }),
        field('ind_enabled', 'indicators', 'Indicators.enabled', 'boolean'),
        field('ind_auto_cancel', 'indicators', 'Indicators.autoCancel', 'boolean', { visibleIf = indicatorsOn }),
        field(
            'ind_key_left',
            'indicators',
            'Indicators.keyLeft',
            'string',
            { maxLength = 16, visibleIf = indicatorsOn }
        ),
        field(
            'ind_key_right',
            'indicators',
            'Indicators.keyRight',
            'string',
            { maxLength = 16, visibleIf = indicatorsOn }
        ),
        field(
            'ind_key_hazard',
            'indicators',
            'Indicators.keyHazard',
            'string',
            { maxLength = 16, visibleIf = indicatorsOn }
        ),

        field(
            'electric_models',
            'stations',
            'Electric.models',
            'list',
            { item = { type = 'model' }, unique = true, maxItems = 300 }
        ),
    }
end

---Factory of the Center = the settings file with its convars, bounded (what the server would use without the Center).
---@return table
local function factory()
    local s = Settings.bound(ServerSettings.fileValues())
    s.Debug = nil -- not a field of the page
    return s
end

---Status card of the module: who runs the fuel and the keys, original options still seen by connected players.
---@return table
local function statusPanel()
    return {
        id = 'status',
        level = 'view',
        fetch = function()
            local blocks = {}
            local owner = ServerSettings.runtime('fuelOwner')
            if owner then
                blocks[#blocks + 1] = { type = 'text', text = locale('cfg_fuel_handled_by', owner) }
            end
            local keysOwner = ServerSettings.runtime('keysOwner')
            if keysOwner then
                blocks[#blocks + 1] = { type = 'text', text = locale('cfg_keys_handled_by', keysOwner) }
            elseif DisDev.S.Keys.enabled and not ServerSettings.runtime('keysActive') then
                blocks[#blocks + 1] = { type = 'text', text = locale('cfg_keys_no_inventory') }
            elseif ServerSettings.runtime('keysActive') and DisDev.S.Keys.duplicate and Center.esxGarageKeysOff() then
                blocks[#blocks + 1] = { type = 'text', text = locale('cfg_keys_esx_garage') }
            end
            for _, name in ipairs(ServerTakeover.stopped()) do
                blocks[#blocks + 1] = { type = 'text', text = locale('cfg_takeover_stopped', name) }
            end
            for _, name in ipairs(ServerTakeover.failed()) do
                blocks[#blocks + 1] = { type = 'text', text = locale('cfg_takeover_failed', name, name) }
            end
            local mileage = Center.mileageLine()
            if mileage then
                blocks[#blocks + 1] = { type = 'text', text = mileage }
            end
            if TargetDefaults.live() then
                blocks[#blocks + 1] = { type = 'text', text = locale('cfg_defaults_live') }
            end
            if not blocks[1] then
                blocks[1] = { type = 'text', text = locale('cfg_status_ok') }
            end
            return { blocks = blocks }
        end,
    }
end

---Line of the mileage on the status card (nil = nothing to say: counter off by the settings).
---@return string?
function Center.mileageLine()
    if not DisDev.S.Mileage.enabled then
        return nil
    end
    local st = Mileage.status()
    if st.relay then
        return locale('cfg_mileage_handled_by', st.other) .. ' ' .. locale('cfg_mileage_relay_warning', st.other)
    end
    if st.db ~= true then
        return st.db == false and locale('cfg_mileage_no_db') or nil
    end
    local line = locale('cfg_mileage_count', MileagePanel.group(st.count or 0))
    if (st.imported or 0) > 0 then
        line = line .. ' ' .. locale('cfg_mileage_imported', MileagePanel.group(st.imported))
    end
    if st.other then
        line = line .. ' ' .. locale('cfg_mileage_hide_other', st.other) -- two counters on screen otherwise
    end
    return line
end

---esx_garage is there with its « Donner les clés » button hidden (Config.Settings.vehicleKeys = false): help text.
---Its config file is read as text, never run.
---@return boolean
function Center.esxGarageKeysOff()
    if GetResourceState('esx_garage') ~= 'started' then
        return false
    end
    local text = LoadResourceFile('esx_garage', 'config.lua')
    return type(text) == 'string' and text:match('vehicleKeys%s*=%s*false') ~= nil
end

---The definition given to disdev_core.
---@return table
function Center.definition()
    local secs = sections()
    secs[#secs + 1] = { id = 'status', icon = 'check-circle', order = 5, label = T('cfg_s_status'), panel = 'status' }
    return {
        api = 1,
        minMinor = 5, -- strict checks of the core (one factory configuration)
        id = Fw.MODULE_ID,
        label = T('cfg_module'),
        icon = 'car',
        navGroup = 'scripts',
        order = 190,
        version = VERSION,
        schema = { version = 1, sections = secs, fields = fields() },
        factory = factory(),
        panels = { statusPanel(), TrunkPanel.definition(), MileagePanel.definition() },
        restart = 'never',
    }
end

---@return boolean
local function coreStarted()
    return GetResourceState(CORE) == 'started'
end

---Reads the values of the Center (true when it answered).
---@return boolean
local function pull()
    local values = Fw.core('GetSettings')
    if type(values) == 'table' then
        ServerSettings.setCore(values)
        return true
    end
    return false
end

local function register()
    if not coreStarted() or waiting then
        return
    end
    waiting = true
    CreateThread(function()
        local ok, code, msg = Fw.core('RegisterModule', Center.definition())
        if ok ~= true and code ~= 'not_ready' then
            DisDev.warn(('disdev_core refused the page Véhicules: %s %s'):format(tostring(code), tostring(msg)))
        end
        for _ = 1, 240 do
            if not coreStarted() then
                break
            end
            if pull() then
                registered = true
                Fw.setCoreReady(true)
                break
            end
            Wait(250)
        end
        waiting = false
    end)
end
Center.register = register

AddEventHandler('disdev_core:ready', function()
    if GetInvokingResource() ~= CORE then
        return -- only disdev_core (never a client nor another resource)
    end
    registered = false
    Fw.setCoreReady(false)
    SetTimeout(math.random(100, 1500), register) -- every module registers again: spread, never all in one tick
end)

AddEventHandler('disdev_core:settingsChanged', function(moduleId)
    if GetInvokingResource() ~= CORE then
        return
    end
    if moduleId == Fw.MODULE_ID and registered then
        pull()
    end
end)

AddEventHandler('onResourceStop', function(resource)
    if resource ~= CORE then
        return
    end
    registered = false
    Fw.setCoreReady(false)
    ServerSettings.setCore(nil) -- back to the settings file and the convars
end)
