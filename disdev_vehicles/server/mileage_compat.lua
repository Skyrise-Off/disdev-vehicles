-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Other mileage counters (K.OTHER_MILEAGE), for the RELAY mode only (`Mileage.source = 'other'`): while one runs, our
-- counter stops and our exports return its value in km. Never two counters behind our exports.
-- The value of esx_hud is written by its own clients (its net events take any plate and any value): it is never
-- imported on the fly. The one-time import of its saved history is done by server/mileage.lua at the first start.
-- The call to its export is in the bridge (Fw.otherMileageMiles). We never imitate the exports of another script.
local MileageCompat = DisDev.module('MileageCompat')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local watched = {} ---@type table<string, boolean>
for _, name in ipairs(K.OTHER_MILEAGE) do
    watched[name] = true
end

---Name of the other counter that runs (its export answers), nil when none.
---@return string?
function MileageCompat.detect()
    for _, name in ipairs(K.OTHER_MILEAGE) do
        local _, answered = Fw.otherMileageMiles(name, '')
        if answered then
            return name
        end
    end
    return nil
end

---@param name string
---@return boolean
function MileageCompat.watches(name)
    return watched[name] == true
end

---Value of the other counter in km (relay), nil when unknown.
---@param name string
---@param plate string
---@return number?
function MileageCompat.readKm(name, plate)
    local miles = Fw.otherMileageMiles(name, plate)
    return miles and miles * K.MILES_KM or nil
end
