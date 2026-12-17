-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Layout of the lids of a model, read once per model: where its trunk is (back, front, both, none), where its engine
-- lid is, which door of the game opens each of them, and whether a person fits in its trunk.
--   1. the table of the settings (shared/vehicle_layouts.lua + Trunk.models) when it has a line for the model;
--   2. else the bones: the « boot » lid is the trunk and the « bonnet » lid the engine, each at the end where its bone
--      is (a « boot » at the front = trunk of a rear engine car, a « bonnet » at the back = engine at the back).
-- Lids: door 5 (« boot ») and door 4 (« bonnet »), each at its own end. The engine takes the lid at its end first
-- (the bonnet before the boot), then each trunk end takes what is left there (the boot before the bonnet). A trunk
-- end without a lid still has its storage when the table names it (no lid the game can open, e.g. coquette2).
local Layout = DisDev.module('VehicleLayout')
local Bones = DisDev.module('VehicleBones')
local Layouts = DisDev.module('Layouts')
local K = DisDev.module('K')

local cache = {} ---@type table<integer, table> model -> layout (emptied when the settings change)
local cacheOf = nil ---@type table? layouts table the cache was built with

local TRUNK_CLASS = {}
for _, class in ipairs(K.TRUNK_CLASSES) do
    TRUNK_CLASS[class] = true
end
local ENDS = { rear = { 'rear' }, front = { 'front' }, both = { 'front', 'rear' }, none = {} }

---A lid of the game at one end: its door index and the end its bone is at, nil when the door does not exist.
---@param entity integer
---@param door integer
---@param bone string
---@return table?
local function lidOf(entity, door, bone)
    if not GetIsDoorValid(entity, door) then
        return nil
    end
    local side = Bones.side(entity, bone)
    return side and { door = door, side = side } or nil
end

---@param entity integer
---@return table layout { trunk = { rear?, front? = { door? } }, hood = { side, door? }?, climb, stash, class }
local function read(entity)
    local model = GetEntityModel(entity)
    local class = GetVehicleClass(entity)
    local line = Layouts.find(DisDev.C.layouts, model) or {}
    local boot, bonnet = lidOf(entity, K.BOOT_DOOR, K.BOOT_BONE), lidOf(entity, K.BONNET_DOOR, K.BONNET_BONE)

    local trunkEnds
    if line.trunk then
        trunkEnds = ENDS[line.trunk]
    elseif boot and TRUNK_CLASS[class] then
        trunkEnds = { boot.side }
    else
        trunkEnds = {}
    end
    local hoodSide
    if line.hood then
        hoodSide = line.hood ~= 'none' and line.hood or nil
    else
        hoodSide = bonnet and bonnet.side or nil
    end

    local free = { bonnet, boot } -- the engine prefers the bonnet, the trunk the boot
    local function take(side, order)
        for _, i in ipairs(order) do
            local lid = free[i]
            if lid and lid.side == side then
                free[i] = nil
                return lid.door
            end
        end
        return nil
    end
    local layout = {
        trunk = {},
        climb = line.climb ~= false,
        stash = line.trunk ~= nil and line.trunk ~= 'none',
        class = class,
    }
    if hoodSide then
        layout.hood = { side = hoodSide, door = take(hoodSide, { 1, 2 }) }
    end
    for _, side in ipairs(trunkEnds) do
        layout.trunk[side] = { door = take(side, { 2, 1 }) }
    end
    return layout
end

---Layout of the model of this vehicle (kept per model; read again after a change of the settings).
---@param entity integer
---@return table
function Layout.of(entity)
    local layouts = DisDev.C.layouts
    if cacheOf ~= layouts then
        cache, cacheOf = {}, layouts
    end
    local model = GetEntityModel(entity)
    local layout = cache[model]
    if not layout then
        layout = read(entity)
        cache[model] = layout
    end
    return layout
end

---The trunk at this end of the vehicle, nil when there is none.
---@param entity integer
---@param side string 'rear' | 'front'
---@return { door: integer? }?
function Layout.trunk(entity, side)
    return Layout.of(entity).trunk[side]
end

---The door of the game that opens the trunk at this end (4 or 5), nil when no lid opens there.
---@param entity integer
---@param side string
---@return integer?
function Layout.trunkDoor(entity, side)
    local t = Layout.trunk(entity, side)
    return t and t.door or nil
end

---The door of the engine lid when it is at this end, nil otherwise.
---@param entity integer
---@param side string
---@return integer?
function Layout.hoodDoor(entity, side)
    local h = Layout.of(entity).hood
    return h and h.side == side and h.door or nil
end
