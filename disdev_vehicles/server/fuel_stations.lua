-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Stations and nozzles. The server knows the stations (settings), never the map objects: a pump sells only inside a
-- station, at the place the player stands. One nozzle per pump (memory by rounded coordinates), one per player.
-- Charging stations (kind 'charger'): one of the positions of the settings (objects placed by our clients), or, when
-- the server added models of chargers placed by a map, any point of a station. A charging cable charges only electric
-- vehicles, a pump nozzle only the others (server/fuel_sessions.lua).
-- Like a real pump (18/12): taking the nozzle inserts the card (Payment.authorize: an account that holds at least one
-- litre / kWh); « Faire le plein » plugs it into the vehicle (the session pays at the end what was poured). The
-- nozzle is shown to everybody with the player state K.STATE_NOZZLE { x, y, z, kind, veh? } (written here only; veh =
-- network id of the vehicle it is plugged into). A watch runs only while somebody holds or plugged a nozzle:
--   in the hand: too far from the pump, dead, in a vehicle or gone = the nozzle goes back;
--   plugged: the vehicle moved K.PLUG_TEAR_M or is gone = the hose is TORN OFF: the session ends (what was poured is
--   paid), the vehicle is damaged (settings Fuel.tearBody / tearEngine, applied by its network owner), the nozzle goes
--   back and the pump is out of service Fuel.tearOutMinutes. Starting or driving off is never blocked.
local Stations = DisDev.module('FuelStations')
local Sessions = DisDev.module('FuelSessions')
local Payment = DisDev.module('FuelPayment')
local Rate = DisDev.module('Rate')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local nozzles = {} ---@type table<integer, table> source -> { key, pump, kind, account?, entity?, netId?, at? }
local pumps = {} ---@type table<string, integer> pump key -> source
local outOfService = {} ---@type table<string, integer> pump key -> game timer until which it is out of service
local watching = false
local WATCH_MS = K.PLUG_WATCH_MS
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

---Is there a charging station at this point? One of our positions (within K.CHARGER_REACH), or a point of a station
---when the server uses chargers placed by a map (models of the settings or K.CHARGER_MODELS).
---@param at vector3
---@return boolean
function Stations.chargerAt(at)
    local list = DisDev.S.Stations.chargers
    for i = 1, #list do
        local c = list[i]
        if #(at - vector3(c.x, c.y, c.z)) <= K.CHARGER_REACH then
            return true
        end
    end
    local mapChargers = #DisDev.S.Stations.extraChargers > 0 or #K.CHARGER_MODELS > 0
    return mapChargers and Stations.at(at) ~= nil
end

---A pump (or a charging station) the player can use now: in a station (or at a known charger), within reach. nil +
---locale key otherwise.
---@param source integer
---@param pumpCoords any
---@param kind? string 'pump' (default) | 'charger'
---@return vector3? pump
---@return string? err
function Stations.reachable(source, pumpCoords, kind)
    local pump = point(pumpCoords)
    local ped = GetPlayerPed(source)
    if not pump or ped == 0 then
        return nil, 'err_generic'
    end
    if #(GetEntityCoords(ped) - pump) > K.PUMP_REACH + REACH_TOLERANCE then
        return nil, 'err_too_far_pump'
    end
    if kind == 'charger' then
        if not Stations.chargerAt(pump) then
            return nil, 'charge_no_charger'
        end
    elseif not Stations.at(pump) then
        return nil, 'fuel_no_station'
    end
    return pump
end

---@param source integer
---@return table? nozzle { key, pump, kind, account?, entity? }
function Stations.nozzle(source)
    return nozzles[source]
end

---The player whose nozzle is plugged into this vehicle, nil when none.
---@param entity integer
---@return integer? source
function Stations.pluggedInto(entity)
    for source, n in pairs(nozzles) do
        if n.entity == entity then
            return source
        end
    end
    return nil
end

---Writes the player state that draws the nozzle for everybody.
---@param source integer
---@param n table?
local function publish(source, n)
    local value = n and { x = n.pump.x, y = n.pump.y, z = n.pump.z, kind = n.kind, veh = n.netId } or nil
    Player(source).state:set(K.STATE_NOZZLE, value, true)
end

---@param source integer
---@param reason string? locale key told to the player (nozzle back by itself)
function Stations.hang(source, reason)
    local n = nozzles[source]
    if not n then
        return
    end
    if n.entity then
        Sessions.close(source, true) -- plugged: what was poured is paid by the card first
    end
    nozzles[source] = nil
    if pumps[n.key] == source then
        pumps[n.key] = nil
    end
    if GetPlayerPed(source) ~= 0 then
        publish(source, nil)
        TriggerClientEvent(K.EVENT .. 'pump:back', source, reason)
    end
end

---The nozzle goes into this vehicle (a pump session just started: server/fuel_sessions.lua).
---@param source integer
---@param entity integer
---@param netId integer
function Stations.plug(source, entity, netId)
    local n = nozzles[source]
    if not n then
        return
    end
    n.entity, n.netId, n.at = entity, netId, GetEntityCoords(entity)
    publish(source, n)
end

---« Débrancher »: the nozzle back in the hand; a running session ends (what was poured is paid).
---@param source integer
---@return boolean ok
---@return any result of the session ended (nil when it had already ended) | locale key
function Stations.unplug(source)
    if not Rate.hit(source, 'pump:unplug', 1, K.FUEL_RATE_MS) then
        return false, 'err_wait'
    end
    local n = nozzles[source]
    if not n or not n.entity then
        return false, 'err_generic'
    end
    local ped = GetPlayerPed(source)
    if ped == 0 or #(GetEntityCoords(ped) - GetEntityCoords(n.entity)) > K.PLUG_REACH then
        return false, 'err_too_far'
    end
    local result = Sessions.close(source, true, nil, true)
    n.entity, n.netId, n.at = nil, nil, nil
    publish(source, n)
    return true, result
