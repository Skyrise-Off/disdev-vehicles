-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Vehicle keys on the player side (display and requests only: the server reads the key in the inventory itself):
--   * cache « plates I have a key for », rebuilt when the inventory changes (never read in a canInteract);
--   * remote (RegisterKeyMapping through lib.addKeybind: default key of the setting Keys.remoteKey, U in the factory,
--     changed by each player in the FiveM settings): aims at the keyed vehicle within 15° of the camera, else the
--     server takes the nearest. The same key as « Verrouiller » of the DisDev ox_target fork: one lock action per
--     press (ClientKeys.claim), the option of the prompt first (the remote waits K.KEY_REMOTE_DEFER_MS);
--   * « Verrouiller » / « Déverrouiller » at both front doors (ox_target, official API: both versions);
--   * effects ordered by the server: key fob gesture, horn (network owner), indicators;
--   * first driver of a vehicle that just came out asks its key (garages without integration), then the engine rule:
--     setting Keys.engine (off by default): no key = engine kept off, NPC cars of the street are never concerned;
--   * client names of the other key scripts (exports and events), only while no resource of that name runs.
-- At rest: no thread. Threads only while driving without the key (engine kept off, every 500 ms).
local ClientKeys = DisDev.module('ClientKeys')
local KeyRules = DisDev.module('KeyRules')
local Doors = DisDev.module('Doors')
local Anims = DisDev.module('TrunkAnims')
local TargetOptions = DisDev.module('TargetOptions')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local ICON_LOCK, ICON_UNLOCK = 'fa-solid fa-lock', 'fa-solid fa-lock-open'
local DISTANCE = 2.0
local FRONT_DOORS = { K.DOOR_FRONT_LEFT, K.DOOR_FRONT_RIGHT }
local HORN = joaat('HELDDOWN')

local plates = {} ---@type table<string, table<integer, boolean>> plate -> models of the keys carried
local pending = false
local keybind = nil ---@type table? CKeybind of ox_lib
local busy = false
local lastAction = -100000 -- time of the last lock action (remote, door, trunk): one per press
local names = {} ---@type string[] options added
local drive = { gen = 0 } ---@type { gen: integer, vehicle: integer?, denied: boolean?, watching: integer?, rechecking: boolean? }
local keySlotSet = {} ---@type table<integer, boolean> slots that held a key at the last read (inventory changes filter)
local memo, memoCount = {}, 0 ---@type table<integer, { at: integer, plate: string?, model: integer }>, integer
local MEMO_MS, MEMO_MAX = 1000, 256

---------------------------------------------------------------- cache of the keys carried (display only)

---@param vehicle integer
---@return boolean the player carries the key of this vehicle (cache: the server decides)
function ClientKeys.hasKey(vehicle)
    if next(plates) == nil then
        return false -- no key at all: nothing read (canInteract of every door option)
    end
    local now = GetGameTimer()
    local m = memo[vehicle]
    if not m or now - m.at > MEMO_MS then
        if not m then
            memoCount = memoCount + 1
            if memoCount > MEMO_MAX then
                memo, memoCount = {}, 1
            end
        end
        m = {
            at = now,
            plate = KeyRules.plate(GetVehicleNumberPlateText(vehicle)),
            model = GetEntityModel(vehicle) & 0xFFFFFFFF,
        }
        memo[vehicle] = m
    end
    local models = m.plate and plates[m.plate]
    return models ~= nil and models[m.model] == true
end

---@param plate any
---@return boolean
function ClientKeys.hasPlate(plate)
    local p = KeyRules.plate(plate)
    return p ~= nil and plates[p] ~= nil
end

local engineCheck -- defined below

---Rebuilds the cache from the inventory (one export call, after an inventory change only).
function ClientKeys.refresh()
    local set, slotSet = {}, {}
    if DisDev.C.keys then
        for _, slot in ipairs(Fw.keySlots(DisDev.C.keyItem) or {}) do
            local p, m = KeyRules.plate(slot.metadata.plate), KeyRules.model(slot.metadata.model)
            if slot.slot then
                slotSet[slot.slot] = true
            end
            if p and m and slot.count == 1 then
                set[p] = set[p] or {}
                set[p][m] = true
            end
        end
    end
    plates, keySlotSet = set, slotSet
    -- refused at the wheel and a key arrived: ONE new check for this drive (never a check per inventory change)
    local v, gen = drive.vehicle, drive.gen
    if drive.denied and not drive.rechecking and v and DoesEntityExist(v) and ClientKeys.hasKey(v) then
        drive.rechecking = true
        CreateThread(function()
            engineCheck(v, gen)
            if drive.gen == gen then
                drive.rechecking = false
            end
        end)
    end
