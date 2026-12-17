-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Fuel on this client:
--   * every vehicle: the server level (state bag `fuel`, 0-100) is written to the native (SetVehicleFuelLevel), so
--     HUDs and scripts reading GetVehicleFuelLevel see it;
--   * consumption: the native one of the game (SetFuelConsumptionState + global multiplier from the setting « a full
--     tank lasts N minutes »), heavy vehicles burn more (fPetrolConsumptionRate, once per vehicle); electric vehicles
--     drain by distance driven (the game does not drain them);
--   * the driver only: one tick per second while he drives (leak, empty tank, report of the drops to the server).
-- Nothing runs on foot. Our fuel off (setting or another fuel script): the game consumption is given back as it was.
local FuelClient = DisDev.module('FuelClient')
local ClientSettings = DisDev.module('ClientSettings')
local Rules = DisDev.module('FuelRules')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local DECOR = '_FUEL_LEVEL' -- float decor of LegacyFuel, read once at the first take-over (garages that set it)
local REPORT_STEP = 1.0 -- level points dropped before a report
local REPORT_IDLE_MS = 10000
local MIN_MOVING_SPEED = 1.0

local consumptionOn = false
local baseRate = {} ---@type table<integer, number> model -> fPetrolConsumptionRate of the game (read once)
local tuned, tunedCount = {}, 0 ---@type table<integer, true>, integer vehicles already tuned (saves the natives)
local levels, levelCount = {}, 0 ---@type table<integer, number>, integer vehicle -> server level seen by this client
local MAX_LEVELS = 256
local driving = nil ---@type integer? vehicle driven now (tick running)

DecorRegister(DECOR, 1)

---@param vehicle integer
---@return boolean
local function usesFuel(vehicle)
    return ClientSettings.isElectric(GetEntityModel(vehicle)) or DoesVehicleUseFuel(vehicle)
end
FuelClient.usesFuel = usesFuel

---@param vehicle integer
---@return number litres (kWh for an electric vehicle)
function FuelClient.tank(vehicle)
    local litres = GetVehicleHandlingFloat(vehicle, 'CHandlingData', 'fPetrolTankVolume')
    if type(litres) ~= 'number' or litres <= 0 then
        return ClientSettings.isElectric(GetEntityModel(vehicle)) and K.BATTERY_DEFAULT or K.TANK_DEFAULT
    end
    return litres
end

---@param vehicle integer
---@param value number
local function remember(vehicle, value)
    if not levels[vehicle] then
        levelCount = levelCount + 1
        if levelCount > MAX_LEVELS then -- handles are integers (never collected): start again
            levels, levelCount = {}, 1
        end
    end
    levels[vehicle] = value
end

---Level of a vehicle, cheap enough for a HUD that asks every frame: the native for the driver (the freshest, set again
---by every server write), else the server level kept by the state bag handler, read from the state bag once.
---@param vehicle integer
---@return number
function FuelClient.level(vehicle)
    if vehicle == cache.vehicle and cache.seat == -1 then
        return Rules.clamp(GetVehicleFuelLevel(vehicle))
    end
    local known = levels[vehicle]
    if known then
        return known
    end
    local value = Entity(vehicle).state[K.STATE_FUEL]
    if type(value) == 'number' then
        value = Rules.clamp(value)
        remember(vehicle, value)
        return value
    end
    return Rules.clamp(GetVehicleFuelLevel(vehicle))
end

---Writes the native (and the decor of LegacyFuel when this client owns the vehicle).
---@param vehicle integer
---@param level number
local function applyNative(vehicle, level)
    SetVehicleFuelLevel(vehicle, level + 0.0)
    if NetworkGetEntityOwner(vehicle) == cache.playerId then
        DecorSetFloat(vehicle, DECOR, level + 0.0)
    end
end

---Global consumption of the game for our settings (on), or as the game had it (off).
local function applyConsumption()
    local c = DisDev.C
    if c.fuel then
        SetFuelConsumptionState(true)
        SetFuelConsumptionRateMultiplier(Rules.multiplier(c.tankMinutes))
        consumptionOn = true
    elseif consumptionOn then
        SetFuelConsumptionRateMultiplier(1.0)
        SetFuelConsumptionState(false)
        consumptionOn = false
    end
end
FuelClient.applyConsumption = applyConsumption

---Heavy vehicles burn more: rate of the game for the model x factor (written from the rate of the model, so writing it
---again never multiplies twice).
---@param vehicle integer
local function tune(vehicle)
    if tuned[vehicle] or not DisDev.C.heavyUseMore then
        return
    end
    local factor = K.HEAVY_FACTOR[GetVehicleClass(vehicle)]
    if factor then
        local model = GetEntityModel(vehicle)
        local rate = baseRate[model]
        if not rate then
            rate = GetVehicleHandlingFloat(vehicle, 'CHandlingData', 'fPetrolConsumptionRate')
            if type(rate) == 'number' and rate > 0 then
                baseRate[model] = rate -- read before our first write on this model
            end
        end
        if type(rate) == 'number' and rate > 0 then
            SetVehicleHandlingFloat(vehicle, 'CHandlingData', 'fPetrolConsumptionRate', rate * factor)
        end
    end
    tunedCount = tunedCount + 1
    if tunedCount > 256 then -- handles are integers (never collected): start again
        tuned, tunedCount = {}, 1
    end
    tuned[vehicle] = true
end
FuelClient.tune = tune

---Forgets which vehicles were tuned (tests, and the bounded table being emptied).
function FuelClient.forgetTuned()
    tuned, tunedCount = {}, 0
end

