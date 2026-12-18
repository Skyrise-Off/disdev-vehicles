-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Cruise control and indicators (docs/API-COMPAT.md › Cruise control, Indicators). The keys of the driver ask, the
-- server checks and writes the vehicle state bags read by every client (lights) and by the HUDs:
--   net K.EVENT .. 'cruise'    (kmh | false) -> K.STATE_CRUISE     (km/h | nil)   driver of a car, setting on, 4/s
--   net K.EVENT .. 'indicator' (mode 0-3)    -> K.STATE_INDICATORS (1-3 | nil)    driver of a car or a bike, 6/s
-- Turning off is always allowed to the driver (and to the one who turned it on, after leaving the seat).
-- The truth is the memory of the server (`cruise`, `lights`, by vehicle entity): a bag written by a client (server
-- without sv_stateBagStrictMode) is put back at once, and the exports never read the bag.
-- When the driver leaves the seat: the cruise control and a turn indicator are turned off (read every
-- K.DRIVE_SWEEP_MS, only while one is on); hazard lights stay on (a car broken down), until a driver turns them off or
-- the vehicle is gone. GlobalState K.GLOBAL_CRUISE / K.GLOBAL_INDICATORS = true while ours run (settings on).
-- Local events K.CRUISE_EVENT (source, netId, kmh | false) and K.INDICATORS_EVENT (netId, mode) after each change.
local DriveAids = DisDev.module('DriveAids')
local Rate = DisDev.module('Rate')
local K = DisDev.module('K')

local cruise = {} ---@type table<integer, { kmh: integer, source: integer }> cruise controls on, by vehicle entity
local lights = {} ---@type table<integer, { mode: integer, source: integer }> indicators on, by vehicle entity
local sweeping = false

---@param src any
---@return integer?
local function playerSource(src)
    local n = tonumber(src)
    local s = n and math.tointeger(n)
    return (s and s > 0) and s or nil
end

---The vehicle this player drives (driver seat, alive) when its type is in `types`, nil otherwise.
---@param source integer
---@param types table<string, boolean>
---@return integer? vehicle
function DriveAids.drivenVehicle(source, types)
    local ped = GetPlayerPed(tostring(source))
    if ped == 0 or GetEntityHealth(ped) <= 0 then
        return nil
    end
    local vehicle = GetVehiclePedIsIn(ped, false)
    if vehicle == 0 or GetPedInVehicleSeat(vehicle, -1) ~= ped or not types[GetVehicleType(vehicle)] then
        return nil
    end
    return vehicle
end

---@param vehicle integer
---@return integer
local function netIdOf(vehicle)
    return DoesEntityExist(vehicle) and NetworkGetNetworkIdFromEntity(vehicle) or 0
end

---Writes a vehicle state bag when it differs (memory first, the bag mirrors it).
---@param vehicle integer
---@param key string
---@param value any
local function writeBag(vehicle, key, value)
    if not DoesEntityExist(vehicle) then
        return
    end
    local state = Entity(vehicle).state
    if state[key] ~= value then
        state:set(key, value, true)
    end
end

local sweep -- forward declaration (the sweep starts when a first state is written)

---Sets (kmh) or clears (nil) the cruise control of a vehicle.
---@param vehicle integer
---@param kmh integer?
---@param source integer player who asked (0 = the server)
function DriveAids.setCruise(vehicle, kmh, source)
    local before = cruise[vehicle]
    cruise[vehicle] = kmh and { kmh = kmh, source = source } or nil
    writeBag(vehicle, K.STATE_CRUISE, kmh)
    if (before and before.kmh) ~= kmh then
        TriggerEvent(K.CRUISE_EVENT, source, netIdOf(vehicle), kmh or false)
    end
    if kmh then
        sweep()
    end
end