end

---Does this change of the inventory touch a key? (ox_inventory:updateInventory gives the changed slots)
---@param changes any
---@return boolean
local function touchesKeys(changes)
    if type(changes) ~= 'table' then
        return true -- full load or unknown shape: read again
    end
    local item = DisDev.C.keyItem
    for slot, data in pairs(changes) do
        if keySlotSet[slot] or (type(data) == 'table' and data.name == item) then
            return true
        end
    end
    return false
end

---Rebuilds the cache a moment later (several slots change together), only when a key slot changed.
---@param changes? table changed slots (nil = always)
function ClientKeys.scheduleRefresh(changes)
    if pending or (changes ~= nil and not touchesKeys(changes)) then
        return
    end
    pending = true
    SetTimeout(150, function()
        pending = false
        ClientKeys.refresh()
    end)
end

---------------------------------------------------------------- lock / unlock

---@param result any answer of keys:toggle
local function show(result)
    if type(result) ~= 'table' then
        return
    end
    if result.ok then
        Fw.notify(locale(result.locked and 'veh_locked' or 'veh_unlocked'), 'success')
    elseif result.error ~= 'err_wait' then
        Fw.notify(DisDev.text(result.error), 'error')
    end
end

---@param vehicle integer?
---@return integer?
local function netIdOf(vehicle)
    if vehicle and vehicle ~= 0 and DoesEntityExist(vehicle) and NetworkGetEntityIsNetworked(vehicle) then
        return NetworkGetNetworkIdFromEntity(vehicle)
    end
    return nil
end

---Angle (degrees) between the camera direction and a point.
---@param camAt vector3
---@param dir vector3
---@param point vector3
---@return number
local function angleTo(camAt, dir, point)
    local to = point - camAt
    local length = #to
    if length < 0.01 then
        return 0.0
    end
    local dot = (to.x * dir.x + to.y * dir.y + to.z * dir.z) / length
    return math.deg(math.acos(math.max(-1.0, math.min(1.0, dot))))
end

---The keyed vehicle the player aims at (the one he sits in first, else within the cone of the camera), nil when none:
---the server then takes the nearest keyed vehicle within reach.
---@return integer?
function ClientKeys.aimed()
    local inside = cache.vehicle
    if inside and ClientKeys.hasKey(inside) then
        return inside
    end
    if next(plates) == nil then
        return nil -- no key: no scan of the vehicles (the server answers « none near »)
    end
    local rot = GetGameplayCamRot(2)
    local rx, rz = math.rad(rot.x), math.rad(rot.z)
    local flat = math.abs(math.cos(rx))
    local dir = vec3(-math.sin(rz) * flat, math.cos(rz) * flat, math.sin(rx))
    local camAt, here = GetGameplayCamCoord(), GetEntityCoords(cache.ped)
    local best, bestAngle = nil, K.KEY_CONE_DEG
    for _, vehicle in ipairs(GetGamePool('CVehicle')) do
        local at = GetEntityCoords(vehicle)
        if #(at - here) <= DisDev.C.keyRange and ClientKeys.hasKey(vehicle) then
            local angle = angleTo(camAt, dir, at)
            if angle <= bestAngle then
                best, bestAngle = vehicle, angle
            end
        end
    end
    return best
end

---One lock action per press: the remote and the « Verrouiller » option of a prompt can share the key (U), the first
---one claims the press, the other does nothing.
---@return boolean claimed
function ClientKeys.claim()
    local now = GetGameTimer()
    if busy or now - lastAction < K.KEY_ACTION_GAP_MS then
        return false
    end
    lastAction = now
    return true
end

