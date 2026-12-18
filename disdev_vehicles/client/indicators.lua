-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Indicators seen by everyone (server/drive_aids.lua decides). The keys of the driver (settings Indicators.keyLeft /
-- keyRight / keyHazard, arrows in the factory) ask the server; the vehicle state K.STATE_INDICATORS (1 left, 2 right,
-- 3 hazard, nil off) written by the server is applied by EVERY client with SetVehicleIndicatorLights (turnSignal 1 =
-- left, 0 = right; GetVehicleIndicatorLights reads 1 left, 2 right: both checked in game 18/12): when it changes, when
-- the vehicle streams in and when this player gets in.
-- At rest (on foot, passenger): nothing. Driver of a vehicle with indicators: one light watch, every
-- K.INDICATOR_IDLE_MS (K.INDICATOR_TURN_MS while a turn indicator is on): the lights are put back when another script
-- changed them (keys of a hidden HUD, lock flash), and a turn indicator stops by itself once the turn is taken.
local ClientIndicators = DisDev.module('ClientIndicators')
local Takeover = DisDev.module('Takeover')
local K = DisDev.module('K')

local binds = {} ---@type table<string, table> keybinds of ox_lib (registered once)
local gen = 0 -- the watch in force (a newer one replaces it)
local turn = nil ---@type { start: number, turned: boolean }?
local lit = {} ---@type table<integer, true> vehicles whose lights this client turned on (turned off at our stop)

---Applies a mode to a vehicle (any client).
---@param vehicle integer
---@param mode integer 0-3
function ClientIndicators.apply(vehicle, mode)
    if not DoesEntityExist(vehicle) then
        lit[vehicle] = nil
        return
    end
    SetVehicleIndicatorLights(vehicle, 1, mode == 1 or mode == 3) -- turnSignal 1 = left
    SetVehicleIndicatorLights(vehicle, 0, mode == 2 or mode == 3) -- turnSignal 0 = right
    lit[vehicle] = mode ~= 0 or nil
end

---Mode of a vehicle from its state bag (0-3).
---@param vehicle integer
---@return integer
function ClientIndicators.modeOf(vehicle)
    return Takeover.indicatorMode(Entity(vehicle).state[K.STATE_INDICATORS])
end

---@param vehicle any
---@return boolean
local function hasIndicators(vehicle)
    return type(vehicle) == 'number' and vehicle ~= 0 and K.INDICATOR_TYPES[GetVehicleType(vehicle)] == true
end

---A key: 1 left, 2 right, 3 hazard; the same key again turns it off. Silent on foot and as a passenger.
---@param pressed integer
function ClientIndicators.press(pressed)
    local vehicle = cache.vehicle
    if not DisDev.C.indicators or cache.seat ~= -1 or not hasIndicators(vehicle) then
        return
    end
    if IsNuiFocused() then
        return -- a menu is open (arrows of the menus)
    end
    local nextMode = Takeover.nextIndicator(ClientIndicators.modeOf(vehicle), pressed)
    turn = (nextMode == 1 or nextMode == 2) and { start = GetEntityHeading(vehicle), turned = false } or nil
    TriggerServerEvent(K.EVENT .. 'indicator', nextMode)
end

---One sample of the driver watch: lights put back, automatic stop after the turn.
---@param vehicle integer
---@return integer mode now
function ClientIndicators.sample(vehicle)
    local mode = ClientIndicators.modeOf(vehicle)
    local fix = Takeover.indicatorFix(mode, GetVehicleIndicatorLights(vehicle))
    if fix then
        ClientIndicators.apply(vehicle, fix)
    end
    if mode ~= 1 and mode ~= 2 then
        turn = nil
        return mode
    end
    if not turn or not DisDev.C.indicatorAutoCancel then
        return mode
    end
    if not turn.turned and Takeover.turned(turn.start, GetEntityHeading(vehicle)) then
        turn.turned = true
    end
    if turn.turned and math.abs(GetVehicleSteeringAngle(vehicle)) < K.INDICATOR_STRAIGHT_DEG then
        turn = nil
        TriggerServerEvent(K.EVENT .. 'indicator', 0)
    end
    return mode
