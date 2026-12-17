-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- =====================================================================================================================
-- CLIENT BRIDGE — DisDev.module('Fw') (display only: the server checks everything).
-- | Function                  | What it does                                                        |
-- |---------------------------|---------------------------------------------------------------------|
-- | notify(text, kind?)       | notification of disdev_core when it runs, else of ox_lib            |
-- | setHudVisible(visible)    | HUD of the framework through disdev_core (nothing without it)       |
-- | tabletOpen() / closeTablet() | DisDev Tablet, only when it runs (optional link)                 |
-- | openTrunkStorage(entity, door) | storage of the trunk in ox_inventory (its own trunk inventory) |
-- | onInventoryChange(fn)     | fn(changes) after a change of the inventory, fn(nil) after a character load |
-- | keySlots(item)            | { { slot, count, metadata } } of the key item (display cache only), nil = unreadable |
-- =====================================================================================================================
local Fw = DisDev.module('Fw')

---@param name string
---@return boolean
local function started(name)
    return GetResourceState(name) == 'started'
end

---@param text string
---@param kind? string 'success' | 'error' | 'inform'
function Fw.notify(text, kind)
    if started('disdev_core') then
        local ok = pcall(function()
            exports.disdev_core:Notify(text, kind or 'inform')
        end)
        if ok then
            return
        end
    end
    ---@diagnostic disable-next-line: assign-type-mismatch
    lib.notify({ description = text, type = kind or 'inform' }) -- 'inform' is a type of ox_lib (its stub lacks it)
end

---@param visible boolean
function Fw.setHudVisible(visible)
    if not started('disdev_core') then
        return
    end
    pcall(function()
        exports.disdev_core:SetHudVisible(visible == true)
    end)
end

---@return boolean
function Fw.tabletOpen()
    if not started('disdev_tablet') then
        return false
    end
    local ok, open = pcall(function()
        return exports.disdev_tablet:IsOpen()
    end)
    return ok and open == true
end

function Fw.closeTablet()
    if not started('disdev_tablet') then
        return
    end
    pcall(function()
        exports.disdev_tablet:Close()
    end)
end

---Opens the trunk storage of ox_inventory (its own inventory `trunk<plate>`, its weight and slots). ox_inventory
---checks the lock and the distance, our hook checks our lock and the open lid (server/trunk_actions.lua).
---@param entity integer
---@param door integer|integer[] door(s) ox_inventory closes when the storage closes
---@return boolean
function Fw.openTrunkStorage(entity, door)
    if not started('ox_inventory') then
        return false
    end
    local ok, opened = pcall(function()
        return exports.ox_inventory:openInventory('trunk', {
            netid = NetworkGetNetworkIdFromEntity(entity),
            entityid = entity,
            door = door,
        })
    end)
    return ok and opened == true
end

---Slots of the key item in the inventory of this player (display cache of the key options: the server reads the
---inventory itself at every action). nil = unreadable. qb-inventory: porting phase (TODO port: PlayerData.items).
---@param item string
---@return table[]?
function Fw.keySlots(item)
    if not started('ox_inventory') then
        return nil
    end
    local ok, slots = pcall(function()
        return exports.ox_inventory:Search('slots', item)
    end)
    if not ok or type(slots) ~= 'table' then
        return nil
    end
    local out = {}
    for _, v in pairs(slots) do
        if type(v) == 'table' and type(v.metadata) == 'table' then
            out[#out + 1] = { slot = math.tointeger(v.slot), count = tonumber(v.count) or 0, metadata = v.metadata }
        end
    end
    return out
end

---Calls fn(changes) after a change of the inventory of this player (changes = changed slots of ox_inventory) or
---fn(nil) after a character load (display caches).
---TODO port: QBCore:Client:OnPlayerLoaded / QBCore:Player:SetPlayerData, qbx_core equivalents.
---@param fn function
function Fw.onInventoryChange(fn)
    AddEventHandler('ox_inventory:updateInventory', function(changes)
        fn(changes)
    end)
    RegisterNetEvent('esx:playerLoaded', function()
        fn()
    end)
end
