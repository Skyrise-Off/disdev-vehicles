-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Pumps: options on the 7 pump models of the game (+ the models added in the settings), the nozzle in the hand with its
-- hose (a rope of the game from the pump to the hand), drawn for the players within 50 m from their player state
-- (written by the server), and the blips of the stations. At rest nothing runs: a watch every 500 ms only while this
-- player holds a nozzle, one every second only while somebody near holds one.
local FuelPump = DisDev.module('FuelPump')
local FuelRefuel = DisDev.module('FuelRefuel')
local Rules = DisDev.module('FuelRules')
local TargetOptions = DisDev.module('TargetOptions')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local NOZZLE_OFFSET = { pos = vec3(0.11, 0.02, 0.02), rot = vec3(-80.0, -90.0, 15.0) } -- to tune in game
local HOSE_HEIGHT = 1.0 -- the hose leaves the pump at this height when its object is not found
local WATCH_MS, OTHERS_MS = 500, 1000
local ICON_TAKE, ICON_HANG, ICON_CAN, ICON_FILL =
    'fa-solid fa-gas-pump', 'fa-solid fa-gas-pump', 'fa-solid fa-cart-shopping', 'fa-solid fa-fill-drip'

local mine = nil ---@type table? { pump: vector3, prop: integer?, rope: integer? }
local others = {} ---@type table<integer, table> server id -> { pump: vector3, prop?, rope?, ped? }
local othersWatch = false
local blips = {} ---@type integer[]
local models = {} ---@type (string|integer)[] models the options were added to

---@param name string
---@return integer hash
local function loadModel(name)
    local hash = joaat(name)
    if not HasModelLoaded(hash) then
        lib.requestModel(hash, 5000)
    end
    return hash
end

---@return boolean
local function ropeTextures()
    if RopeAreTexturesLoaded() then
        return true
    end
    RopeLoadTextures()
    local deadline = GetGameTimer() + 3000
    while not RopeAreTexturesLoaded() and GetGameTimer() < deadline do
        Wait(50)
    end
    return RopeAreTexturesLoaded()
end

