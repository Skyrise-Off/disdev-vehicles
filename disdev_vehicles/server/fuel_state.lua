-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Fuel level of the vehicles: Entity(veh).state.fuel (0-100), written by the server only, applied to the native by
-- every client (client/fuel_state.lua). What can raise it: a pump, a jerrican, the server export SetFuel, a server
-- script writing state.fuel (garages, ox_fuel style) and the client export SetFuel of another script (bounded, rate
-- limited, only on a vehicle the player controls, raises summed per player in the journal). A driver only reports
-- DROPS. Tank sizes (they make the prices): server data for the vanilla models (server/data/tanks.lua), the setting
-- Fuel.tanks for addon models, else 65 L until K.TANK_AGREE different characters reported the same size.
local FuelState = DisDev.module('FuelState')
local Rules = DisDev.module('FuelRules')
local TankData = DisDev.module('TankData')
local ServerSettings = DisDev.module('ServerSettings')
local Rate = DisDev.module('Rate')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local addonTanks = {} ---@type table<integer, number> model hash -> litres agreed by several characters
local reports = {} ---@type table<integer, table<string, number>> model hash -> identifier -> litres reported
local reportCount = 0
local disagreed = {} ---@type table<integer, boolean> model hash -> warning written once
local firstWrite = {} ---@type table<integer, integer> entity -> time of its first level (spawn of a garage)
local raises = {} ---@type table<integer, { sum: number, since: integer, warned: boolean }> source -> raises by SetFuel
local MAX_ADDON_MODELS = 2000
local MAX_REPORTS_PER_MODEL = 8
local SET_DISTANCE = 10.0
local FRESH_MS = 10000 -- a lower level is accepted from a non-driver only this long after the first level
local RAISE_WINDOW_MS = 10 * 60000
local RAISE_WARN = 100.0 -- points raised by one player's SetFuel calls in the window before a journal line

local vanilla = nil ---@type table<integer, number>?

---@return table<integer, number>
local function vanillaTanks()
    if not vanilla then
        vanilla = {}
        for name, litres in pairs(TankData.SIZES) do
            vanilla[joaat(name) & 0xFFFFFFFF] = litres + 0.0
        end
        for _, name in ipairs(TankData.STANDARD) do
            vanilla[joaat(name) & 0xFFFFFFFF] = K.TANK_DEFAULT
        end
    end
    return vanilla
end

---Tank size of a model (litres or kWh). Vanilla: server data. Addon: the setting Fuel.tanks, else the size agreed by
---K.TANK_AGREE different characters, else 65. Never what one client says.
---@param model integer
---@return number
function FuelState.tankOf(model)
    local hash = (math.tointeger(model) or 0) & 0xFFFFFFFF
    local known = vanillaTanks()[hash]
    if known then
        return known
    end
    local set = DisDev.module('Settings').tankOf(DisDev.S, hash)
    if set then
        return set
    end
    return addonTanks[hash] or K.TANK_DEFAULT
end

---A size reported for an addon model by the driver of a vehicle without level. Learnt once K.TANK_AGREE different
---characters gave the same size (within 1 L); a disagreement is written once in the console.
---@param source integer
---@param model integer
---@param reported any
function FuelState.learnTank(source, model, reported)
    local hash = (math.tointeger(model) or 0) & 0xFFFFFFFF
    local n = tonumber(reported)
    if not n or n ~= n or vanillaTanks()[hash] or addonTanks[hash] then
        return
    end
    if DisDev.module('Settings').tankOf(DisDev.S, hash) then
        return -- the server setting decides
    end
    local id = Fw.identifier(source)
    if not id then
        return
    end
    local list = reports[hash]
    if not list then
        if reportCount >= MAX_ADDON_MODELS then
            return
        end
        list = {}
        reports[hash] = list
        reportCount = reportCount + 1
    end
    local size = math.max(K.TANK_MIN, math.min(K.TANK_MAX, n)) + 0.0
    if list[id] == nil then
        local count = 0
        for _ in pairs(list) do
            count = count + 1
        end
        if count >= MAX_REPORTS_PER_MODEL then
            return
        end
    end
    list[id] = size
    local agree, other = 0, nil
    for _, litres in pairs(list) do
        if math.abs(litres - size) <= 1.0 then
            agree = agree + 1
        else
            other = litres
        end
    end
    if agree >= K.TANK_AGREE then
        addonTanks[hash] = size
        reports[hash] = nil
    elseif other and not disagreed[hash] then
        disagreed[hash] = true
        DisDev.warn(
            ('tank size of the addon model %d: clients disagree (%.1f / %.1f L), 65 L used; set it in Fuel.tanks'):format(
                hash,
                size,
                other
            )
        )
    end
