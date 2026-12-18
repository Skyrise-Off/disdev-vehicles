-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Pumps: options on the 7 pump models of the game (+ the models added in the settings), the nozzle in the hand (or
-- plugged into a vehicle while it fills) with its hose, drawn for the players within 50 m from their player state
-- (written by the server), and the blips of the stations. The charging stations (client/fuel_chargers.lua) use the
-- same hand and hose with kind 'charger': the cable charges electric vehicles only, the nozzle the others.
-- Hose (fixes of 18/12): a rope of the game of type K.HOSE_ROPE_TYPE (64 vertices: smooth; type 1 had 4: angles, jumps)
-- whose length follows the distance (it was made 8 m long at once: piled up, through the ground, swinging), made
-- again when its pump object is placed again (our chargers come and go with the streaming radius: the rope hung on a
-- deleted object), and 5 m long like a real hose: past it, the nozzle goes back to the pump with a message.
-- At rest nothing runs: a watch every K.HOSE_FOLLOW_MS only while this player holds or plugged a nozzle, or while
-- another player holds or plugged one (made / removed within 50 m once a second).
local FuelPump = DisDev.module('FuelPump')
local FuelRefuel = DisDev.module('FuelRefuel')
local FuelChargers = DisDev.module('FuelChargers')
local Rules = DisDev.module('FuelRules')
local TargetOptions = DisDev.module('TargetOptions')
local Bones = DisDev.module('VehicleBones')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local CAP_BONES = { 'petroltank', 'petroltank_l', 'petroltank_r' }
local CAP_FALLBACK = vec3(0.0, 0.25, 0.5) -- back left quarter (ratio of the model dimensions), like client/fuel_refuel
local NOZZLE_OFFSET = { pos = vec3(0.11, 0.02, 0.02), rot = vec3(-80.0, -90.0, 15.0) } -- to tune in game
local HOSE_HEIGHT = 1.0 -- the hose leaves the pump (or charger) at this height above its origin
local OTHERS_LOOK_MS = 1000 -- the nozzles of the other players are made / removed once a second
local ICON_TAKE, ICON_HANG, ICON_CAN, ICON_FILL =
    'fa-solid fa-gas-pump', 'fa-solid fa-gas-pump', 'fa-solid fa-cart-shopping', 'fa-solid fa-fill-drip'

local mine = nil ---@type table? { pump: vector3, kind: string, hand: table }
local others = {} ---@type table<integer, table> server id -> { pump: vector3, kind: string, hand?: table, ped? }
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

---The pump (or charger) object at these coordinates (each client has its own), 0 when not found.
---@param pump vector3
---@param kind string 'pump' | 'charger'
---@return integer
local function pumpObject(pump, kind)
    if kind == 'charger' then
        local placed = FuelChargers.objectAt(pump)
        if placed ~= 0 then
            return placed
        end
    end
    for _, name in ipairs(kind == 'charger' and FuelChargers.mapModels() or pumpModels()) do
        local object = GetClosestObjectOfType(pump.x, pump.y, pump.z, 1.5, joaat(name), false, false, false)
        if object ~= 0 then
            return object
        end
    end
    return 0
end

---Length of the hose between these two points: the distance plus a little slack (a hose hangs a bit, it never lies
---on the ground: the rope of the game has no collision), never more than the hose.
---@param from vector3
---@param to vector3
---@return number
local function hoseLength(from, to)
    local d = #(from - to)
    return math.max(K.HOSE_MIN, math.min(K.HOSE_LENGTH + K.HOSE_SPARE, d * K.HOSE_SLACK + K.HOSE_EXTRA))
end
FuelPump.hoseLength = hoseLength

---The filler cap (or charging socket) of a vehicle: its bone, else the back left quarter of the model (same point as
---the options of client/fuel_refuel.lua).
---@param vehicle integer
---@return integer bone index (-1 = none: the offset is from the origin)
---@return vector3 offset
local function capOf(vehicle)
    for _, name in ipairs(CAP_BONES) do
        local bone = Bones.index(vehicle, name)
        if bone ~= -1 then
            return bone, vec3(0.0, 0.0, 0.0)
        end
    end
    local min, max = GetModelDimensions(GetEntityModel(vehicle))
    return -1, vec3(min.x, min.y + (max.y - min.y) * CAP_FALLBACK.y, min.z + (max.z - min.z) * CAP_FALLBACK.z)
