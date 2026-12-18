-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Charging stations of electric vehicles. The game has none: this resource places its own ones at the positions of
-- the settings (Stations.chargers: factory list, « Placer ici » in /disdev). Each one is a local object of this client
-- (never a network entity), created only while the player is within K.CHARGER_STREAM_RADIUS (lib.points) and deleted
-- when he leaves. Options of ox_target (official API: addLocalEntity, addModel): « Prendre le câble » /
-- « Raccrocher le câble »; the cable in the hand, its rope and the charge itself are those of the pumps
-- (client/fuel_pump.lua, kind 'charger'). Each position has two objects: the charger with its plug and cable hung
-- on its side (K.CHARGER_MODEL) and the same without them (K.CHARGER_EMPTY_MODEL), shown while somebody holds its
-- plug or plugged it into a vehicle (the cable is then the rope of client/fuel_pump.lua). Chargers placed by a map:
-- their models (Stations.extraChargers, K.CHARGER_MODELS) get the same options.
local FuelChargers = DisDev.module('FuelChargers')
local FuelPump = DisDev.module('FuelPump')
local TargetOptions = DisDev.module('TargetOptions')
local K = DisDev.module('K')

local ICON_TAKE, ICON_HANG = 'fa-solid fa-plug', 'fa-solid fa-plug-circle-xmark'

local points = {} ---@type table[] lib.points of the positions
local objects = {} ---@type table<integer, table> point index -> { full, empty } objects placed
local models = {} ---@type (string|integer)[] map models the options were added to
local shownKey = nil ---@type string? positions and models now in use

---@param entity integer
---@return boolean
local function hangHere(entity)
    local held = FuelPump.pump()
    return held ~= nil
        and FuelPump.holding()
        and FuelPump.kind() == 'charger'
        and #(GetEntityCoords(entity) - held) < 2.0
end

---@return table[]
local function options()
    return {
        {
            name = K.EVENT .. 'charger_take',
            actionId = 'charger_take', -- DisDev fork: the key chosen by the player
            label = locale('target_charger_take'),
            icon = ICON_TAKE,
            distance = K.PUMP_REACH,
            canInteract = function()
                return DisDev.C.fuel and not FuelPump.pump() and not cache.vehicle and not FuelPump.holdingCan()
            end,
            onSelect = function(data)
                FuelPump.take(data, 'charger')
            end,
        },
        {
            name = K.EVENT .. 'charger_hang',
            label = locale('target_charger_hang'),
            icon = ICON_HANG,
            distance = K.PUMP_REACH,
            canInteract = hangHere,
            onSelect = FuelPump.hang,
        },
    }
end

---Object of one of our chargers at this point (the cable leaves it), 0 when none is placed here.
---@param at vector3
---@return integer
function FuelChargers.objectAt(at)
    for _, pair in pairs(objects) do
        local object = FuelPump.inUse(GetEntityCoords(pair.full)) and pair.empty or pair.full
        if DoesEntityExist(object) and #(GetEntityCoords(object) - at) <= 1.0 then
            return object
        end
    end
    return 0
end

---Shows the charger with or without its plug (somebody holds it or plugged it into a vehicle).
---@param pair table { full, empty }
local function show(pair)
    local used = FuelPump.inUse(GetEntityCoords(pair.full))
    SetEntityVisible(pair.full, not used, false)
    SetEntityCollision(pair.full, not used, true)
    SetEntityVisible(pair.empty, used, false)
    SetEntityCollision(pair.empty, used, true)
end

---The plug of the charger at this point was taken, plugged or hung up (this player or another one).
---@param at vector3
function FuelChargers.update(at)
    for _, pair in pairs(objects) do
        if #(GetEntityCoords(pair.full) - at) <= 1.0 then
            show(pair)
        end
    end
end

---Models of the chargers placed by a map.
---@return (string|integer)[]
local function mapModels()
    local list = {}
    for _, name in ipairs(K.CHARGER_MODELS) do
        list[#list + 1] = name
    end
    for _, name in ipairs(DisDev.C.extraChargers) do
        list[#list + 1] = name
    end
    return list
end
FuelChargers.mapModels = mapModels

---@param index integer
---@param c table { x, y, z, h }
local function place(index, c)
    if objects[index] then
        return
    end
    local pair = {}
    for _, kind in ipairs({ 'full', 'empty' }) do
        local hash = joaat(kind == 'full' and K.CHARGER_MODEL or K.CHARGER_EMPTY_MODEL)
        if not lib.requestModel(hash, 5000) then
            return
        end
        local object = CreateObjectNoOffset(hash, c.x, c.y, c.z, false, false, false) -- local: never networked
        SetModelAsNoLongerNeeded(hash)
        if object == 0 then
            return
        end
        SetEntityHeading(object, c.h) -- z of the settings = the ground (factory: base of the air unit of the game)
        FreezeEntityPosition(object, true)
        pair[kind] = object
    end
    if objects[index] then
        DeleteEntity(pair.full)
        DeleteEntity(pair.empty)
        return -- placed meanwhile (the models loaded while the player came back)
    end
    objects[index] = pair
    show(pair)
    exports.ox_target:addLocalEntity({ pair.full, pair.empty }, options())
end

---@param index integer
local function unplace(index)
    local pair = objects[index]
    objects[index] = nil
    if not pair then
        return
    end
    if GetResourceState('ox_target') == 'started' then
        pcall(function()
            exports.ox_target:removeLocalEntity({ pair.full, pair.empty }, TargetOptions.namesOf(options()))
        end)
    end
    for _, object in pairs(pair) do
        if DoesEntityExist(object) then
            DeleteEntity(object)
        end
    end
end

local function clear()
    for i = 1, #points do
        points[i]:remove()
    end
    points = {}
    for index in pairs(objects) do
        unplace(index)
    end
    if models[1] then
        TargetOptions.removeModel(models, TargetOptions.namesOf(options()))
    end
    models = {}
end

---Fingerprint of what is placed (nothing is rebuilt when the settings change something else).
---@return string
local function keyOf()
    local c = DisDev.C
    if not c.fuel then
        return ''
    end
    local parts = { table.concat(mapModels(), ',') }
    for _, p in ipairs(c.chargers) do
        parts[#parts + 1] = ('%.2f,%.2f,%.2f,%.1f'):format(p.x, p.y, p.z, p.h)
    end
    return table.concat(parts, ';')
end

---Places the chargers of the settings (again when they changed; ox_target restarted: force).
---@param force boolean?
function FuelChargers.refresh(force)
    local key = keyOf()
    if key == shownKey and not force then
        return
    end
    clear()
    shownKey = key
    if key == '' then
        return
    end
    for index, c in ipairs(DisDev.C.chargers) do
        points[#points + 1] = lib.points.new({
            coords = vec3(c.x, c.y, c.z),
            distance = K.CHARGER_STREAM_RADIUS,
            onEnter = function()
                place(index, c)
            end,
            onExit = function()
                unplace(index)
            end,
        })
    end
    models = mapModels()
    if models[1] then
        exports.ox_target:addModel(models, options())
    end
end

---Resource stop: every charger and option removed.
function FuelChargers.stop()
    clear()
    shownKey = nil
end