end

---@param entity integer
---@return number
function FuelState.tank(entity)
    return FuelState.tankOf(GetEntityModel(entity))
end

---Level of a vehicle (0-100), nil when nobody gave it one yet.
---@param entity integer
---@return number?
function FuelState.get(entity)
    local value = Entity(entity).state[K.STATE_FUEL]
    if type(value) == 'number' and value == value then
        return Rules.clamp(value)
    end
    return nil
end

---Writes the level (replicated: every client applies it to the native).
---@param entity integer
---@param level number
function FuelState.set(entity, level)
    local value = math.floor(Rules.clamp(level) * 10 + 0.5) / 10
    if not firstWrite[entity] then
        firstWrite[entity] = GetGameTimer()
    end
    Entity(entity).state:set(K.STATE_FUEL, value, true)
end

---Level of a vehicle that has none yet: random between the two street bounds (decided by the server).
---@return number
function FuelState.streetLevel()
    local s = DisDev.S.Fuel
    return math.random(s.streetMin, s.streetMax) + 0.0
end

---The level, given now if the vehicle has none.
---@param entity integer
---@return number
function FuelState.ensure(entity)
    local level = FuelState.get(entity)
    if level then
        return level
    end
    level = FuelState.streetLevel()
    FuelState.set(entity, level)
    return level
end

---Common checks of a fuel request about a vehicle: an existing vehicle behind the netId, same instance.
---@param source integer
---@param netId any
---@return integer? entity
---@return integer? ped
local function vehicleOf(source, netId)
    local id = math.tointeger(netId)
    if not id or id < 1 or id > 65535 then
        return nil
    end
    local ped = GetPlayerPed(source)
    local entity = NetworkGetEntityFromNetworkId(id)
    if ped == 0 or entity == 0 or not DoesEntityExist(entity) or GetEntityType(entity) ~= 2 then
        return nil
    end
    if GetPlayerRoutingBucket(source) ~= GetEntityRoutingBucket(entity) then
        return nil
    end
    return entity, ped
end
FuelState.vehicleOf = vehicleOf

---@param n any
---@return number?
local function level(n)
    if type(n) ~= 'number' or n ~= n or n == math.huge or n == -math.huge then
        return nil
    end
    return Rules.clamp(n)
end

---First take-over of a vehicle without level, by its driver. A level kept by a garage (decor, vehicle properties:
---`garage` true) is kept, any other gets a random street level. The size of an addon tank is learnt here.
---@param source integer
---@param netId any
---@param nativeLevel any
---@param garage any
---@param tank any
---@return number? level the level in force
function FuelState.init(source, netId, nativeLevel, garage, tank)
    if not DisDev.fuelActive() or not Rate.hit(source, 'fuel:init', 4, 2000) then
        return nil
    end
    local entity, ped = vehicleOf(source, netId)
    if not entity or GetPedInVehicleSeat(entity, -1) ~= ped then
        return nil
    end
    local current = FuelState.get(entity)
    if current then
        return current -- given already (other client, garage server side): never twice
    end
    FuelState.learnTank(source, GetEntityModel(entity), tank)
    local given = level(nativeLevel)
    local value = (garage == true and given) or FuelState.streetLevel()
    FuelState.set(entity, value)
    return value
end

---Drive report of the driver: drops only (consumption, leak).
---@param source integer
---@param netId any
---@param value any
function FuelState.report(source, netId, value)
    if not DisDev.fuelActive() or not Rate.hit(source, 'fuel:report', 1, K.REPORT_MS) then
        return
    end
    local entity, ped = vehicleOf(source, netId)
    local v = level(value)
    if not entity or not v or GetPedInVehicleSeat(entity, -1) ~= ped then
        return
    end
    local current = FuelState.get(entity)
    if current and v < current then
        FuelState.set(entity, v)
    end
