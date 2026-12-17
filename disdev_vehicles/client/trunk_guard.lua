-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- A locked trunk NEVER visibly opens, whatever opens it: the trunk option of ox_target itself (turned off by the convar
-- ox_target:defaults, but still shown to players connected before our start), another script, the network owner. These
-- only look at the lock of the whole vehicle and open the lid with SetVehicleDoorOpen(instantly = false): the lid moves
-- over several frames, so shutting it instantly in the next frame is never seen.
-- - every client (network owner for real, the others locally so their view never shows an opening before the sync):
--   a per-frame pass over the locked trunks within K.GUARD_RADIUS, only while there is one;
-- - the network owner also locks the lid door itself (physical or NPC opening), never the whole vehicle (the cabin
--   stays usable).
-- Locked vehicles come from the state bag K.STATE_LOCKED (written by the server); no world scan. The near list is
-- read again every K.GUARD_MS. At rest (no locked trunk known): no thread.
local Guard = DisDev.module('TrunkGuard')
local K = DisDev.module('K')

local LOCKED, UNLOCKED = 2, 1 -- eCarLock (SET_VEHICLE_DOORS_LOCKED)

local locked = {} ---@type table<integer, true> netId -> locked trunk known to this client
local near = {} ---@type integer[] vehicles of locked trunks within K.GUARD_RADIUS (read every K.GUARD_MS)
local watching, framing = false, false

---@param vehicle integer
---@return boolean
local function owned(vehicle)
    return NetworkGetEntityOwner(vehicle) == cache.playerId
end

---@param vehicle integer
---@param status integer
local function lockLid(vehicle, status)
    if GetVehicleIndividualDoorLockStatus(vehicle, K.BOOT_DOOR) ~= status then
        SetVehicleIndividualDoorsLocked(vehicle, K.BOOT_DOOR, status)
    end
end

---Per frame while a locked trunk is near: a lid that started to open is shut at once (instantly).
local function frameLoop()
    if framing then
        return
    end
    framing = true
    CreateThread(function()
        while near[1] do -- frame: locked trunk nearby
            for i = 1, #near do
                local vehicle = near[i]
                if GetVehicleDoorAngleRatio(vehicle, K.BOOT_DOOR) > 0.0 then
                    SetVehicleDoorShut(vehicle, K.BOOT_DOOR, true)
                end
            end
            Wait(0) -- frame: SetVehicleDoorOpen animates over frames, shut before it shows
        end
        framing = false
    end)
end

---One pass (every K.GUARD_MS): the locked trunks near the player; the owner locks their lid door.
function Guard.pass()
    local list = near
    table.wipe(list)
    local here = GetEntityCoords(cache.ped)
    for netId in pairs(locked) do
        if not NetworkDoesNetworkIdExist(netId) then
            locked[netId] = nil
        else
            local vehicle = NetToVeh(netId)
            if vehicle ~= 0 and DoesEntityExist(vehicle) then
                if owned(vehicle) then
                    lockLid(vehicle, LOCKED)
                end
                if #(GetEntityCoords(vehicle) - here) <= K.GUARD_RADIUS then
                    list[#list + 1] = vehicle
                    if GetVehicleDoorAngleRatio(vehicle, K.BOOT_DOOR) > 0.0 then
                        SetVehicleDoorShut(vehicle, K.BOOT_DOOR, true)
                    end
                end
            end
        end
    end
    if near[1] then
        frameLoop()
    end
end

local function watch()
    if watching then
        return
    end
    watching = true
    CreateThread(function()
        while next(locked) do
            Guard.pass()
            Wait(K.GUARD_MS)
        end
        table.wipe(near)
        watching = false
    end)
end

---Is this vehicle's trunk locked? Local table filled by the state bag handler (display only: the server decides).
---@param vehicle integer
---@return boolean
function Guard.isLocked(vehicle)
    return NetworkGetEntityIsNetworked(vehicle) and locked[NetworkGetNetworkIdFromEntity(vehicle)] == true
end

---State bag K.STATE_LOCKED of a vehicle changed (written by the server only).
---@param bagName string
---@param value any
function Guard.onLocked(bagName, value)
    local netId = math.tointeger(tonumber(bagName:match('^entity:(%d+)$')))
    if not netId then
        return
    end
    if value == true then
        locked[netId] = true
        watch()
        return
    end
    locked[netId] = nil
    if NetworkDoesNetworkIdExist(netId) then
        local vehicle = NetToVeh(netId)
        if vehicle ~= 0 and DoesEntityExist(vehicle) then
            lockLid(vehicle, UNLOCKED) -- the lid door opens again (any client: local state only when not owner)
        end
    end
    for i = #near, 1, -1 do
        if NetworkGetNetworkIdFromEntity(near[i]) == netId then
            table.remove(near, i)
        end
    end
end

---Resource stop: the lid doors locked by this client are given back.
function Guard.stop()
    for netId in pairs(locked) do
        if NetworkDoesNetworkIdExist(netId) then
            local vehicle = NetToVeh(netId)
            if vehicle ~= 0 and DoesEntityExist(vehicle) then
                lockLid(vehicle, UNLOCKED)
            end
        end
    end
    locked, near = {}, {}
end
