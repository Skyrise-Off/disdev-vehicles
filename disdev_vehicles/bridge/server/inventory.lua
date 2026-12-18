-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- =====================================================================================================================
-- INVENTORY BRIDGE (server) — DisDev.module('Inv'). The only file that talks to an inventory.
-- | Function                                  | Returns                                                  | On failure |
-- |-------------------------------------------|----------------------------------------------------------|------------|
-- | started()                                 | boolean: ox_inventory runs (jerrican, trunk storage hook) | false     |
-- | stashHookSupported()                      | boolean: the server can refuse a trunk storage            | false     |
-- | onTrunkStash(fn) / removeTrunkStash()     | boolean: both hooks set (fn(source, netId?, plate?) false = refused) | false |
-- | frontStorage(model) / forgetFrontStorage() | boolean: ox_inventory opens this model's trunk by the bonnet | false |
-- | currentCan(source)                        | { slot, level, metadata } of the jerrican in hand (0-100) | nil       |
-- | setCanLevel(source, can, level)           | boolean                                                   | false      |
-- | canCarryCan(source)                       | boolean                                                   | false      |
-- | giveCan(source, level)                    | 'given' | 'not_given' | 'uncertain' (export error, unclear count) | 'not_given' |
-- | keysSupported()                           | boolean: items with metadata (vehicle keys) can be read    | false     |
-- | itemSlots(source, item)                   | { { slot, count, metadata } } of this item (may be empty)  | nil (unreadable) |
-- | slotItem(source, slot)                    | { name, count, metadata } of this slot                     | nil       |
-- | setMetadata(source, slot, metadata)       | boolean: metadata of this slot replaced (server only)      | false     |
-- | canCarry(source, item)                    | boolean (one more of this item)                            | false     |
-- | giveItem(source, item, metadata)          | 'given' | 'not_given' | 'uncertain', code ('no_room', 'unknown_item') | 'not_given' |
-- | removeSlot(source, item, slot)            | boolean: one item removed from this exact slot             | false     |
-- | count(source, item)                       | integer count of this item                                 | nil (unreadable) |
-- | removeOne(source, item)                   | boolean: one item removed (count before / after)           | false     |
-- | openStash(source, id, label, slots, weight, coords) | boolean: a stash of ours registered and opened for him | false |
-- | closeFor(source)                          | — closes his inventory screen                              | —         |
-- | newVehicleStashId()                       | session-unique id of a vehicle stash (registered when opened) | —      |
-- | isTempStash(id) / removeStash(id)         | boolean: one of our session stashes / — empties and removes it | false / — |
-- | moveStash(fromId, toId, label, slots, weight) | true moved; false + code ('not_ours', 'not_empty', 'refused', 'stuck') | nil (nothing added) |
-- | forgetStash(id)                           | — drops an id that is not ours (never cleared)             | —         |
-- | itemState(name)                           | 'ready' | 'restart' | 'missing' (our items, without disdev_core) | nil (unknown) |
-- | setItemImages(map)                        | boolean: picture of each created item of the list (createItem hook) | false |
-- | plateMoveSupported()                      | boolean: keys and storage can follow a plate change (ox_inventory, none) | false |
-- | registerUsable(item, fn)                  | boolean: fn(source, slot) when a player uses the item      | false     |
-- | imageUrl(name)                            | nui:// address of install/images/<name>.png we ship        | nil       |
-- Keys on qb-inventory: not supported yet (porting phase): every function answers « unreadable »,
-- so no key is ever given nor accepted there (fail closed) and the owner rule of the trunk stays.
-- Level of a jerrican: ox_inventory lets the client rewrite its ammo (= its level), so the real level is also kept in a
-- metadata key written by the server only (K.CAN_META); the level read is the smaller of the two (absent key = 100,
-- jerrican given by /giveitem). A forged ammo can only lower it.
-- qb-inventory: no server hook nor weapon metadata known; jerrican and storage lock are documented as not supported.
-- =====================================================================================================================
local STASH_GROUP = { disdev_vehicles_none = 0 } -- a group nobody has: our stashes open only by the server
local Inv = DisDev.module('Inv')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

---@return boolean
function Inv.started()
    return GetResourceState('ox_inventory') == 'started'
end

---Can the server refuse the opening of a trunk storage? ox_inventory: yes (hooks). qb-inventory: no.
---@return boolean
function Inv.stashHookSupported()
    return Inv.started()
