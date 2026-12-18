-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- The player inside a trunk: entry gesture, then he disappears (invisible to everyone, lid open or closed: product
-- decision 11/12), held at a point of the vehicle so he moves with it. Inside the screen is BLACK (he sees nothing:
-- product decision 12/12) with one centred prompt of our own NUI (web/src, same look as the prompt of
-- our ox_target): « [F] SORTIR DU COFFRE » while unlocked, « COFFRE VERROUILLÉ » greyed while locked, the forced exit
-- once it is due. Never the text UI of ox_lib. No pause menu nor map, HUD hidden, moves cut. The screen, the
-- visibility and the HUD are given back on EVERY exit (normal, forced, death, server, restore, resource stop). The
-- server decided before: this file only plays what it accepted. Nothing runs outside a trunk; inside: one per-frame
-- loop + one watch every 500 ms. The NUI never takes the focus.
local Inside = DisDev.module('TrunkInside')
local Anims = DisDev.module('TrunkAnims')
local Geometry = DisDev.module('TrunkGeometry')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local state = nil ---@type table? { netId, vehicle, emergencyAt?, locked, cookie?, startedAt, confirmed?, viewMode }
local generation = 0 -- each entry has its own loops: a loop of an older entry stops even after a quick re-entry
local busy = false
local keybind = nil ---@type table? CKeybind of ox_lib
local shown = false ---@type string|false prompt on screen (state|key), false when hidden
local radarWasHidden = false -- a HUD script may keep the radar hidden on foot: given back as it was

-- controls left active inside (docs/fivem/game-references/controls.md): camera (1 look left/right, 2 look up/down),
-- chat (245), push-to-talk (249). Cut: moves, attacks, vehicle keys, pause menu (199 P, 200 Échap: its map would
-- show where he is, decision of 11/12), big map (20 Z). The F8 console is not a game control.
local KEPT_CONTROLS = { 1, 2, 245, 249 }
local FADE_MS = 500

-- messages of a forced exit (literal keys: every key is found by the locale check)
local EXIT_TEXT = {
    gone = 'exit_gone',
    wrecked = 'exit_wrecked',
    water = 'exit_water',
    admin = 'exit_admin',
    detached = 'exit_detached',
}

---@return boolean
function Inside.active()
    return state ~= nil
end

---@return boolean
function Inside.busy()
    return busy
end

---State of the prompt: 'exit' while unlocked, 'force' once the emergency exit is due, 'locked' (greyed) else.
---@param s table
---@return string
local function promptState(s)
    if not s.locked then
        return 'exit'
    end
    if s.emergencyAt and GetGameTimer() >= s.emergencyAt then
        return 'force'
    end
    return 'locked'
end
Inside.promptState = promptState

local LABELS = { exit = 'trunk_prompt_exit', force = 'trunk_prompt_force', locked = 'trunk_prompt_locked' }

---The centred prompt (our NUI, sent only when it changes, never per frame).
local function refreshText()
    if not state then
        if shown then
            SendNUIMessage({ action = 'trunkPrompt', data = { visible = false } })
            shown = false
        end
        return
    end
    local now = promptState(state)
    local key = keybind and keybind:getCurrentKey() or 'F'
    local id = now .. '|' .. key
    if id ~= shown then
        SendNUIMessage({
            action = 'trunkPrompt',
            data = { visible = true, state = now, key = key, label = locale(LABELS[now]) },
        })
        shown = id
    end
end

---Black screen while inside (another script fading in is faded out again by the watch).
local function keepBlack()
    if IsScreenFadedIn() or IsScreenFadingIn() then
        DoScreenFadeOut(0)
    end
end

---@param visible boolean
local function setHud(visible)
    if visible then
        DisplayRadar(not radarWasHidden)
    else
        radarWasHidden = IsRadarHidden()
        DisplayRadar(false)
    end
    Fw.setHudVisible(visible)
    DisDev.callHook('OnInsideChanged', not visible)
end

---Hidden passenger: invisible (SetEntityVisible on his own ped, synced to every player by OneSync), no collision.
---@param ped integer
---@param hidden boolean
local function setHidden(ped, hidden)
    SetEntityVisible(ped, not hidden, false)
    SetEntityCollision(ped, not hidden, true)
end

---@param ped integer
---@param vehicle integer
local function attach(ped, vehicle)
    local y, z = Geometry.hold(vehicle)
    AttachEntityToEntity(ped, vehicle, 0, 0.0, y, z, 0.0, 0.0, 0.0, false, false, false, false, 2, true)
end

