-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- The server cannot read the class of a vehicle (GetVehicleClass is client only). Closed list of the vanilla models of
-- the classes most servers keep out of « Monter dans le coffre » (10 industrial, 11 utility, 17 service, 18 emergency,
-- 19 military, 20 commercial), names from docs/gta-data/vehicles.json (ClassId, automobiles only). A model of this list
-- whose class is not allowed in the settings is refused by the server even if the client forgets the filter.
-- Addon vehicles are not listed: the list of refused models covers them.
local Classes = DisDev.module('TrunkClasses')

local MODELS = {
    [10] = { -- industrial
        'bulldozer',
        'cutter',
        'dump',
        'flatbed',
        'flatbed2',
        'guardian',
        'handler',
        'mixer',
        'mixer2',
        'rubble',
        'tiptruck',
        'tiptruck2',
    },
    [11] = { -- utility
        'airtug',
        'caddy',
        'caddy2',
        'caddy3',
        'docktug',
        'driftkeitora',
        'forklift',
        'keitora',
        'mower',
        'ripley',
        'sadler',
        'sadler2',
        'scrap',
        'slamtruck',
        'towtruck',
        'towtruck2',
        'towtruck3',
        'towtruck4',
        'tractor',
        'tractor2',
        'tractor3',
        'utillitruck',
        'utillitruck2',
        'utillitruck3',
    },
    [17] = { -- service
        'airbus',
        'brickade',
        'brickade2',
        'bus',
        'coach',
        'pbus2',
        'rallytruck',
        'rentalbus',
        'taxi',
        'tourbus',
        'trash',
        'trash2',
        'vivanite2',
        'wastelander',
    },
    [18] = { -- emergency
        'ambulance',
        'fbi',
        'fbi2',
        'firetruk',
        'lguard',
        'pbus',
        'polbuffalo',
        'polbuffalo6',
        'polcaracara',
        'polcoquette4',
        'poldominator10',
        'poldorado',
        'polfaction2',
        'polgauntlet',
        'polgreenwood',
        'police',
        'police2',
        'police3',
        'police4',
        'police5',
        'policeold1',
        'policeold2',
        'policet',
        'policet3',
        'polimpaler5',
        'polimpaler6',
        'polterminus',
        'pranger',
        'riot',
        'riot2',
        'sheriff',
        'sheriff2',
    },
    [19] = { -- military
        'apc',
        'barracks',
        'barracks2',
        'barracks3',
        'barrage',
        'chernobog',
        'crusader',
        'halftrack',
        'khanjali',
        'minitank',
        'rhino',
        'scarab',
        'scarab2',
        'scarab3',
        'vetir',
    },
    [20] = { -- commercial
        'benson',
        'benson2',
        'biff',
        'cerberus',
        'cerberus2',
        'cerberus3',
        'hauler',
        'hauler2',
        'mule',
        'mule2',
        'mule3',
        'mule4',
        'mule5',
        'packer',
        'phantom',
        'phantom2',
        'phantom3',
        'phantom4',
        'pounder',
        'pounder2',
        'stockade',
        'stockade3',
        'stockade4',
        'terbyte',
    },
}

local byHash = nil ---@type table<integer, integer>? model hash (unsigned) -> class, built at the first use

---@return table<integer, integer>
local function index()
    if not byHash then
        byHash = {}
        for class, names in pairs(MODELS) do
            for i = 1, #names do
                byHash[joaat(names[i]) & 0xFFFFFFFF] = class
            end
        end
    end
    return byHash
end

---Class of a listed vanilla model, nil for every other model (class unknown to the server).
---@param model any
---@return integer?
function Classes.of(model)
    local hash = math.tointeger(model)
    return hash and index()[hash & 0xFFFFFFFF] or nil
end

---Is this model of a listed class that the settings do not allow?
---@param model any
---@param allowed integer[] classes allowed in the Admin Center
---@return boolean
function Classes.refused(model, allowed)
    local class = Classes.of(model)
    if not class then
        return false
    end
    for i = 1, #allowed do
        if allowed[i] == class then
            return false
        end
    end
    return true
end
