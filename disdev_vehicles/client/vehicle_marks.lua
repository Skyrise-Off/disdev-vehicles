-- disdev_vehicles - DisDev Studio
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP
-- Licensed product sold on Tebex. Redistribution, resale or leaking is prohibited.

-- Marks written on vehicles by the server of another resource (state bags, strict mode), kept here by network id so the
-- canInteract functions of ox_target never read a state bag (they run every frame while targeting):
--   K.STATE_NO_TRUNK  the trunk belongs to that resource (loot of a mission): no trunk option of ours
--   K.STATE_NO_THEFT  nobody may break into this vehicle (export SetTheftExcluded)
--   Marks.noTrunk(vehicle) -> boolean        Marks.noTheft(vehicle) -> boolean
local Marks = DisDev.module('Marks')
local K = DisDev.module('K')

local marks = {
    [K.STATE_NO_TRUNK] = {}, ---@type table<integer, true>
    [K.STATE_NO_THEFT] = {}, ---@type table<integer, true>
}

---@param list table<integer, true>
---@param vehicle integer
---@return boolean
local function has(list, vehicle)
    if next(list) == nil then
        return false -- nothing marked: no native at all
    end
    return NetworkGetEntityIsNetworked(vehicle) and list[NetworkGetNetworkIdFromEntity(vehicle)] == true
end

---@param vehicle integer
---@return boolean
function Marks.noTrunk(vehicle)
    return has(marks[K.STATE_NO_TRUNK], vehicle)
end

---@param vehicle integer
---@return boolean
function Marks.noTheft(vehicle)
    return has(marks[K.STATE_NO_THEFT], vehicle)
end

---Network ids of vehicles that are gone are forgotten (no nil comes for a deleted entity).
---@param list table<integer, true>
local function prune(list)
    for netId in pairs(list) do
        if not NetworkDoesNetworkIdExist(netId) then
            list[netId] = nil
        end
    end
end

---@param key string
---@param netId integer
---@param value any
function Marks.set(key, netId, value)
    local list = marks[key]
    if not list then
        return
    end
    prune(list)
    list[netId] = value == true or nil
end

for key in pairs(marks) do
    ---@diagnostic disable-next-line: param-type-mismatch
    AddStateBagChangeHandler(key, nil, function(bagName, _, value)
        local netId = math.tointeger(tonumber(bagName:match('^entity:(%d+)$')))
        if netId then
            Marks.set(key, netId, value)
        end
    end)
end

---The vehicles already here when this resource starts.
function Marks.start()
    for _, vehicle in ipairs(GetGamePool('CVehicle')) do
        if NetworkGetEntityIsNetworked(vehicle) then
            local state = Entity(vehicle).state
            for key in pairs(marks) do
                if state[key] == true then
                    marks[key][NetworkGetNetworkIdFromEntity(vehicle)] = true
                end
            end
        end
    end
end
