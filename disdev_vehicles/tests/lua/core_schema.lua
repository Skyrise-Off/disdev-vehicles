-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- The page /disdev › Véhicules checked by the REAL code of disdev_core (../disdev_core, optional: skipped when the
-- core is not next to this resource): strict compile, factory and profile values accepted, no raw text key.
-- Run from the resource root: lua tests/lua/core_schema.lua [report]
local Stubs = dofile('tests/lua/stubs.lua')
local check = Stubs.check

local CORE = '../disdev_core/'
local FILES = {
    'shared/modules/utils.lua',
    'shared/settings/values.lua',
    'server/settings/types.lua',
    'server/settings/schema.lua',
    'server/core/text_keys.lua',
    'server/registry/ux.lua', -- profiles, tasks, closed list (Ux.normalize, as RegisterModule runs it)
}

---@return table? ns
local function core()
    if not io.open(CORE .. FILES[1], 'rb') then
        return nil
    end
    local ns = {}
    local env = setmetatable({ DisDev = ns }, { __index = _G })
    function ns.module(name)
        ns[name] = type(ns[name]) == 'table' and ns[name] or {}
        return ns[name]
    end
    local function nothing()
        return nil
    end
    local function empty()
        return {}
    end
    local function same(key)
        return key
    end
    ns.Debug, ns.Warn, ns.Error = nothing, nothing, nothing
    ns.Texts = {
        core = same,
        translate = function(_, key)
            return key
        end,
        label = function(_, label, fallback)
            return type(label) == 'string' and label or fallback
        end,
    }
    ns.Lists = { sets = empty, jobSet = nothing, itemSet = nothing }
    ns.Images = { refs = empty }
    ns.Inventory = {
        IsMoneyItem = function()
            return false
        end,
    }
    for _, file in ipairs(FILES) do
        assert(loadfile(CORE .. file, 't', env))()
    end
    return ns
end

local ns = core()
if not ns then
    check('disdev_core not next to this resource: schema check skipped', true)
    Stubs.finish()
end
---@cast ns -nil

local Schema, Types, Values, TextKeys = ns.Schema, ns.Types, ns.Values, ns.TextKeys
local coreFr = json.decode(Stubs.read(CORE .. 'locales/fr.json'))

local function say(list)
    local out = {}
    for _, e in ipairs(list or {}) do
        out[#out + 1] = ('%s: %s'):format(e.where, e.message)
    end
    return table.concat(out, ' | ')
end

local Vehicles = Stubs.startServer(true)
local def = Stubs.module
check('module registered with disdev_core', def and def.id == 'vehicles')
local compiled, errors, warnings = Schema.compile(def.schema, Values.copy(def.factory), { lang = 'fr', strict = true })
check('settings compiled in strict mode', compiled ~= nil and say(errors) == '', say(errors))
check('no warning', say(warnings) == '', say(warnings))
if compiled then
    local raw = TextKeys.checkSchema(compiled, Schema.forNui(compiled), Stubs.fr, coreFr, { 'cfg_' }, 'vehicles')
    local names = {}
    for i, e in ipairs(raw) do
        names[i] = e.path .. ' = ' .. e.key
    end
    check('no raw text key in the settings', #raw == 0, table.concat(names, ' | '))
    for profile, values in pairs(def.presets) do
        for path, value in pairs(values) do
            local f = Schema.globalField(compiled, path)
            local e = f and Types.check(f, Values.fromLua(f, value), { custom = {} })
            check(('%s: %s accepted'):format(profile, path), f ~= nil and e == nil, e and json.encode(e))
        end
    end
    -- the real step of RegisterModule after the compile: profiles out of the closed list, tasks, quick actions
    local ux, uxErrors, uxWarnings = ns.Ux.normalize({
        id = def.id,
        icon = def.icon,
        schema = compiled,
        factory = Values.copy(def.factory),
        strict = (math.tointeger(def.minMinor) or 0) >= 5,
    }, def)
    check('profiles, tasks and quick actions accepted by the core (Ux.normalize)', ux ~= nil, say(uxErrors))
    check('no profile warning', say(uxWarnings) == '', say(uxWarnings))
end
for _, f in ipairs(def.schema.fields) do
    check(
        'label and help of ' .. f.id,
        Stubs.fr['cfg_f_' .. f.id] ~= nil and Stubs.fr['cfg_f_' .. f.id .. '_help'] ~= nil
    )
end
for _, s in ipairs(def.schema.sections) do
    check('section ' .. s.id, Stubs.fr['cfg_s_' .. s.id] ~= nil)
end
-- every path of the schema is in the factory, and every factory section has fields
for _, f in ipairs(def.schema.fields) do
    local section, key = f.path:match('^(%a+)%.(%a+)$')
    check('factory has ' .. f.path, section and def.factory[section] and def.factory[section][key] ~= nil)
end
check('no text missing', #Stubs.missing == 0, table.concat(Stubs.missing, ','))
local _ = Vehicles
Stubs.finish()
