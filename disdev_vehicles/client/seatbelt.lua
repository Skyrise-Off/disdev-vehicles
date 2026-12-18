-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Seatbelt of this player (server/seatbelt.lua decides). The key (setting Seatbelt.key, B in the factory, each player
-- changes it in the FiveM settings) asks the server; the state K.STATE_BELT written by the server is the only truth.
-- Cars only (GetVehicleType 'automobile'), every seat. Unbuckled when leaving the vehicle.
-- At rest (on foot, buckled without « block the exit »): no thread. In a car: one light watch, sampled every
-- K.BELT_IDLE_MS, every K.BELT_SAMPLE_MS above the ejection speed, every frame only while buckled with « block the
-- exit » on (the exit control is disabled).
-- Ejection (unbuckled, setting Seatbelt.eject): forward speed above ejectSpeed, then a drop of ejectDrop % in one sample
-- with a crash (body damage or a collision): the player goes through the windscreen and loses ejectDamage health.
-- Natural like the game (docs/fivem/ejection-ceinture-comportement.md, facts only): the ped flag 32
-- WillFlyThroughWindscreen is true while unbuckled in a car (the game itself breaks out through the windscreen), false
-- buckled, on foot and at our stop; on our ejection the ped keeps its place (z - 0.47 m) and takes the WORLD velocity
-- of the car read just before the crash, as is, then 1 s of ragdoll.
-- Comfort effect on the own ped of the player, never a security rule.
local ClientSeatbelt = DisDev.module('ClientSeatbelt')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')
local ClientSettings = DisDev.module('ClientSettings')

local beltOn = LocalPlayer.state[K.STATE_BELT] == true -- kept by the state bag handler
local gen = 0 -- the watch in force (a newer one replaces it)
local keybind = nil
local lastExitWarn = 0

---@param vehicle any
---@return boolean
local function hasBelt(vehicle)
    return type(vehicle) == 'number' and vehicle ~= 0 and K.BELT_TYPES[GetVehicleType(vehicle)] == true
end
ClientSeatbelt.hasBelt = hasBelt

---@return boolean
function ClientSeatbelt.isOn()
    return beltOn
end

---Feedback of the key: the sound of a real seatbelt for this player only (buckle click, or release and webbing rolling
---back; NUI Web Audio, volume set in /disdev), and the text only when no DisDev HUD shows the seatbelt icon.
---@param on boolean
local function sound(on)
    local volume = DisDev.C.beltVolume or 0
    if volume > 0 then
        SendNUIMessage({ action = 'beltSound', data = { on = on, volume = volume / 100 } })
    end
end
ClientSeatbelt.sound = sound

---@param key string
local function tell(key)
    if not ClientSettings.hudShows() then
        Fw.notify(locale(key), 'inform')
    end
end

---The key: fasten / unfasten (the server checks again). Silent on foot (the key may belong to another script there)
---and while our seatbelt is off or another seatbelt script has the key.
function ClientSeatbelt.toggle()
    if not DisDev.C.belt then
        return
    end
    local vehicle = cache.vehicle
    if not vehicle then
        return
    end
    if not hasBelt(vehicle) then
        Fw.notify(locale('belt_none'), 'inform')
        return
    end
    TriggerServerEvent(K.EVENT .. 'seatbelt', not beltOn)
end

---Pure rule of the ejection (tests): forward km/h of the previous and of this sample, crash seen in between.
---@param before number km/h forward, previous sample
---@param now number km/h forward, this sample
---@param crashed boolean body damage or collision since the previous sample
---@param c table DisDev.C
---@return boolean
function ClientSeatbelt.shouldEject(before, now, crashed, c)
    if not c.belt or not c.beltEject or beltOn or not crashed then
        return false
    end
    return before >= c.beltEjectSpeed and now <= before * (1 - c.beltEjectDrop / 100)
end

---Ped flag 32 (WillFlyThroughWindscreen): the game throws an unbuckled player through the windscreen by itself.
---@param ped integer
---@param on boolean
function ClientSeatbelt.setWindscreenFlag(ped, on)
    if ped and ped ~= 0 then
        SetPedConfigFlag(ped, K.PED_FLAG_WINDSCREEN, on)
    end
end

---Flag 32 as the belt and the vehicle say: true only unbuckled in a car with the ejection on.
function ClientSeatbelt.refreshFlag()
    local c = DisDev.C
    ClientSeatbelt.setWindscreenFlag(cache.ped, c.belt and c.beltEject and not beltOn and hasBelt(cache.vehicle))
end