end

---Where the hose leaves the pump object: the support of the plug on our chargers (K.CHARGER_PLUG_PARKED), else
---HOSE_HEIGHT above the origin of the object (pumps of the game, chargers of a map).
---@param object integer
---@return vector3
local function hoseStart(object)
    local model = GetEntityModel(object)
    if model == joaat(K.CHARGER_MODEL) or model == joaat(K.CHARGER_EMPTY_MODEL) then
        local at = K.CHARGER_PLUG_PARKED
        return GetOffsetFromEntityInWorldCoords(object, at.x, at.y, at.z)
    end
    local p = GetEntityCoords(object)
    return vec3(p.x, p.y, p.z + HOSE_HEIGHT)
end

---Hose from the pump (or charger) object to the nozzle. Rope K.HOSE_ROPE_TYPE (64 vertices: a smooth curve; the old
---type 1 had 4, the hose made angles and jumped), as long as the distance (see hoseLength).
---@param hand table { prop, object?, rope?, length? }
local function attachHose(hand)
    local object = hand.object
    if not object or object == 0 or not hand.prop or not ropeTextures() then
        return
    end
    local from = hoseStart(object)
    local n = GetEntityCoords(hand.prop)
    local length = hoseLength(from, n)
    local rope = AddRope(
        from.x,
        from.y,
        from.z,
        0.0,
        0.0,
        0.0,
        K.HOSE_LENGTH + K.HOSE_SPARE, -- max length: the nozzle goes back (hand) or is torn off (vehicle) before
        K.HOSE_ROPE_TYPE,
        length,
        K.HOSE_MIN,
        1.0,
        false,
        false, -- no collision: with the car body it shakes; the length keeps it off the ground
        false,
        1.0,
        false
    )
    if not rope or rope == 0 then
        return
    end
    ---@diagnostic disable: param-type-mismatch
    AttachEntitiesToRope(rope, object, hand.prop, from.x, from.y, from.z, n.x, n.y, n.z, length, false, false, nil, nil)
    ---@diagnostic enable: param-type-mismatch
    hand.rope, hand.length = rope, length
end

---@param hand table?
local function eraseRope(hand)
    if hand and hand.rope then
        if DoesRopeExist(hand.rope) then
            DeleteRope(hand.rope)
        end
        hand.rope = nil
    end
end

---@param hand table?
local function erase(hand)
    if not hand then
        return
    end
    eraseRope(hand)
    if hand.prop and DoesEntityExist(hand.prop) then
        DeleteEntity(hand.prop)
    end
    hand.prop = nil
    if #GetAllRopes() == 0 then
        RopeUnloadTextures()
    end
end

---Puts the nozzle (or plug) in the left hand of a ped, or into the filler cap of a vehicle.
---@param prop integer
---@param holder integer ped or vehicle
---@param onVehicle boolean
---@param kind string 'pump' | 'charger'
local function attachProp(prop, holder, onVehicle, kind)
    DetachEntity(prop, false, false)
    if onVehicle then
        local bone, at = capOf(holder)
        local r = K.PLUG_ROT
        AttachEntityToEntity(
            prop,
            holder,
            math.max(bone, 0),
            at.x,
            at.y,
            at.z,
            r.x,
            r.y,
            r.z,
            false,
            false,
            false,
            false,
            2,
            true
        )
        return
    end
    if kind == 'charger' then
        local h = K.CHARGER_HAND -- the plug in the right hand
        local bone = GetPedBoneIndex(holder, h.bone)
        AttachEntityToEntity(prop, holder, bone, h.x, h.y, h.z, h.rx, h.ry, h.rz, true, true, false, true, 1, true)
        return
    end
    local pos, rot = NOZZLE_OFFSET.pos, NOZZLE_OFFSET.rot
    local bone = GetPedBoneIndex(holder, K.NOZZLE_BONE)
    AttachEntityToEntity(prop, holder, bone, pos.x, pos.y, pos.z, rot.x, rot.y, rot.z, true, true, false, true, 1, true)
