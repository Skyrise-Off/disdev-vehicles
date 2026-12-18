-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Seatbelt (docs/API-COMPAT.md › Seatbelt). The key of the player asks (net K.EVENT .. 'seatbelt'), the server checks
-- and writes the player state K.STATE_BELT (true | nil, replicated); every display (HUD) follows that state.
--   * fasten: the setting is on, the player is alive and sits in a car (server GetVehicleType 'automobile'), 4/s;
--   * unfasten: always allowed (also after leaving the vehicle); the server also unbuckles a player found on foot;
--   * the truth is the memory of the server (`belts`): a bag written by a client (server without
--     sv_stateBagStrictMode) is put back at once, and IsSeatbeltOn(source) never reads the bag.
-- Another seatbelt script on the same key (esx_cruisecontrol) is stopped by server/takeover.lua while ours is on.
-- GlobalState K.GLOBAL_BELT = true while our seatbelt runs, so a HUD knows whose seatbelt to show.
-- Local event K.BELT_EVENT (source, on) after each change (AddEventHandler only, never RegisterNetEvent).
local Seatbelt = DisDev.module('Seatbelt')
local ServerSettings = DisDev.module('ServerSettings')
local Rate = DisDev.module('Rate')
local K = DisDev.module('K')

---@type table<integer, true> fastened seatbelts, by player source (the truth; the state bag only mirrors it)
local belts = {}
local active = false

---@param src any
---@return integer?
local function playerSource(src)
    local n = tonumber(src)
    local s = n and math.tointeger(n)
    return (s and s > 0) and s or nil
end

---The car the player sits in (any seat), nil on foot, dead or in another kind of vehicle.
---@param source integer
---@return integer? vehicle
function Seatbelt.carOf(source)
    local ped = GetPlayerPed(tostring(source))
    if ped == 0 or GetEntityHealth(ped) <= 0 then
        return nil
    end
    local vehicle = GetVehiclePedIsIn(ped, false)
    if vehicle == 0 or not K.BELT_TYPES[GetVehicleType(vehicle)] then
        return nil
    end
    return vehicle
end

---Writes the seatbelt of a player (memory, then the state bag) and tells the other scripts when it changed.
---@param source integer
---@param on boolean
function Seatbelt.set(source, on)
    local value = on and true or nil
    local changed = belts[source] ~= value
    belts[source] = value
    local player = Player(source)
    if player and player.state[K.STATE_BELT] ~= value then
        player.state:set(K.STATE_BELT, value, true)
    end
    if changed then
        TriggerEvent(K.BELT_EVENT, source, value == true)
    end
end

---Seatbelt of a player read from the memory of the server (never the state bag). A player found out of his car is
---unbuckled now (his client may not have told us).
---@param source any
---@return boolean
function Seatbelt.isOn(source)
    local src = playerSource(source)
    if not src or not belts[src] then
        return false
    end
    if not active or not Seatbelt.carOf(src) then
        Seatbelt.set(src, false)
        return false
    end
    return true
end

---@return boolean our seatbelt runs (setting on)
function Seatbelt.active()
    return active
end

---Every fastened seatbelt cleared (our seatbelt stops or is turned off).
local function clearAll()
    for src in pairs(belts) do
        Seatbelt.set(src, false)
    end
end

---Reads again whether our seatbelt runs (start, settings).
function Seatbelt.apply()
    local on = DisDev.running == true and DisDev.S.Seatbelt.enabled
    ServerSettings.setRuntime('seatbeltActive', on)
    if on ~= active then
        active = on
        if not on then
            clearAll()
        end
    end
    if GlobalState[K.GLOBAL_BELT] ~= (on or nil) then -- never published again for the same value
        GlobalState[K.GLOBAL_BELT] = on or nil
    end
end

function Seatbelt.stop()
    clearAll()
    active = false
    GlobalState[K.GLOBAL_BELT] = nil
end

---@param source integer
function Seatbelt.onDropped(source)
    belts[source] = nil
end

---A bag written by a client (server without sv_stateBagStrictMode) is put back to the value of the server.
---@param bagName string
---@param value any
function Seatbelt.onBag(bagName, value)
    local src = GetPlayerFromStateBagName(bagName)
    if not src or src == 0 or value == belts[src] then
        return
    end
    Player(src).state:set(K.STATE_BELT, belts[src], true)
end

RegisterNetEvent(K.EVENT .. 'seatbelt', function(on)
    local src = playerSource(source)
    if not src or type(on) ~= 'boolean' or not Rate.hit(src, 'belt', K.BELT_RATE, K.BELT_RATE_MS) then
        return -- refused: nothing changes, nothing is sent back
    end
    if not on then
        if belts[src] then
            Seatbelt.set(src, false)
        end
        return
    end
    if active and Seatbelt.carOf(src) then
        Seatbelt.set(src, true)
    end
end)

-- exports for the other scripts (docs/API-COMPAT.md › Seatbelt), read from the server memory
exports('IsSeatbeltOn', function(playerId)
    return Seatbelt.isOn(playerId)
end)
