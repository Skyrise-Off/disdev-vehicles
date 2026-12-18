-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Beacon of a stolen vehicle on the HUD of its occupants (decision of 13/12). The server writes K.STATE_BEACON on the
-- vehicle of a running tracker (server/theft.lua): 'idle' = a beacon is fitted, the signal is lost (driving fast),
-- 'active' = it sends the position to the police. Display only: the police alerts are decided by the server.
--   * a small chip in the corner above the minimap (web/src: our own icon, no asset of another game);
--   * 'active': a short beep of the game (frontend sound) each time the position goes to the police.
-- At rest: nothing runs. A light loop (K.BEACON_LOOP_MS) only while the player sits in a vehicle with a beacon: the
-- chip hides behind the pause menu, the beep follows the rhythm of the tracker.
local Beacon = DisDev.module('ClientBeacon')
local K = DisDev.module('K')
local ClientSettings = DisDev.module('ClientSettings')

local shown = nil ---@type string? state on screen: 'idle' | 'active' | nil
local hidden = false -- hidden behind the pause menu
local looping = false

---@param state string?
local function send(state)
    if state == nil or hidden or ClientSettings.hudShows() then -- DisDev HUD shows the beacon itself: one display only
        SendNUIMessage({ action = 'beacon', data = { visible = false } })
        return
    end
    local active = state == 'active'
    SendNUIMessage({
        action = 'beacon',
        data = {
            visible = true,
            state = state,
            title = locale(active and 'beacon_active' or 'beacon_idle'),
            text = locale(active and 'beacon_active_text' or 'beacon_idle_text'),
        },
    })
end

local function beep()
    PlaySoundFrontend(-1, K.BEACON_SOUND.name, K.BEACON_SOUND.set, true)
end

---Beacon of the vehicle the player sits in (nil = none, or not in a vehicle).
---@return string?
local function current()
    local vehicle = cache.vehicle
    if not vehicle or not DoesEntityExist(vehicle) then
        return nil
    end
    local value = Entity(vehicle).state[K.STATE_BEACON]
    return (value == 'idle' or value == 'active') and value or nil
end

---Light loop while a beacon is on screen: pause menu, and the beep while it sends.
local function loop()
    if looping then
        return
    end
    looping = true
    CreateThread(function()
        local nextBeep = 0
        while shown do
            local pause = IsPauseMenuActive()
            if pause ~= hidden then
                hidden = pause
                send(shown)
            end
            local now = GetGameTimer()
            if shown == 'active' and not pause and now >= nextBeep then
                beep()
                nextBeep = now + K.TRACKER_TICK_MS
            elseif shown ~= 'active' then
                nextBeep = 0 -- the next « active » beeps at once
            end
            Wait(K.BEACON_LOOP_MS)
        end
        looping = false
    end)
end

---Reads the beacon of the vehicle the player sits in again and updates the chip.
function Beacon.refresh()
    local state = current()
    if state == shown then
        return
    end
    shown = state
    send(state)
    if state then
        loop()
    end
end

---State bag K.STATE_BEACON of a vehicle changed: only the vehicle the player sits in matters.
---@param bagName string
function Beacon.onBag(bagName)
    local vehicle = cache.vehicle
    if not vehicle or GetEntityFromStateBagName(bagName) ~= vehicle then
        return
    end
    SetTimeout(0, Beacon.refresh) -- the new value is readable after this handler
end

---DisDev HUD started or stopped: the chip leaves for its display, or comes back without it.
function Beacon.redraw()
    send(shown)
end

function Beacon.stop()
    shown, hidden = nil, false
    send(nil)
end
