-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Rate limits: entries are indexed by a value read by the server (source), never by a value sent by a client; the
-- quota of the player first, then the global cap (which only counts calls already accepted); cleaned on playerDropped
-- and by Rate.sweep.
local Rate = DisDev.module('Rate')

local hits = {} ---@type table<any, table<string, integer[]>> owner -> key -> timestamps (ms)

---true when the action is allowed (and counted): at most `count` per `windowMs` for this owner and key.
---@param owner integer|string
---@param key string
---@param count integer
---@param windowMs integer
---@return boolean
function Rate.hit(owner, key, count, windowMs)
    local now = GetGameTimer()
    local byKey = hits[owner]
    if not byKey then
        byKey = {}
        hits[owner] = byKey
    end
    local list = byKey[key]
    if not list then
        list = {}
        byKey[key] = list
    end
    local n, first = #list, 1
    while first <= n and now - list[first] >= windowMs do
        first = first + 1
    end
    if first > 1 then
        table.move(list, first, n, 1)
        for i = n - first + 2, n do
            list[i] = nil
        end
        n = n - first + 1
    end
    if n >= count then
        return false
    end
    list[n + 1] = now
    return true
end

---@param owner integer|string
function Rate.forget(owner)
    hits[owner] = nil
end

AddEventHandler('playerDropped', function()
    Rate.forget(source)
end)

---Global cap (checked after the quota of the player).
---@param key string
---@param count integer
---@param windowMs integer
---@return boolean
function Rate.global(key, count, windowMs)
    return Rate.hit('*', key, count, windowMs)
end

---Drops the entries that have nothing recent (memory bound).
---@param maxAgeMs integer
function Rate.sweep(maxAgeMs)
    local now = GetGameTimer()
    for owner, byKey in pairs(hits) do
        local any = false
        for key, list in pairs(byKey) do
            if #list == 0 or now - list[#list] > maxAgeMs then
                byKey[key] = nil
            else
                any = true
            end
        end
        if not any then
            hits[owner] = nil
        end
    end
end
