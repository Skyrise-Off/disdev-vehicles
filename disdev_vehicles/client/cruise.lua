-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Cruise control of this player (server/drive_aids.lua decides). The key (setting Cruise.key, Caps Lock in the
-- factory) asks the server with the forward speed; the vehicle state K.STATE_CRUISE written by the server turns it on.
-- A REAL cruise control: the car holds the speed by itself, no pedal needed.
--   * gas: the accelerator is pressed for the driver (SetControlNormal on INPUT_VEH_ACCELERATE, docs/natives-gta/PAD),
--     more when the car is far below the speed (a hill), lightly near it; the game's own engine and gears do the rest,
--     so it feels like a driver on the pedal (SetVehicleForwardSpeed is never used: it jerks the car);
--   * never above: a speed cap (SetEntityMaxSpeed) holds the speed downhill. Set only once the car is back at (or below)
--     the speed + K.CRUISE_CAP_MARGIN_KMH, so it never brakes the car abruptly;
--   * the driver accelerates: he takes over (no cap, no automatic gas), and when he lets go the car rolls back down to
--     the speed set and holds it again;
--   * off at once (the cap removed, then the server told): brake, handbrake, crash, the car leaving the road (not on
--     its wheels or sliding sideways for K.CRUISE_GRIP_MS), engine off, leaving the seat, the key again;
--   * the hidden keys « faster » / « slower » (no default key, set by each player in the FiveM settings) move the
--     speed by Cruise.step km/h.
-- At rest: nothing. While it is on (driver only): one thread every frame (the gas must be pressed each frame).
local ClientCruise = DisDev.module('ClientCruise')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')
local ClientSettings = DisDev.module('ClientSettings')

local active = nil ---@type { vehicle: integer, kmh: integer }?
local gen = 0
local keybinds = {} ---@type table<string, table>

---@param kmh number
---@return integer shown
---@return string unit
local function shown(kmh)
    if ShouldUseMetricMeasurements() then
        return math.floor(kmh + 0.5), locale('unit_kmh')
    end
    return math.floor(kmh / 1.609344 + 0.5), locale('unit_mph')
end

---Feedback: DisDev HUD shows the cruise control itself, otherwise a short notification.
---@param key string
---@param ... any
local function tell(key, ...)
    if not ClientSettings.hudShows() then
        Fw.notify(locale(key, ...), 'inform')
    end
end

---@return integer? speed set (km/h) of this player's cruise control
function ClientCruise.speed()
    return active and active.kmh or nil
end

---Turns it off now (local), then tells the server.
---@param silent boolean? no feedback (left the seat, resource stop)
function ClientCruise.stop(silent)
    gen = gen + 1
    if not active then
        return
    end
    local vehicle = active.vehicle
    active = nil
    if DoesEntityExist(vehicle) then
        SetEntityMaxSpeed(vehicle, K.CRUISE_NO_CAP)
    end
    TriggerServerEvent(K.EVENT .. 'cruise', false)
    TriggerEvent(K.CRUISE_EVENT, false)
    if not silent then
        tell('cruise_off')
    end
end

---Is this vehicle driven by this player with a cruise control? (car, driver seat)
---@param vehicle any
---@return boolean
local function drivable(vehicle)
    return type(vehicle) == 'number'
        and vehicle ~= 0
        and cache.seat == -1
        and K.CRUISE_TYPES[GetVehicleType(vehicle)] == true
end

---The key: on (asks the server) / off (at once).
function ClientCruise.toggle()
    local vehicle = cache.vehicle
    if active then
        ClientCruise.stop()
        return
    end
    if vehicle and cache.seat == -1 and Entity(vehicle).state[K.STATE_CRUISE] then
        TriggerServerEvent(K.EVENT .. 'cruise', false) -- on without our control here (our restart): turned off
        return
    end
    if not DisDev.C.cruise or not drivable(vehicle) then
        return -- silent: on foot or as a passenger the key may belong to another script
    end
    local kmh = GetEntitySpeedVector(vehicle, true).y * K.KMH
    if kmh < DisDev.C.cruiseMin then
        tell('cruise_min', shown(DisDev.C.cruiseMin))
        return
    end
    TriggerServerEvent(K.EVENT .. 'cruise', math.min(math.floor(kmh + 0.5), K.CRUISE_MAX_KMH))
end

---Hidden keys: the speed set moves by Cruise.step (asked to the server, bounded by the minimum and the maximum).
---@param sign integer 1 faster, -1 slower
function ClientCruise.adjust(sign)
    if not active then
        return
    end
    local kmh = active.kmh + sign * DisDev.C.cruiseStep
    kmh = math.max(DisDev.C.cruiseMin, math.min(K.CRUISE_MAX_KMH, kmh))
    if kmh ~= active.kmh then
        TriggerServerEvent(K.EVENT .. 'cruise', kmh)
    end
end

---Pure rule (tests): what to do this frame.
---@param r { kmh: number, target: number, pedal: number, ours: number }
---@return number gas 0-1 pressed for the driver (0 = none)
---@return boolean cap the speed cap is on this frame
function ClientCruise.drive(r)
    if r.pedal > r.ours + K.CRUISE_PEDAL then -- more than the gas we pressed last frame: the driver's own foot
        return 0.0, false -- the driver takes over: no cap, no gas from us
    end
    if r.kmh > r.target + K.CRUISE_CAP_MARGIN_KMH then
        return 0.0, false -- rolling back down after he took over: never braked abruptly
    end
    local gas = K.CRUISE_GAS_MIN + (r.target - r.kmh) * K.CRUISE_GAS_PER_KMH
    return math.max(K.CRUISE_GAS_MIN, math.min(1.0, gas)), true