---Pump models: the 7 of the game, then the models added in the settings.
---@return string[]
local function pumpModels()
    local list = {}
    for _, name in ipairs(K.PUMP_MODELS) do
        list[#list + 1] = name
    end
    for _, name in ipairs(DisDev.C.extraPumps) do
        list[#list + 1] = name
    end
    return list
end

---The pump object of the map at these coordinates (each client has its own), 0 when not found.
---@param pump vector3
---@return integer
local function pumpObject(pump)
    for _, name in ipairs(pumpModels()) do
        local object = GetClosestObjectOfType(pump.x, pump.y, pump.z, 1.5, joaat(name), false, false, false)
        if object ~= 0 then
            return object
        end
    end
    return 0
end

---Nozzle in the hand of this ped + hose from the pump (local entities of this client).
---@param ped integer
---@param pump vector3
---@return integer? prop
---@return integer? rope
local function draw(ped, pump)
    local hash = loadModel(K.NOZZLE_MODEL)
    local c = GetEntityCoords(ped)
    local prop = CreateObject(hash, c.x, c.y, c.z, false, true, false)
    SetModelAsNoLongerNeeded(hash)
    if prop == 0 then
        return nil, nil
    end
    AttachEntityToEntity(
        prop,
        ped,
        GetPedBoneIndex(ped, K.NOZZLE_BONE),
        NOZZLE_OFFSET.pos.x,
        NOZZLE_OFFSET.pos.y,
        NOZZLE_OFFSET.pos.z,
        NOZZLE_OFFSET.rot.x,
        NOZZLE_OFFSET.rot.y,
        NOZZLE_OFFSET.rot.z,
        true,
        true,
        false,
        true,
        1,
        true
    )
    local rope = nil
    local object = pumpObject(pump)
    if object ~= 0 and ropeTextures() then
        local p = GetEntityCoords(object)
        rope = AddRope(
            p.x,
            p.y,
            p.z + HOSE_HEIGHT,
            0.0,
            0.0,
            0.0,
            K.HOSE_LENGTH,
            1,
            K.HOSE_LENGTH,
            0.5,
            1.0,
            false,
            false,
            false,
            1.0,
            false
        )
        if rope and rope ~= 0 then
            local n = GetEntityCoords(prop)
            ---@diagnostic disable: param-type-mismatch
            AttachEntitiesToRope(
                rope,
                object,
                prop,
                p.x,
                p.y,
                p.z + HOSE_HEIGHT,
                n.x,
                n.y,
                n.z,
                K.HOSE_LENGTH,
                false,
                false,
                nil,
                nil
            )
            ---@diagnostic enable: param-type-mismatch
        else
            rope = nil
        end
    end
    return prop, rope
end

---@param prop integer?
---@param rope integer?
local function erase(prop, rope)
    if rope and DoesRopeExist(rope) then
        DeleteRope(rope)
    end
    if prop and DoesEntityExist(prop) then
        DeleteEntity(prop)
    end
    if #GetAllRopes() == 0 then
        RopeUnloadTextures()
    end
end

---@return boolean
function FuelPump.holding()
    return mine ~= nil
end

---@return vector3? pump of the nozzle held
function FuelPump.pump()
    return mine and mine.pump
end

---The nozzle goes back (server answer, order of the server, resource stop).
---@param reason string? locale key
local function drop(reason)
    if not mine then
        return
    end
    local m = mine
    mine = nil
    erase(m.prop, m.rope)
    if reason and DisDev.isKey(reason) then
        Fw.notify(locale(reason), 'inform')
    end
end
FuelPump.drop = drop

local function watch()
    CreateThread(function()
        while mine do
            Wait(WATCH_MS)
            if mine then
                local far = #(GetEntityCoords(cache.ped) - mine.pump) > K.HOSE_LENGTH
                if far or cache.vehicle or IsEntityDead(cache.ped) then
                    lib.callback(K.EVENT .. 'pump:hang', false, function() end)
                    drop('fuel_nozzle_back')
                end
            end
        end
    end)
end

---@param data table option data of ox_target
local function take(data)
    local pump = GetEntityCoords(data.entity)
    local ok, err = lib.callback.await(K.EVENT .. 'pump:take', false, pump)
    if not ok then
        Fw.notify(DisDev.text(err), 'error')
        return
    end
    drop()
    local prop, rope = draw(cache.ped, pump)
    mine = { pump = pump, prop = prop, rope = rope }
    watch()
end

local function hang()
    lib.callback.await(K.EVENT .. 'pump:hang', false)
    drop()
end

local CAN_HASH = joaat(K.CAN_WEAPON)

---@return boolean
local function holdingCan()
    return GetSelectedPedWeapon(cache.ped) == CAN_HASH
end
FuelPump.holdingCan = holdingCan

---@param data table
local function buyCan(data)
    local ok, result, arg = lib.callback.await(K.EVENT .. 'can:buy', false, GetEntityCoords(data.entity))
    if not ok then
        Fw.notify(DisDev.text(result, arg), 'error')
        return
    end
    Fw.notify(locale('can_bought', Rules.moneyText(tonumber(result) or 0)), 'success')
end

---@return table[]
local function options()
    return {
        {
            name = K.EVENT .. 'pump_take',
            actionId = 'pump_take', -- DisDev fork: the key chosen by the player
            label = locale('target_pump_take'),
            icon = ICON_TAKE,
            distance = K.PUMP_REACH,
            canInteract = function()
                return DisDev.C.fuel and not mine and not cache.vehicle and not holdingCan()
            end,
            onSelect = take,
        },
        {
            name = K.EVENT .. 'pump_hang',
            label = locale('target_pump_hang'),
            icon = ICON_HANG,
            distance = K.PUMP_REACH,
            canInteract = function(entity)
                return mine ~= nil and #(GetEntityCoords(entity) - mine.pump) < 2.0
            end,
            onSelect = hang,
        },
        {
            name = K.EVENT .. 'can_buy',
            label = locale('target_can_buy'),
            icon = ICON_CAN,
            distance = K.PUMP_REACH,
            canInteract = function()
                return DisDev.C.fuel and DisDev.C.cans and not cache.vehicle and not holdingCan()
            end,
            onSelect = buyCan,
        },
        {
            name = K.EVENT .. 'can_fill',
            label = locale('target_can_fill'),
            icon = ICON_FILL,
            distance = K.PUMP_REACH,
            canInteract = function()
                return DisDev.C.fuel and DisDev.C.cans and not cache.vehicle and not mine and holdingCan()
            end,
            onSelect = function(data)
                FuelRefuel.fillCan(data.entity)
            end,
        },
    }
end

---Options on the pump models (official API: exports.ox_target:addModel).
function FuelPump.addOptions()
    FuelPump.removeOptions()
    models = pumpModels()
    exports.ox_target:addModel(models, options())
end

function FuelPump.removeOptions()
    if models[1] then
        TargetOptions.removeModel(models, TargetOptions.namesOf(options()))
    end
    models = {}
end

---------------------------------------------------------------- the nozzles of the other players

---@param id integer server id
local function eraseOther(id)
    local o = others[id]
    if o and (o.prop or o.rope) then
        erase(o.prop, o.rope)
        o.prop, o.rope, o.ped = nil, nil, nil
    end
end

local function watchOthers()
    if othersWatch then
        return
    end
    othersWatch = true
    CreateThread(function()
        while next(others) do
            local here = GetEntityCoords(cache.ped)
            for id, o in pairs(others) do
                local player = GetPlayerFromServerId(id)
                local ped = player ~= -1 and GetPlayerPed(player) or 0
                local near = ped ~= 0 and #(GetEntityCoords(ped) - here) <= K.NOZZLE_DRAW_RADIUS
                if near and (not o.prop or o.ped ~= ped) then
                    eraseOther(id)
                    o.prop, o.rope = draw(ped, o.pump)
                    o.ped = ped
                elseif not near and o.prop then
                    eraseOther(id)
                end
            end
            Wait(OTHERS_MS)
        end
        othersWatch = false
    end)
end

---@diagnostic disable-next-line: param-type-mismatch
AddStateBagChangeHandler(K.STATE_NOZZLE, nil, function(bagName, _, value)
    local player = GetPlayerFromStateBagName(bagName)
    if player == 0 or player == cache.playerId then
        return
    end
    local id = GetPlayerServerId(player)
    eraseOther(id)
    others[id] = nil
    if
        type(value) == 'table'
        and type(value.x) == 'number'
        and type(value.y) == 'number'
        and type(value.z) == 'number'
    then
        others[id] = { pump = vec3(value.x, value.y, value.z) }
        watchOthers()
    end
end)

---------------------------------------------------------------- blips

---Fingerprint of what the blips show (nothing is redrawn when the settings change something else).
---@return string
local function blipsKey()
    local c = DisDev.C
    if not (c.fuel and c.blips) then
        return ''
    end
    local parts = {}
    for i, s in ipairs(c.stations) do
        parts[i] = ('%.1f,%.1f'):format(s.x, s.y)
    end
    return table.concat(parts, ';')
end
local shownBlips = nil ---@type string?

---@param force boolean? redraw even when nothing changed
function FuelPump.refreshBlips(force)
    local key = blipsKey()
    if key == shownBlips and not force then
        return
    end
    shownBlips = key
    for i = 1, #blips do
        local blip = blips[i]
        if DoesBlipExist(blip) then
            RemoveBlip(blip)
        end
    end
    blips = {}
    local c = DisDev.C
    if not (c.fuel and c.blips) then
        return
    end
    for _, s in ipairs(c.stations) do
        local blip = AddBlipForCoord(s.x, s.y, s.z)
        SetBlipSprite(blip, 361) -- radar_jerry_can
        SetBlipScale(blip, 0.6)
        SetBlipColour(blip, 1)
        SetBlipAsShortRange(blip, true)
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentSubstringPlayerName(locale('blip_station'))
        EndTextCommandSetBlipName(blip)
        blips[#blips + 1] = blip
    end
end

---Resource stop: nozzles, hoses and blips removed.
function FuelPump.stop()
    drop()
    for id in pairs(others) do
        eraseOther(id)
    end
    others = {}
    for i = 1, #blips do
        if DoesBlipExist(blips[i]) then
            RemoveBlip(blips[i])
        end
    end
    blips = {}
    shownBlips = nil
end
