-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Mileage on the HUD, like a real dashboard: when the player takes the wheel of a counted vehicle, a chip « Compteur ·
-- 12 345 km » shows for K.MILEAGE_SHOW_MS above the minimap (style of the beacon, stacked above it), then leaves.
-- Display only: the value is the state K.STATE_MILEAGE written by the server (server/mileage.lua). At rest: nothing
-- runs; a light loop (250 ms) only while the chip is on screen (hidden behind the pause menu).
-- Exports (client): GetMileage(vehicle) = whole km or nil, GetMileageUnit() = 'km' | 'mi' for this player.
local ClientMileage = DisDev.module('ClientMileage')
local K = DisDev.module('K')
local ClientSettings = DisDev.module('ClientSettings')

local visible = false
local token = 0 -- the chip on screen (a newer one replaces it)
local waitUntil = 0 -- a first value of the server arriving before this time is shown

---Unit of this player: forced by the server, else the setting of his game (like the speedometer of the game).
---@return string 'km' | 'mi'
local function unit()
    local u = DisDev.C.mileageUnit
    if u == 'km' or u == 'mi' then
        return u
    end
    return ShouldUseMetricMeasurements() and 'km' or 'mi'
end
ClientMileage.unit = unit

---Whole number with the thousands separator of the language (« 12 345 »), digits grouped only.
---@param n integer
---@return string
local function group(n)
    local digits = tostring(math.max(0, math.floor(n)))
    local head = #digits % 3
    local parts = head > 0 and { digits:sub(1, head) } or {}
    for i = head + 1, #digits, 3 do
        parts[#parts + 1] = digits:sub(i, i + 2)
    end
    return table.concat(parts, locale('mileage_thousands'))
end
ClientMileage.group = group

local function hide()
    token = token + 1
    if visible then
        visible = false
        SendNUIMessage({ action = 'mileage', data = { visible = false } })
    end
end

---Text of the chip for a value in km.
---@param km integer
---@return string
function ClientMileage.text(km)
    if unit() == 'mi' then
        return locale('mileage_value', group(km / K.MILES_KM), locale('mileage_unit_mi'))
    end
    return locale('mileage_value', group(km), locale('mileage_unit_km'))
end

---@param km integer
local function show(km)
    if ClientSettings.hudShows() then
        return -- DisDev HUD shows the mileage itself: one display only
    end
    token = token + 1
    local mine = token
    visible = true
    SendNUIMessage({
        action = 'mileage',
        data = { visible = true, title = locale('mileage_title'), text = ClientMileage.text(km) },
    })
    CreateThread(function()
        local endAt = GetGameTimer() + K.MILEAGE_SHOW_MS
        while token == mine and GetGameTimer() < endAt do
            if IsPauseMenuActive() then
                break -- never over the pause menu
            end
            Wait(250)
        end
        if token == mine then
            hide()
        end
    end)
end

---@param value any
---@return integer?
local function kmOf(value)
    local km = math.tointeger(value)
    return km and km >= 0 and km or nil
end

---The player sat down (lib.onCache 'seat'): at the wheel, show the counter once.
---@param seat any
function ClientMileage.onSeat(seat)
    if seat ~= -1 then
        waitUntil = 0
        hide()
        return
    end
    SetTimeout(0, function() -- cache.vehicle is set after this event
        local vehicle = cache.vehicle
        if not vehicle or cache.seat ~= -1 or not DisDev.C.mileage or not DisDev.C.mileageShow then
            return
        end
        local km = kmOf(Entity(vehicle).state[K.STATE_MILEAGE])
        if km then
            waitUntil = 0
            show(km)
        else
            waitUntil = GetGameTimer() + K.MILEAGE_WAIT_MS -- first time at the wheel: the server reads it now
        end
    end)
end

---State K.STATE_MILEAGE of a vehicle changed: shown only when it is the first value of the vehicle just taken.
---@param bagName string
---@param value any
function ClientMileage.onBag(bagName, value)
    if waitUntil == 0 or GetGameTimer() > waitUntil then
        return
    end
    local vehicle = cache.vehicle
    local km = kmOf(value)
    if not km or not vehicle or cache.seat ~= -1 or GetEntityFromStateBagName(bagName) ~= vehicle then
        return
    end
    waitUntil = 0
    if DisDev.C.mileage and DisDev.C.mileageShow then
        show(km)
    end
end

function ClientMileage.stop()
    waitUntil = 0
    hide()
end

-- exports for the other scripts (docs/API-COMPAT.md › Mileage)
exports('GetMileage', function(vehicle)
    local entity = math.tointeger(vehicle)
    if not entity or entity == 0 or not DoesEntityExist(entity) then
        return nil
    end
    return kmOf(Entity(entity).state[K.STATE_MILEAGE])
end)
exports('GetMileageUnit', unit)