---Level a garage gave this vehicle (decor of LegacyFuel, client/editable.lua), nil when none.
---@param vehicle integer
---@return number?
local function garageLevel(vehicle)
    local called, value = DisDev.callHook('GarageFuel', vehicle)
    if called and type(value) == 'number' and value == value then
        return Rules.clamp(value)
    end
    if DecorExistOn(vehicle, DECOR) then
        return Rules.clamp(DecorGetFloat(vehicle, DECOR))
    end
    return nil
end

---First take-over of a vehicle without server level: the server keeps the garage level or draws a street one.
---@param vehicle integer
local function init(vehicle)
    local garage = garageLevel(vehicle)
    local level = lib.callback.await(
        K.EVENT .. 'fuel:init',
        false,
        NetworkGetNetworkIdFromEntity(vehicle),
        garage or GetVehicleFuelLevel(vehicle),
        garage ~= nil,
        FuelClient.tank(vehicle)
    )
    if type(level) == 'number' and DoesEntityExist(vehicle) then
        applyNative(vehicle, level)
    end
end

---One tick of the driver: electric drain, leak, empty tank, report of the drop.
---@param vehicle integer
---@param memo table { reported, at, empty }
---@param electric boolean
local function tick(vehicle, memo, electric)
    local c = DisDev.C
    local level = Rules.clamp(GetVehicleFuelLevel(vehicle))
    local running = GetIsVehicleEngineRunning(vehicle)
    local drop = 0.0
    if electric and running and GetEntitySpeed(vehicle) > MIN_MOVING_SPEED then
        drop = drop + 100.0 / (c.tankMinutes * 60.0) * (K.DRIVE_TICK_MS / 1000)
    end
    if c.leak and not electric and GetVehiclePetrolTankHealth(vehicle) < K.LEAK_HEALTH then
        drop = drop + K.LEAK_PER_S * (K.DRIVE_TICK_MS / 1000)
    end
    if drop > 0 then
        level = math.max(0.0, level - drop)
        SetVehicleFuelLevel(vehicle, level)
    end
    if level <= 0.0 then
        if running then
            SetVehicleEngineOn(vehicle, false, true, true)
        end
        if not memo.empty then
            memo.empty = true
            Fw.notify(locale('fuel_empty'), 'error')
        end
    else
        memo.empty = false
    end
    local now = GetGameTimer()
    if memo.reported - level >= REPORT_STEP or (level < memo.reported and now - memo.at >= REPORT_IDLE_MS) then
        memo.reported, memo.at = level, now
        TriggerServerEvent(K.EVENT .. 'fuel:report', NetworkGetNetworkIdFromEntity(vehicle), level)
    end
end

---The player became the driver of this vehicle: init if needed, then the tick while he drives it.
---@param vehicle integer
local function startDriving(vehicle)
    if driving == vehicle or not DisDev.C.fuel or not usesFuel(vehicle) then
        return
    end
    driving = vehicle
    CreateThread(function()
        if not NetworkGetEntityIsNetworked(vehicle) then
            driving = nil
            return
        end
        if Entity(vehicle).state[K.STATE_FUEL] == nil then
            init(vehicle)
        else
            applyNative(vehicle, FuelClient.level(vehicle))
        end
        tune(vehicle)
        local electric = ClientSettings.isElectric(GetEntityModel(vehicle))
        local memo = { reported = FuelClient.level(vehicle), at = GetGameTimer(), empty = false }
        while driving == vehicle and DisDev.C.fuel and cache.vehicle == vehicle and cache.seat == -1 do
            if not DoesEntityExist(vehicle) then
                break
            end
            tick(vehicle, memo, electric)
            Wait(K.DRIVE_TICK_MS)
        end
        if driving == vehicle then
            driving = nil
        end
    end)
end

---Seat or vehicle changed (ox_lib cache).
local function onSeat()
    local vehicle = cache.vehicle
    if vehicle and cache.seat == -1 then
        startDriving(vehicle)
    end
end

function FuelClient.start()
    applyConsumption()
    lib.onCache('seat', function()
        SetTimeout(0, onSeat) -- cache.vehicle and cache.seat are both updated after this call
    end)
    lib.onCache('vehicle', function()
        SetTimeout(0, onSeat)
    end)
    ClientSettings.onChange(function(c)
        if not c.fuel then
            levels, levelCount = {}, 0 -- no state applied meanwhile: read again when our fuel comes back
        end
        applyConsumption()
        onSeat()
    end)
    onSeat()
end

function FuelClient.stop()
    driving = nil
    if consumptionOn then
        SetFuelConsumptionRateMultiplier(1.0)
        SetFuelConsumptionState(false)
        consumptionOn = false
    end
end

-- server level -> native, on every client for every vehicle it knows (only while our fuel runs)
---@diagnostic disable-next-line: param-type-mismatch
AddStateBagChangeHandler(K.STATE_FUEL, nil, function(bagName, _, value)
    if not DisDev.C.fuel or type(value) ~= 'number' then
        return
    end
    local level = Rules.clamp(value)
    local entity = GetEntityFromStateBagName(bagName)
    if entity == 0 then
        -- the value often arrives before the entity when a vehicle comes in range: one late try
        SetTimeout(250, function()
            local late = GetEntityFromStateBagName(bagName)
            if late ~= 0 and DoesEntityExist(late) and GetEntityType(late) == 2 then
                remember(late, level)
                applyNative(late, level)
            end
        end)
        return
    end
    if DoesEntityExist(entity) and GetEntityType(entity) == 2 then
        remember(entity, level)
        applyNative(entity, level)
    end
end)
