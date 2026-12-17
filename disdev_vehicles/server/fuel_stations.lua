-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Stations and nozzles. The server knows the stations (settings), never the map objects: a pump sells only inside a
-- station, at the place the player stands. One nozzle per pump (memory by rounded coordinates), one per player.
-- The nozzle is shown to everybody with the player state K.STATE_NOZZLE (written here only). A watch runs only while
-- somebody holds a nozzle: too far from the pump, dead or gone = the nozzle goes back.
local Stations = DisDev.module('FuelStations')
local Rate = DisDev.module('Rate')
local K = DisDev.module('K')

local nozzles = {} ---@type table<integer, { key: string, pump: vector3 }> source -> nozzle
local pumps = {} ---@type table<string, integer> pump key -> source
local watching = false
local WATCH_MS = 1000
local REACH_TOLERANCE = 1.0 -- a pump prop is about 1 m wide: the player stands at its side

---@param v any
---@return vector3?
local function point(v)
    local t = type(v)
    if t ~= 'vector3' and t ~= 'table' then
        return nil
    end
    local x, y, z = v.x, v.y, v.z
    for _, n in ipairs({ x, y, z }) do
        if type(n) ~= 'number' or n ~= n or math.abs(n) > 20000 then
            return nil
        end
    end
    return vector3(x, y, z)
end
Stations.point = point

---Index of the station around this point, nil when none.
---@param coords vector3
---@return integer?
function Stations.at(coords)
    local list = DisDev.S.Stations.list
    for i = 1, #list do
        local s = list[i]
        if #(coords - vector3(s.x, s.y, s.z)) <= s.radius then
            return i
        end
    end
    return nil
end

---@param pump vector3
---@return string
local function keyOf(pump)
    return ('%d:%d:%d'):format(math.floor(pump.x * 2 + 0.5), math.floor(pump.y * 2 + 0.5), math.floor(pump.z * 2 + 0.5))
end

---A pump the player can use now: in a station, within reach. nil + locale key otherwise.
---@param source integer
---@param pumpCoords any
---@return vector3? pump
---@return string? err
function Stations.reachable(source, pumpCoords)
    local pump = point(pumpCoords)
    local ped = GetPlayerPed(source)
    if not pump or ped == 0 then
        return nil, 'err_generic'
    end
    if #(GetEntityCoords(ped) - pump) > K.PUMP_REACH + REACH_TOLERANCE then
        return nil, 'err_too_far_pump'
    end
    if not Stations.at(pump) then
        return nil, 'fuel_no_station'
    end
    return pump
end

---@param source integer
---@return table? nozzle { key, pump }
function Stations.nozzle(source)
    return nozzles[source]
end

---@param source integer
---@param reason string? locale key told to the player (nozzle back by itself)
function Stations.hang(source, reason)
    local n = nozzles[source]
    if not n then
        return
    end
    nozzles[source] = nil
    if pumps[n.key] == source then
        pumps[n.key] = nil
    end
    if GetPlayerPed(source) ~= 0 then
        Player(source).state:set(K.STATE_NOZZLE, nil, true)
        TriggerClientEvent(K.EVENT .. 'pump:back', source, reason)
    end
end

local function startWatch()
    if watching then
        return
    end
    watching = true
    CreateThread(function()
        while next(nozzles) do
            Wait(WATCH_MS)
            for source, n in pairs(nozzles) do
                local ped = GetPlayerPed(source)
                if ped == 0 then
                    Stations.hang(source)
                elseif GetEntityHealth(ped) <= 0 or GetVehiclePedIsIn(ped, false) ~= 0 then
                    Stations.hang(source, 'fuel_nozzle_back')
                elseif #(GetEntityCoords(ped) - n.pump) > K.HOSE_LENGTH + 2.0 then
                    Stations.hang(source, 'fuel_nozzle_back')
                end
            end
        end
        watching = false
    end)
end

---« Prendre le pistolet ».
---@param source integer
---@param pumpCoords any
---@return boolean ok
---@return string? err
function Stations.take(source, pumpCoords)
    if not DisDev.fuelActive() then
        return false, 'err_disabled'
    end
    if not Rate.hit(source, 'pump:take', 1, K.FUEL_RATE_MS) then
        return false, 'err_wait'
    end
    local pump, err = Stations.reachable(source, pumpCoords)
    if not pump then
        return false, err
    end
    local ped = GetPlayerPed(source)
    if GetVehiclePedIsIn(ped, false) ~= 0 or GetEntityHealth(ped) <= 0 then
        return false, 'err_state'
    end
    local key = keyOf(pump)
    local holder = pumps[key]
    if holder and holder ~= source and nozzles[holder] then
        return false, 'fuel_pump_busy'
    end
    Stations.hang(source) -- one nozzle per player
    nozzles[source] = { key = key, pump = pump }
    pumps[key] = source
    Player(source).state:set(K.STATE_NOZZLE, { x = pump.x, y = pump.y, z = pump.z }, true)
    startWatch()
    return true
end

---« Raccrocher le pistolet ».
---@param source integer
---@return boolean
function Stations.hangUp(source)
    if not Rate.hit(source, 'pump:hang', 2, K.FUEL_RATE_MS) then
        return false
    end
    if not nozzles[source] then
        return false
    end
    Player(source).state:set(K.STATE_NOZZLE, nil, true)
    local n = nozzles[source]
    nozzles[source] = nil
    if pumps[n.key] == source then
        pumps[n.key] = nil
    end
    return true
end

---Every nozzle back (fuel turned off, resource stop).
function Stations.hangAll()
    for source in pairs(nozzles) do
        Stations.hang(source)
    end
    nozzles, pumps = {}, {}
end

function Stations.register()
    lib.callback.register(K.EVENT .. 'pump:take', Stations.take)
    lib.callback.register(K.EVENT .. 'pump:hang', Stations.hangUp)
end

AddEventHandler('playerDropped', function()
    local src = source
    local n = nozzles[src]
    if n then
        nozzles[src] = nil
        if pumps[n.key] == src then
            pumps[n.key] = nil
        end
    end
end)