end

---------------------------------------------------------------- trunk storage hooks

local stashHooks = {} ---@type any[]

---Plate of a trunk storage id (`trunk<plate>`), nil for any other inventory.
---@param id any
---@return string? plate
---@return boolean trunk the id is a trunk storage
local function trunkPlate(id)
    if type(id) ~= 'string' or id:sub(1, 5) ~= 'trunk' then
        return nil, false
    end
    if id:sub(1, #K.STASH_PREFIX) == K.STASH_PREFIX then
        return id:sub(#K.STASH_PREFIX + 1), true -- stash of a trunk the game cannot open (plates have no _)
    end
    return id:sub(6), true
end
Inv.trunkPlate = trunkPlate

---Runs fn in a protected call: an error refuses (a hook that fails would let everything through otherwise).
---@param fn function
---@return boolean allowed
local function guarded(fn, ...)
    local ran, allowed = pcall(fn, ...)
    if not ran then
        DisDev.error(('trunk storage hook failed: %s'):format(tostring(allowed)))
        return false
    end
    return allowed ~= false
end

---@param name string
---@param handler function
---@return boolean
local function register(name, handler)
    local ok, id = pcall(function()
        return exports.ox_inventory:registerHook(name, handler, { inventoryFilter = { '^trunk' } })
    end)
    if ok and id ~= nil then
        stashHooks[#stashHooks + 1] = id
        return true
    end
    DisDev.error(('ox_inventory registerHook %s: %s'):format(name, tostring(id)))
    return false
end

---Sets the hooks: fn(source, netId?, plate?) returning false refuses. Opening a trunk storage (openInventory) and
---moving an item from or to one (swapItems: a storage opened before the lock stays open in ox_inventory). A hook that
---cannot be set = an urgent line in « À traiter » (the lock no longer protects the storage).
---@param fn fun(source: integer, netId: integer?, plate: string?, inventoryId: string?): boolean
---@return boolean
function Inv.onTrunkStash(fn)
    if not Inv.stashHookSupported() then
        return false
    end
    local opened = register('openInventory', function(payload)
        if type(payload) ~= 'table' then
            return false
        end
        if Inv.isTempStash(payload.inventoryId) then
            return guarded(fn, payload.source, nil, nil, payload.inventoryId) -- our temporary stash of a trunk
        end
        local plate, trunk = trunkPlate(payload.inventoryId)
        if not trunk and payload.inventoryType ~= 'trunk' then
            return true
        end
        return guarded(fn, payload.source, math.tointeger(payload.netId), plate, payload.inventoryId)
    end)
    local swapped = register('swapItems', function(payload)
        if type(payload) ~= 'table' then
            return false
        end
        for _, id in ipairs({ payload.fromInventory, payload.toInventory }) do
            local plate, trunk = trunkPlate(id)
            if Inv.isTempStash(id) then
                plate, trunk = nil, true
            end
            if trunk and not guarded(fn, payload.source, nil, plate, id) then
                return false
            end
        end
        return true
    end)
    if opened and swapped then
        Fw.resolveTodo('trunk_stash_hook')
        return true
    end
    Fw.todo({
        key = 'trunk_stash_hook',
        severity = 'urgent',
        title = locale('todo_stash_hook'),
        text = locale('todo_stash_hook_text'),
        link = { module = Fw.MODULE_ID, section = 'trunk' },
    })
    return false
end

---Are both storage hooks in place? (our stashes are opened only then)
---@return boolean
function Inv.trunkStashHooked()
    return #stashHooks >= 2
end

---Removes the hooks (setting changed, resource stop): ox_inventory forgets them by itself when we stop.
function Inv.removeTrunkStash()
    if stashHooks[1] and Inv.started() then
        for _, id in ipairs(stashHooks) do
            pcall(function()
                exports.ox_inventory:removeHooks(id)
            end)
        end
    end
    stashHooks = {}
end

---------------------------------------------------------------- trunk in the hood (data of ox_inventory)

local frontModels = nil ---@type table<integer, boolean>?

---Models whose trunk storage ox_inventory opens through the bonnet (data/vehicles.lua, Storage: any value but 0 / 1
---makes it use door 4, as its client does). Read as text (never run), again when ox_inventory restarts.
---@param model any
---@return boolean
function Inv.frontStorage(model)
    if not frontModels then
        frontModels = {}
        local text = Inv.started() and LoadResourceFile('ox_inventory', 'data/vehicles.lua') or nil
        local block = type(text) == 'string' and text:match('Storage%s*=%s*(%b{})') or nil
        for name, value in (block or ''):gmatch('%[`([%w_]+)`%]%s*=%s*(%d+)') do
            if value ~= '0' and value ~= '1' then
                frontModels[joaat(name) & 0xFFFFFFFF] = true
            end
        end
    end
    local hash = math.tointeger(model)
    return hash ~= nil and frontModels[hash & 0xFFFFFFFF] == true
end

function Inv.forgetFrontStorage()
    frontModels = nil
end

---------------------------------------------------------------- jerrican (WEAPON_PETROLCAN of ox_inventory)

---@param value any
---@return integer
local function level(value)
    local n = tonumber(value)
    if not n or n ~= n then
        return 0
    end
    return math.max(0, math.min(100, math.floor(n)))
end

---The jerrican in the hand of this player: its slot and its level (metadata ammo = durability, 0-100).
---@param source integer
---@return { slot: integer, level: integer }?
function Inv.currentCan(source)
    if not Inv.started() then
        return nil
    end
    local ok, weapon = pcall(function()
        return exports.ox_inventory:GetCurrentWeapon(source)
    end)
    if not ok or type(weapon) ~= 'table' or type(weapon.name) ~= 'string' then
        return nil
    end
    if weapon.name:upper() ~= K.CAN_WEAPON or math.type(weapon.slot) ~= 'integer' then
        return nil
    end
    if weapon.count ~= nil and weapon.count ~= 1 then
        return nil
    end
    local meta = type(weapon.metadata) == 'table' and weapon.metadata or {}
    local value = meta.ammo
    if value == nil then
        value = meta.durability
    end
    if value == nil then
        value = 100 -- given without metadata (/giveitem): full
    end
    local server = meta[K.CAN_META]
    if server == nil then
        server = 100
    end
    return { slot = weapon.slot, level = math.min(level(value), level(server)), metadata = meta }
end

---Writes the level of the jerrican in this slot (ammo and durability, like ox_inventory itself).
---@param source integer
---@param can table the table returned by Inv.currentCan (its metadata is kept)
---@param value number
---@return boolean
function Inv.setCanLevel(source, can, value)
    if not Inv.started() then
        return false
    end
    local meta = {}
    for k, v in pairs(can.metadata or {}) do
        meta[k] = v
    end
    meta.ammo, meta.durability = level(value), level(value)
    meta[K.CAN_META] = level(value) -- the real level: written by the server only
    local ok = pcall(function()
        exports.ox_inventory:SetMetadata(source, can.slot, meta)
    end)
    return ok
end

---@param source integer
---@return boolean
function Inv.canCarryCan(source)
    if not Inv.started() then
        return false
    end
    local ok, can = pcall(function()
        return exports.ox_inventory:CanCarryItem(source, K.CAN_WEAPON, 1)
    end)
    return ok and can == true
end

---@param source integer
---@return integer?
local function canCount(source)
    local ok, count = pcall(function()
        return exports.ox_inventory:GetItemCount(source, K.CAN_WEAPON)
    end)
    return ok and math.tointeger(count) or nil
end

---Gives a jerrican. An error of AddItem is ambiguous (the item may be in the inventory): the count before and after
---decides; unclear = 'uncertain' (never refunded blindly).
---@param source integer
---@param value integer level 0-100
---@return string 'given' | 'not_given' | 'uncertain'
function Inv.giveCan(source, value)
    if not Inv.started() then
        return 'not_given'
    end
    local before = canCount(source)
    local v = level(value)
    local ok, added = pcall(function()
        return exports.ox_inventory:AddItem(source, K.CAN_WEAPON, 1, { durability = v, ammo = v, [K.CAN_META] = v })
    end)
    if ok then
        return added and 'given' or 'not_given' -- ox_inventory: true, or false + reason
    end
    local after = canCount(source)
    if before and after then
        if after == before + 1 then
            return 'given'
        end
        if after == before then
            return 'not_given'
        end
    end
    return 'uncertain'
end

---------------------------------------------------------------- vehicle keys (items with metadata)

---Can the keys be read and given? ox_inventory: yes. qb-inventory: porting phase (TODO port: PlayerData.items / info).
---@return boolean
function Inv.keysSupported()
    return Inv.started()
end

---@param value any
---@return table?
local function plainSlot(value)
    if type(value) ~= 'table' or math.type(value.slot) ~= 'integer' then
        return nil
    end
    return {
        slot = value.slot,
        name = value.name,
        count = math.tointeger(value.count) or 0,
        metadata = type(value.metadata) == 'table' and value.metadata or {},
    }
end

---Every slot of this item in the inventory of the player. nil = unreadable (never an empty list on an error).
---@param source integer
---@param item string
---@return table[]?
function Inv.itemSlots(source, item)
    if not Inv.keysSupported() then
        return nil
    end
    local ok, slots = pcall(function()
        return exports.ox_inventory:Search(source, 'slots', item)
    end)
    if not ok or type(slots) ~= 'table' then
        return nil -- false: inventory not loaded
    end
    local out = {}
    for _, value in pairs(slots) do
        local slot = plainSlot(value)
        if slot then
            out[#out + 1] = slot
        end
    end
    return out
end

---The item in one slot of the player, nil when empty or unreadable.
---@param source integer
---@param slot any
---@return table? { slot, name, count, metadata }
function Inv.slotItem(source, slot)
    local n = math.tointeger(slot)
    if not Inv.keysSupported() or not n or n < 1 or n > 500 then
        return nil
    end
    local ok, value = pcall(function()
        return exports.ox_inventory:GetSlot(source, n)
    end)
    return ok and plainSlot(value) or nil
end

---Replaces the metadata of one slot of the player (a key that follows a plate change). Written by the server only.
---@param source integer
---@param slot any
---@param metadata table
---@return boolean
function Inv.setMetadata(source, slot, metadata)
    local n = math.tointeger(slot)
    if not Inv.keysSupported() or not n or type(metadata) ~= 'table' then
        return false
    end
    return pcall(function()
        exports.ox_inventory:SetMetadata(source, n, metadata)
    end) == true
end

---@param source integer
---@param item string
---@return boolean
function Inv.canCarry(source, item)
    if not Inv.keysSupported() then
        return false
    end
    local ok, can = pcall(function()
        return exports.ox_inventory:CanCarryItem(source, item, 1)
    end)
    return ok and can == true
end

---@param source integer
---@param item string
---@return integer?
local function itemCount(source, item)
    local ok, count = pcall(function()
        return exports.ox_inventory:GetItemCount(source, item)
    end)
    return ok and math.tointeger(count) or nil
end

---Gives one item with its metadata. An error of AddItem is ambiguous (the item may be there): the count before and
---after decides, unclear = 'uncertain' (the caller treats it as given and never refunds blindly).
---@param source integer
---@param item string
---@param metadata table
---@return string result 'given' | 'not_given' | 'uncertain'
---@return string? code 'no_room' | 'unknown_item' | 'error'
function Inv.giveItem(source, item, metadata)
    if not Inv.keysSupported() then
        return 'not_given', 'unsupported'
    end
    local before = itemCount(source, item)
    local ok, added, response = pcall(function()
        return exports.ox_inventory:AddItem(source, item, 1, metadata)
    end)
    if ok then
        if added then
            return 'given'
        end
        if response == 'inventory_full' then
            return 'not_given', 'no_room'
        end
        return 'not_given', response == 'invalid_item' and 'unknown_item' or 'error'
    end
    local after = itemCount(source, item)
    if before and after then
        if after == before + 1 then
            return 'given'
        end
        if after == before then
            return 'not_given', 'error'
        end
    end
    return 'uncertain', 'error'
end

---Removes one item from this exact slot (never another slot: ox_inventory would take the first one otherwise).
---@param source integer
---@param item string
---@param slot integer
---@return boolean
function Inv.removeSlot(source, item, slot)
    local current = Inv.slotItem(source, slot)
    if not current or current.name ~= item then
        return false
    end
    local ok, removed = pcall(function()
        return exports.ox_inventory:RemoveItem(source, item, 1, nil, slot)
    end)
    return ok and removed == true
end

---Count of an item in the inventory of a player, nil when unreadable.
---@param source integer
---@param item string
---@return integer?
function Inv.count(source, item)
    if not Inv.started() then
        return nil
    end
    return itemCount(source, item)
end

---Removes one of this item (any slot). Removed = RemoveItem of ox_inventory answered true, nothing else.
---@param source integer
---@param item string
---@return boolean
function Inv.removeOne(source, item)
    if not Inv.started() then
        return false
    end
    local ok, removed = pcall(function()
        return exports.ox_inventory:RemoveItem(source, item, 1)
    end)
    return ok and removed == true
end

---The registered stash of this id, loaded by ox_inventory. Always with type = 'stash': a plain string id that starts
---with « trunk » (ours: trunkx_<plate>) is read by ox_inventory as the trunk of a vehicle with that plate, found by
---none, so it answered nothing (false alarm « plate_stash_not_moved: not_ours », 18/12).
---@param id string
---@return table|false|nil
function Inv.stashOf(id)
    return exports.ox_inventory:GetInventory({ id = id, type = 'stash' })
end

---Registers (again) a stash of ours at this place and opens it for this player (server side: the client never names
---it). Registered with a group nobody has: ox_inventory:openInventory of a client is refused, only forceOpenInventory
---(this function) opens it. ox_inventory keeps its content in its own table; its hooks (Inv.onTrunkStash) still check
---every opening.
---@param source integer
---@param id string
---@param label string
---@param slots integer
---@param weight integer grams
---@param coords vector3 where it is (ox_inventory refuses it farther away)
---@return boolean
function Inv.openStash(source, id, label, slots, weight, coords)
    if not Inv.started() then
        return false
    end
    local ok, opened = pcall(function()
        exports.ox_inventory:RegisterStash(id, label, slots, weight, nil, STASH_GROUP, coords)
        -- it exists and carries our marker (a group nobody has), else it is not ours: never opened
        local inv = Inv.stashOf(id)
        local groups = type(inv) == 'table' and inv.groups
        if type(groups) ~= 'table' or groups.disdev_vehicles_none ~= 0 then
            return false
        end
        return exports.ox_inventory:forceOpenInventory(source, 'stash', id)
    end)
    return ok and opened ~= nil and opened ~= false
end

-- stashes of the vehicles that are not their owner's saved vehicle: a RegisterStash with an id unique to this session
-- (seed drawn at start + counter), never a temporary stash of ox_inventory (purged when unused for
-- inventory:cleartime, even full: lesson of 13/12)
local SESSION = ('%x%x'):format(math.random(0x100000, 0xFFFFFF), os.time() % 0x1000000)
local temps = {} ---@type table<string, boolean>
local tempSeq = 0

---A new id for the stash of one vehicle (session-unique, registered at its first opening).
---@return string
function Inv.newVehicleStashId()
    tempSeq = tempSeq + 1
    local id = ('%s~%s_%d'):format(K.STASH_PREFIX, SESSION, tempSeq)
    temps[id] = true
    return id
end

---@param id any
---@return boolean
function Inv.isTempStash(id)
    return type(id) == 'string' and temps[id] == true
end

---Forgets an id that turned out not to be ours (an inventory of another resource): nothing is touched there.
---@param id string
function Inv.forgetStash(id)
    temps[id] = nil
end

---Empties and removes one of our session stashes (its vehicle is gone, or the resource stops).
---@param id string
function Inv.removeStash(id)
    temps[id] = nil
    if Inv.started() then
        pcall(function()
            exports.ox_inventory:ClearInventory(id)
            exports.ox_inventory:RemoveInventory(id)
        end)
    end
end

---Units of each item name in a list of ox_inventory items (lesson 147: a move is proven by the counts before / after).
---@param items any
---@return table<string, integer>? units by name, nil = unreadable
---@return integer total
local function units(items)
    if type(items) ~= 'table' then
        return nil, 0
    end
    local out, total = {}, 0
    for _, item in pairs(items) do
        local count = type(item) == 'table' and math.tointeger(item.count)
        if type(item) ~= 'table' or type(item.name) ~= 'string' or not count or count < 0 then
            return nil, 0
        end
        out[item.name] = (out[item.name] or 0) + count
        total = total + count
    end
    return out, total
end

---@param a table<string, integer>
---@param b table<string, integer>
---@return boolean
local function sameUnits(a, b)
    for name, n in pairs(a) do
        if b[name] ~= n then
            return false
        end
    end
    for name in pairs(b) do
        if a[name] == nil then
            return false
        end
    end
    return true
end

---Moves the content of one of our stashes to another id (ChangePlate: `trunkx_<old>` to `trunkx_<new>`), all or
---nothing, never a duplicate (audit 18/12, lessons 118 and 147):
---  * both must carry our marker (a stash of another resource with that id is never touched) and the destination must be
---    EMPTY: the undo is then a ClearInventory of the destination that can only take back what this move added;
---  * every export is called inside its own pcall (an error is a failure like a refusal), in ONE tick (no yield: nobody
---    moves an item meanwhile); the counts of each item are compared before / after; the source is read again empty
---    after its ClearInventory, else the destination is emptied again and nothing moved.
---@param fromId string
---@param toId string
---@param label string
---@param slots integer
---@param weight integer grams
---@return boolean? moved true = moved (or nothing to move); false = NOT moved, proven (code); nil = unknown, nothing
---was added (ox_inventory stopped, error while reading): a retry is safe
---@return string? code 'not_ours' | 'not_empty' (destination) | 'refused' (an item refused, undone) | 'stuck' (the
---undo itself failed: items may be in both stashes, never retried, staff line)
function Inv.moveStash(fromId, toId, label, slots, weight)
    if not Inv.started() then
        return nil
    end
    local ox = exports.ox_inventory
    local read, state = pcall(function()
        local function ours(id)
            local inv = Inv.stashOf(id)
            local groups = type(inv) == 'table' and inv.groups
            return type(groups) == 'table' and groups.disdev_vehicles_none == 0
        end
        ox:RegisterStash(fromId, label, slots, weight, nil, STASH_GROUP)
        if not ours(fromId) then
            return { code = 'not_ours' }
        end
        local items = ox:GetInventoryItems(fromId)
        local before, total = units(items)
        if not before then
            return nil
        end
        if total == 0 then
            return { empty = true }
        end
        ox:RegisterStash(toId, label, slots, weight, nil, STASH_GROUP)
        if not ours(toId) then
            return { code = 'not_ours' }
        end
        local dest, already = units(ox:GetInventoryItems(toId))
        if not dest or already ~= 0 then
            return { code = 'not_empty' }
        end
        return { items = items, before = before }
    end)
    if not read or type(state) ~= 'table' then
        return nil -- nothing was added: safe to try again
    end
    if state.empty then
        return true
    end
    if state.code then
        return false, state.code
    end
    ---Empties the destination again (it was empty before this move) and proves it.
    local function undo()
        local cleared = pcall(function()
            ox:ClearInventory(toId)
        end)
        local fine, left = pcall(function()
            local _, n = units(ox:GetInventoryItems(toId))
            return n
        end)
        return cleared and fine and left == 0
    end
    for _, item in pairs(state.items) do
        local fine, done = pcall(function()
            return ox:AddItem(toId, item.name, item.count, item.metadata, item.slot)
        end)
        if not fine or not done then
            return false, undo() and 'refused' or 'stuck'
        end
    end
    local counted, after = pcall(function()
        return units(ox:GetInventoryItems(toId))
    end)
    if not counted or not after or not sameUnits(state.before, after) then
        return false, undo() and 'refused' or 'stuck'
    end
    local cleared = pcall(function()
        ox:ClearInventory(fromId)
    end)
    local checked, left = pcall(function()
        local _, n = units(ox:GetInventoryItems(fromId))
        return n
    end)
    if cleared and not checked then
        -- the source was emptied but cannot be read again: the copy is the only one left, never undone (staff line)
        return false, 'stuck'
    end
    if not cleared or left ~= 0 then
        -- the source kept its items: the copy goes, nothing moved (never the same items in both)
        return false, undo() and 'refused' or 'stuck'
    end
    return true
end

---Closes the inventory of this player (the stash of a trunk when this resource stops).
---@param source integer
function Inv.closeFor(source)
    TriggerClientEvent('ox_inventory:closeInventory', source)
end

---Makes an item usable: fn(source, slot). ESX.RegisterUsableItem: the key item has no ox_inventory export (installed
---by disdev_core or server/items.lua from the table `items`, or pasted from install/ox_items.lua), so ox_inventory hands
---its use to ESX.
---@param item string
---@param fn fun(source: integer, slot: integer?)
---@return boolean
function Inv.registerUsable(item, fn)
    local done = false
    if Fw.framework() == 'esx' then
        done = pcall(function()
            local ESX = exports.es_extended:getSharedObject()
            ESX.RegisterUsableItem(item, function(source, _, data)
                fn(source, type(data) == 'table' and math.tointeger(data.slot) or nil)
            end)
        end)
    end
    -- QBCore / Qbox (TODO port): exports.qbx_core:CreateUseableItem / QBCore.Functions.CreateUseableItem
    if not Fw.framework() then
        return false -- framework not started yet: done again at its start (server/main.lua)
    end
    return done or Inv.keysSupported()
end

local images = {} ---@type table<string, string|false> picture name -> address (false = we do not ship it)

---nui:// address of one of our pictures (install/images/<name>.png, listed in the fxmanifest `files`), nil when we do
---not ship it. ox_inventory shows metadata.imageurl first: the key pictures need no copy into ox_inventory. Cached
---(the files of a resource only change with its restart).
---@param name string
---@return string?
function Inv.imageUrl(name)
    if type(name) ~= 'string' or not name:match('^[%w_%-]+$') then
        return nil
    end
    if images[name] == nil then
        local path = ('install/images/%s.png'):format(name)
        images[name] = LoadResourceFile(DisDev.Resource, path) ~= nil and ('nui://%s/%s'):format(DisDev.Resource, path)
            or false
    end
    return images[name] or nil
end

---------------------------------------------------------------- our items without disdev_core

-- Keys only a row copied from the SQL table `items` carries: ox_inventory registers such a row as it is during its
-- start, an item of data/items.lua never has them (same reading as disdev_core, bridge/inventory/ox.lua).
local SQL_ROW_KEYS = { 'can_remove', 'rare', 'stackable', 'closeonuse' }

---Is this item known to the inventory? 'ready' (loaded from its item list), 'restart' (copied from the table `items`
---during this start of ox_inventory: the players get it after the next restart), 'missing'. nil = unknown (no
---inventory started, export error). qb-inventory: 'missing' (Fw.installItems answers item_exists when it is known).
---@param name string
---@return string?
function Inv.itemState(name)
    if Inv.started() then
        local ok, data = pcall(function()
            return exports.ox_inventory:Items(name)
        end)
        if not ok then
            return nil
        end
        if type(data) ~= 'table' then
            return 'missing'
        end
        for i = 1, #SQL_ROW_KEYS do
            if data[SQL_ROW_KEYS[i]] ~= nil then
                return 'restart'
            end
        end
        return 'ready'
    end
    if GetResourceState('qb-inventory') == 'started' then
        return 'missing' -- TODO(port): read the shared items of QBCore
    end
    return nil
end

local imageHook = nil ---@type any id of our createItem hook
local itemImages = {} ---@type table<string, string> item name -> nui:// address

---Picture of each created item of this list (ox_inventory createItem hook: metadata.imageurl, never over a picture
---already set). ONE hook, set again when the list changes or ox_inventory restarted (its hooks are dropped).
---@param map table<string, string> item name -> nui:// address of one of our pictures (Inv.imageUrl)
---@return boolean
function Inv.setItemImages(map)
    if imageHook and Inv.started() then
        pcall(function()
            exports.ox_inventory:removeHooks(imageHook)
        end)
    end
    imageHook = nil
    itemImages = map
    local filter = {}
    for name in pairs(map) do
        filter[name] = true
    end
    if next(filter) == nil or not Inv.started() then
        return next(filter) == nil
    end
    local ok, id = pcall(function()
        return exports.ox_inventory:registerHook('createItem', function(payload)
            -- an error here keeps the item as it is (createItem cannot refuse): never a broken creation
            local fine, metadata = pcall(function()
                local item = type(payload) == 'table' and payload.item or nil
                local url = type(item) == 'table' and itemImages[item.name] or nil
                local meta = type(payload.metadata) == 'table' and payload.metadata or {}
                if url and meta.imageurl == nil and meta.image == nil then
                    meta.imageurl = url
                    return meta
                end
            end)
            return fine and metadata or nil
        end, { itemFilter = filter })
    end)
    imageHook = ok and id or nil
    return imageHook ~= nil
end

---Can a plate change be followed by this inventory? ox_inventory (keys and trunk storage): yes; no inventory: yes
---(nothing of ours to move); qb-inventory: not yet (TODO(port): setMetadata and moveStash for qb-inventory), the
---export ChangePlate answers 'unsupported' there.
---@return boolean
function Inv.plateMoveSupported()
    return Inv.started() or GetResourceState('qb-inventory') ~= 'started'
end
