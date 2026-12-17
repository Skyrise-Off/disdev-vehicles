-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Namespace of the resource, loaded first (after ox_lib) on both sides. Globals of this resource: Config (server, the
-- settings file) and DisDev. Every file does get-or-create on DisDev, so the load order of the modules never matters.

DisDev = DisDev or {}
DisDev.Resource = GetCurrentResourceName()
DisDev.IsServer = IsDuplicityVersion()
DisDev.Editable = DisDev.Editable or {} -- hooks of client/editable.lua and server/editable.lua

local PREFIX = ('[%s]'):format(DisDev.Resource)

lib.locale() -- player texts: locales/<ox:locale>.json (14 languages), English first

---Returns DisDev[name], created if needed (get-or-create, any load order).
---@param name string
---@return table
function DisDev.module(name)
    local mod = DisDev[name]
    if type(mod) ~= 'table' then
        mod = {}
        DisDev[name] = mod
    end
    return mod
end

---Debug line, printed only when the setting Debug is on.
---@param message string
---@param ... any format arguments
function DisDev.debug(message, ...)
    local on = (DisDev.S and DisDev.S.Debug) or (DisDev.C and DisDev.C.debug)
    if not on then
        return
    end
    print(('%s ^5[debug]^7 %s'):format(PREFIX, select('#', ...) > 0 and message:format(...) or message))
end

---@param message string
function DisDev.info(message)
    print(('%s %s'):format(PREFIX, message))
end

---@param message string
function DisDev.warn(message)
    print(('%s ^3%s^7'):format(PREFIX, message))
end

---@param message string
function DisDev.error(message)
    print(('%s ^1%s^7'):format(PREFIX, message))
end

---Calls a hook of an editable file inside pcall. An error is printed and the caller uses its own default (first
---return value false). The caller ALWAYS validates what the hook returns.
---@param name string
---@param ... any
---@return boolean called
---@return any ...
function DisDev.callHook(name, ...)
    local hook = DisDev.Editable[name]
    if type(hook) ~= 'function' then
        return false
    end
    local result = table.pack(pcall(hook, ...))
    if not result[1] then
        DisDev.error(('hook %s failed: %s'):format(name, tostring(result[2])))
        return false
    end
    return true, table.unpack(result, 2, result.n)
end

---Calls a « Can… » hook (last word before an action). No hook: allowed. A hook in error: REFUSED (a broken rule never
---opens anything, lesson of 13/12). false: refused, with its locale key when it is a known one.
---@param name string
---@param ... any
---@return boolean allowed
---@return string? localeKey refusal text
function DisDev.callCanHook(name, ...)
    local hook = DisDev.Editable[name]
    if type(hook) ~= 'function' then
        return true
    end
    local result = table.pack(pcall(hook, ...))
    if not result[1] then
        DisDev.error(('hook %s failed: %s'):format(name, tostring(result[2])))
        return false, 'err_generic'
    end
    if result[2] == false then
        return false, DisDev.isKey(result[3]) and result[3] or 'err_generic'
    end
    return true
end

---Calls a hook in its own thread: for the « something happened » hooks, never inside a check (nothing is returned).
---@param name string
---@param ... any
function DisDev.callHookLater(name, ...)
    local args = table.pack(...)
    CreateThread(function()
        DisDev.callHook(name, table.unpack(args, 1, args.n))
    end)
end

---Is this a known locale key? (refusal keys sent by the server or given by the editable hooks)
---@param key any
---@return boolean
function DisDev.isKey(key)
    return type(key) == 'string' and #key <= 64 and key:match('^[%w_]+$') ~= nil and locale(key) ~= key
end

---Text of a refusal key, with its format arguments: a known text, else the generic one (never a raw key on screen).
---@param key any
---@param ... any format arguments of the text
---@return string
function DisDev.text(key, ...)
    if DisDev.isKey(key) then
        return locale(key, ...)
    end
    return locale('err_generic')
end

---A plate without its padding spaces (the game pads plates to 8 characters), nil when empty or not a string.
---@param plate any
---@return string?
function DisDev.trimPlate(plate)
    if type(plate) ~= 'string' then
        return nil
    end
    local trimmed = plate:match('^%s*(.-)%s*$')
    return trimmed ~= '' and trimmed or nil
end

---Is a resource with exactly this name on the server (and not this one)? Used for LegacyFuel: our `provide` makes
---GetResourceState('LegacyFuel') answer for us, so a real one is found in the list of the resources.
---@param name string
---@return boolean
function DisDev.resourcePresent(name)
    if name == DisDev.Resource then
        return false
    end
    for i = 0, GetNumResources() - 1 do
        if GetResourceByFindIndex(i) == name then
            return true
        end
    end
    return false
end

---A table bounded to `max` keys: when it is full the OLDEST key goes, one at a time (never everything at once: a
---flood of new keys cannot wipe what was noted before it, lesson 12/12). Values are never nil.
---@class DisDevLru
---@field get fun(k: any): any
---@field set fun(k: any, v: any)
---@field remove fun(k: any)
---@field clear fun()
---@field size fun(): integer

---@param max integer
---@return DisDevLru
function DisDev.lru(max)
    local data, stamp, queue, head, tail, count, n = {}, {}, {}, 1, 0, 0, 0
    local self = {}
    ---Rebuilds the queue from the live keys (removed keys leave stale entries behind).
    local function compact()
        local live = {}
        for i = head, tail do
            local e = queue[i]
            if e and stamp[e[1]] == e[2] then
                live[#live + 1] = e
            end
        end
        queue, head, tail = live, 1, #live
    end
    function self.get(k)
        return data[k]
    end
    function self.set(k, v)
        if data[k] == nil then
            count, n = count + 1, n + 1
            stamp[k] = n
            tail = tail + 1
            queue[tail] = { k, n }
            while count > max and head <= tail do
                local e = queue[head]
                queue[head], head = nil, head + 1
                if e and stamp[e[1]] == e[2] then
                    data[e[1]], stamp[e[1]], count = nil, nil, count - 1
                end
            end
            if tail - head > 2 * max + 16 then
                compact()
            end
        end
        data[k] = v
    end
    function self.remove(k)
        if data[k] ~= nil then
            data[k], stamp[k], count = nil, nil, count - 1
        end
    end
    function self.clear()
        data, stamp, queue, head, tail, count = {}, {}, {}, 1, 0, 0
    end
    function self.size()
        return count
    end
    return self --[[@as DisDevLru]]
end

---Names of every resource on the server, read in ONE pass (callers check several names: never one pass per name).
---This resource is left out (our `provide` would make it look like LegacyFuel).
---@return table<string, boolean>
function DisDev.resourceSet()
    local set = {}
    for i = 0, GetNumResources() - 1 do
        local name = GetResourceByFindIndex(i)
        if name and name ~= DisDev.Resource then
            set[name] = true
        end
    end
    return set
end
