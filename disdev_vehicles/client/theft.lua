-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Breaking into a locked vehicle without its key (decision of 13/12). At each front door of a locked vehicle, three
-- options of ox_target (official API: a list of the DisDev fork, lines of the ALT menu with the original), each with a
-- red icon of what it does:
--   « Briser la vitre »      hammer: the next entry smashes the window (the game does it), then alarm and police;
--   « Crocheter la serrure » lock pick (item), old vehicles only: our lock game (client/theft_screen.lua);
--   « Cloner la clé »        key cloner (item), new vehicles only: our progress ring, no alarm, the tracker runs.
-- At a locked trunk (Theft.trunk), the same choices open the trunk only: « Forcer le coffre » (a gesture, then the
-- alarm) instead of the window. Theft.npc / Theft.players hide the options on the cars of the street / of the players
-- (shown from the population of the vehicle; the server decides with the owner and the keys).
-- The server decides everything (distance, lock, generation, item, time spent) and unlocks the vehicle itself; this
-- file only shows the options, plays the gestures, tells the server when the glass broke (the alarm follows) and, for
-- the police, draws the alerts and the trackers it receives.
local ClientTheft = DisDev.module('ClientTheft')
local TheftScreen = DisDev.module('TheftScreen')
local Settings = DisDev.module('Settings')
local Doors = DisDev.module('Doors')
local ClientKeys = DisDev.module('ClientKeys')
local EnterWatch = DisDev.module('EnterWatch')
local Layout = DisDev.module('VehicleLayout')
local Guard = DisDev.module('TrunkGuard')
local Anims = DisDev.module('TrunkAnims')
local TargetOptions = DisDev.module('TargetOptions')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')
local Marks = DisDev.module('Marks')

local DISTANCE = 2.0
local FRONT_DOORS = { K.DOOR_FRONT_LEFT, K.DOOR_FRONT_RIGHT }
-- setting = the setting of the client copy that allows it; every icon red (Font Awesome 6+, both ox_target versions)
local METHODS = {
    doors = {
        {
            id = 'smash',
            setting = 'smash',
            action = 'smash_window',
            label = 'theft_smash',
            icon = 'fa-solid fa-hammer',
        },
        {
            id = 'pick',
            setting = 'pick',
            action = 'lockpick',
            label = 'theft_pick',
            icon = 'fa-solid fa-unlock-keyhole',
        },
        {
            id = 'clone',
            setting = 'clone',
            action = 'key_clone',
            label = 'theft_clone',
            icon = 'fa-solid fa-tower-broadcast',
        },
    },
    trunk = {
        { id = 'force', setting = 'smash', action = 'force_trunk', label = 'theft_force', icon = 'fa-solid fa-hammer' },
        {
            id = 'pick',
            setting = 'pick',
            action = 'lockpick',
            label = 'theft_pick',
            icon = 'fa-solid fa-unlock-keyhole',
        },
        {
            id = 'clone',
            setting = 'clone',
            action = 'key_clone',
            label = 'theft_clone',
            icon = 'fa-solid fa-tower-broadcast',
        },
    },
}
-- offset relative to the model dimensions (same points as the trunk options, client/trunk_target.lua)
local TRUNK_OFFSETS = { rear = vec3(0.5, 0.0, 0.5), front = vec3(0.5, 1.0, 0.5) }

local names = {} ---@type string[]
local busy = false
local alerts = {} ---@type table<string, integer[]> ref -> blips of an alarm
local trackers = {} ---@type table<integer, { blip: integer, seenAt: integer }> tracker id -> mark
local expiring = false

---Locked for this player: the doors locked (game or key) and no key of his opens it (the key shows « Déverrouiller »).
---@param entity integer
---@return boolean
local function lockedForMe(entity)
    return GetVehicleDoorLockStatus(entity) > K.LOCK_UNLOCKED and not ClientKeys.hasKey(entity)
end

---Excluded from theft (model of the settings, a vehicle marked by another resource, or a kind of vehicle the
---settings protect: cars of the street / vehicles of the players, guessed from the population, the server decides).
---@param entity integer
---@return boolean
local function excluded(entity)
    local c = DisDev.C
    if not (c.theftNpc and c.theftPlayers) then
        local byScript = GetEntityPopulationType(entity) == K.KEY_POPULATION_SCRIPT -- garages and jobs spawn by script
        if (byScript and not c.theftPlayers) or (not byScript and not c.theftNpc) then
            return true
        end
    end
    return Marks.noTheft(entity) or Settings.hasModel(c.theftExcluded, GetEntityModel(entity))