---Remote: one request at a time; the option of a prompt on the same key goes first.
function ClientKeys.remote()
    local c = DisDev.C
    if busy or not c.keys or not c.lockVehicle then
        return
    end
    Wait(K.KEY_REMOTE_DEFER_MS)
    if not ClientKeys.claim() then
        return -- « Verrouiller » of the prompt took this press
    end
    busy = true
    local result = lib.callback.await(K.EVENT .. 'keys:toggle', false, netIdOf(ClientKeys.aimed()), 'remote')
    busy = false
    show(result)
end

---« Verrouiller » / « Déverrouiller » chosen at a front door.
---@param vehicle integer
function ClientKeys.atDoor(vehicle)
    if not ClientKeys.claim() then
        return
    end
    busy = true
    local result = lib.callback.await(K.EVENT .. 'keys:toggle', false, netIdOf(vehicle), 'door')
    busy = false
    show(result)
end

---Effects ordered by the server to the players near the vehicle: gesture of the one who used the key, then horn
---(network owner only: one sound for everybody) and indicators when the setting says so.
---@param netId any
---@param locked any
---@param actor any
function ClientKeys.onFx(netId, locked, actor)
    local id = math.tointeger(netId)
    if actor == cache.serverId and not cache.vehicle then
        CreateThread(function()
            Anims.once(cache.ped, K.ANIM.fob, 1000, 48) -- upper body: the player keeps walking
        end)
    end
    if not DisDev.C.lockFx or not id or not NetworkDoesNetworkIdExist(id) then
        return
    end
    local vehicle = NetToVeh(id)
    if vehicle == 0 or not DoesEntityExist(vehicle) then
        return
    end
    local flashes, horns = locked == true and 2 or 1, locked == true and 1 or 2
    local owner = NetworkGetEntityOwner(vehicle) == cache.playerId
    CreateThread(function()
        for i = 1, math.max(flashes, horns) do
            if owner and i <= horns then
                StartVehicleHorn(vehicle, K.KEY_HORN_MS, HORN, false)
            end
            if i <= flashes then
                SetVehicleIndicatorLights(vehicle, 0, true)
                SetVehicleIndicatorLights(vehicle, 1, true)
            end
            Wait(250)
            if DoesEntityExist(vehicle) then
                -- back to the lights of the vehicle (hazard lights left on stay on: client/indicators.lua)
                local Indicators = DisDev.module('ClientIndicators')
                Indicators.apply(vehicle, Indicators.modeOf(vehicle))
            end
            Wait(150)
        end
    end)
end

---------------------------------------------------------------- options of the front doors

---@param door integer 0 | 1
---@param lock boolean
---@return table
local function doorOption(door, lock)
    local suffix = K.DOOR_BONES[door]
    return {
        name = ('%sveh_%s_%d'):format(K.EVENT, lock and 'lock' or 'unlock', door),
        actionId = lock and 'lock' or 'unlock', -- DisDev fork: the key chosen by the player
        defaultKey = 'U', -- DisDev fork: U until the player picks another key (ignored by the original)
        label = locale(lock and 'target_veh_lock' or 'target_veh_unlock'),
        icon = lock and ICON_LOCK or ICON_UNLOCK,
        bones = { 'door_' .. suffix, 'seat_' .. suffix },
        distance = DISTANCE,
        canInteract = function(entity, _, coords)
            local c = DisDev.C
            return c.keys
                and c.lockVehicle
                and not cache.vehicle
                and (Doors.lockStatus(entity) > 1) ~= lock
                and ClientKeys.hasKey(entity)
                and Doors.atDoor(entity, coords, door)
        end,
        onSelect = function(data)
            ClientKeys.atDoor(data.entity)
        end,
    }
end

