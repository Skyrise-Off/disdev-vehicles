-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- The vanilla F of the game (enter vehicle). Nothing runs at rest: a key mapping on the same key (F, gamepad Y; each
-- player can change it in the FiveM settings, it never blocks the key of the game) watches the entry for
-- K.ENTER_WATCH_WINDOW_MS, one look every K.ENTER_WATCH_MS:
--   * a passenger never slides to the driver seat: F at the passenger door of a car whose driver seat is free seats
--     the player in the passenger seat, like « Monter » of our options (setting Seats.noShuffle);
--   * F never smashes the window of a locked car (decision of 13/12, « like GTA 6 »): a car the game left
--     « breakable » (lock 7, parked cars of the street) becomes locked (2), the player pulls the handle and the car
--     stays locked. Breaking in is a choice at the front doors (client/theft.lua): « Briser la vitre » lets the next
--     entry smash the window.
--   * F never climbs in through a broken or open window of a locked car either: the game does a « forced entry » after
--     the player pulled the handle of a locked door when the vehicle is open (window broken, no roof). Ped config flag
--     K.PED_FLAG_NO_FORCED_ENTRY turns that off while our keys or our theft rules are on (bug of 18/12).
local EnterWatch = DisDev.module('EnterWatch')
local K = DisDev.module('K')
local Doors = DisDev.module('Doors')

local ENTER_TIMEOUT = 10000
local MAX_ALLOWED = 32

local running = false
local watchUntil = 0
local handled = nil ---@type integer? vehicle of the entry already looked at (one look per entry)
local allowed, allowedCount = {}, 0 ---@type table<integer, integer>, integer vehicle -> smash allowed until (ms)
local keybind = nil ---@type table? key mapping of ox_lib (created once, disabled at stop)
local flagged = nil ---@type integer? ped that carries the « no forced entry » flag

---« Briser la vitre » was chosen: the next entry of this player into this vehicle may smash its window.
---@param vehicle integer
function EnterWatch.allowSmash(vehicle)
    if not allowed[vehicle] then
        allowedCount = allowedCount + 1
        if allowedCount > MAX_ALLOWED then
            allowed, allowedCount = {}, 1
        end
    end
    allowed[vehicle] = GetGameTimer() + K.THEFT_ALLOW_SMASH_MS
end

---@param vehicle integer
---@return boolean
local function smashAllowed(vehicle)
    local untilAt = allowed[vehicle]
    return untilAt ~= nil and GetGameTimer() < untilAt
end

---Is the ped on the passenger side of the vehicle (local x > 0: the right of the vehicle)?
---@param ped integer
---@param vehicle integer
---@return boolean
local function onPassengerSide(ped, vehicle)
    local at = GetEntityCoords(ped)
    return GetOffsetFromEntityGivenWorldCoords(vehicle, at.x, at.y, at.z).x > 0.0
end

---Gives the ped a new entry order (the game decides again with the new lock or the new seat).
---@param ped integer
---@param vehicle integer
---@param seat integer
local function enterAgain(ped, vehicle, seat)
    ClearPedTasks(ped)
    TaskEnterVehicle(ped, vehicle, ENTER_TIMEOUT, seat, 1.0, 1, 0)
end

---F on a « breakable » car (no « Briser la vitre » chosen): locked, the player pulls the handle, the window stays whole.
---@param ped integer
---@param vehicle integer
local function keepLocked(ped, vehicle)
    SetVehicleDoorsLocked(vehicle, K.LOCK_LOCKED) -- at once for this player: the game pulls the handle
    enterAgain(ped, vehicle, GetSeatPedIsTryingToEnter(ped))
    if NetworkGetEntityIsNetworked(vehicle) then -- and for everybody: the server asks the network owner
        lib.callback(K.EVENT .. 'theft:normalise', false, function() end, NetworkGetNetworkIdFromEntity(vehicle))
    end
end

---Would the ped slide to the driver seat through the passenger door (driver and passenger seats free)?
---@param ped integer
---@param vehicle integer
---@return boolean
local function wouldShuffle(ped, vehicle)
    return GetSeatPedIsTryingToEnter(ped) == -1
        and GetVehicleModelNumberOfSeats(GetEntityModel(vehicle)) >= 2
        and GetIsDoorValid(vehicle, K.DOOR_FRONT_RIGHT)
        and IsVehicleSeatFree(vehicle, -1)
        and IsVehicleSeatFree(vehicle, 0)
        and onPassengerSide(ped, vehicle)
end

---One look at the entry the ped is starting.
---@param ped integer
function EnterWatch.check(ped)
    local vehicle = GetVehiclePedIsTryingToEnter(ped)
    if vehicle == 0 or not DoesEntityExist(vehicle) then
        handled = nil
        return
    end
    if handled == vehicle then
        return
    end
    handled = vehicle
    local c = DisDev.C
    local status = Doors.lockStatus(vehicle)
    if status == K.LOCK_BREAKABLE and c.theft and not smashAllowed(vehicle) then
        keepLocked(ped, vehicle)
    elseif c.noShuffle and status <= K.LOCK_UNLOCKED and wouldShuffle(ped, vehicle) then
        enterAgain(ped, vehicle, 0) -- the passenger seat of this door, never the driver seat through it
    end
end

---F (or Y) pressed: watches the entry for a short time, while the player is on foot and one of the two rules is on.
function EnterWatch.refresh()
    local c = DisDev.C
    if not (c.theft or c.noShuffle) or cache.vehicle then
        return
    end
    watchUntil = GetGameTimer() + K.ENTER_WATCH_WINDOW_MS
    if running then
        return
    end
    running = true
    CreateThread(function()
        while running and GetGameTimer() < watchUntil do
            local c2 = DisDev.C
            if cache.vehicle or not (c2.theft or c2.noShuffle) then
                break
            end
            EnterWatch.check(cache.ped)
            Wait(K.ENTER_WATCH_MS)
        end
        running, handled = false, nil
    end)
end

---Sets the « no forced entry » flag on the ped of the player while our keys or theft rules are on (call again on a
---new ped, a setting change, and with off = true at stop).
---@param off? boolean
function EnterWatch.refreshFlag(off)
    local c = DisDev.C
    local want = not off and (c.keys or c.theft) and true or false
    local ped = cache.ped
    if flagged and flagged ~= ped and DoesEntityExist(flagged) then
        SetPedConfigFlag(flagged, K.PED_FLAG_NO_FORCED_ENTRY, false)
    end
    SetPedConfigFlag(ped, K.PED_FLAG_NO_FORCED_ENTRY, want)
    flagged = want and ped or nil
end

function EnterWatch.start()
    EnterWatch.refreshFlag()
    if keybind then
        return
    end
    keybind = lib.addKeybind({
        name = 'disdev_vehicles_enter',
        description = locale('keymap_enter_watch'),
        defaultKey = 'F', -- the key of the game for « enter vehicle » (both fire, ours never blocks it)
        secondaryKey = 'RUP_INDEX', -- gamepad: face button north, like getting in a vehicle
        secondaryMapper = 'PAD_DIGITALBUTTONANY',
        onPressed = function()
            EnterWatch.refresh()
        end,
    })
end

function EnterWatch.stop()
    running = false
    EnterWatch.refreshFlag(true)
    if keybind then
        keybind:disable(true)
    end
end
