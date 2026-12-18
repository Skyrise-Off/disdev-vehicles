-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Our vehicle functions win from the installation, without a gesture (product rule, 18/12): a known competing script
-- (K.TAKEOVER: esx_cruisecontrol) found started while one of the sections it covers is on is stopped here, by its
-- name, never touching its files:
--   * StopResource (the native needs no ace, unlike the console command `stop`), never from inside its own start
--     event (every call goes through SetTimeout 0);
--   * started again when we stop, or when every section it covers is turned off (the owner chose its functions);
--   * stopped K.TAKEOVER_MAX times in K.TAKEOVER_WINDOW_MS (something starts it again) or not stoppable: left running,
--     one urgent line « À traiter » in /disdev says what to remove;
--   * one line on the status card of /disdev while it is stopped by us (a state, nothing to do).
local ServerTakeover = DisDev.module('ServerTakeover')
local Takeover = DisDev.module('Takeover')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local TODO_KEY = 'takeover_failed'

local history = {} ---@type table<string, integer[]> GetGameTimer() of our stops, per script
local stoppedByUs = {} ---@type table<string, true> scripts we stopped (started again when we stop)
local failed = {} ---@type table<string, true> scripts left running: not stoppable, or started again and again
local todoOpen = false

---@param name string
---@return boolean watched by the takeover
function ServerTakeover.watches(name)
    for _, entry in ipairs(K.TAKEOVER) do
        if entry.name == name then
            return true
        end
    end
    return false
end

---Stops a competing script (StopResource), within the limit of stops.
---@param name string
---@return boolean stopped
local function stopOne(name)
    local list = history[name] or {}
    history[name] = list
    local now = GetGameTimer()
    if not Takeover.mayStop(list, now) then
        return false -- something starts it again and again: left running, the owner decides
    end
    list[#list + 1] = now
    local ok, res = pcall(StopResource, name)
    local state = GetResourceState(name)
    if ok and res ~= false and (state == 'stopped' or state == 'stopping') then
        if not stoppedByUs[name] then
            DisDev.info(
                ('%s arrêté automatiquement : DisDev Vehicles le remplace. / stopped automatically: replaced by DisDev Vehicles.'):format(
                    name
                )
            )
        end
        stoppedByUs[name] = true
        return true
    end
    DisDev.warn(('%s could not be stopped (%s, %s): left running'):format(name, tostring(res), tostring(state)))
    return false
end

---Starts again a script we stopped.
---@param name string
local function startOne(name)
    stoppedByUs[name] = nil
    if GetResourceState(name) == 'stopped' then
        pcall(StartResource, name)
        DisDev.info(('%s relancé : ses fonctions reprennent. / started again.'):format(name))
    end
end

---Opens or closes the « À traiter » line (scripts left running).
local function syncTodo()
    local names = ServerTakeover.failed()
    if #names == 0 then
        if todoOpen then
            todoOpen = false
            Fw.resolveTodo(TODO_KEY)
        end
        return
    end
    todoOpen = true
    local list = table.concat(names, ', ')
    Fw.todo({
        key = TODO_KEY,
        severity = 'urgent',
        title = locale('todo_takeover', list),
        text = locale('todo_takeover_text', list, list),
        link = { module = Fw.MODULE_ID, section = 'status' },
    })
end

---Reads the watched scripts again and stops (or starts again) each one as the settings say. Called on our start, on
---the start or stop of a watched script and when the settings change (always through SetTimeout 0).
function ServerTakeover.scan()
    if not DisDev.running then
        return
    end
    for _, entry in ipairs(K.TAKEOVER) do
        local name = entry.name
        local state = GetResourceState(name)
        local wanted = Takeover.wanted(entry, DisDev.S)
        if state == 'started' and wanted then
            failed[name] = not stopOne(name) or nil
        elseif not wanted then
            failed[name] = nil
            if stoppedByUs[name] then
                startOne(name) -- every section it covers is off: its functions come back
            end
        elseif state ~= 'started' then
            failed[name] = nil -- stopped (by us or by the owner) or removed
            if state == 'missing' then
                stoppedByUs[name] = nil
            end
        end
    end
    syncTodo()
end

---This resource stops: the scripts we stopped are started again (they are the functions of the server without us).
function ServerTakeover.restore()
    for _, entry in ipairs(K.TAKEOVER) do
        if stoppedByUs[entry.name] then
            startOne(entry.name)
        end
    end
    stoppedByUs = {}
    if todoOpen then
        todoOpen = false
        Fw.resolveTodo(TODO_KEY)
    end
end

---@return string[] scripts stopped by us now (status card)
function ServerTakeover.stopped()
    local out = {}
    for _, entry in ipairs(K.TAKEOVER) do
        if stoppedByUs[entry.name] and not failed[entry.name] then
            out[#out + 1] = entry.name
        end
    end
    return out
end

---@return string[] scripts left running (« À traiter »)
function ServerTakeover.failed()
    local out = {}
    for _, entry in ipairs(K.TAKEOVER) do
        if failed[entry.name] then
            out[#out + 1] = entry.name
        end
    end
    return out
end