end

---Raises given by one player's SetFuel calls, summed over RAISE_WINDOW_MS: one journal line past RAISE_WARN points
---(small steps cannot hide under a per-call threshold).
---@param source integer
---@param from number
---@param to number
local function countRaise(source, from, to)
    local now = GetGameTimer()
    local r = raises[source]
    if not r or now - r.since > RAISE_WINDOW_MS then
        r = { sum = 0.0, since = now, warned = false }
        raises[source] = r
    end
    r.sum = r.sum + (to - from)
    if r.sum > RAISE_WARN and not r.warned then
        r.warned = true
        Fw.audit(source, 'fuel_set_jump', { from = from, to = to, raised = r.sum, resource = 'client export' })
    end
end

---Client export SetFuel of another script (garage, mechanic…), also relayed for ox_fuel. Only on a vehicle this
---player controls: he is its network owner, nobody else drives it, he is in it or near it. A LOWER level only from its
---driver, or right after its first level (garage spawn). Bounded; raises summed per player in the journal.
---@param source integer
---@param netId any
---@param value any
---@return boolean
function FuelState.clientSet(source, netId, value)
    local relay = ServerSettings.runtime('fuelOwner') == 'ox_fuel' -- ox_fuel reads state.fuel too
    if not (DisDev.fuelActive() or relay) or not Rate.hit(source, 'fuel:set', 1, K.SET_RATE_MS) then
        return false
    end
    local entity, ped = vehicleOf(source, netId)
    local v = level(value)
    if not entity or not ped or not v then
        return false
    end
    if NetworkGetEntityOwner(entity) ~= source then
        return false -- a vehicle this player does not simulate
    end
    local driver = GetPedInVehicleSeat(entity, -1)
    if driver ~= 0 and driver ~= ped then
        return false -- driven by somebody else
    end
    if GetVehiclePedIsIn(ped, false) ~= entity and #(GetEntityCoords(ped) - GetEntityCoords(entity)) > SET_DISTANCE then
        return false
    end
    local current = FuelState.get(entity)
    if current and v < current and driver ~= ped then
        local first = firstWrite[entity]
        if not first or GetGameTimer() - first > FRESH_MS then
            return false -- lowering the level of a parked vehicle
        end
    end
    if v > (current or 0.0) then
        countRaise(source, current or 0.0, v)
    end
    FuelState.set(entity, v)
    return true
end

---@param entity integer
function FuelState.forget(entity)
    firstWrite[entity] = nil
end

---@param source integer
function FuelState.dropped(source)
    raises[source] = nil
end

---Server export: GetFuel(vehicle) with an entity or a netId.
---@param vehicle any
---@return integer?
local function entityOf(vehicle)
    local n = math.tointeger(vehicle)
    if not n or n == 0 then
        return nil
    end
    if DoesEntityExist(n) and GetEntityType(n) == 2 then
        return n
    end
    local e = n > 0 and n <= 65535 and NetworkGetEntityFromNetworkId(n) or 0
    if e ~= 0 and DoesEntityExist(e) and GetEntityType(e) == 2 then
        return e
    end
    return nil
end
FuelState.entityOf = entityOf

function FuelState.register()
    lib.callback.register(K.EVENT .. 'fuel:init', FuelState.init)
    lib.callback.register(K.EVENT .. 'fuel:set', FuelState.clientSet)
    RegisterNetEvent(K.EVENT .. 'fuel:report', function(netId, value)
        FuelState.report(source, netId, value)
    end)
end

-- exports of the server (same names as the client ones, entity or netId): docs/API-COMPAT.md. Declared when this file
-- loads, before any wait, so a script that starts with us can already call them.
exports('GetFuel', function(vehicle)
    local entity = entityOf(vehicle)
    return entity and (FuelState.get(entity) or 0.0) or 0.0
end)
exports('SetFuel', function(vehicle, value)
    local entity, v = entityOf(vehicle), level(value)
    if not entity or not v then
        return false
    end
    FuelState.set(entity, v) -- a server script: trusted (garages, admin tools), also when another fuel script runs
    return true
end)