end

---Pure rule (tests): should the cruise control stop now?
---@param w { braking: boolean, sameSeat: boolean, exists: boolean, crashed: boolean, offRoadMs: number?, engine: boolean? }
---@return boolean
function ClientCruise.shouldStop(w)
    return w.braking
        or not w.sameSeat
        or not w.exists
        or w.crashed
        or (w.offRoadMs or 0) >= K.CRUISE_GRIP_MS
        or w.engine == false
end

---@param vehicle integer
local function watch(vehicle)
    gen = gen + 1
    local mine = gen
    CreateThread(function()
        local nextCheck = 0
        local offSince = nil ---@type integer?
        local capped = nil ---@type boolean?
        local ours = 0.0 -- gas we pressed at the previous frame
        local body = GetVehicleBodyHealth(vehicle)
        while gen == mine and active do
            local braking = IsControlPressed(0, K.CONTROL_VEH_BRAKE) or IsControlPressed(0, K.CONTROL_VEH_HANDBRAKE)
            local now = GetGameTimer()
            local w = { braking = braking, sameSeat = true, exists = true, crashed = false, offRoadMs = 0 }
            if not braking and now >= nextCheck then
                nextCheck = now + K.CRUISE_CHECK_MS
                w.exists = DoesEntityExist(vehicle)
                w.sameSeat = cache.vehicle == vehicle and cache.seat == -1
                if w.exists then
                    local nowBody = GetVehicleBodyHealth(vehicle)
                    w.crashed = nowBody < body or HasEntityCollidedWithAnything(vehicle)
                    body = nowBody
                    w.engine = GetIsVehicleEngineRunning(vehicle)
                    local side = math.abs(GetEntitySpeedVector(vehicle, true).x)
                    if not IsVehicleOnAllWheels(vehicle) or side > K.CRUISE_SLIDE_MS then
                        offSince = offSince or now
                    else
                        offSince = nil
                    end
                    w.offRoadMs = offSince and (now - offSince) or 0
                end
            end
            if ClientCruise.shouldStop(w) then
                ClientCruise.stop(not w.sameSeat or not w.exists)
                return
            end
            local target = active.kmh
            local gas, cap = ClientCruise.drive({
                kmh = GetEntitySpeedVector(vehicle, true).y * K.KMH,
                target = target,
                pedal = GetControlNormal(0, K.CONTROL_VEH_ACCELERATE),
                ours = ours,
            })
            ours = gas
            if cap ~= capped then
                capped = cap
                SetEntityMaxSpeed(vehicle, cap and target / K.KMH or K.CRUISE_NO_CAP)
            end
            if gas > 0 then
                SetControlNormal(0, K.CONTROL_VEH_ACCELERATE, gas)
            end
            Wait(0) -- frame: only while the cruise control is on (the gas is pressed each frame)
        end
    end)
end

---The vehicle state written by the server changed (any vehicle: only the one this player drives matters here).
---@param bagName string
---@param value any
function ClientCruise.onBag(bagName, value)
    local vehicle = GetEntityFromStateBagName(bagName)
    if vehicle == 0 or vehicle ~= cache.vehicle or cache.seat ~= -1 then
        return -- passengers and other vehicles: display only (HUD reads the state)
    end
    local kmh = type(value) == 'number' and math.tointeger(value) or nil
    if not kmh or kmh <= 0 then
        if active then
            ClientCruise.stop(true) -- turned off by the server (setting, driver gone)
        end
        return
    end
    if active and active.vehicle == vehicle then
        if active.kmh ~= kmh then
            active.kmh = kmh -- faster / slower: the watch reads it at the next frame
            TriggerEvent(K.CRUISE_EVENT, kmh)
            tell('cruise_on', shown(kmh))
        end
        return
    end
    active = { vehicle = vehicle, kmh = kmh }
    TriggerEvent(K.CRUISE_EVENT, kmh)
    tell('cruise_on', shown(kmh))
    watch(vehicle)
end

---The player got in or out of a vehicle, or changed seat: a cruise control of another vehicle or seat stops.
function ClientCruise.onVehicle()
    if active and (cache.vehicle ~= active.vehicle or cache.seat ~= -1) then
        ClientCruise.stop(true)
    end
end

function ClientCruise.start()
    if next(keybinds) then
        return -- a keybind of ox_lib cannot be registered twice
    end
    keybinds.toggle = lib.addKeybind({
        name = 'disdev_vehicles_cruise',
        description = locale('keymap_cruise'),
        defaultKey = DisDev.C.cruiseKey, -- setting Cruise.key (Caps Lock in the factory)
        onPressed = ClientCruise.toggle,
    })
    -- hidden keys: no default key, each player sets them in the FiveM settings if he wants them
    keybinds.faster = lib.addKeybind({
        name = 'disdev_vehicles_cruise_faster',
        description = locale('keymap_cruise_faster'),
        onPressed = function()
            ClientCruise.adjust(1)
        end,
    })
    keybinds.slower = lib.addKeybind({
        name = 'disdev_vehicles_cruise_slower',
        description = locale('keymap_cruise_slower'),
        onPressed = function()
            ClientCruise.adjust(-1)
        end,
    })
end

function ClientCruise.shutdown()
    ClientCruise.stop(true)
    for _, bind in pairs(keybinds) do
        bind:disable(true)
    end
end

-- client export (docs/API-COMPAT.md › Cruise control): speed set of the vehicle this player is in, nil when off
exports('GetCruiseSpeed', function()
    local vehicle = cache.vehicle
    local kmh = vehicle and Entity(vehicle).state[K.STATE_CRUISE]
    return type(kmh) == 'number' and math.tointeger(kmh) or nil
end)
