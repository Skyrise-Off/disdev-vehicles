-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Other fuel scripts. When one of K.OTHER_FUEL runs, our fuel turns itself off (no consumption, no pump option) and our
-- exports relay to it; it comes back by itself when that script stops. Contract: docs/API-COMPAT.md.
-- `provide 'LegacyFuel'` makes GetResourceState('LegacyFuel') answer for us: a real LegacyFuel is found by its name
-- in the list of the resources of the server (DisDev.resourcePresent).
local FuelCompat = DisDev.module('FuelCompat')
local K = DisDev.module('K')

local watched = {} ---@type table<string, boolean>
for _, name in ipairs(K.OTHER_FUEL) do
    watched[name] = true
end

---Name of the other fuel script that runs, nil when none.
---@return string?
function FuelCompat.detect()
    for _, name in ipairs(K.OTHER_FUEL) do
        local state = GetResourceState(name)
        if (state == 'started' or state == 'starting') and DisDev.resourcePresent(name) then
            return name
        end
    end
    return nil
end

---@param name string
---@return boolean
function FuelCompat.watches(name)
    return watched[name] == true
end
