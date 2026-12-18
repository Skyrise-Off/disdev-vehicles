-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Server exports CanStartEngine / ToggleEngine (HUDs, engine scripts) on the REAL server files: our engine rule
-- (setting « key needed to start the engine », off by default = always true), the driver seat, the client event that
-- applies it. Mutants: the key rule and the driver seat.
-- Run from the resource root: lua tests/lua/engine.lua [report]
local Stubs = dofile('tests/lua/stubs.lua')
local check = Stubs.check

local SULTAN = joaat('sultan')

---@param replace table?
---@return table DisDev
local function boot(replace)
    Stubs.players, Stubs.vehicles, Stubs.owned, Stubs.ownedModels, Stubs.inv = {}, {}, {}, {}, {}
    Stubs.coreSettings = {}
    Stubs.invoker = 'disdev_core'
    local ns = Stubs.startServer(true, replace)
    Stubs.advance(500)
    Stubs.player(1, { identifier = 'char:1' })
    Stubs.player(2, { identifier = 'char:2' })
    Stubs.owned['MINE 50'], Stubs.ownedModels['MINE 50'] = 'char:1', SULTAN
    return ns
end

local function setting(on)
    Stubs.coreSettings = { Keys = { engine = on } }
    Stubs.invoker = 'disdev_core'
    Stubs.emit('disdev_core:settingsChanged', '', 'vehicles')
end

---Calls an export inside a thread (the owner may be read in the base).
local function call(name, ...)
    local args, out = table.pack(...), nil
    CreateThread(function()
        out = table.pack(Stubs.exported[name](table.unpack(args, 1, args.n)))
    end)
    Stubs.advance(250)
    assert(out, 'export did not finish')
    return table.unpack(out, 1, out.n)
end

---@param replace table?
---@return table facts
local function facts(replace)
    local ns = boot(replace)
    local f = {}
    local mine = Stubs.vehicle(50, { plate = 'MINE 50', model = SULTAN })
    ns.Trunks.see(mine, 'MINE 50')
    local npc = Stubs.vehicle(60, { plate = 'NPC 60', pop = 4 })
    Stubs.giveKey(1, 'MINE 50', SULTAN & 0xFFFFFFFF)
    f.offTrue = call('CanStartEngine', 2, 50) == true -- factory: the key is not needed
    setting(true)
    f.noKey = call('CanStartEngine', 2, 50) == false
    f.withKey = call('CanStartEngine', 1, 50) == true
    f.street = call('CanStartEngine', 2, 60) == true
    f.badVehicle = call('CanStartEngine', 1, 999) == false
    -- ToggleEngine: driver seat, then the rule
    Stubs.sent = {}
    local ok, code = call('ToggleEngine', 1, 50, true)
    f.notDriver = ok == false and code == 'not_driver' and #Stubs.events('disdev_vehicles:keys:setEngine') == 0
    Stubs.vehicles[mine].driver = 2
    ok, code = call('ToggleEngine', 2, 50, true)
    f.driverNoKey = ok == false and code == 'no_key' and #Stubs.events('disdev_vehicles:keys:setEngine') == 0
    ok = call('ToggleEngine', 2, 50, false)
    f.stopAlways = ok == true and #Stubs.events('disdev_vehicles:keys:setEngine', 2) == 1
    Stubs.vehicles[mine].driver = 1
    ok = call('ToggleEngine', 1, 50, true)
    local sent = Stubs.events('disdev_vehicles:keys:setEngine', 1)[1]
    f.driverKey = ok == true and sent ~= nil and sent.args[1] == 50 and sent.args[2] == true
    f.badArg = select(2, call('ToggleEngine', 1, 50, 'yes')) == 'invalid'
    Stubs.vehicles[npc].driver = 2
    f.streetToggle = call('ToggleEngine', 2, 60, true) == true
    Stubs.emit('onResourceStop', nil, 'disdev_vehicles')
    return f
end

local base = facts()
for name, value in pairs(base) do
    check('engine exports: ' .. name, value == true)
end
check(
    'K.EVENT prefix used by the test',
    Stubs.read('shared/constants.lua'):find("K.EVENT = 'disdev_vehicles:'", 1, true) ~= nil
)

local function mutant(label, path, from, to, fact)
    local src = Stubs.read(path)
    local s, e = src:find(from, 1, true)
    check('mutant pattern found: ' .. label, s ~= nil)
    if s then
        local f = facts({ [path] = src:sub(1, s - 1) .. to .. src:sub(e + 1) })
        check('mutant killed: ' .. label, f[fact] == false)
    end
end
mutant(
    'the key rule',
    'server/keys.lua',
    "return judged ~= nil and Keys.hasAccess(src, entity, judged, 'engine') == true",
    'return true',
    'noKey'
)
mutant(
    'the driver seat',
    'server/keys.lua',
    'if GetPedInVehicleSeat(entity, -1) ~= GetPlayerPed(src) then',
    'if false then',
    'notDriver'
)
mutant(
    'the rule on start',
    'server/keys.lua',
    'if on and not Keys.canStartEngine(src, entity) then',
    'if false then',
    'driverNoKey'
)

Stubs.finish()