---Adds the lock options (again after a restart of ox_target).
function ClientKeys.addOptions()
    local options = {}
    for _, door in ipairs(FRONT_DOORS) do
        options[#options + 1] = doorOption(door, true)
        options[#options + 1] = doorOption(door, false)
    end
    names = TargetOptions.addVehicle(options)
end

function ClientKeys.removeOptions()
    TargetOptions.removeVehicle(names)
    names = {}
end

---------------------------------------------------------------- first driver: key, then engine

---Engine rule: the server says whether this vehicle needs a key and whether the player may start it. Denied = the
---engine is kept off while he sits at the wheel (a light watch, only then).
---@param vehicle integer
---@param gen integer
---@param tries? integer answers « retry » already received (owner unknown, asked too fast)
engineCheck = function(vehicle, gen, tries)
    if not DisDev.C.keys or not DisDev.C.keyEngine or gen ~= drive.gen then
        return
    end
    local netId = netIdOf(vehicle)
    if not netId then
        return
    end
    local answer = lib.callback.await(K.EVENT .. 'keys:engine', false, netId)
    if gen ~= drive.gen or type(answer) ~= 'table' then
        return
    end
    if answer.retry and (tries or 0) < K.KEY_ENGINE_RETRIES then
        Wait(1000)
        return engineCheck(vehicle, gen, (tries or 0) + 1)
    end
    if answer.allowed ~= false then
        if drive.denied then
            drive.denied = false
            SetVehicleEngineOn(vehicle, true, false, true) -- the key just arrived: the engine starts
        end
        return
    end
    drive.denied = true
    SetVehicleEngineOn(vehicle, false, true, true)
    if drive.watching == gen then
        return -- the watch of this drive already runs: never a second one
    end
    drive.watching = gen
    Fw.notify(locale('key_engine'), 'error')
    while
        gen == drive.gen
        and drive.denied
        and DoesEntityExist(vehicle)
        and GetPedInVehicleSeat(vehicle, -1) == cache.ped
    do
        if GetIsVehicleEngineRunning(vehicle) then
            SetVehicleEngineOn(vehicle, false, true, true)
        end
        Wait(K.KEY_ENGINE_WATCH_MS)
    end
    if drive.watching == gen then
        drive.watching = nil
    end
end

---ToggleEngine of the server: the engine of the vehicle we drive (only that one), the same native as our rule.
---@param netId any
---@param on any
function ClientKeys.setEngine(netId, on)
    local id = math.tointeger(netId)
    if type(on) ~= 'boolean' or not id or not NetworkDoesNetworkIdExist(id) then
        return
    end
    local vehicle = NetToVeh(id)
    if vehicle == 0 or vehicle ~= cache.vehicle or GetPedInVehicleSeat(vehicle, -1) ~= cache.ped then
        return
    end
    if on then
        drive.denied = false -- the server allowed it: our watch no longer keeps it off
    end
    SetVehicleEngineOn(vehicle, on, false, true)
end

---The player took a seat (lib.onCache 'seat'): at the wheel, ask the key of a vehicle that just came out, then the
---engine rule. Any other seat (or none) ends the watch of the previous vehicle.
---@param seat any
function ClientKeys.onSeat(seat)
    drive.gen = drive.gen + 1
    drive.vehicle, drive.denied, drive.rechecking = nil, false, false
    if seat ~= -1 or not DisDev.C.keys then
        return
    end
    local vehicle = GetVehiclePedIsIn(cache.ped, false)
    local netId = netIdOf(vehicle)
    if not netId then
        return
    end
    local gen = drive.gen
    drive.vehicle = vehicle
    CreateThread(function()
        -- only a vehicle created by a script can give a key (rule R2): no request for a car of the street
        if not ClientKeys.hasKey(vehicle) and GetEntityPopulationType(vehicle) == K.KEY_POPULATION_SCRIPT then
            local answer = lib.callback.await(K.EVENT .. 'keys:claim', false, netId, 'drive')
            if type(answer) == 'table' and answer.wait and gen == drive.gen then
                Wait(1100) -- asked too fast (another request of this player just before): once more
                lib.callback.await(K.EVENT .. 'keys:claim', false, netId, 'drive')
            end
            ClientKeys.refresh() -- a key just given counts for the engine at once
        end
        engineCheck(vehicle, gen)
    end)
end

---------------------------------------------------------------- client names of the other key scripts

---Claim of the vehicle of this plate near the player (alias called with a plate only).
---@param plate any
---@return boolean asked
local function claimPlate(plate)
    local p = KeyRules.plate(plate)
    if not p or not DisDev.C.keys then
        return false
    end
    local here = GetEntityCoords(cache.ped)
    for _, vehicle in ipairs(GetGamePool('CVehicle')) do
        if
            KeyRules.plate(GetVehicleNumberPlateText(vehicle)) == p
            and #(GetEntityCoords(vehicle) - here) <= K.KEY_CLAIM_RADIUS
        then
            local netId = netIdOf(vehicle)
            if netId then
                lib.callback(K.EVENT .. 'keys:claim', false, function() end, netId, 'alias')
                return true
            end
        end
    end
    return false
end

---@param vehicle any
---@return boolean asked
local function claimVehicle(vehicle)
    local netId = DisDev.C.keys and netIdOf(math.tointeger(vehicle) or 0) or nil
    if not netId then
        return false
    end
    lib.callback(K.EVENT .. 'keys:claim', false, function() end, netId, 'alias')
    return true
end

---@param vehicle any
---@return boolean
local function hasVehicle(vehicle)
    local v = math.tointeger(vehicle) or cache.vehicle
    return v ~= nil and v ~= 0 and DoesEntityExist(v) and ClientKeys.hasKey(v)
end

local function no()
    return false
end

local EXPORTS = {
    ['qb-vehiclekeys'] = { HasKeys = ClientKeys.hasPlate },
    qbx_vehiclekeys = { HasKeys = hasVehicle },
    wasabi_carlock = {
        GiveKeys = claimPlate,
        GiveKey = claimPlate,
        RemoveKeys = no,
        RemoveKey = no,
        HasKey = ClientKeys.hasPlate,
    },
    MrNewbVehicleKeys = {
        GiveKeys = claimVehicle,
        GiveKeysByPlate = claimPlate,
        RemoveKeys = no,
        RemoveKeysByPlate = no,
        HaveKeys = hasVehicle,
        HasKeysByPlate = ClientKeys.hasPlate,
    },
    ['Renewed-Vehiclekeys'] = {
        hasKey = function()
            return hasVehicle(nil)
        end,
    },
    vehicles_keys = { doesPlayerOwnPlate = ClientKeys.hasPlate },
    cd_garage = { DoesPlayerHaveKeys = ClientKeys.hasPlate },
}

local EVENTS = {
    ['qb-vehiclekeys'] = { 'vehiclekeys:client:SetOwner', 'qb-vehiclekeys:client:AddKeys' },
    cd_garage = { 'cd_garage:AddKeys' },
}

local handlers = {} ---@type table<string, table[]>

---@param resource string
---@return table[]
local function answerFor(resource)
    local list = {}
    for name, fn in pairs(EXPORTS[resource] or {}) do
        list[#list + 1] = AddEventHandler(('__cfx_export_%s_%s'):format(resource, name), function(setCB)
            setCB(fn)
        end)
    end
    for _, name in ipairs(EVENTS[resource] or {}) do
        RegisterNetEvent(name)
        list[#list + 1] = AddEventHandler(name, claimPlate)
    end
    return list
end

---@param name string
---@return boolean the client names of this resource are imitated (its start or stop changes them)
function ClientKeys.watches(name)
    return EXPORTS[name] ~= nil
end

---Answers the client names of every key script that is not on the server, only while our keys run. The list of the
---resources is read once per call.
function ClientKeys.refreshAliases()
    local present = DisDev.resourceSet()
    for resource in pairs(EXPORTS) do
        local want = DisDev.C.keys and not present[resource]
        if want and not handlers[resource] then
            handlers[resource] = answerFor(resource)
        elseif not want and handlers[resource] then
            for _, handler in ipairs(handlers[resource]) do
                RemoveEventHandler(handler)
            end
            handlers[resource] = nil
        end
    end
end

---------------------------------------------------------------- life

function ClientKeys.start()
    if not keybind then -- a keybind of ox_lib cannot be registered twice
        keybind = lib.addKeybind({
            -- renamed on 13/12: FiveM keeps the key a player had for a command name, the old name kept K
            name = 'disdev_vehicles_remote',
            description = locale('keymap_lock'),
            defaultKey = DisDev.C.remoteKey, -- setting: none in the factory (a raw key could block another script)
            onPressed = function()
                CreateThread(ClientKeys.remote)
            end,
        })
    end
    ClientKeys.refresh()
    ClientKeys.refreshAliases()
end

function ClientKeys.stop()
    drive.gen, drive.denied, drive.vehicle = drive.gen + 1, false, nil
    ClientKeys.removeOptions()
end

-- our client exports (docs/API-COMPAT.md)
exports('HasKey', function(vehicle)
    return hasVehicle(vehicle)
end)
exports('GiveKey', function(vehicle)
    return claimVehicle(vehicle)
end)
