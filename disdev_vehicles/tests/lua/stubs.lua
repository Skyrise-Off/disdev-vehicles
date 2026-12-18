-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Offline harness (never loaded by the game): fakes of FiveM, ox_lib, ox_inventory, ox_target and disdev_core, then
-- the REAL files of the resource in the order of fxmanifest.lua (server side or client side). Adapted from the trunk
-- harness of the ox_target fork (own MIT code). Run from the resource root: lua tests/lua/<suite>.lua [report]
package.path = './?.lua;' .. package.path
dofile('tests/lua/json.lua')

local Stubs = {}
local results, failures = {}, 0

---@param name string
---@param ok any
---@param detail any
function Stubs.check(name, ok, detail)
    if ok then
        results[#results + 1] = '[OK] ' .. name
    else
        failures = failures + 1
        results[#results + 1] = '[ECHEC] ' .. name .. (detail ~= nil and (' -- ' .. tostring(detail)) or '')
    end
end

---@return integer
function Stubs.failures()
    return failures
end

function Stubs.finish()
    results[#results + 1] = ('%d ok, %d fail'):format(#results - failures, failures)
    local text = table.concat(results, '\n') .. '\n'
    if arg[1] then
        local f = io.open(arg[1], 'w')
        if f then
            f:write(text)
            f:close()
        end
    else
        io.write(text)
    end
    os.exit(failures == 0 and 0 or 1)
end

---@param path string
---@return string
function Stubs.read(path)
    local f = assert(io.open(path, 'rb'), path)
    local text = f:read('a')
    f:close()
    return (text:gsub('\r\n', '\n'))
end

Stubs.fr = json.decode(Stubs.read('locales/fr.json'))

---------------------------------------------------------------- time and threads

Stubs.now = 100000
function GetGameTimer()
    return math.floor(Stubs.now)
end
local threads, timers = {}, {}
local function resume(t)
    local ok, ms = coroutine.resume(t.co)
    if not ok then
        error(ms, 0)
    end
    t.at = Stubs.now + (ms or 0)
end
function CreateThread(fn)
    local t = { co = coroutine.create(fn), at = 0 }
    threads[#threads + 1] = t
    resume(t)
end
-- promises of FiveM: Citizen.Await waits (inside a thread) until the promise is resolved
promise = {
    new = function()
        local p = { done = false }
        function p.resolve(self, value)
            if not self.done then
                self.done, self.value = true, value
            end
        end
        return p
    end,
}
Citizen = {
    CreateThread = CreateThread,
    Await = function(p)
        while not p.done do
            assert(coroutine.isyieldable(), 'Citizen.Await outside a thread')
            coroutine.yield(1)
        end
        return p.value
    end,
}
function Wait(ms)
    if coroutine.isyieldable() then
        coroutine.yield(math.max(1, ms))
    end
end
function SetTimeout(ms, fn)
    timers[#timers + 1] = { at = Stubs.now + ms, fn = fn }
end
---@return integer threads still alive
function Stubs.liveThreads()
    local n = 0
    for _, t in ipairs(threads) do
        if coroutine.status(t.co) ~= 'dead' then
            n = n + 1
        end
    end
    return n
end

---Moves the clock by steps of 250 ms, running the due timers and threads.
---@param ms integer
function Stubs.advance(ms)
    local stop = Stubs.now + ms
    while Stubs.now < stop do
        Stubs.now = Stubs.now + 250
        local due = timers
        timers = {}
        for _, t in ipairs(due) do
            if t.at <= Stubs.now then
                t.fn()
            else
                timers[#timers + 1] = t
            end
        end
        local list = threads
        threads = {}
        for _, t in ipairs(list) do
            if t.at <= Stubs.now and coroutine.status(t.co) ~= 'dead' then
                resume(t)
            end
            if coroutine.status(t.co) ~= 'dead' then
                threads[#threads + 1] = t
            end
        end
    end
end

---------------------------------------------------------------- vectors, hashes

local vmeta = {}
vmeta.__index = vmeta
vmeta.__sub = function(a, b)
    return setmetatable({ x = a.x - b.x, y = a.y - b.y, z = (a.z or 0) - (b.z or 0) }, vmeta)
end
vmeta.__add = function(a, b)
    return setmetatable({ x = a.x + b.x, y = a.y + b.y, z = (a.z or 0) + (b.z or 0) }, vmeta)
end
vmeta.__len = function(a)
    return math.sqrt(a.x * a.x + a.y * a.y + (a.z or 0) * (a.z or 0))
end
function vector3(x, y, z)
    return setmetatable({ x = x, y = y, z = z }, vmeta)
end
vec3 = vector3
function joaat(name)
    local h = 0
    for i = 1, #name do
        h = (h * 31 + name:lower():byte(i)) & 0xFFFFFFFF
    end
    if h >= 0x80000000 then
        h = h - 0x100000000 -- signed like the game
    end
    return h
end

---------------------------------------------------------------- FiveM (both sides)

function GetCurrentResourceName()
    return 'disdev_vehicles'
end
Stubs.convars = {}
function GetConvar(name, d)
    return Stubs.convars[name] or d
end
function GetConvarInt(name, d)
    return tonumber(Stubs.convars[name]) or d
end
function SetConvarReplicated(name, value)
    Stubs.convars[name] = value
end
SetConvar = SetConvarReplicated
function GetResourceMetadata()
    return '0.1.0'
end
Stubs.resourceFiles = {} -- ['ox_inventory/data/vehicles.lua'] = text of another resource
function LoadResourceFile(resource, path)
    if resource ~= 'disdev_vehicles' then
        return Stubs.resourceFiles[resource .. '/' .. path]
    end
    local f = io.open(path, 'rb')
    if not f then
        return nil
    end
    local text = f:read('a')
    f:close()
    return text
end
Stubs.bagHandlers = {}
function AddStateBagChangeHandler(key, bag, fn)
    Stubs.bagHandlers[#Stubs.bagHandlers + 1] = { key = key, bag = bag, fn = fn }
    return #Stubs.bagHandlers
end
function RemoveStateBagChangeHandler(cookie)
    Stubs.bagHandlers[cookie] = false
end
---A client writes a state bag of a vehicle (server without sv_stateBagStrictMode): handlers first, then stored.
function Stubs.clientWrites(entity, key, value)
    local v = Stubs.vehicles[entity]
    for _, h in ipairs(Stubs.bagHandlers) do
        if h and (h.key == nil or h.key == key) then
            h.fn('entity:' .. v.netId, key, value)
        end
    end
    v.state[key] = value
end

---Calls the state bag handlers of this key (as FiveM does after a write).
function Stubs.bagChanged(bagName, key, value)
    for _, h in ipairs(Stubs.bagHandlers) do
        if h and (h.key == nil or h.key == key) then
            h.fn(bagName, key, value)
        end
    end
end
function GetPlayerFromStateBagName(name)
    local src = tonumber(name:match('^player:(%d+)$'))
    return src and Stubs.players[src] and src or 0
end
function GetEntityFromStateBagName(name)
    local netId = tonumber(name:match('^entity:(%d+)$'))
    return netId and Stubs.vehicles[netId + 5000] and netId + 5000 or 0
end
Stubs.server = true
function IsDuplicityVersion()
    return Stubs.server
end
Stubs.started = { ox_inventory = true, ox_target = true, ox_lib = true, oxmysql = true, es_extended = true }
Stubs.resources = { 'ox_lib', 'ox_target', 'ox_inventory', 'oxmysql', 'es_extended', 'disdev_vehicles' }
Stubs.stateOf = {} -- ['ox_target'] = 'stopping': a state other than started/missing
function GetResourceState(name)
    if Stubs.stateOf[name] then
        return Stubs.stateOf[name]
    end
    if name == 'LegacyFuel' and not Stubs.started.LegacyFuel then
        return 'started' -- provide 'LegacyFuel': FiveM answers for us
    end
    return Stubs.started[name] and 'started' or 'missing'
end
function GetNumResources()
    return #Stubs.resources
end
function GetResourceByFindIndex(i)
    return Stubs.resources[i + 1]
end
---A resource of that name exists and runs (or not).
function Stubs.resource(name, running)
    local found = false
    for i, n in ipairs(Stubs.resources) do
        if n == name then
            found = true
            if running == nil then
                table.remove(Stubs.resources, i)
            end
            break
        end
    end
    if running ~= nil and not found then
        Stubs.resources[#Stubs.resources + 1] = name
    end
    Stubs.started[name] = running or nil
end
Stubs.handlers = {}
Stubs.invoker = 'disdev_core' -- resource behind the next local event (GetInvokingResource)
function GetInvokingResource()
    return Stubs.invoker
end
function AddEventHandler(name, fn)
    Stubs.handlers[name] = Stubs.handlers[name] or {}
    table.insert(Stubs.handlers[name], fn)
    return { name = name, fn = fn }
end
function RemoveEventHandler(h)
    local list = Stubs.handlers[h.name] or {}
    for i = #list, 1, -1 do
        if list[i] == h.fn then
            table.remove(list, i)
        end
    end
end
function RegisterNetEvent(name, fn)
    if fn then
        AddEventHandler(name, fn)
    end
end
---Fires a local event; `src` becomes the global `source` during the call.
function Stubs.emit(name, src, ...)
    for _, fn in ipairs(Stubs.handlers[name] or {}) do
        source = src
        fn(...)
    end
    source = nil
end
Stubs.triggered = {} -- local events fired by the resource (TriggerEvent)
function TriggerEvent(name, ...)
    table.insert(Stubs.triggered, { name = name, args = { ... } })
end
Stubs.sent = {}
function TriggerClientEvent(name, target, ...)
    table.insert(Stubs.sent, { name = name, to = target, args = { ... } })
end
Stubs.serverEvents = {}
function TriggerServerEvent(name, ...)
    table.insert(Stubs.serverEvents, { name = name, args = { ... } })
end
---@param name string
---@param to integer?
---@return table[]
function Stubs.events(name, to)
    local out = {}
    for _, e in ipairs(Stubs.sent) do
        if e.name == name and (not to or e.to == to) then
            out[#out + 1] = e
        end
    end
    return out
end
Stubs.kvp = {}
function GetResourceKvpString(key)
    return Stubs.kvp[key]
end
function SetResourceKvp(key, value)
    Stubs.kvp[key] = value
end
GlobalState = {}
function GetPlayers()
    local out = {}
    for src in pairs(Stubs.players) do
        out[#out + 1] = tostring(src)
    end
    return out
end
function GetPlayerIdentifierByType(src)
    return 'license:' .. src
end

---------------------------------------------------------------- players and vehicles

Stubs.players = {} -- [src] = { x, y, z, bucket, vehicle, health, attached, identifier, name, dead, cuffed, job }
Stubs.vehicles = {} -- [entity] = { x, y, z, bucket, plate, model, speed, lock, doors, health, engine, owner, state }

---@param src integer
---@param p table
function Stubs.player(src, p)
    p.x, p.y, p.z = p.x or 0.0, p.y or 0.0, p.z or 0.0
    p.health = p.health or 200
    p.identifier = p.identifier or ('char:' .. src)
    p.name = p.name or ('Joueur ' .. src)
    p.cash, p.bank = p.cash or 0, p.bank or 0
    p.state = {}
    Stubs.players[src] = p
end

---@param netId integer
---@param v table
---@return integer entity
function Stubs.vehicle(netId, v)
    local entity = netId + 5000
    v.netId = netId
    v.x, v.y, v.z = v.x or 0.0, v.y or 0.0, v.z or 0.0
    v.plate = v.plate or ('TR' .. netId .. '   ')
    v.model = v.model or joaat('sultan')
    v.speed, v.lock = v.speed or 0.0, v.lock or 1
    v.doors = v.doors or {}
    v.health, v.engine, v.heading = v.health or 1000, v.engine or 1000.0, v.heading or 0.0
    v.type = v.type or 'automobile'
    v.owner = v.owner or 1
    v.state = {}
    Stubs.vehicles[entity] = v
    return entity
end

local function ped(id)
    return Stubs.players[id - 1000]
end
local function thing(ent)
    return ped(ent) or Stubs.vehicles[ent]
end
function GetPlayerPed(src)
    return Stubs.players[tonumber(src)] and 1000 + tonumber(src) or 0
end
function GetPlayerName(src)
    local p = Stubs.players[tonumber(src)]
    return p and p.name or nil
end
function GetPlayerRoutingBucket(src)
    return Stubs.players[tonumber(src)].bucket or 0
end
function GetEntityRoutingBucket(ent)
    return thing(ent).bucket or 0
end
function NetworkGetEntityFromNetworkId(netId)
    local entity = netId + 5000
    return Stubs.vehicles[entity] and entity or 0
end
function DoesEntityExist(ent)
    return thing(ent) ~= nil
end
function GetEntityType(ent)
    if Stubs.vehicles[ent] then
        return 2
    end
    return ped(ent) and 1 or 0
end
function GetVehicleType(ent)
    local v = Stubs.vehicles[ent]
    return v and v.type or nil
end
function GetVehicleNumberPlateText(ent)
    return Stubs.vehicles[ent].plate
end
function GetEntityCoords(ent)
    local t = thing(ent) or { x = 0, y = 0, z = 0 }
    return vector3(t.x, t.y, t.z)
end
function GetEntityHeading(ent)
    return thing(ent).heading or 0.0
end
function GetVehiclePedIsIn(p)
    local t = ped(p)
    return t and t.vehicle and Stubs.vehicles[t.vehicle] and t.vehicle or 0 -- a deleted vehicle: on foot
end
function GetPedInVehicleSeat(ent, seat)
    local v = Stubs.vehicles[ent]
    if seat == -1 and v and v.driver then
        return 1000 + v.driver
    end
    return 0
end
function GetVehicleDoorLockStatus(ent)
    return Stubs.vehicles[ent].lock
end
function GetVehicleDoorStatus(ent, door)
    local v = Stubs.vehicles[ent]
    return v.doors[door] or (door == 5 and v.door) or 0 -- `door` = the boot lid (trunk tests of the fork)
end
function GetIsVehicleEngineRunning(ent)
    return Stubs.vehicles[ent].running == true
end
function GetEntityHealth(ent)
    local t = thing(ent)
    return t and t.health or 0
end
function GetVehicleEngineHealth(ent)
    return Stubs.vehicles[ent].engine
end
function GetEntitySpeed(ent)
    return thing(ent).speed or 0.0
end
function GetEntityModel(ent)
    return Stubs.vehicles[ent].model
end
function GetEntityAttachedTo(ent)
    local t = ped(ent)
    return t and t.attached or 0
end
function NetworkGetEntityOwner(ent)
    return Stubs.vehicles[ent].owner
end
function NetworkGetFirstEntityOwner(ent)
    local v = Stubs.vehicles[ent]
    return v.firstOwner or v.owner
end
function NetworkGetNetworkIdFromEntity(ent)
    local v = Stubs.vehicles[ent]
    return v and v.netId or 0
end
Stubs.plateSyncMs = 0 -- SetVehicleNumberPlateText reaches the server state after this (the owner client applies it)
function SetVehicleNumberPlateText(ent, text)
    SetTimeout(Stubs.plateSyncMs, function()
        if Stubs.vehicles[ent] then
            Stubs.vehicles[ent].plate = text
        end
    end)
end
function GetAllVehicles()
    local out = {}
    for entity in pairs(Stubs.vehicles) do
        out[#out + 1] = entity
    end
    table.sort(out)
    return out
end
function GetEntityPopulationType(ent)
    return Stubs.vehicles[ent].pop or 7
end
Stubs.lockCalls = {}
function SetVehicleDoorsLocked(ent, status)
    table.insert(Stubs.lockCalls, { entity = ent, status = status })
    local v = Stubs.vehicles[ent]
    if v and not v.ignoreLock then
        v.lock = status
    end
end
local function bagOf(store, name)
    return {
        state = setmetatable({
            set = function(_, k, v)
                store[k] = v
                Stubs.bagChanged(name, k, v)
            end,
        }, { __index = store }),
    }
end
function Entity(ent)
    local t = thing(ent)
    return bagOf(t.state, t.netId and ('entity:' .. t.netId) or ('player:' .. (ent - 1000)))
end
function Player(src)
    return bagOf(Stubs.players[tonumber(src)].state, 'player:' .. src)
end

---------------------------------------------------------------- cruise control, indicators, takeover

Stubs.lights = {} -- [vehicle] = bits of the indicators (1 left, 2 right) set by SetVehicleIndicatorLights
function SetVehicleIndicatorLights(ent, turnSignal, on)
    local bit = turnSignal == 1 and 1 or 2 -- turnSignal 1 = left (bit 1), 0 = right (bit 2): checked in game 18/12
    local cur = Stubs.lights[ent] or 0
    Stubs.lights[ent] = on and (cur | bit) or (cur & ~bit)
end
function GetVehicleIndicatorLights(ent)
    return Stubs.lights[ent] or 0
end
Stubs.maxSpeed = {} -- [vehicle] = m/s
function SetEntityMaxSpeed(ent, speed)
    Stubs.maxSpeed[ent] = speed
end
Stubs.steering = 0.0
function GetVehicleSteeringAngle()
    return Stubs.steering
end
Stubs.nuiFocused = false
function IsNuiFocused()
    return Stubs.nuiFocused
end
Stubs.controls = {} -- [control] = true while pressed
function IsControlPressed(_, control)
    return Stubs.controls[control] == true
end
function IsPedAPlayer(p)
    return p >= 1000 and p < 5000
end
Stubs.resourceCalls = {} -- { 'stop' | 'start', name }
Stubs.unstoppable = {} -- [name] = true: StopResource does nothing
function StopResource(name)
    table.insert(Stubs.resourceCalls, { 'stop', name })
    if Stubs.unstoppable[name] then
        return false
    end
    Stubs.started[name] = nil
    Stubs.stateOf[name] = 'stopped'
    return true
end
function StartResource(name)
    table.insert(Stubs.resourceCalls, { 'start', name })
    Stubs.stateOf[name] = nil
    Stubs.started[name] = true
    return true
end

---------------------------------------------------------------- ox_lib

Stubs.missing = {}
function locale(key, ...)
    local text = Stubs.fr[key]
    if not text then
        Stubs.missing[#Stubs.missing + 1] = tostring(key)
        return tostring(key)
    end
    return select('#', ...) > 0 and text:format(...) or text
end
Stubs.callbacks = {}
Stubs.clientCalls = {}
Stubs.awaitAnswers = {} -- name -> function(...) returning the answer of the server
lib = {
    locale = function() end,
    callback = setmetatable({
        register = function(name, fn)
            Stubs.callbacks[name] = fn
        end,
        await = function(name, _, ...)
            table.insert(Stubs.clientCalls, { name = name, args = { ... } })
            local answer = Stubs.awaitAnswers[name]
            if answer then
                return answer(...)
            end
        end,
    }, {
        __call = function(_, name, _, cb, ...)
            table.insert(Stubs.clientCalls, { name = name, args = { ... }, cb = cb })
        end,
    }),
    onCache = function() end,
    getNearbyPlayers = function(coords, maxDistance)
        local out = {}
        for src, pl in pairs(Stubs.players) do
            local at = vector3(pl.x, pl.y, pl.z)
            if #(at - coords) <= (maxDistance or 2.0) then
                out[#out + 1] = { id = src, ped = 1000 + src, coords = at }
            end
        end
        return out
    end,
    notify = function(data)
        Stubs.notified[#Stubs.notified + 1] = { text = data.description, kind = data.type }
    end,
    addKeybind = function(data)
        return setmetatable({ data = data, disabled = data.disabled }, {
            __index = {
                disable = function(self, on)
                    self.disabled = on
                end,
                getCurrentKey = function()
                    return 'F'
                end,
            },
        })
    end,
    showTextUI = function(text)
        Stubs.textUI = text
    end,
    hideTextUI = function()
        Stubs.textUI = nil
    end,
}
cache = { ped = 1001, playerId = 1, serverId = 1, resource = 'disdev_vehicles' }
LocalPlayer = { state = {} } -- state bags of this client (a test may replace it)

---Calls a registered server callback as ox_lib would (source first).
---@param name string short name ('trunk:enter', 'fuel:start'…)
---@param src integer
function Stubs.call(name, src, ...)
    local fn = Stubs.callbacks['disdev_vehicles:' .. name]
    assert(fn, 'callback not registered: ' .. name)
    return fn(src, ...)
end

---------------------------------------------------------------- ox_inventory, ox_target, disdev_core

Stubs.hooks, Stubs.audits, Stubs.notified, Stubs.todos, Stubs.access = {}, {}, {}, {}, {}
Stubs.owned = {} -- trimmed plate -> identifier
Stubs.money = {} -- calls of the money exports
Stubs.weapon = {} -- src -> { name, slot, metadata, count }
Stubs.items = {} -- AddItem calls
Stubs.inv = {} -- src -> { [slot] = { name, count, metadata } } (keys)
Stubs.ownedModels = {} -- trimmed plate -> model hash saved with the owned vehicle
Stubs.counts = {} -- src -> { [item] = count } (plain items without metadata)
Stubs.stashes, Stubs.forced, Stubs.removedInv, Stubs.cleared = {}, {}, {}, {} -- RegisterStash, forceOpenInventory, RemoveInventory

---Gives a key to a fake inventory (test setup), returns its slot.
---@param src integer
---@param plate string
---@param model integer
---@return integer slot
function Stubs.giveKey(src, plate, model)
    local inv = Stubs.inv[src] or {}
    Stubs.inv[src] = inv
    local slot = #inv + 1
    inv[slot] = { name = 'vehicle_key', count = 1, metadata = { plate = plate, model = model } }
    return slot
end

---@param src integer
---@return integer
function Stubs.keyCount(src)
    local n = 0
    for _, v in pairs(Stubs.inv[src] or {}) do
        if v and v.name == 'vehicle_key' then
            n = n + v.count
        end
    end
    return n
end
Stubs.targets = { vehicle = {}, model = {}, localEntity = {} }
Stubs.exported = {}
Stubs.coreSettings = nil

local exportsTable = {
    disdev_core = {
        IsDead = function(_, src)
            return Stubs.players[src] and Stubs.players[src].dead -- nil = unknown (ESX)
        end,
        IsRestrained = function(_, src)
            return Stubs.players[src] and Stubs.players[src].cuffed
        end,
        RegisterItems = function(_, list)
            Stubs.registeredItems = list
            return true
        end,
        RegisterModule = function(_, def)
            Stubs.module = def
            return true
        end,
        GetSettings = function()
            return Stubs.coreSettings
        end,
        Audit = function(_, entry)
            table.insert(Stubs.audits, entry)
        end,
        Log = function(_, level, event)
            Stubs.logs = Stubs.logs or {}
            table.insert(Stubs.logs, { level = level, event = event })
        end,
        AddTodo = function(_, def)
            Stubs.todos[def.key] = def
            return true
        end,
        ResolveTodo = function(_, key)
            Stubs.todos[key] = nil
            return true
        end,
        HasAccess = function(_, src, level)
            local have = Stubs.access[src]
            return have == 'edit' or (have == 'view' and level == 'view')
        end,
        GetIdentifier = function(_, src)
            return Stubs.players[src] and Stubs.players[src].identifier
        end,
        GetName = function(_, src)
            return Stubs.players[src] and Stubs.players[src].name
        end,
        GetJob = function(_, src)
            return Stubs.players[src] and Stubs.players[src].job
        end,
        GetMoney = function(_, src, account)
            local p = Stubs.players[src]
            return p and p[account]
        end,
        RemoveMoney = function(_, src, account, amount, reason)
            local p = Stubs.players[src]
            table.insert(
                Stubs.money,
                { kind = 'remove', src = src, account = account, amount = amount, reason = reason }
            )
            if Stubs.payFails then
                return false, 'failed', Stubs.payFails -- 'refused' (nothing moved) or 'error' (unknown)
            end
            if not p or p[account] < amount then
                return false, 'insufficient_funds'
            end
            p[account] = p[account] - amount
            return true
        end,
        AddMoney = function(_, src, account, amount, reason)
            local p = Stubs.players[src]
            table.insert(Stubs.money, { kind = 'add', src = src, account = account, amount = amount, reason = reason })
            if not p then
                return false, 'not_loaded'
            end
            p[account] = p[account] + amount
            return true
        end,
        AddOfflineMoney = function(_, identifier, account, amount, reason)
            table.insert(Stubs.money, { kind = 'offline', identifier = identifier, account = account, amount = amount })
            if Stubs.offlineAnswer then
                return Stubs.offlineAnswer()
            end
            return true, 0
        end,
        RemoveOfflineMoney = function(_, identifier, account, amount)
            table.insert(
                Stubs.money,
                { kind = 'offline_remove', identifier = identifier, account = account, amount = amount }
            )
            if Stubs.offlineAnswer then
                return Stubs.offlineAnswer()
            end
            return true, 0
        end,
        GetOwnedVehicle = function(_, plate, owner)
            local id = Stubs.owned[plate]
            if not id or (owner and owner ~= id) then
                return nil
            end
            return { owner = id, plate = plate, props = { model = Stubs.ownedModels[plate] } }
        end,
        GetSourceByIdentifier = function(_, identifier)
            for src, p in pairs(Stubs.players) do
                if p.identifier == identifier then
                    return src
                end
            end
            return nil
        end,
        Notify = function(_, src, text, kind)
            table.insert(Stubs.notified, { to = src, text = text, kind = kind })
            return true
        end,
    },
    ox_inventory = {
        registerHook = function(_, name, fn, opts)
            if Stubs.hookFails then
                error('hooks refused')
            end
            Stubs.hooks[#Stubs.hooks + 1] = { name = name, fn = fn, opts = opts, id = 'h' .. (#Stubs.hooks + 1) }
            return 'h' .. #Stubs.hooks
        end,
        removeHooks = function(_, id)
            for i = #Stubs.hooks, 1, -1 do
                if Stubs.hooks[i].id == id then
                    table.remove(Stubs.hooks, i)
                end
            end
        end,
        GetCurrentWeapon = function(_, src)
            return Stubs.weapon[src]
        end,
        SetMetadata = function(_, src, slot, metadata)
            local w = Stubs.weapon[src]
            if w and w.slot == slot then
                w.metadata = metadata
            end
        end,
        CanCarryItem = function()
            return not Stubs.inventoryFull
        end,
        AddItem = function(_, src, item, count, metadata)
            if Stubs.addRaises then -- an error of the export, after (true) or before (false) the item was added
                if Stubs.addRaises == 'after' then
                    Stubs.canCount = (Stubs.canCount or 0) + 1
                    if item == 'vehicle_key' then
                        local inv = Stubs.inv[src] or {}
                        Stubs.inv[src] = inv
                        inv[#inv + 1] = { name = item, count = 1, metadata = metadata }
                    end
                end
                error('ox_inventory failed')
            end
            table.insert(Stubs.items, { src = src, item = item, count = count, metadata = metadata })
            if item == 'vehicle_key' then
                if Stubs.addFails then
                    return false, Stubs.addFails == true and 'inventory_full' or Stubs.addFails
                end
                local inv = Stubs.inv[src] or {}
                Stubs.inv[src] = inv
                inv[#inv + 1] = { name = item, count = 1, metadata = metadata }
                return true
            end
            if not Stubs.addFails then
                Stubs.canCount = (Stubs.canCount or 0) + 1
            end
            return not Stubs.addFails
        end,
        GetItemCount = function(_, src, item)
            if item == 'vehicle_key' then
                return Stubs.keyCount(src)
            end
            if Stubs.counts[src] and Stubs.counts[src][item] then
                return Stubs.counts[src][item] -- plain items of the break in (lockpick, key_cloner)
            end
            return Stubs.canCount or 0
        end,
        Search = function(_, src, kind, item)
            if Stubs.searchFails then
                return false
            end
            local out = {}
            for slot, v in pairs(Stubs.inv[src] or {}) do
                if v and v.name == item and kind == 'slots' then
                    out[#out + 1] = { slot = slot, name = v.name, count = v.count, metadata = v.metadata }
                end
            end
            return out
        end,
        GetSlot = function(_, src, slot)
            local v = (Stubs.inv[src] or {})[slot]
            return v and { slot = slot, name = v.name, count = v.count, metadata = v.metadata } or nil
        end,
        RemoveItem = function(_, src, item, count, _, slot)
            if slot == nil and Stubs.counts[src] and Stubs.counts[src][item] then
                if Stubs.counts[src][item] < count then
                    return false
                end
                Stubs.counts[src][item] = Stubs.counts[src][item] - count
                return true
            end
            local inv = Stubs.inv[src] or {}
            local v = inv[slot]
            if not v or v.name ~= item or v.count < count then
                return false
            end
            inv[slot] = false
            return true
        end,
        RegisterStash = function(_, id, label, slots, weight, owner, groups, coords)
            Stubs.stashes[id] = { label = label, slots = slots, weight = weight, groups = groups, coords = coords }
        end,
        GetInventory = function(_, ref)
            -- like ox_inventory 2.48: a string id starting with « trunk » / « glove » is read as the trunk of a vehicle
            -- with that plate (none: nil); { id =, type = 'stash' } loads the registered stash
            local id = type(ref) == 'table' and ref.id or ref
            if type(ref) ~= 'table' or ref.type ~= 'stash' then
                if type(id) == 'string' and (id:find('^trunk') or id:find('^glove')) then
                    return nil
                end
            end
            local st = Stubs.stashes[id]
            if Stubs.foreignStash == id then
                return { id = id, groups = { police = 0 } } -- another resource owns an inventory of that id
            end
            return st and { id = id, groups = st.groups } or nil
        end,
        ClearInventory = function(_, id)
            Stubs.cleared[#Stubs.cleared + 1] = id
        end,
        RemoveInventory = function(_, id)
            Stubs.stashes[id] = nil
            Stubs.removedInv[#Stubs.removedInv + 1] = id
        end,
        forceOpenInventory = function(_, src, kind, id)
            Stubs.forced[#Stubs.forced + 1] = { src = src, kind = kind, id = id }
            return id
        end,
        openInventory = function(_, kind, data)
            Stubs.opened = { kind = kind, data = data }
            return true
        end,
    },
    oxmysql = {
        -- owner of a plate read in the framework table (Fw.vehicleOwner after a nil of the core)
        query = function(_, _, params, cb)
            if Stubs.sqlFails then
                error('query failed')
            end
            local id = Stubs.owned[params[1]]
            cb(id and { { o = id } } or {})
        end,
        scalar = function(_, _, params, cb)
            local id = Stubs.owned[params[1]]
            cb(id and params[3] == id and 1 or nil)
        end,
    },
    ox_target = {
        addGlobalVehicle = function(_, options)
            for _, o in ipairs(options) do
                Stubs.targets.vehicle[#Stubs.targets.vehicle + 1] = o
            end
        end,
        removeGlobalVehicle = function(_, names)
            local drop = {}
            for _, n in ipairs(type(names) == 'table' and names or { names }) do
                drop[n] = true
            end
            for i = #Stubs.targets.vehicle, 1, -1 do
                if drop[Stubs.targets.vehicle[i].name] then
                    table.remove(Stubs.targets.vehicle, i)
                end
            end
        end,
        addModel = function(_, models, options)
            for _, o in ipairs(options) do
                Stubs.targets.model[#Stubs.targets.model + 1] = { models = models, option = o }
            end
        end,
        removeModel = function()
            Stubs.targets.model = {}
        end,
        addLocalEntity = function(_, entities, options)
            for _, entity in ipairs(type(entities) == 'table' and entities or { entities }) do
                Stubs.targets.localEntity[entity] = options
            end
        end,
        removeLocalEntity = function(_, entities)
            for _, entity in ipairs(type(entities) == 'table' and entities or { entities }) do
                Stubs.targets.localEntity[entity] = nil
            end
        end,
    },
}
exports = setmetatable({}, {
    __index = function(_, res)
        return exportsTable[res] or {}
    end,
    __call = function(_, name, fn)
        Stubs.exported[name] = fn
    end,
})
Stubs.exports = exportsTable

---@param action string
---@return integer
function Stubs.audited(action)
    local n = 0
    for _, a in ipairs(Stubs.audits) do
        if a.action == action then
            n = n + 1
        end
    end
    return n
end

---Option of ox_target added by the resource, by name.
---@param name string
---@return table?
function Stubs.option(name)
    for _, o in ipairs(Stubs.targets.vehicle) do
        if o.name == name then
            return o
        end
    end
    for _, m in ipairs(Stubs.targets.model) do
        if m.option.name == name then
            return m.option
        end
    end
end

---------------------------------------------------------------- loader

---Files of one side, in the order of fxmanifest.lua (globs expanded, @ox_lib skipped).
---@param side string 'server' | 'client'
---@param replace table<string, string>? path -> source code to load instead (mutants)
---@return table DisDev
function Stubs.load(side, replace)
    Stubs.server = side == 'server'
    local manifest = Stubs.read('fxmanifest.lua')
    local files = {}
    local function block(name)
        local body = manifest:match(name .. '%(%{(.-)%}%)')
        for path in (body or ''):gmatch("'([^']+)'") do
            if path:sub(1, 1) ~= '@' then
                if path == 'config/*.lua' then
                    for _, f in ipairs({
                        'config/doors.lua',
                        'config/keys.lua',
                        'config/trunk.lua',
                        'config/fuel.lua',
                        'config/stations.lua',
                        'config/theft.lua',
                        'config/mileage.lua',
                        'config/seatbelt.lua',
                        'config/cruise.lua',
                        'config/indicators.lua',
                    }) do
                        files[#files + 1] = f
                    end
                else
                    files[#files + 1] = path
                end
            end
        end
    end
    block('shared_scripts')
    block(side == 'server' and 'server_scripts' or 'client_scripts')
    -- a fresh side: registries emptied (the world of players and vehicles is kept)
    Stubs.handlers, Stubs.bagHandlers, Stubs.callbacks, Stubs.exported = {}, {}, {}, {}
    Stubs.hooks, Stubs.sent, Stubs.audits, Stubs.notified, Stubs.money = {}, {}, {}, {}, {}
    Stubs.targets, Stubs.clientCalls, Stubs.serverEvents, Stubs.items = { vehicle = {}, model = {} }, {}, {}, {}
    threads, timers = {}, {}
    GlobalState = {}
    DisDev, Config = nil, nil
    for _, path in ipairs(files) do
        local source = replace and replace[path] or Stubs.read(path)
        local chunk = assert(load(source, '@' .. path))
        chunk()
    end
    return DisDev
end

---Server loaded and started (onResourceStart of the resource), with disdev_core started or not.
---@param withCore boolean
---@return table DisDev
function Stubs.startServer(withCore, replace)
    Stubs.started.disdev_core = withCore or nil
    local ns = Stubs.load('server', replace)
    Stubs.emit('onResourceStart', nil, 'disdev_vehicles')
    Stubs.advance(500)
    return ns
end

---Strict entities (like FXServer): a native on a vehicle handle that no longer exists raises « invalid entity ».
---Vehicle handles are netId + 5000 in this harness; peds (1000 + source) are left alone.
Stubs.strictEntities = false
for _, name in ipairs({
    'GetEntityCoords',
    'GetEntityRoutingBucket',
    'GetEntityModel',
    'GetEntityType',
    'GetEntityAttachedTo',
    'GetEntityPopulationType',
    'GetVehicleType',
    'GetVehicleNumberPlateText',
    'GetVehicleDoorLockStatus',
    'GetPedInVehicleSeat',
    'NetworkGetFirstEntityOwner',
    'SetVehicleDoorsLocked',
}) do
    local real = _G[name]
    if real then
        _G[name] = function(ent, ...)
            if Stubs.strictEntities and math.type(ent) == 'integer' and ent >= 5000 and not Stubs.vehicles[ent] then
                error(('Tried to access invalid entity: %d (%s)'):format(ent, name), 2)
            end
            return real(ent, ...)
        end
    end
end

return Stubs