end

---(Re)starts the driver watch; ends at once when there is nothing to watch.
function ClientIndicators.watch()
    gen = gen + 1
    local mine = gen
    local vehicle = cache.vehicle
    if not DisDev.C.indicators or cache.seat ~= -1 or not hasIndicators(vehicle) then
        turn = nil
        return
    end
    CreateThread(function()
        while gen == mine and cache.vehicle == vehicle and cache.seat == -1 and DoesEntityExist(vehicle) do
            local mode = ClientIndicators.sample(vehicle)
            Wait((mode == 1 or mode == 2) and K.INDICATOR_TURN_MS or K.INDICATOR_IDLE_MS)
        end
    end)
end

---The player got in or out of a vehicle, or changed seat (cache.vehicle / cache.seat already set).
function ClientIndicators.onVehicle()
    local vehicle = cache.vehicle
    if vehicle and hasIndicators(vehicle) then
        ClientIndicators.apply(vehicle, ClientIndicators.modeOf(vehicle)) -- the game may have dropped them
    end
    ClientIndicators.watch()
end

---The state written by the server changed (every vehicle). A vehicle whose state arrives before its entity (stream
---in) is waited for K.INDICATOR_STREAM_MS at most, in its own thread.
---@param bagName string
---@param value any
function ClientIndicators.onBag(bagName, value)
    local mode = Takeover.indicatorMode(value)
    local vehicle = GetEntityFromStateBagName(bagName)
    if vehicle ~= 0 then
        ClientIndicators.apply(vehicle, mode)
        if vehicle == cache.vehicle then
            TriggerEvent(K.INDICATORS_EVENT, vehicle, mode)
        end
        return
    end
    if mode == 0 then
        return
    end
    CreateThread(function()
        local untilAt = GetGameTimer() + K.INDICATOR_STREAM_MS
        repeat
            Wait(100)
            vehicle = GetEntityFromStateBagName(bagName)
        until vehicle ~= 0 or GetGameTimer() > untilAt
        if vehicle ~= 0 then
            ClientIndicators.apply(vehicle, ClientIndicators.modeOf(vehicle)) -- the value of now
        end
    end)
end

function ClientIndicators.start()
    if next(binds) then
        return -- a keybind of ox_lib cannot be registered twice
    end
    local c = DisDev.C
    for _, b in ipairs({
        {
            name = 'disdev_vehicles_indicator_left',
            key = c.indicatorKeyLeft,
            label = 'keymap_indicator_left',
            mode = 1,
        },
        {
            name = 'disdev_vehicles_indicator_right',
            key = c.indicatorKeyRight,
            label = 'keymap_indicator_right',
            mode = 2,
        },
        { name = 'disdev_vehicles_hazard', key = c.indicatorKeyHazard, label = 'keymap_hazard', mode = 3 },
    }) do
        local mode = b.mode
        binds[b.name] = lib.addKeybind({
            name = b.name,
            description = locale(b.label),
            defaultKey = b.key,
            onPressed = function()
                ClientIndicators.press(mode)
            end,
        })
    end
    ClientIndicators.onVehicle()
end

function ClientIndicators.stop()
    gen = gen + 1 -- the watch ends
    turn = nil
    for _, bind in pairs(binds) do
        bind:disable(true)
    end
    for vehicle in pairs(lit) do
        if DoesEntityExist(vehicle) then
            SetVehicleIndicatorLights(vehicle, 0, false)
            SetVehicleIndicatorLights(vehicle, 1, false)
        end
    end
    lit = {}
end

-- client export (docs/API-COMPAT.md › Indicators): 0 off, 1 left, 2 right, 3 hazard (vehicle: this player's one)
exports('GetIndicators', function(vehicle)
    vehicle = type(vehicle) == 'number' and math.tointeger(vehicle) or cache.vehicle
    return vehicle and vehicle ~= 0 and DoesEntityExist(vehicle) and ClientIndicators.modeOf(vehicle) or 0
end)