---Per-frame loop while inside: HUD hidden, no pause menu, controls cut (except camera, chat, voice).
local function frameLoop()
    local gen = generation
    CreateThread(function()
        while state and gen == generation do -- frame: only while the player is inside the trunk
            HideHudAndRadarThisFrame()
            DisableAllControlActions(0)
            for i = 1, #KEPT_CONTROLS do
                EnableControlAction(0, KEPT_CONTROLS[i], true)
            end
            if IsPauseMenuActive() then
                SetFrontendActive(false) -- opened anyway (another script, a key not in group 0): closed at once
            end
            Wait(0) -- frame: HUD and controls are cut every frame while inside
        end
    end)
end

local watchLoop -- defined below (it calls Inside.leave)

---The lock of the trunk changed (state bag written by the server): the prompt changes at once.
---@param value any
local function onLockChanged(value)
    if state then
        state.locked = value == true
        refreshText()
    end
end

---Starts everything of the « inside » state once the player lies in the trunk.
---@param netId integer
---@param vehicle integer
---@param emergencyMs integer
local function begin(netId, vehicle, emergencyMs)
    generation = generation + 1
    state = {
        netId = netId,
        vehicle = vehicle,
        startedAt = GetGameTimer(),
        emergencyAt = emergencyMs > 0 and GetGameTimer() + emergencyMs or nil,
        locked = Entity(vehicle).state[K.STATE_LOCKED] == true,
    }
    DoScreenFadeOut(FADE_MS)
    state.cookie = AddStateBagChangeHandler(K.STATE_LOCKED, ('entity:%d'):format(netId), function(_, _, value)
        onLockChanged(value)
    end)
    setHud(false)
    Fw.closeTablet()
    if keybind then
        keybind:disable(false)
    end
    frameLoop()
    watchLoop()
    refreshText()
end

---Get in the trunk of this vehicle (option of ox_target). The server checks everything first.
---@param vehicle integer
function Inside.enter(vehicle)
    if busy or state or cache.vehicle or not DoesEntityExist(vehicle) then
        return
    end
    busy = true
    local netId = NetworkGetNetworkIdFromEntity(vehicle)
    local ok, data = lib.callback.await(K.EVENT .. 'trunk:enter', false, netId)
    if not ok then
        busy = false
        Fw.notify(DisDev.text(data), 'error')
        return
    end
    local ped = cache.ped
    local emergencyMs = type(data) == 'table' and math.tointeger(data.emergencyMs) or 0
    local from, to = GetEntityCoords(ped), GetEntityCoords(vehicle)
    SetEntityHeading(ped, GetHeadingFromVector_2d(to.x - from.x, to.y - from.y)) -- facing the car
    -- lean into the trunk, then disappear in it (no gesture loaded = he disappears at once)
    if not Anims.once(ped, K.ANIM.enter, K.ENTER_ANIM_MAX_MS) then
        Anims.once(ped, K.ANIM.enterFallback, K.ENTER_ANIM_MAX_MS)
    end
    ClearPedTasks(ped)
    setHidden(ped, true)
    if DoesEntityExist(vehicle) then
        attach(ped, vehicle)
    end
    begin(netId, vehicle, emergencyMs or 0)
    busy = false
end

---Leaves the trunk on this side (shared by the normal exit and every safety exit). No callback here.
---@param reason string 'exit' | 'gone' | 'wrecked' | 'water' | 'dead' | 'admin' | 'script_stop' | 'restore'
---@param point? { x: number, y: number, z: number } place given by the server when the vehicle is gone
---@param instant? boolean resource stop: no animation
function Inside.leave(reason, point, instant)
    local s = state
    if not s then
        return
    end
    state = nil -- stops the per-frame loop and the watch
    if keybind then
        keybind:disable(true)
    end
    if s.cookie then
        RemoveStateBagChangeHandler(s.cookie)
    end
    refreshText() -- state is nil: the prompt goes
    if instant then
        DoScreenFadeIn(0)
    else
        DoScreenFadeIn(FADE_MS)
    end
    local ped = cache.ped
    local vehicle = s.vehicle
    local exists = DoesEntityExist(vehicle)
    DetachEntity(ped, true, true)
    setHidden(ped, false)
    local target = exists and Geometry.standPoint(vehicle, ped) or point or GetEntityCoords(ped)
    Geometry.place(ped, target)
    if exists then
        SetEntityHeading(ped, GetEntityHeading(vehicle) + (Geometry.side(vehicle) == 'front' and 0.0 or 180.0))
    end
    setHud(true)
    if not instant and reason == 'exit' and exists then
        Anims.once(ped, K.ANIM.exit, K.EXIT_ANIM_MAX_MS)
        ClearPedTasks(ped)
    end
end

