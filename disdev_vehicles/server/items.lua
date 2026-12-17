-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Our items install themselves (rule of 12/12: the server owner only adds the `ensure` line): the vehicle key and the
-- key cloner (break in of a new vehicle, server/theft.lua). While disdev_core is started, they are declared to it
-- (exports.disdev_core:RegisterItems, API 1.25): on ESX + ox_inventory the core writes them into the table `items`,
-- ox_inventory copies them at its next start, and the core tells the admins in /disdev how many restarts are left.
-- Pictures: our install/images (key: metadata.imageurl, server/keys.lua; cloner: the createItem hook of the core).
-- The lock pick is the `lockpick` of ox_inventory (in its default items): never declared here.
-- Without disdev_core: install/ox_items.lua is pasted by hand (README). Using the key: ESX.RegisterUsableItem
-- (bridge/server/inventory.lua), the same with both installs.
--   Items.declare(key, cloner)   item names in force (applyKeys of server/main.lua); nil = that item is off
--   Items.clonerOf(S)            name of the cloner item when the key cloner is on, else nil
local Items = DisDev.module('Items')

local CORE = 'disdev_core'
local KEY_WEIGHT, CLONER_WEIGHT = 10, 250 -- grams, same as install/ox_items.lua

local declared = { key = nil, cloner = nil } ---@type { key: string?, cloner: string? }

---@return table[]
local function list()
    local out = {}
    if declared.key then
        out[#out + 1] = {
            name = declared.key,
            label = locale('item_name'),
            weight = KEY_WEIGHT,
            stack = false,
            close = true,
            image = 'vehicle_key',
        }
    end
    if declared.cloner and declared.cloner ~= declared.key then
        out[#out + 1] = {
            name = declared.cloner,
            label = locale('item_cloner'),
            weight = CLONER_WEIGHT,
            stack = true,
            close = true,
            image = 'key_cloner',
        }
    end
    return out
end

---Sends the declared items to disdev_core when it runs (silent otherwise: it is optional for this free resource).
local function send()
    local items = list()
    if not items[1] or GetResourceState(CORE) ~= 'started' then
        return
    end
    local ok, result, code, message = pcall(function()
        return exports[CORE]:RegisterItems(items)
    end)
    if not ok or (result ~= true and code ~= 'not_ready') then
        DisDev.info(
            ('items not declared to disdev_core (%s): add them by hand, install/ox_items.lua'):format(
                tostring(ok and (message or code) or result)
            )
        )
    end
end

---@param s table effective settings
---@return string?
function Items.clonerOf(s)
    local t = s.Theft
    return (t.enabled and t.clone) and t.clonerItem or nil
end

---@param key string? item name of the keys, nil when our keys are off
---@param cloner string? item name of the key cloner, nil when the key cloner is off
function Items.declare(key, cloner)
    if key == declared.key and cloner == declared.cloner then
        return
    end
    declared.key, declared.cloner = key, cloner
    send()
end

-- disdev_core (re)started: it forgot the items of the other resources
AddEventHandler('disdev_core:ready', send)