end

---Nozzle (or charging plug) + hose from the pump (local entities of this client), held by a ped or plugged into a
---vehicle.
---@param holder integer ped or vehicle
---@param pump vector3
---@param kind string 'pump' | 'charger'
---@param onVehicle boolean
---@return table hand { prop?, object, rope?, length?, holder, onVehicle }
local function draw(holder, pump, kind, onVehicle)
    local hand = { object = pumpObject(pump, kind), holder = holder, onVehicle = onVehicle, kind = kind }
    local hash = loadModel(kind == 'charger' and K.CHARGER_PLUG_MODEL or K.NOZZLE_MODEL)
    local c = GetEntityCoords(holder)
    local prop = CreateObject(hash, c.x, c.y, c.z, false, true, false)
    SetModelAsNoLongerNeeded(hash)
    if prop == 0 then
        return hand
    end
    attachProp(prop, holder, onVehicle, kind)
    hand.prop = prop
    attachHose(hand)
    return hand
end

---Moves a drawn nozzle from the hand to a vehicle (plugged) or back; the hose is made again from its new end.
---@param hand table
---@param holder integer
---@param onVehicle boolean
local function move(hand, holder, onVehicle)
    hand.holder, hand.onVehicle = holder, onVehicle
    if not hand.prop or not DoesEntityExist(hand.prop) then
        return
    end
    attachProp(hand.prop, holder, onVehicle, hand.kind)
    eraseRope(hand)
    attachHose(hand)
end

---Keeps a hose right while it is drawn (every K.HOSE_FOLLOW_MS): its length follows the distance (a step only past
---K.HOSE_STEP, no shaking), and a hose whose object went away (charger placed again after a settings change, map
---object streamed again) or that could not be made yet (object not there) is made again.
---@param hand table
---@param pump vector3
---@param kind string
function FuelPump.follow(hand, pump, kind)
    if not hand.prop then
        return
    end
    local object = hand.object
    if not object or object == 0 or not DoesEntityExist(object) or (hand.rope and not DoesRopeExist(hand.rope)) then
        local now = pumpObject(pump, kind)
        if now ~= 0 then
            eraseRope(hand)
            hand.object = now
            attachHose(hand)
        end
        return
    end
    if not hand.rope then
        return
    end
    local length = hoseLength(hoseStart(object), GetEntityCoords(hand.prop))
    if math.abs(length - (hand.length or 0)) >= K.HOSE_STEP then
        RopeForceLength(hand.rope, length)
        hand.length = length
    end
end

---Does the hose of the nozzle held reach the filler cap of this vehicle?
---@param vehicle integer
---@return boolean
function FuelPump.reaches(vehicle)
    if not mine then
        return false
    end
    local bone, at = capOf(vehicle)
    local cap = bone ~= -1 and GetWorldPositionOfEntityBone(vehicle, bone)
        or GetOffsetFromEntityInWorldCoords(vehicle, at.x, at.y, at.z)
    return #(cap - mine.pump) <= K.HOSE_LENGTH
end

---Is the plug of the charger at this point held or plugged in (by this player or another one)?
---@param at vector3
---@return boolean
function FuelPump.inUse(at)
    if mine and mine.kind == 'charger' and #(mine.pump - at) <= 1.0 then
        return true
    end
    for _, o in pairs(others) do
        if o.kind == 'charger' and #(o.pump - at) <= 1.0 then
            return true
        end
    end
    return false
end

---@return boolean in the hand (not plugged into a vehicle)
function FuelPump.holding()
    return mine ~= nil and mine.vehicle == nil
end

---@return integer? vehicle the nozzle of this player is plugged into
function FuelPump.plugged()
    return mine and mine.vehicle
end

---@return vector3? pump of the nozzle held or plugged
function FuelPump.pump()
    return mine and mine.pump
end

---@return string? kind of what is held: 'pump' (nozzle) | 'charger' (cable), nil = nothing
function FuelPump.kind()
    return mine and mine.kind
end