---A safety exit seen on this side: out at once, then the server is told (it frees the place, checks the reason).
---@param reason string 'gone' | 'wrecked' | 'water' | 'dead'
local function forced(reason)
    local netId = state and state.netId
    Inside.leave(reason)
    if EXIT_TEXT[reason] then
        Fw.notify(locale(EXIT_TEXT[reason]), 'inform')
    end
    if netId then
        lib.callback(K.EVENT .. 'trunk:forcedOut', false, function() end, netId, reason)
    end
end

---Does the server still hold this place for us? (player state bag, written by the server only) A place freed by the
---server ends the client state even if its order to leave was lost.
---@param s table
---@return boolean
local function heldByServer(s)
    if LocalPlayer.state[K.STATE_INSIDE] == s.netId then
        s.confirmed = true
        return true
    end
    return not s.confirmed and GetGameTimer() - s.startedAt < K.CONFIRM_MS
end

---One pass of the watch while inside: place freed by the server, vehicle gone, wrecked, sinking, player
---dead; hidden, held and tablet closed kept.
function Inside.watchPass()
    local s = state
    if not s then
        return
    end
    if not heldByServer(s) then
        return Inside.onForceExit('detached')
    end
    local ped, vehicle = cache.ped, s.vehicle
    if not DoesEntityExist(vehicle) then
        return forced('gone')
    end
    if IsEntityDead(vehicle) then
        return forced('wrecked')
    end
    if IsEntityInWater(vehicle) and GetEntitySubmergedLevel(vehicle) > K.WATER_LEVEL then
        return forced('water')
    end
    if IsEntityDead(ped) or IsPedFatallyInjured(ped) then
        return forced('dead')
    end
    if not IsEntityAttachedToEntity(ped, vehicle) then
        attach(ped, vehicle)
    end
    if IsEntityVisible(ped) then
        setHidden(ped, true) -- another script showed him again
    end
    if Fw.tabletOpen() then
        Fw.closeTablet()
    end
    keepBlack()
    refreshText()
end

watchLoop = function()
    local gen = generation
    CreateThread(function()
        while state and gen == generation do
            Wait(K.WATCH_MS)
            Inside.watchPass()
        end
    end)
end

---Exit key (« Sortir du coffre », bound in the FiveM settings): only while inside and allowed by the server.
function Inside.tryExit()
    local s = state
    if busy or not s then
        return
    end
    local canForce = s.emergencyAt and GetGameTimer() >= s.emergencyAt
    if s.locked and not canForce then
        return -- locked: no exit and no message
    end
    busy = true
    local ok, err = lib.callback.await(K.EVENT .. 'trunk:exit', false, s.netId)
    busy = false
    if ok then
        Inside.leave('exit')
    elseif err ~= 'err_locked' and err ~= 'err_wait' then
        Fw.notify(DisDev.text(err), 'error')
    end
end

---The server took the player out (admin, vehicle removed).
---@param reason string
---@param point? table
function Inside.onForceExit(reason, point)
    if not state then
        return
    end
    Inside.leave(reason, type(point) == 'table' and point or nil)
    if EXIT_TEXT[reason] then
        Fw.notify(locale(EXIT_TEXT[reason]), 'inform')
    end
end

---Back from a disconnection inside a trunk: put at the noted place behind the vehicle, only if the player still stands
---near it (the server checked at the load; a jail, a hospital or an admin teleport in between wins).
---@param point any
function Inside.onRestore(point)
    if
        type(point) ~= 'table'
        or type(point.x) ~= 'number'
        or type(point.y) ~= 'number'
        or type(point.z) ~= 'number'
    then
        return
    end
    CreateThread(function()
        Wait(1000) -- after the spawn of the framework
        local ped = cache.ped
        if state then
            return
        end
        setHidden(ped, false) -- never left invisible after a disconnection in a trunk, wherever he is now
        if #(GetEntityCoords(ped) - vec3(point.x, point.y, point.z)) > K.RESTORE_RADIUS then
            return
        end
        DetachEntity(ped, true, true)
        Geometry.place(ped, point)
        Fw.notify(locale('exit_restore'), 'inform')
    end)
end

---Registers the exit key (disabled until the player is inside).
function Inside.start()
    if keybind then
        return -- registered once: a keybind of ox_lib cannot be registered twice
    end
    keybind = lib.addKeybind({
        name = 'disdev_vehicles_trunk_exit',
        description = locale('keymap_exit'),
        defaultKey = 'F', -- same key as « Monter dans le coffre » (INPUT_ENTER)
        secondaryKey = 'RUP_INDEX', -- gamepad: face button north, like getting in a vehicle
        secondaryMapper = 'PAD_DIGITALBUTTONANY',
        disabled = true,
        onPressed = function()
            CreateThread(Inside.tryExit)
        end,
    })
end

---Resource stop: out at once, screen and HUD given back.
function Inside.stop()
    if state then
        Inside.leave('script_stop', nil, true)
    end
end
