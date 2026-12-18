-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Where the trunk and the engine of a model are, when the bones of the game model say it wrong or not at all (in-game
-- review of 13/12: a trunk with no opening lid, a trunk at the front, an engine at the back, no trunk at all, a trunk
-- too small to climb into). Every other model is read from its bones at runtime (client/vehicle_layout.lua).
--   trunk  'rear' | 'front' | 'both' | 'none'   where its trunk storage is
--   hood   'front' | 'rear' | 'none'            where its engine lid is
--   climb  false                                its trunk is too small for a person (no « Monter dans le coffre »)
-- A model of this table whose trunk has no lid the game can open (or a lid at the front, where ox_inventory never
-- looks) keeps its things in a storage of its own (ox_inventory stash `trunkx_<plate>`, server/trunk_actions.lua).
-- The setting Trunk.models adds models or replaces a line of this table, model by model.
local Layouts = DisDev.module('Layouts')
local K = DisDev.module('K')

local NO_TRUNK = { 'autarch', 'champion', 'cheetah', 'cyclone', 'deveste', 'emerus', 'sheava', 'fmj', 'entityxf' }

local FRONT_TRUNK = { -- trunk at the front, engine at the back
    'infernus2',
    'itali2',
    'cheetah3',
    'monroe',
    'stromberg',
    'toreador',
    'torero',
    'turismo2',
    'viseris',
    'tenf',
    'tenf2',
    'ninef',
    'ninef2',
    'zr380',
    'comet2',
    'comet3',
    'comet4',
    'comet5',
    'comet6',
    'comet7',
    'coquette4',
    'corsita',
    'italirsx',
    'jester',
    'jester2',
    'coureur',
    'locust',
    'tropos',
    'adder',
    'bullet',
    'entity3',
    'entity2',
}

local REAR_TRUNK = { -- a trunk at the back the bones of the game model do not show (no « boot » bone)
    'coquette',
    'coquette2',
    'btype',
    'btype2',
    'flashgt',
    'furoregt',
    'neon',
    'ruston',
    'specter',
    'specter2',
    'pfister811',
    'banshee2',
}

local SMALL = { -- trunk too small to climb into
    'warrener2',
    'everon3',
    'contender',
    'squaddie',
    'slamvan4',
    'driftyosemite',
    'yosemite2',
    'slamvan5',
    'slamvan6',
    'ratloader',
    'ruiner3',
    'slamvan',
    'slamvan3',
    'weevil2',
    'yosemite',
    'btype2',
    'infernus2',
    'itali2',
    'monroe',
    'stromberg',
    'swinger',
    'toreador',
    'torero',
    'turismo2',
    'viseris',
    'ztype',
    'tenf',
    'tenf2',
    'ninef',
    'ninef2',
    'banshee3',
    'comet2',
    'comet3',
    'comet4',
    'comet5',
    'comet6',
    'comet7',
    'coquette4',
    'corsita',
    'envisage',
    'stingertt',
    'italirsx',
    'jester',
    'jester2',
    'driftjester',
    'jester4',
    'jester5',
    'coureur',
    'locust',
    'lynx',
    'neo',
    'niobe',
    'seven70',
    'tropos',
    'verlierer2',
    'adder',
    'banshee2',
    'bullet',
    'entity3',
    'entity2',
}

---@return table<string, { trunk: string?, hood: string?, climb: boolean? }>
local function build()
    local out = {}
    local function line(name)
        out[name] = out[name] or {}
        return out[name]
    end
    for _, name in ipairs(NO_TRUNK) do
        line(name).trunk = 'none'
    end
    for _, name in ipairs(FRONT_TRUNK) do
        local l = line(name)
        l.trunk, l.hood = 'front', 'rear'
    end
    for _, name in ipairs(REAR_TRUNK) do
        line(name).trunk = 'rear'
    end
    line('neo').trunk, line('neo').hood = 'both', 'rear' -- a trunk at each end, the engine at the back
    -- Obey Omnis e-GT (in-game review of 18/12): a trunk at each end; a person climbs in the rear one only (boot lid)
    line('omnisegt').trunk = 'both'
    for _, name in ipairs(SMALL) do
        line(name).climb = false
    end
    return out
end

---Factory table (model name -> layout), the default of the setting Trunk.models.
Layouts.FACTORY = build()

---One layout line made valid (the settings file or the Admin Center may give anything), nil when nothing is left.
---@param v any
---@return { trunk: string?, hood: string?, climb: boolean? }?
function Layouts.clean(v)
    if type(v) ~= 'table' then
        return nil
    end
    local out = {}
    if K.LAYOUT_TRUNK[v.trunk] then
        out.trunk = v.trunk
    end
    if K.LAYOUT_HOOD[v.hood] then
        out.hood = v.hood
    end
    if v.climb == false then
        out.climb = false
    end
    return next(out) and out or nil
end

---The layouts in force: the factory table, each line replaced by the one of the setting for the same model.
---@param map any Trunk.models (model name -> layout)
---@param max integer
---@return table<string, table>
function Layouts.merge(map, max)
    local out, count = {}, 0
    for name, v in pairs(Layouts.FACTORY) do
        out[name] = v
    end
    if type(map) ~= 'table' then
        return out
    end
    for name, v in pairs(map) do
        local line = Layouts.clean(v)
        if type(name) == 'string' and #name <= 32 and name:match('^[%w_%-]+$') and line and count < max then
            out[name:lower()] = line
            count = count + 1
        end
    end
    return out
end

local hashed = setmetatable({}, { __mode = 'k' }) ---@type table<table, table<integer, table>>

---Layout line of a model hash, nil when the table has none (the bones decide).
---@param layouts table<string, table> Layouts.merge
---@param model any
---@return table?
function Layouts.find(layouts, model)
    local hash = math.tointeger(model)
    if not hash or type(layouts) ~= 'table' then
        return nil
    end
    local set = hashed[layouts]
    if not set then
        set = {}
        for name, v in pairs(layouts) do
            set[joaat(name) & 0xFFFFFFFF] = v
        end
        hashed[layouts] = set
    end
    return set[hash & 0xFFFFFFFF]
end

---Does this model keep its things in a stash of its own (a line of the table with a trunk)? Server and client agree.
---@param layouts table<string, table>
---@param model any
---@return boolean
function Layouts.usesStash(layouts, model)
    local line = Layouts.find(layouts, model)
    return line ~= nil and line.trunk ~= nil and line.trunk ~= 'none'
end