---The nozzle goes back (server answer, order of the server, resource stop).
---@param reason string? locale key
local function drop(reason)
    if not mine then
        return
    end
    local m = mine
    mine = nil
    erase(m.hand)
    if m.kind == 'charger' then
        FuelChargers.update(m.pump) -- the plug back on the charger
    end
    if reason and DisDev.isKey(reason) then
        Fw.notify(locale(reason), 'inform')
    end
end
FuelPump.drop = drop

---The nozzle of this player went into this vehicle (the server started the session).
---@param vehicle integer
function FuelPump.plugInto(vehicle)
    if mine then
        mine.vehicle = vehicle
        move(mine.hand, vehicle, true)
    end
end

---« Débrancher » accepted: the nozzle back in the hand.
function FuelPump.unplugged()
    if mine then
        mine.vehicle = nil
        move(mine.hand, cache.ped, false)
    end
end

---The hand drops the nozzle when it goes past the hose (it goes back to the pump, with a message): the player is
---never pulled nor teleported. Plugged, the server watches the vehicle (torn off when it leaves).
local function watch()
    CreateThread(function()
        while mine do
            Wait(K.HOSE_FOLLOW_MS) -- only while this player holds or plugged a nozzle
            if mine then
                if not mine.vehicle then
                    local far = #(GetEntityCoords(cache.ped) - mine.pump) > K.HOSE_LENGTH
                    if far or cache.vehicle or IsEntityDead(cache.ped) then
                        lib.callback(K.EVENT .. 'pump:hang', false, function() end)
                        drop(far and 'fuel_hose_end' or 'fuel_nozzle_back')
                    end
                end
                if mine then
                    if mine.hand.holder ~= (mine.vehicle or cache.ped) then
                        move(mine.hand, mine.vehicle or cache.ped, mine.vehicle ~= nil) -- new ped (respawn, skin)
                    end
                    FuelPump.follow(mine.hand, mine.pump, mine.kind)
                end
            end
        end
    end)
end

---« Prendre le pistolet » / « Prendre le câble »: the card first (short animation), then the server checks the
---account and gives the nozzle.
---@param data table option data of ox_target
---@param kind? string 'pump' (default) | 'charger'
function FuelPump.take(data, kind)
    kind = kind == 'charger' and 'charger' or 'pump'
    local pump = GetEntityCoords(data.entity)
    TaskTurnPedToFaceEntity(cache.ped, data.entity, 600)
    local inserted = lib.progressBar({
        duration = K.CARD_MS,
        label = locale('fuel_card_progress'),
        canCancel = true,
        disable = { move = true, car = true, combat = true },
        anim = { dict = K.ANIM.card.dict, clip = K.ANIM.card.clip, flag = 48 },
    })
    if not inserted then
        return
    end
    local ok, err, arg = lib.callback.await(K.EVENT .. 'pump:take', false, pump, kind)
    if not ok then
        Fw.notify(DisDev.text(err, arg), 'error')
        return
    end
    drop()
    mine = { pump = pump, kind = kind }
    if kind == 'charger' then
        FuelChargers.update(pump) -- the charger without its plug: the cable is the rope from now
    end
    mine.hand = draw(cache.ped, pump, kind, false)
    watch()
end
local take = FuelPump.take

function FuelPump.hang()
    lib.callback.await(K.EVENT .. 'pump:hang', false)
    drop()
end
local hang = FuelPump.hang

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
                return mine ~= nil
                    and mine.kind == 'pump'
                    and not mine.vehicle
                    and #(GetEntityCoords(entity) - mine.pump) < 2.0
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
    if o and o.hand then
        erase(o.hand)
        o.hand = nil
    end
end

---Who holds the nozzle of another player now: the vehicle it is plugged into (when it exists here), else his ped.
---@param o table
---@param ped integer
---@return integer holder
---@return boolean onVehicle
local function holderOf(o, ped)
    if o.veh and NetworkDoesEntityExistWithNetworkId(o.veh) then
        local vehicle = NetworkGetEntityFromNetworkId(o.veh)
        if vehicle ~= 0 then
            return vehicle, true
        end
    end
    return ped, false
end

