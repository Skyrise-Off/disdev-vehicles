-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Our own screens of a break in (studio rule: no interface of another script), drawn by web/src (same page as the
-- trunk prompt):
--   TheftScreen.lock(stages)   lock game of the lock pick, same design as the lock of DisDev Convoy Heist: a needle goes
--                              round once per round, any key stops it inside the lit part, X gives up. The page has the
--                              keyboard (no cursor) until the end; a missing or crashed page never keeps the player
--                              (Lua gives the focus back after its longest time: lost).
--   TheftScreen.progress(ms)   progress ring of the key cloner, no focus: X gives up, the player cannot move meanwhile.
-- The page only says won / lost; the server checks everything again (server/theft.lua).
local TheftScreen = DisDev.module('TheftScreen')
local K = DisDev.module('K')

local CANCEL = 73 -- X (INPUT_VEH_DUCK): gives up an animated action (rule of 07/12)
local LEVELS = { easy = true, medium = true, hard = true }
-- controls held during the cloning: move, sprint, jump, attack, aim, enter, cover
local FROZEN = { 30, 31, 21, 22, 24, 25, 23, 44, 140, 141, 142, 257, 263 }

local game = nil ---@type { token: string, over: table }?
local seq = 0

---@param action string
---@param data table
local function send(action, data)
    SendNUIMessage({ action = action, data = data })
end

---@param won boolean
local function lockEnd(won)
    local g = game
    if not g then
        return
    end
    game = nil
    SetNuiFocus(false, false)
    send('lockHide', { token = g.token })
    g.over:resolve(won)
end

---Lock game: one round per stage ('easy' | 'medium' | 'hard').
---@param stages string[]
---@return boolean won
function TheftScreen.lock(stages)
    lockEnd(false)
    local list = {}
    for _, level in ipairs(stages) do
        list[#list + 1] = LEVELS[level] and level or 'medium'
    end
    seq = seq + 1
    local g = { token = ('l%d_%d'):format(seq, GetGameTimer()), over = promise.new() }
    game = g
    send('lock', {
        token = g.token,
        stages = list,
        title = locale('theft_lock_title'),
        help = locale('theft_lock_help'),
        quit = locale('theft_lock_quit'),
    })
    SetNuiFocus(true, false)
    -- lesson of 13/12: a page that never answers counts as lost and gives the focus back
    SetTimeout(#list * K.LOCK_ROUND_MAX_MS + K.LOCK_MARGIN_MS, function()
        if game == g then
            lockEnd(false)
        end
    end)
    return Citizen.Await(g.over) == true
end

---Progress ring for ms (the player stands still, X gives up).
---@param ms integer
---@param label string
---@return boolean done
function TheftScreen.progress(ms, label)
    send('progress', { visible = true, ms = ms, label = label, quit = locale('theft_lock_quit') })
    local untilAt, done = GetGameTimer() + ms, true
    while GetGameTimer() < untilAt do
        Wait(0) -- frame: only during the cloning
        for i = 1, #FROZEN do
            DisableControlAction(0, FROZEN[i], true)
        end
        if IsControlJustPressed(0, CANCEL) or IsDisabledControlJustPressed(0, CANCEL) or IsPedRagdoll(cache.ped) then
            done = false
            break
        end
    end
    send('progress', { visible = false })
    return done
end

RegisterNUICallback('lockOver', function(data, cb)
    if type(data) == 'table' and game and data.token == game.token then
        lockEnd(data.won == true)
    end
    cb({ ok = true })
end)

---Resource stopping: the focus is given back, the screens hidden.
function TheftScreen.stop()
    if game then
        game = nil
        SetNuiFocus(false, false)
    end
    send('lockHide', {})
    send('progress', { visible = false })
end