---Through the windscreen, like the game: same place (a little lower), the world velocity the car had before the crash.
---@param ped integer
---@param velocity vector3 world velocity of the car at the previous sample
local function eject(ped, velocity)
    local coords = GetEntityCoords(ped)
    SetEntityCoords(ped, coords.x, coords.y, coords.z + K.BELT_EJECT_DZ, true, true, true, false)
    SetEntityVelocity(ped, velocity.x, velocity.y, velocity.z)
    SetPedToRagdoll(ped, K.BELT_RAGDOLL_MS, K.BELT_RAGDOLL_MS, 0, false, false, false)
    local damage = DisDev.C.beltEjectDamage
    if damage > 0 then
        SetEntityHealth(ped, math.max(K.BELT_MIN_HEALTH, GetEntityHealth(ped) - damage))
    end
    TriggerEvent(K.BELT_EJECTED_EVENT)
end

---Exit blocked while buckled: the exit control is disabled for this frame, a reminder when it is pressed.
local function blockExit()
    DisableControlAction(0, K.CONTROL_VEH_EXIT, true)
    if IsDisabledControlJustPressed(0, K.CONTROL_VEH_EXIT) then
        local now = GetGameTimer()
        if now - lastExitWarn > K.BELT_EXIT_WARN_MS then
            lastExitWarn = now
            Fw.notify(locale('belt_exit_blocked'), 'inform')
        end
    end
end

---(Re)starts the watch of the car the player sits in; ends at once when there is nothing to watch.
function ClientSeatbelt.watch()
    gen = gen + 1
    local mine = gen
    ClientSeatbelt.refreshFlag()
    local vehicle = cache.vehicle
    local c = DisDev.C
    if not c.belt or not hasBelt(vehicle) then
        return
    end
    if (beltOn and not c.beltBlockExit) or (not beltOn and not c.beltEject) then
        return -- nothing to do until the belt or the settings change (both start the watch again)
    end
    CreateThread(function()
        local before = 0.0
        local velocity = GetEntityVelocity(vehicle)
        local body = GetVehicleBodyHealth(vehicle)
        while gen == mine and cache.vehicle == vehicle do
            c = DisDev.C
            if beltOn then
                if not c.beltBlockExit then
                    break
                end
                blockExit()
                Wait(0) -- frame: only buckled in a car with « block the exit » on (off in the factory)
            else
                if not c.beltEject then
                    break
                end
                local kmh = GetEntitySpeedVector(vehicle, true).y * K.KMH
                local nowBody = GetVehicleBodyHealth(vehicle)
                local crashed = nowBody < body or HasEntityCollidedWithAnything(vehicle)
                if ClientSeatbelt.shouldEject(before, kmh, crashed, c) then
                    eject(cache.ped, velocity)
                    break
                end
                before, body, velocity = kmh, nowBody, GetEntityVelocity(vehicle)
                Wait(kmh >= c.beltEjectSpeed and K.BELT_SAMPLE_MS or K.BELT_IDLE_MS)
            end
        end
    end)
end

---The player got in a vehicle or out of it (lib.onCache 'vehicle', cache.vehicle already set).
function ClientSeatbelt.onVehicle()
    if not cache.vehicle and beltOn then
        TriggerServerEvent(K.EVENT .. 'seatbelt', false) -- out of the vehicle: unbuckled
    end
    ClientSeatbelt.watch()
end

---The state written by the server changed.
---@param value any
function ClientSeatbelt.onBag(value)
    local on = value == true
    if on == beltOn then
        return
    end
    beltOn = on
    if cache.vehicle then
        sound(on)
        tell(on and 'belt_on' or 'belt_off')
    end
    TriggerEvent(K.BELT_EVENT, on)
    ClientSeatbelt.watch()
end

function ClientSeatbelt.start()
    if not keybind then -- a keybind of ox_lib cannot be registered twice
        keybind = lib.addKeybind({
            name = 'disdev_vehicles_seatbelt',
            description = locale('keymap_seatbelt'),
            defaultKey = DisDev.C.beltKey, -- setting Seatbelt.key (B in the factory)
            onPressed = ClientSeatbelt.toggle,
        })
    end
    ClientSeatbelt.watch()
end

function ClientSeatbelt.stop()
    gen = gen + 1 -- the watch ends
    ClientSeatbelt.setWindscreenFlag(cache.ped, false) -- the game default
    if keybind then
        keybind:disable(true)
    end
end

-- client export (docs/API-COMPAT.md › Seatbelt)
exports('IsSeatbeltOn', function()
    return LocalPlayer.state[K.STATE_BELT] == true
end)