end

---Trunk at this end that a person can force: the « boot » lid of the game, there and whole (a van and a car without a
---lid keep their doors as the only way in).
---@param entity integer
---@param side string
---@return boolean
local function forceableTrunk(entity, side)
    return Layout.trunkDoor(entity, side) == K.BOOT_DOOR
        and GetIsDoorValid(entity, K.BOOT_DOOR)
        and not IsVehicleDoorDamaged(entity, K.BOOT_DOOR)
end

---The trunk is locked for this player: its own lock, or the doors that keep it shut (8 = the trunk already opens),
---and no key of his opens it.
---@param entity integer
---@return boolean
local function trunkLockedForMe(entity)
    local status = GetVehicleDoorLockStatus(entity)
    local doors = status > K.LOCK_UNLOCKED and status ~= K.LOCK_BOOT_OPEN
    return (doors or Guard.isLocked(entity)) and not ClientKeys.hasKey(entity)
end

---@param anim { dict: string, clip: string }
---@param flag integer
local function playAnim(anim, flag)
    if Anims.load(anim.dict) then
        TaskPlayAnim(cache.ped, anim.dict, anim.clip, 4.0, -4.0, -1, flag, 0.0, false, false, false)
    end
end

---@param anim { dict: string, clip: string }
local function stopAnim(anim)
    StopAnimTask(cache.ped, anim.dict, anim.clip, 1.0)
    Anims.unload(anim.dict)
end