---Sets (1-3) or clears (0) the indicators of a vehicle.
---@param vehicle integer
---@param mode integer
---@param source integer player who asked (0 = the server)
function DriveAids.setIndicators(vehicle, mode, source)
    local before = lights[vehicle]
    lights[vehicle] = mode ~= 0 and { mode = mode, source = source } or nil
    writeBag(vehicle, K.STATE_INDICATORS, mode ~= 0 and mode or nil)
    if (before and before.mode or 0) ~= mode then
        TriggerEvent(K.INDICATORS_EVENT, netIdOf(vehicle), mode)
    end
    if mode ~= 0 then
        sweep()
    end
end

---@param vehicle any entity handle or network id
---@return integer? entity
local function entityOf(vehicle)
    local n = math.tointeger(tonumber(vehicle))
    if not n or n <= 0 then
        return nil
    end
    if DoesEntityExist(n) and GetEntityType(n) == 2 then
        return n
    end
    local entity = NetworkGetEntityFromNetworkId(n)
    return (entity ~= 0 and DoesEntityExist(entity)) and entity or nil
end

---Speed of the cruise control of a vehicle (server memory), nil when off.
---@param vehicle any entity handle or network id
---@return integer?
function DriveAids.cruiseOf(vehicle)
    local entity = entityOf(vehicle)
    local entry = entity and cruise[entity]
    return entry and entry.kmh or nil
end

---Indicators of a vehicle (server memory): 0 off, 1 left, 2 right, 3 hazard.
---@param vehicle any entity handle or network id
---@return integer
function DriveAids.indicatorsOf(vehicle)
    local entity = entityOf(vehicle)
    local entry = entity and lights[entity]
    return entry and entry.mode or 0
end

---Turns off what a player still holds in a vehicle he no longer drives (his own request « off » after leaving).
---@param source integer
---@param map table
---@return integer? vehicle of that player in the map
local function heldBy(source, map)
    for vehicle, entry in pairs(map) do
        if entry.source == source then
            return vehicle
        end
    end
    return nil
end

RegisterNetEvent(K.EVENT .. 'cruise', function(kmh)
    local src = playerSource(source)
    if not src or not Rate.hit(src, 'cruise', K.CRUISE_RATE, K.CRUISE_RATE_MS) then
        return -- refused: nothing changes, nothing is sent back
    end
    if kmh == false then
        local vehicle = DriveAids.drivenVehicle(src, K.CRUISE_TYPES) or heldBy(src, cruise)
        if vehicle and cruise[vehicle] then
            DriveAids.setCruise(vehicle, nil, src)
        end
        return
    end
    if not DisDev.running or not DisDev.S.Cruise.enabled then
        return
    end
    if type(kmh) ~= 'number' or kmh ~= kmh or kmh < DisDev.S.Cruise.minSpeed or kmh > K.CRUISE_MAX_KMH then
        return
    end
    local vehicle = DriveAids.drivenVehicle(src, K.CRUISE_TYPES)
    if vehicle then
        DriveAids.setCruise(vehicle, math.floor(kmh + 0.5), src)
    end
end)

RegisterNetEvent(K.EVENT .. 'indicator', function(mode)
    local src = playerSource(source)
    if not src or not Rate.hit(src, 'indicator', K.INDICATOR_RATE, K.INDICATOR_RATE_MS) then
        return
    end
    mode = type(mode) == 'number' and math.tointeger(mode) or nil
    if not mode or mode < 0 or mode > 3 then
        return
    end
    if mode ~= 0 and (not DisDev.running or not DisDev.S.Indicators.enabled) then
        return
    end
    local vehicle = DriveAids.drivenVehicle(src, K.INDICATOR_TYPES)
    if not vehicle and mode == 0 then
        vehicle = heldBy(src, lights) -- the turn signal left on by this player after leaving the seat
    end
    if vehicle then
        DriveAids.setIndicators(vehicle, mode, src)
    end
end)

