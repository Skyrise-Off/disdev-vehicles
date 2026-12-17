-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Our items install themselves (rule of 12/12: the server owner only adds the `ensure` line): the vehicle key and the
-- key cloner (break in of a new vehicle, server/theft.lua). Two paths, never both at once:
--   * disdev_core started: they are declared to it (exports.disdev_core:RegisterItems, API 1.25), it does the rest for
--     every DisDev script and tells the admins in /disdev;
--   * else we do the same ourselves (Fw.installItems): ESX writes the missing rows into the table `items` (ox_inventory
--     copies them at its next start, then the players get them after one more restart: two restarts, said ONCE in the
--     console with the restarts left); QBCore + qb-inventory adds them while the server runs (no restart).
--     Qbox / QBCore with ox_inventory: one console line, install/ox_items.lua by hand (TODO(port)).
-- Pictures: the key carries metadata.imageurl (server/keys.lua); the cloner gets it from a createItem hook
-- (Inv.setItemImages) while disdev_core is stopped (the core sets its own). The lock pick is the `lockpick` of
-- ox_inventory (in its default items): never declared here. Using the key: Inv.registerUsable (ESX.RegisterUsableItem).
--   Items.declare(key, cloner)   item names in force (applyKeys of server/main.lua); nil = that item is off
--   Items.clonerOf(S)            name of the cloner item when the key cloner is on, else nil
--   Items.sync()                 one install pass soon (start of the inventory, the framework, the base, the core)
local Items = DisDev.module('Items')
local Fw = DisDev.module('Fw')
local Inv = DisDev.module('Inv')

local CORE = 'disdev_core'
local KEY_WEIGHT, CLONER_WEIGHT = 10, 250 -- grams, same as install/ox_items.lua
-- ox_inventory reads the table `items` about 2 s after its start: our pass waits for it (same delay as disdev_core)
Items.SETTLE_MS = 5000

local declared = { key = nil, cloner = nil } ---@type { key: string?, cloner: string? }
local planned = false
local told = {} ---@type table<string, boolean> console lines already written during this start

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

---@return boolean
local function coreRunning()
    return GetResourceState(CORE) == 'started'
end

---One console line per message and per start of this resource (never a line at every pass).
---@param level 'info' | 'warn' | 'error'
---@param text string
local function tell(level, text)
    if told[text] then
        return
    end
    told[text] = true
    DisDev[level](text)
end

---@param items table[]
---@return string
local function names(items)
    local out = {}
    for i = 1, #items do
        out[i] = type(items[i]) == 'table' and items[i].name or items[i]
    end
    return table.concat(out, ', ')
end

---Sends the declared items to disdev_core (silent when it is stopped: our own pass installs them).
local function send()
    local items = list()
    if not items[1] or not coreRunning() then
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

---Our own install pass, while disdev_core is stopped.
local function selfInstall()
    if coreRunning() or not DisDev.running then
        return
    end
    local items = list()
    if not items[1] then
        Inv.setItemImages({})
        return
    end
    local pictures = {}
    for i = 1, #items do
        if items[i].image ~= 'vehicle_key' then -- the key carries its own picture (metadata.imageurl, keys.lua)
            pictures[items[i].name] = Inv.imageUrl(items[i].image)
        end
    end
    Inv.setItemImages(pictures)
    local missing, copied = {}, {}
    for i = 1, #items do
        local state = Inv.itemState(items[i].name)
        if not state then
            return -- no inventory started yet: its start plans the next pass
        elseif state == 'missing' then
            missing[#missing + 1] = items[i]
        elseif state == 'restart' then
            copied[#copied + 1] = items[i].name
        end
    end
    if #missing > 0 then
        local written, code, later = Fw.installItems(missing)
        if code == 'unsupported' then
            tell(
                'warn',
                ('add these items to your inventory by hand (install/ox_items.lua): %s'):format(names(missing))
            )
        elseif not written then
            tell(
                'error',
                ('items not installed (%s): %s. Add them by hand: install/ox_items.lua'):format(code, names(missing))
            )
        elseif later then
            tell(
                'warn',
                ('item(s) %s added to the table `items`: restart the server twice to finish installing them'):format(
                    names(missing)
                )
            )
        elseif written > 0 then
            tell('info', ('item(s) %s added to the inventory'):format(names(missing)))
        end
    end
    if #copied > 0 then
        tell(
            'warn',
            ('item(s) %s copied by ox_inventory: restart the server once more so the players get them'):format(
                table.concat(copied, ', ')
            )
        )
    end
end

---One pass soon (several triggers together = one pass).
function Items.sync()
    if planned then
        return
    end
    planned = true
    SetTimeout(Items.SETTLE_MS, function()
        planned = false
        local ok, err = pcall(selfInstall)
        if not ok then
            DisDev.error(('item install pass failed: %s'):format(tostring(err)))
        end
    end)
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
    Items.sync()
end

-- disdev_core (re)started: it forgot the items of the other resources
AddEventHandler('disdev_core:ready', send)
