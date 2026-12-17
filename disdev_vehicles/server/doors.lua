-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Door relay. Only the network owner of a vehicle can move its doors: a player who is not the owner asks the server,
-- which checks and sends the order to the owner (`door:apply`). The trunk lid (door 5) never comes here: it goes
-- through `trunk:lid` (lock of the owner, « lid opened by us » memory).
local Doors = DisDev.module('Doors')
local Rate = DisDev.module('Rate')
local Trunks = DisDev.module('Trunks')
local Keys = DisDev.module('Keys')
local Layouts = DisDev.module('Layouts')
local Settings = DisDev.module('Settings')
local K = DisDev.module('K')

local DOORS = { [0] = true, [1] = true, [2] = true, [3] = true, [4] = true, cargo = true }

---Is the bonnet of this model the lid of its trunk (trunk at the front, engine elsewhere: adder, torero…)?
---@param entity integer
---@return boolean
function Doors.bonnetIsTrunk(entity)
    local line = Layouts.find(Settings.layouts(DisDev.S.Trunk.models), GetEntityModel(entity))
    return line ~= nil and (line.trunk == 'front' or line.trunk == 'both') and line.hood ~= 'front'
end

---@param source integer
---@param netId any
---@param door any 0-4 or 'cargo' (both rear doors of a van)
---@param open any
---@return boolean ok
function Doors.toggle(source, netId, door, open)
    local s = DisDev.S
    if not s.Doors.enabled or (door == 'cargo' and not s.Doors.cargo) then
        return false
    end
    if not Rate.hit(source, 'door', 1, K.DOOR_RATE_MS) then
        return false
    end
    local id = math.tointeger(netId)
    local index = math.tointeger(door) or door
    if not id or id < 1 or id > 65535 or not DOORS[index] or type(open) ~= 'boolean' then
        return false
    end
    local ped = GetPlayerPed(source)
    local entity = NetworkGetEntityFromNetworkId(id)
    if ped == 0 or entity == 0 or not DoesEntityExist(entity) or GetVehicleType(entity) ~= 'automobile' then
        return false
    end
    if GetPlayerRoutingBucket(source) ~= GetEntityRoutingBucket(entity) or GetVehiclePedIsIn(ped, false) ~= 0 then
        return false
    end
    if #(GetEntityCoords(ped) - GetEntityCoords(entity)) > K.MAX_DOOR_DISTANCE then
        return false
    end
    if open and (GetVehicleDoorLockStatus(entity) > 1 or Keys.isLocked(entity)) then
        return false -- locked vehicle (game or key, server memory): no door opens; closing is always allowed
    end
    if open and index == 4 and Trunks.isLocked(entity) and Doors.bonnetIsTrunk(entity) then
        return false -- the bonnet of a trunk at the front is its lid: a locked trunk keeps it shut
    end
    if open and index == 'cargo' and Trunks.isForeign(entity) then
        return false -- the rear doors of a van are its trunk: another resource's (loot of a mission, SetTrunkForeign)
    end
    if index == 'cargo' and Trunks.isLocked(entity) then
        return false -- the rear doors of a van are its trunk (doors 2 / 3 one by one: refused by the owner client, which
        -- knows the van layout; the rear doors of a car are not part of its trunk)
    end
    local owner = NetworkGetEntityOwner(entity)
    if math.type(owner) ~= 'integer' or owner <= 0 then
        return false
    end
    TriggerClientEvent(K.EVENT .. 'door:apply', owner, id, index, open)
    return true
end

function Doors.register()
    lib.callback.register(K.EVENT .. 'door:toggle', Doors.toggle)
end