---Who drives this vehicle now (server source), nil when nobody.
---@param vehicle integer
---@return integer? ped
local function driverPed(vehicle)
    local ped = GetPedInVehicleSeat(vehicle, -1)
    return (ped ~= 0 and IsPedAPlayer(ped)) and ped or nil
end

---Driver gone: the cruise control and a turn signal are turned off (hazard lights stay). Runs only while something is
---on, every K.DRIVE_SWEEP_MS.
---@return boolean something left to watch
local function sweepOnce()
    local busy = false
    for vehicle in pairs(cruise) do
        if not DoesEntityExist(vehicle) then
            cruise[vehicle] = nil
        elseif not driverPed(vehicle) then
            DriveAids.setCruise(vehicle, nil, 0)
        else
            busy = true
        end
    end
    for vehicle, entry in pairs(lights) do
        if not DoesEntityExist(vehicle) then
            lights[vehicle] = nil
        elseif entry.mode ~= 3 then
            if driverPed(vehicle) then
                busy = true
            else
                DriveAids.setIndicators(vehicle, 0, 0)
            end
        end
    end
    return busy
end

sweep = function()
    if sweeping then
        return
    end
    sweeping = true
    CreateThread(function()
        repeat
            Wait(K.DRIVE_SWEEP_MS)
        until not DisDev.running or not sweepOnce()
        sweeping = false
    end)
end

---The vehicle is gone: its states are forgotten.
---@param vehicle integer
function DriveAids.onRemoved(vehicle)
    cruise[vehicle] = nil
    lights[vehicle] = nil
end

---A vehicle bag written by a client (server without sv_stateBagStrictMode) is put back to the value of the server.
---@param bagName string
---@param key string
---@param value any
function DriveAids.onBag(bagName, key, value)
    local vehicle = GetEntityFromStateBagName(bagName)
    if not vehicle or vehicle == 0 then
        return
    end
    local truth
    if key == K.STATE_CRUISE then
        truth = cruise[vehicle] and cruise[vehicle].kmh or nil
    else
        truth = lights[vehicle] and lights[vehicle].mode or nil
    end
    if value ~= truth then
        Entity(vehicle).state:set(key, truth, true)
    end
end

---Reads the settings again (start, change): a function turned off clears its states; GlobalState follows.
function DriveAids.apply()
    local cruiseOn = DisDev.running == true and DisDev.S.Cruise.enabled
    local lightsOn = DisDev.running == true and DisDev.S.Indicators.enabled
    if not cruiseOn then
        for vehicle in pairs(cruise) do
            DriveAids.setCruise(vehicle, nil, 0)
        end
    end
    if not lightsOn then
        for vehicle in pairs(lights) do
            DriveAids.setIndicators(vehicle, 0, 0)
        end
    end
    if GlobalState[K.GLOBAL_CRUISE] ~= (cruiseOn or nil) then -- never published again for the same value
        GlobalState[K.GLOBAL_CRUISE] = cruiseOn or nil
    end
    if GlobalState[K.GLOBAL_INDICATORS] ~= (lightsOn or nil) then
        GlobalState[K.GLOBAL_INDICATORS] = lightsOn or nil
    end
end

---This resource stops: every state cleared (the lights of the clients go off with their handlers).
function DriveAids.stop()
    for vehicle in pairs(cruise) do
        DriveAids.setCruise(vehicle, nil, 0)
    end
    for vehicle in pairs(lights) do
        DriveAids.setIndicators(vehicle, 0, 0)
    end
    GlobalState[K.GLOBAL_CRUISE] = nil
    GlobalState[K.GLOBAL_INDICATORS] = nil
end

-- exports for the other scripts (docs/API-COMPAT.md), read from the server memory
exports('GetCruiseSpeed', function(vehicle)
    return DriveAids.cruiseOf(vehicle)
end)
exports('GetIndicators', function(vehicle)
    return DriveAids.indicatorsOf(vehicle)
end)