local function watchOthers()
    if othersWatch then
        return
    end
    othersWatch = true
    CreateThread(function()
        local nextLook = 0
        while next(others) do
            local look = GetGameTimer() >= nextLook
            if look then
                nextLook = GetGameTimer() + OTHERS_LOOK_MS
            end
            local here = GetEntityCoords(cache.ped)
            local drawn = false
            for id, o in pairs(others) do
                if look then
                    local player = GetPlayerFromServerId(id)
                    local ped = player ~= -1 and GetPlayerPed(player) or 0
                    local holder, onVehicle = holderOf(o, ped)
                    local near = holder ~= 0 and #(GetEntityCoords(holder) - here) <= K.NOZZLE_DRAW_RADIUS
                    if near and not o.hand then
                        o.hand = draw(holder, o.pump, o.kind, onVehicle)
                    elseif near and o.hand.holder ~= holder then
                        move(o.hand, holder, onVehicle) -- plugged in, unplugged, new ped
                    elseif not near and o.hand then
                        eraseOther(id)
                    end
                end
                if o.hand then
                    drawn = true
                    FuelPump.follow(o.hand, o.pump, o.kind) -- their hose follows them like ours
                end
            end
            Wait(drawn and K.HOSE_FOLLOW_MS or OTHERS_LOOK_MS) -- far from every nozzle: one look a second
        end
        othersWatch = false
    end)
end

---@param id integer
local function forget(id)
    local o = others[id]
    eraseOther(id)
    others[id] = nil
    if o and o.kind == 'charger' then
        FuelChargers.update(o.pump)
    end
end

---@diagnostic disable-next-line: param-type-mismatch
AddStateBagChangeHandler(K.STATE_NOZZLE, nil, function(bagName, _, value)
    local player = GetPlayerFromStateBagName(bagName)
    if player == 0 or player == cache.playerId then
        return
    end
    local id = GetPlayerServerId(player)
    if
        type(value) ~= 'table'
        or type(value.x) ~= 'number'
        or type(value.y) ~= 'number'
        or type(value.z) ~= 'number'
    then
        return forget(id)
    end
    local pump, kind = vec3(value.x, value.y, value.z), value.kind == 'charger' and 'charger' or 'pump'
    local o = others[id] ---@type table?
    if o and (#(o.pump - pump) > 0.1 or o.kind ~= kind) then
        forget(id) -- another pump: drawn again
        o = nil
    end
    if not o then
        o = { pump = pump, kind = kind }
        others[id] = o
        if kind == 'charger' then
            FuelChargers.update(pump)
        end
    end
    o.veh = math.type(value.veh) == 'integer' and value.veh or nil -- plugged into this vehicle (moved by the watch)
    watchOthers()
end)

RegisterNetEvent(K.EVENT .. 'pump:gone', function(id)
    if math.type(id) ~= 'integer' then
        return
    end
    forget(id)
end)

---A vehicle tore a hose off (server): the sound near it, and its damage applied by the client that simulates it.
RegisterNetEvent(K.EVENT .. 'fuel:torn', function(netId, body, engine, pump)
    if math.type(netId) ~= 'integer' or type(pump) ~= 'vector3' and type(pump) ~= 'table' then
        return
    end
    pump = vec3(tonumber(pump.x) or 0.0, tonumber(pump.y) or 0.0, tonumber(pump.z) or 0.0)
    local here = GetEntityCoords(cache.ped)
    local sound = K.TORN_SOUND
    if #(here - pump) <= sound.range then
        PlaySoundFromCoord(-1, sound.name, pump.x, pump.y, pump.z, sound.set, false, sound.range, false)
    end
    if not NetworkDoesEntityExistWithNetworkId(netId) then
        return
    end
    local vehicle = NetworkGetEntityFromNetworkId(netId)
    if vehicle == 0 or NetworkGetEntityOwner(vehicle) ~= cache.playerId then
        return
    end
    body, engine = tonumber(body) or 0, tonumber(engine) or 0
    if body > 0 then
        local _, at = capOf(vehicle)
        SetVehicleDamage(vehicle, at.x, at.y, at.z, body, 0.4, true) -- a dent at the filler cap
        SetVehicleBodyHealth(vehicle, math.max(0.0, GetVehicleBodyHealth(vehicle) - body))
    end
    if engine > 0 then
        SetVehicleEngineHealth(vehicle, math.max(0.0, GetVehicleEngineHealth(vehicle) - engine))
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