---Lock pick: kneels at the door and plays our lock game (X gives up inside the game).
---@param rounds integer rounds asked by the server
---@return boolean won
local function playPick(rounds)
    local anim = K.THEFT_ANIM.pick
    playAnim(anim, 1)
    local stages = {}
    for i = 1, math.max(1, math.min(rounds, #K.THEFT_LOCK_LEVELS)) do
        stages[i] = K.THEFT_LOCK_LEVELS[i]
    end
    local won = TheftScreen.lock(stages)
    stopAnim(anim)
    return won
end

---Key cloner (the phone gesture) or forcing a trunk (bent over the lid) under our progress ring (X gives up).
---@param method string 'clone' | 'force'
---@param ms integer duration given by the server
---@return boolean done
local function playRing(method, ms)
    local force = method == 'force'
    local anim = force and K.THEFT_ANIM.force or K.THEFT_ANIM.clone
    playAnim(anim, force and 1 or 49)
    local done = TheftScreen.progress(ms, locale(force and 'theft_forcing' or 'theft_cloning'))
    stopAnim(anim)
    return done
end

---Plays the lock pick, the cloning or the forcing the server accepted.
---@param method string 'pick' | 'clone' | 'force'
---@param answer table answer of theft:begin { rounds?, ms? }
---@return boolean won
---@return boolean cancelled
local function playMethod(method, answer)
    if method == 'pick' then
        -- X inside the game is a lost round, never a cancel: the server may break the pick
        return playPick(math.tointeger(answer.rounds) or #K.THEFT_LOCK_LEVELS), false
    end
    local fallback = method == 'force' and K.THEFT_FORCE_MS or DisDev.C.clonerSeconds * 1000
    local done = playRing(method, math.tointeger(answer.ms) or fallback)
    return done, not done
end

---@param answer any answer of theft:finish
local function show(answer)
    if type(answer) ~= 'table' then
        return
    end
    if answer.ok then
        Fw.notify(locale(answer.trunk and 'theft_trunk_opened' or 'theft_opened'), 'success')
    elseif answer.error ~= 'theft_cancelled' then
        Fw.notify(DisDev.text(answer.error), 'error')
    end
end

---After « Briser la vitre »: watches the entry for the broken window (or the thief seated) and tells the server, whose
---alarm sounds a moment later. A window already broken before does not count.
---@param entity integer
local function watchGlass(entity)
    local netId = NetworkGetNetworkIdFromEntity(entity)
    local whole = { IsVehicleWindowIntact(entity, 0), IsVehicleWindowIntact(entity, 1) } -- front left, front right
    local untilAt = GetGameTimer() + K.THEFT_GLASS_WATCH_MS
    while GetGameTimer() < untilAt and DoesEntityExist(entity) do
        local broke = (whole[1] and not IsVehicleWindowIntact(entity, 0))
            or (whole[2] and not IsVehicleWindowIntact(entity, 1))
        if broke or GetVehiclePedIsIn(cache.ped, false) == entity then
            lib.callback(K.EVENT .. 'theft:glass', false, function() end, netId)
            return
        end
        Wait(100)
    end
end

---One break in, from the choice at the door (or the trunk) to the answer of the server.
---@param entity integer
---@param method string
---@param part? string 'doors' (default) | 'trunk'
function ClientTheft.begin(entity, method, part)
    if busy or not DoesEntityExist(entity) or not NetworkGetEntityIsNetworked(entity) then
        return
    end
    busy = true
    local netId = NetworkGetNetworkIdFromEntity(entity)
    local answer = lib.callback.await(K.EVENT .. 'theft:begin', false, netId, method, part or 'doors')
    if type(answer) ~= 'table' or not answer.ok then
        busy = false
        Fw.notify(DisDev.text(type(answer) == 'table' and answer.error or nil), 'error')
        return
    end
    if method == 'smash' then
        -- the vehicle is « breakable » again for this entry only: the game smashes the window and seats the player
        EnterWatch.allowSmash(entity)
        SetVehicleDoorsLocked(entity, K.LOCK_BREAKABLE)
        TaskEnterVehicle(cache.ped, entity, 10000, -1, 1.0, 1, 0)
        busy = false
        watchGlass(entity)
        return
    end
    local won, cancelled = playMethod(method, answer)
    local result = lib.callback.await(K.EVENT .. 'theft:finish', false, answer.token, won == true, cancelled == true)
    busy = false
    show(result)
end

---Options of one front door.
---@param door integer
---@param out table[]
local function doorOptions(door, out)
    for _, m in ipairs(METHODS.doors) do
        out[#out + 1] = {
            name = ('%stheft_%s_%d'):format(K.EVENT, m.id, door),
            actionId = m.action, -- DisDev fork: the key chosen by the player (ignored by the original)
            label = locale(m.label),
            icon = m.icon,
            iconColor = K.THEFT_ICON_COLOR,
            bones = { 'door_' .. K.DOOR_BONES[door], 'seat_' .. K.DOOR_BONES[door] },
            distance = DISTANCE,
            canInteract = function(entity, _, coords)
                local c = DisDev.C
                return c.theft
                    and c[m.setting]
                    and not busy
                    and not cache.vehicle
                    and lockedForMe(entity)
                    and not excluded(entity)
                    and Doors.atDoor(entity, coords, door)
            end,
            onSelect = function(data)
                CreateThread(function()
                    ClientTheft.begin(data.entity, m.id)
                end)
            end,
        }
    end
end

---Options of a locked trunk at one end (the end where the model has its « boot » lid).
---@param side string 'rear' | 'front'
---@param out table[]
local function trunkOptions(side, out)
    for _, m in ipairs(METHODS.trunk) do
        out[#out + 1] = {
            name = ('%stheft_trunk_%s%s'):format(K.EVENT, m.id, side == 'front' and '_front' or ''),
            actionId = m.action, -- DisDev fork: the key chosen by the player (ignored by the original)
            label = locale(m.label),
            icon = m.icon,
            iconColor = K.THEFT_ICON_COLOR,
            offset = TRUNK_OFFSETS[side],
            distance = DISTANCE,
            canInteract = function(entity)
                local c = DisDev.C
                return c.theft
                    and c.theftTrunk
                    and c[m.setting]
                    and not busy
                    and not cache.vehicle
                    and forceableTrunk(entity, side) -- kept per model: most vehicles leave here
                    and not Marks.noTrunk(entity)
                    and trunkLockedForMe(entity)
                    and not excluded(entity)
            end,
            onSelect = function(data)
                CreateThread(function()
                    ClientTheft.begin(data.entity, m.id, 'trunk')
                end)
            end,
        }
    end
end

function ClientTheft.addOptions()
    local options = {}
    for _, door in ipairs(FRONT_DOORS) do
        doorOptions(door, options)
    end
    trunkOptions('rear', options)
    trunkOptions('front', options)
    names = TargetOptions.addVehicle(options)
end

---The alarm of a vehicle whose window was smashed, for the players near it (sent by the server).
---@param netId any
function ClientTheft.onAlarm(netId)
    local id = math.tointeger(netId)
    if not id or not NetworkDoesNetworkIdExist(id) then
        return
    end
    local vehicle = NetToVeh(id)
    if vehicle == 0 or not DoesEntityExist(vehicle) then
        return
    end
    SetVehicleAlarm(vehicle, true)
    if not IsVehicleAlarmActivated(vehicle) then
        StartVehicleAlarm(vehicle)
    end
end

---------------------------------------------------------------- police: alarms and trackers sent by the server

---@param blip integer
---@param text string
local function name(blip, text)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandSetBlipName(blip)
end

---Coordinates sent by the server, read as three numbers (nil when one is missing).
---@param c any { x, y, z }
---@return vector3?
local function coordsOf(c)
    if type(c) ~= 'table' then
        return nil
    end
    local x, y, z = tonumber(c.x), tonumber(c.y), tonumber(c.z)
    if not x or not y or not z then
        return nil
    end
    return vector3(x, y, z)
end

---The flashing police mark of an alarm or a tracker.
---@param at vector3
---@param text string
---@return integer blip
local function addMark(at, text)
    local blip = AddBlipForCoord(at.x, at.y, at.z)
    SetBlipSprite(blip, K.ALERT_SPRITE)
    SetBlipColour(blip, K.ALERT_COLOUR)
    SetBlipFlashes(blip, true)
    name(blip, text)
    return blip
end

---@param blips integer[]?
local function remove(blips)
    for _, blip in ipairs(blips or {}) do
        if DoesBlipExist(blip) then
            RemoveBlip(blip)
        end
    end
end

---A vehicle alarm (smashed window) on the map of an officer on duty: an area and a mark, for alert.seconds.
---@param alert any { ref, title, message, coords, seconds }
function ClientTheft.onAlert(alert)
    if type(alert) ~= 'table' or type(alert.ref) ~= 'string' then
        return
    end
    local at = coordsOf(alert.coords)
    if not at then
        return
    end
    Fw.notify(('%s : %s'):format(tostring(alert.title), tostring(alert.message)), 'inform')
    remove(alerts[alert.ref])
    local area = AddBlipForRadius(at.x, at.y, at.z, K.ALERT_RADIUS)
    SetBlipColour(area, K.ALERT_COLOUR)
    SetBlipAlpha(area, 90)
    local mark = addMark(at, tostring(alert.title))
    local blips = { area, mark }
    alerts[alert.ref] = blips
    SetTimeout((math.tointeger(alert.seconds) or 120) * 1000, function()
        if alerts[alert.ref] == blips then
            remove(blips)
            alerts[alert.ref] = nil
        end
    end)
end

---Marks of trackers not updated for K.TRACKER_CLIENT_TTL_MS leave the map (officer gone off duty, server stopped):
---a light loop, only while marks exist.
local function expireLoop()
    if expiring then
        return
    end
    expiring = true
    CreateThread(function()
        while next(trackers) do
            Wait(K.TRACKER_TICK_MS)
            local now = GetGameTimer()
            for id, t in pairs(trackers) do
                if now - t.seenAt > K.TRACKER_CLIENT_TTL_MS then
                    remove({ t.blip })
                    trackers[id] = nil
                end
            end
        end
        expiring = false
    end)
end

---Position of a stolen vehicle with a tracker (sent while the thief drives too slowly), or its end.
---@param id any tracker id of the server
---@param coords any { x, y, z }, nil = the tracker ended
---@param label any
function ClientTheft.onTracker(id, coords, label)
    local n = math.tointeger(id)
    if not n then
        return
    end
    if type(coords) ~= 'table' then
        if trackers[n] then
            remove({ trackers[n].blip })
            trackers[n] = nil
        end
        return
    end
    local at = coordsOf(coords)
    if not at then
        return
    end
    local t = trackers[n]
    if t and DoesBlipExist(t.blip) then
        SetBlipCoords(t.blip, at.x, at.y, at.z)
        t.seenAt = GetGameTimer()
        return
    end
    local blip = addMark(at, tostring(label or locale('theft_tracker_blip')))
    trackers[n] = { blip = blip, seenAt = GetGameTimer() }
    expireLoop()
end

function ClientTheft.stop()
    TargetOptions.removeVehicle(names)
    names = {}
    for ref, blips in pairs(alerts) do
        remove(blips)
        alerts[ref] = nil
    end
    for id, t in pairs(trackers) do
        remove({ t.blip })
        trackers[id] = nil
    end
    TheftScreen.stop()
end