end

---The vehicle left with the nozzle plugged in: the hose is torn off.
---@param source integer
function Stations.tear(source)
    local n = nozzles[source]
    if not n or not n.entity then
        return
    end
    local entity, netId = n.entity, n.netId
    Sessions.close(source, true) -- what was poured until now is paid
    local fuel = DisDev.S.Fuel
    if DoesEntityExist(entity) then
        -- the players near the pump hear it; the network owner of the vehicle applies the damage of the settings
        local targets = {}
        for _, p in ipairs(lib.getNearbyPlayers(n.pump, K.TORN_SOUND.range + 20.0)) do
            targets[p.id] = true
        end
        local owner = NetworkGetEntityOwner(entity)
        if math.type(owner) == 'integer' and owner > 0 then
            targets[owner] = true
        end
        for target in pairs(targets) do
            TriggerClientEvent(K.EVENT .. 'fuel:torn', target, netId, fuel.tearBody, fuel.tearEngine, n.pump)
        end
    end
    if fuel.tearOutMinutes > 0 then
        outOfService[n.key] = GetGameTimer() + fuel.tearOutMinutes * 60000
    end
    Fw.audit(source, 'fuel_hose_torn', { netId = netId, kind = n.kind })
    Stations.hang(source, n.kind == 'charger' and 'charge_torn' or 'fuel_torn')
end

---Is the pump out of service (hose torn off a moment ago)?
---@param key string
---@return boolean
local function broken(key)
    local untilAt = outOfService[key]
    if untilAt and GetGameTimer() < untilAt then
        return true
    end
    outOfService[key] = nil
    return false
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
                elseif n.entity then
                    local e = n.entity
                    if not DoesEntityExist(e) or #(GetEntityCoords(e) - n.at) > K.PLUG_TEAR_M then
                        Stations.tear(source)
                    end
                elseif GetEntityHealth(ped) <= 0 or GetVehiclePedIsIn(ped, false) ~= 0 then
                    Stations.hang(source, 'fuel_nozzle_back')
                elseif #(GetEntityCoords(ped) - n.pump) > K.HOSE_LENGTH + 2.0 then
                    Stations.hang(source, 'fuel_hose_end')
                end
            end
        end
        watching = false
    end)
end

---« Prendre le pistolet » (pump) / « Prendre le câble » (charging station): the card is inserted first.
---@param source integer
---@param pumpCoords any
---@param kind any 'pump' | 'charger' (anything else = 'pump')
---@return boolean ok
---@return string? err
---@return any arg
function Stations.take(source, pumpCoords, kind)
    kind = kind == 'charger' and 'charger' or 'pump'
    if not DisDev.fuelActive() then
        return false, 'err_disabled'
    end
    if not Rate.hit(source, 'pump:take', 1, K.FUEL_RATE_MS) then
        return false, 'err_wait'
    end
    local pump, err = Stations.reachable(source, pumpCoords, kind)
    if not pump then
        return false, err
    end
    local ped = GetPlayerPed(source)
    if GetVehiclePedIsIn(ped, false) ~= 0 or GetEntityHealth(ped) <= 0 then
        return false, 'err_state'
    end
    local key = keyOf(pump)
    if broken(key) then
        return false, kind == 'charger' and 'charge_out_of_service' or 'fuel_out_of_service'
    end
    local holder = pumps[key]
    if holder and holder ~= source and nozzles[holder] then
        return false, 'fuel_pump_busy'
    end
    if nozzles[source] and nozzles[source].entity then
        return false, 'fuel_unplug_first' -- his other nozzle is still in a vehicle
    end
    local price = DisDev.S.Price
    local unit = kind == 'charger' and price.kwh or price.litre
    local account, payErr, arg = Payment.authorize(source, unit)
    if not account and not Payment.freeJob(source) then
        return false, payErr, arg -- no card that can pay (a free job on duty fills his service vehicle anyway)
    end
    Stations.hang(source) -- one nozzle per player
    nozzles[source] = { key = key, pump = pump, kind = kind, account = account }
    pumps[key] = source
    publish(source, nozzles[source])
    startWatch()
    return true
end

---« Raccrocher le pistolet » (in the hand only: a plugged nozzle is unplugged first).
---@param source integer
---@return boolean
function Stations.hangUp(source)
    if not Rate.hit(source, 'pump:hang', 2, K.FUEL_RATE_MS) then
        return false
    end
    local n = nozzles[source]
    if not n or n.entity then
        return false
    end
    publish(source, nil)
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
    lib.callback.register(K.EVENT .. 'pump:unplug', Stations.unplug)
end

AddEventHandler('playerDropped', function()
    local src = source
    local n = nozzles[src]
    if n then
        nozzles[src] = nil
        if pumps[n.key] == src then
            pumps[n.key] = nil
        end
        TriggerClientEvent(K.EVENT .. 'pump:gone', -1, src) -- the others remove his nozzle and hose
    end
end)

-- a character loaded on a client that holds a nozzle (character switch): the nozzle goes back (his session, if any, is
-- paid by the character who inserted the card: server/fuel_sessions.lua)
Fw.onPlayerLoaded(function(src)
    if nozzles[src] then
        Stations.hang(src)
    end
end)
