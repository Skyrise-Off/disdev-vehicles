-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Refuel at a pump, jerrican bought, filled and poured. The server computes every quantity and every price.
-- Pump / charger (like a real pump, 18/12): the card was inserted when the nozzle was taken (FuelStations.take: an
--   account that holds at least one litre). « Faire le plein » plugs the nozzle into the vehicle: planned litres =
--   min(missing according to the server level, what the account holds now, what he asked); nothing is taken yet, the
--   session runs on the server clock while the player waits where he likes. It ends by itself (`seconds`), when he
--   unplugs, when the vehicle tears the hose off, when the account runs out (read every K.FUNDS_CHECK_MS), or when he
--   leaves: poured = planned x elapsed / seconds, bounded again by what is missing now; THEN the price of what was
--   poured is taken from the account of the card (never more than it holds). The client can never end such a session.
-- Jerrican: the planned price is taken IN ADVANCE; at the end (or on X, or by itself `seconds` + K.SESSION_GRACE_S
--   later), poured = planned x elapsed / seconds, the part not poured is refunded. A session closes once.
-- The client never sends a price nor a poured quantity. Every session keeps the identifier of the character who paid:
-- a player gone or switched to another character is refunded offline by identifier (disdev_core), never through the
-- source (it may be somebody else now). The hook CanRefuel is asked first on every path (pump, jerrican bought, filled,
-- poured) while the player is reserved, and every check is read after it (it may wait). Money: server/fuel_payment.lua.
local Sessions = DisDev.module('FuelSessions')
local FuelState = DisDev.module('FuelState')
local Stations = DisDev.module('FuelStations')
local Rules = DisDev.module('FuelRules')
local Payment = DisDev.module('FuelPayment')
local Settings = DisDev.module('Settings')
local Inv = DisDev.module('Inv')
local Rate = DisDev.module('Rate')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local sessions = {} ---@type table<integer, table> source -> session
local starting = {} ---@type table<integer, boolean> source -> a request waits for the hook CanRefuel
local nextId = 0
local fundsWatch = false
local FUEL_TYPES = {
    automobile = true,
    bike = true,
    quadbike = true,
    amphibious_automobile = true,
    amphibious_quadbike = true,
}
local MAX_PLAYER_TO_VEHICLE = 5.0 -- origin of the vehicle; the filler cap of a truck is ~4 m from it
local FULL_RATIO = 0.97 -- a session ended at 97 % of its time counts as complete (network delay)

---Tells the hook OnVehicleEvent of server/editable.lua (own thread, never inside a check).
---@param name string
---@param data table
local function event(name, data)
    DisDev.callHookLater('OnVehicleEvent', name, data)
end

---@param model integer
---@return boolean
local function isElectric(model)
    return Settings.hasModel(DisDev.S.Electric.models, model)
end

---Opens a session: one per player; closed by itself after its time + the grace.
---@param source integer
---@param data table
---@return table session
local function open(source, data)
    nextId = nextId + 1
    data.id = nextId
    data.started = GetGameTimer()
    data.source = source
    data.identifier = Fw.identifier(source) -- the character who paid
    sessions[source] = data
    local id = data.id
    if data.deferred then
        SetTimeout(math.ceil(data.seconds * 1000), function()
            local s = sessions[source]
            if s and s.id == id then
                Sessions.close(source, false) -- served to the end: the plug stays in until he unplugs
            end
        end)
        Sessions.watchFunds()
        return data
    end
    SetTimeout(math.ceil((data.seconds + K.SESSION_GRACE_S) * 1000), function()
        local s = sessions[source]
        if s and s.id == id then
            Sessions.finish(source, id, true)
        end
    end)
    return data
end

---Ends the pump session of this player (served to the end, unplugged, torn off, account empty) and tells him the
---result. nil when he has none.
---@param source integer
---@param stopped boolean
---@param reason string? locale key told with the result
---@param quiet boolean? the caller answers the client itself (unplug)
---@return table? result
function Sessions.close(source, stopped, reason, quiet)
    local s = sessions[source]
    if not s then
        return nil
    end
    local ok, result = Sessions.finish(source, s.id, stopped)
    if ok and not quiet and GetPlayerPed(source) ~= 0 then
        TriggerClientEvent(K.EVENT .. 'fuel:done', source, result, reason)
    end
    return ok and result or nil
end

---@param source integer
---@return table? session of a pump (deferred payment)
function Sessions.pumpOf(source)
    local s = sessions[source]
    return s and s.deferred and s or nil
end

---Price of what a running pump session has poured so far.
---@param session table
---@return integer
local function servedPrice(session)
    local ratio = math.min(1.0, (GetGameTimer() - session.started) / 1000 / session.seconds)
    return Rules.price(session.litres * ratio, session.unit)
end

---While pump sessions run: the account of each is read every K.FUNDS_CHECK_MS; one that no longer covers what was
---served stops its session (the player spent his money meanwhile). No loop when no pump session runs.
function Sessions.watchFunds()
    if fundsWatch then
        return
    end
    fundsWatch = true
    CreateThread(function()
        while true do
            Wait(K.FUNDS_CHECK_MS)
            local any = false
            for source, s in pairs(sessions) do
                if s.deferred then
                    any = true
                    if s.account then
                        local balance = Fw.money(source, s.account)
                        if balance ~= nil and servedPrice(s) >= balance then
                            Sessions.close(source, true, 'fuel_funds_out')
                        end
                    end
                end
            end
            if not any then
                break
            end
        end
        fundsWatch = false
    end)
end

---@param source integer
---@return boolean
local function busy(source)
    return sessions[source] ~= nil or starting[source] == true
end

---Hook CanRefuel of server/editable.lua, the player reserved while it runs (a second request is refused meanwhile).
---The caller reads every check AFTER this call.
---@param source integer
---@param netId integer?
---@param action string 'pump' | 'can_buy' | 'can_fill' | 'can_pour'
---@return boolean allowed
---@return string? localeKey
local function canRefuel(source, netId, action)
    starting[source] = true
    local allowed, key = DisDev.callCanHook('CanRefuel', source, netId, action)
    starting[source] = nil
    return allowed, key -- a hook in error refuses too
end

---@param plan table
---@param session table
---@return table answer for the client
local function answer(plan, session)
    return {
        sessionId = session.id,
        litres = plan.litres,
        price = plan.price,
        account = plan.account,
        seconds = session.seconds,
        partial = plan.partial,
        free = plan.free == true,
    }
end

---« Faire le plein » / « Choisir la quantité » / « Recharger » with the nozzle of a pump.
---@param source integer
---@param netId any
---@param mode any 'full' | 'amount'
---@param asked any litres asked (mode 'amount')
---@return boolean ok
---@return any data answer | locale key
---@return any arg format argument of the key
function Sessions.start(source, netId, mode, asked)
    local s = DisDev.S
    if not DisDev.fuelActive() then
        return false, 'err_disabled'
    end
    if not Rate.hit(source, 'fuel:start', 1, K.FUEL_RATE_MS) then
        return false, 'err_wait'
    end
    if busy(source) then
        return false, 'err_wait'
    end
    if mode ~= 'full' and mode ~= 'amount' then
        return false, 'err_generic'
    end
    local allowed, hookKey = canRefuel(source, math.tointeger(netId), 'pump')
    if not allowed then
        return false, hookKey
    end
    if busy(source) or not DisDev.fuelActive() then
        return false, 'err_wait'
    end
    local nozzle = Stations.nozzle(source)
    if not nozzle then
        return false, 'fuel_no_nozzle'
    end
    if nozzle.entity then
        return false, 'fuel_unplug_first'
    end
    local entity, ped = FuelState.vehicleOf(source, netId)
    if not entity or not FUEL_TYPES[GetVehicleType(entity)] then
        return false, 'err_generic'
    end
    if Stations.pluggedInto(entity) then
        return false, 'fuel_plug_taken' -- one nozzle per vehicle
    end
    if GetVehiclePedIsIn(ped, false) ~= 0 then
        return false, 'err_in_vehicle'
    end
    if #(GetEntityCoords(entity) - nozzle.pump) > K.MAX_FUEL_DISTANCE + K.HOSE_LENGTH * 0.5 then
        return false, 'fuel_hose_short'
    end
    if #(GetEntityCoords(ped) - GetEntityCoords(entity)) > MAX_PLAYER_TO_VEHICLE then
        return false, 'err_too_far'
    end
    if s.Fuel.engineOff and GetIsVehicleEngineRunning(entity) then
        return false, 'fuel_engine_on'
    end
    local model = GetEntityModel(entity)
    local electric = isElectric(model)
    if electric ~= (nozzle.kind == 'charger') then
        return false, electric and 'fuel_use_charger' or 'charge_use_pump' -- cable for electric, nozzle for the others
    end
    local tank = FuelState.tank(entity)
    if electric and tank <= 0 then
        tank = K.BATTERY_DEFAULT
    end
    if tank <= 0 then
        return false, 'err_generic'
    end
    local missing = Rules.missing(FuelState.ensure(entity), tank)
    if missing < 0.1 then
        return false, 'fuel_full'
    end
    local wanted = missing
    if mode == 'amount' then
        local n = tonumber(asked)
        if not n or n ~= n or n < 1 then
            return false, 'err_generic'
        end
        wanted = math.min(missing, n)
    end
    local unit = electric and s.Price.kwh or s.Price.litre
    local free = Payment.freeService(source, model) or unit <= 0
    local litres = math.floor(wanted * 10 + 1e-6) / 10
    local partial = false
    local account = nil
    if not free then
        account = nozzle.account -- card inserted when the nozzle was taken
        if not account then
            return false, 'fuel_no_card'
        end
        local balance = Fw.money(source, account)
        if balance == nil then
            return false, 'fuel_pay_unavailable'
        end
        local affordable = Rules.affordable(balance, unit)
        if affordable < litres then
            litres, partial = affordable, true
        end
        if litres < 1.0 then
            return false, 'fuel_no_money', Rules.moneyText(Rules.price(1.0, unit))
        end
    end
    local session = open(source, {
        kind = 'pump',
        deferred = true, -- paid at the end, for what was poured
        entity = entity,
        netId = math.tointeger(netId),
        litres = litres,
        price = 0, -- nothing taken in advance
        unit = unit,
        account = account,
        free = free,
        tank = tank,
        electric = electric,
        seconds = Rules.seconds(litres, tank, s.Fuel.pumpSeconds),
    })
    Stations.plug(source, entity, session.netId)
    local plan = {
        litres = litres,
        price = free and 0 or Rules.price(litres, unit), -- at most: the price of what is really poured is taken
        account = account,
        partial = partial,
        free = free,
    }
    return true, answer(plan, session)
end

---Jerrican in hand at a station pump: fills it (paid like a refuel, 20 L per jerrican).
---@param source integer
---@param pumpCoords any
---@return boolean ok
---@return any data
---@return any arg
function Sessions.canFill(source, pumpCoords)
    if not DisDev.fuelActive() or not Inv.started() then
        return false, 'err_disabled'
    end
    if not Rate.hit(source, 'can:fill', 1, K.FUEL_RATE_MS) or busy(source) then
        return false, 'err_wait'
    end
    local allowed, hookKey = canRefuel(source, nil, 'can_fill')
    if not allowed then
        return false, hookKey
    end
    if busy(source) or not DisDev.fuelActive() then
        return false, 'err_wait'
    end
    local pump, err = Stations.reachable(source, pumpCoords)
    if not pump then
        return false, err
    end
    local can = Inv.currentCan(source)
    if not can then
        return false, 'can_none'
    end
    if can.level >= 100 then
        return false, 'can_full'
    end
    local missing = (100 - can.level) / 100 * K.CAN_LITRES
    local plan, perr, arg = Payment.take(source, missing, DisDev.S.Price.litre, false, locale('reason_can'))
    if not plan then
        return false, perr, arg
    end
    local session = open(source, {
        kind = 'can_fill',
        slot = can.slot,
        litres = plan.litres,
        price = plan.price,
        unit = DisDev.S.Price.litre,
        account = plan.account,
        seconds = math.max(2.0, K.CAN_SECONDS * plan.litres / K.CAN_LITRES),
    })
    return true, answer(plan, session)
end

---Jerrican in hand at a vehicle: pours it (free: the fuel was paid when the jerrican was filled).
---@param source integer
---@param netId any
---@return boolean ok
---@return any data
function Sessions.canPour(source, netId)
    if not DisDev.fuelActive() or not Inv.started() then
        return false, 'err_disabled'
    end
    if not Rate.hit(source, 'can:pour', 1, K.FUEL_RATE_MS) or busy(source) then
        return false, 'err_wait'
    end
    local allowed, hookKey = canRefuel(source, math.tointeger(netId), 'can_pour')
    if not allowed then
        return false, hookKey
    end
    if busy(source) or not DisDev.fuelActive() then
        return false, 'err_wait'
    end
    local can = Inv.currentCan(source)
    if not can then
        return false, 'can_none'
    end
    if can.level <= 0 then
        return false, 'can_empty'
    end
    local entity, ped = FuelState.vehicleOf(source, netId)
    if not entity or not FUEL_TYPES[GetVehicleType(entity)] then
        return false, 'err_generic'
    end
    if GetVehiclePedIsIn(ped, false) ~= 0 then
        return false, 'err_in_vehicle'
    end
    if #(GetEntityCoords(ped) - GetEntityCoords(entity)) > MAX_PLAYER_TO_VEHICLE then
        return false, 'err_too_far'
    end
    if isElectric(GetEntityModel(entity)) then
        return false, 'can_electric'
    end
    local tank = FuelState.tank(entity)
    local missing = tank > 0 and Rules.missing(FuelState.ensure(entity), tank) or 0
    if missing < 0.1 then
        return false, 'fuel_full'
    end
    local litres = math.min(missing, can.level / 100 * K.CAN_LITRES)
    local session = open(source, {
        kind = 'can_pour',
        entity = entity,
        netId = math.tointeger(netId),
        slot = can.slot,
        litres = litres,
        price = 0,
        tank = tank,
        seconds = math.max(2.0, K.CAN_SECONDS * litres / K.CAN_LITRES),
    })
    return true, answer({ litres = litres, price = 0, partial = false }, session)
end

---Litres really poured: planned x server time elapsed, 0 when the place no longer fits.
---@param source integer
---@param session table
---@param stopped boolean
---@param sameCharacter boolean
---@return number
local function pouredOf(source, session, stopped, sameCharacter)
    local elapsed = (GetGameTimer() - session.started) / 1000
    local ratio = math.min(1.0, elapsed / session.seconds)
    if not stopped and ratio >= FULL_RATIO then
        ratio = 1.0
    end
    local litres = session.litres * ratio
    local ped = GetPlayerPed(source)
    if (ped == 0 or not sameCharacter) and session.kind ~= 'pump' then
        return 0.0 -- player gone or another character: the jerrican of the payer cannot be read
    end
    if session.entity then
        local e = session.entity
        if not DoesEntityExist(e) or NetworkGetEntityFromNetworkId(session.netId) ~= e then
            return 0.0
        end
        if
            not session.deferred
            and ped ~= 0
            and #(GetEntityCoords(ped) - GetEntityCoords(e)) > MAX_PLAYER_TO_VEHICLE + 1
        then
            return 0.0 -- a jerrican is poured by hand; a plugged nozzle fills while the player waits anywhere
        end
        litres = math.min(litres, Rules.missing(FuelState.get(e) or 0.0, session.tank))
    end
    if session.kind == 'can_fill' or session.kind == 'can_pour' then
        local can = Inv.currentCan(source)
        if not can or can.slot ~= session.slot then
            return 0.0 -- jerrican put away or swapped: nothing happened
        end
        session.can = can
        if session.kind == 'can_fill' then
            litres = math.min(litres, (100 - can.level) / 100 * K.CAN_LITRES)
        else
            litres = math.min(litres, can.level / 100 * K.CAN_LITRES)
        end
    end
    return math.max(0.0, math.floor(litres * 10 + 1e-6) / 10)
end

---Applies what was poured (vehicle level, jerrican level).
---@param session table
---@param litres number
local function apply(session, litres)
    if litres <= 0 then
        return
    end
    if session.kind == 'pump' or session.kind == 'can_pour' then
        local e = session.entity
        FuelState.set(e, Rules.levelAfter(FuelState.get(e) or 0.0, litres, session.tank))
    end
    if session.kind == 'can_fill' then
        Inv.setCanLevel(session.source, session.can, session.can.level + litres / K.CAN_LITRES * 100)
    elseif session.kind == 'can_pour' then
        Inv.setCanLevel(session.source, session.can, session.can.level - litres / K.CAN_LITRES * 100)
    end
end

---End of a session (complete, stopped with X, or closed by itself). Once only.
---@param source integer
---@param sessionId any
---@param stopped any
---@param gone boolean? the player is leaving (playerDropped)
---@return boolean ok
---@return table? result { litres, price, account, refunded, kind }
function Sessions.finish(source, sessionId, stopped, gone)
    local session = sessions[source]
    if not session or session.id ~= math.tointeger(sessionId) then
        return false
    end
    sessions[source] = nil -- closed before anything else: a second call finds nothing
    local current = gone ~= true and Fw.identifier(source) or nil
    local sameCharacter = current ~= nil and current == session.identifier
    local litres = pouredOf(source, session, stopped == true, sameCharacter)
    local ok = pcall(apply, session, litres)
    if not ok then
        litres = 0.0
    end
    local paid = 0
    if session.deferred then
        if not session.free and litres > 0 then
            paid = Payment.charge(source, session, Rules.price(litres, session.unit), sameCharacter)
        end
    elseif session.price > 0 then
        paid = math.min(session.price, Rules.price(litres, session.unit))
        Payment.refund(source, session, session.price - paid, sameCharacter)
    end
    local result = {
        litres = litres,
        price = paid,
        account = session.account,
        refunded = session.deferred and 0 or session.price - paid,
        kind = session.kind,
        electric = session.electric == true,
        stopped = stopped == true or litres < session.litres,
    }
    if litres > 0 then
        local name = session.kind == 'pump' and 'fuel_paid' or session.kind == 'can_fill' and 'can_filled' or nil
        if name then
            event(
                name,
                { source = source, netId = session.netId, litres = litres, price = paid, account = session.account }
            )
        end
        Fw.audit(source, 'fuel_' .. session.kind, { litres = litres, price = paid, account = session.account })
    end
    return true, result
end

---« Acheter un jerrican » at a station pump.
---@param source integer
---@param pumpCoords any
---@return boolean ok
---@return any data price | locale key
function Sessions.canBuy(source, pumpCoords)
    if not DisDev.fuelActive() or not Inv.started() then
        return false, 'err_disabled'
    end
    if not Rate.hit(source, 'can:buy', 1, K.FUEL_RATE_MS) or busy(source) then
        return false, 'err_wait'
    end
    local allowed, hookKey = canRefuel(source, nil, 'can_buy')
    if not allowed then
        return false, hookKey
    end
    if busy(source) or not DisDev.fuelActive() then
        return false, 'err_wait'
    end
    local pump, err = Stations.reachable(source, pumpCoords)
    if not pump then
        return false, err
    end
    if not Inv.canCarryCan(source) then
        return false, 'can_no_room'
    end
    local price = DisDev.S.Price.can
    local account
    if price > 0 then
        local balance
        account, balance = Payment.chooseAccount(source, price)
        if not account then
            return false, 'fuel_pay_unavailable'
        end
        if balance < price then
            return false, 'fuel_no_money', Rules.moneyText(price)
        end
        local ok, code = Fw.pay(source, account, price, locale('reason_can'))
        if not ok then
            return false, Payment.failed(source, account, price, code)
        end
    end
    local given = Inv.giveCan(source, 100)
    if given == 'uncertain' then
        -- the jerrican may be in the inventory: never refunded blindly
        Fw.log('warn', 'can_give_uncertain', { source = source, identifier = Fw.identifier(source), price = price })
        return false, 'can_uncertain'
    end
    if given ~= 'given' then
        if price > 0 then
            Payment.refund(source, { identifier = Fw.identifier(source), account = account }, price, true)
        end
        return false, 'can_no_room'
    end
    event('can_bought', { source = source, price = price, account = account })
    return true, price
end

---Every open session closed as stopped (fuel turned off, resource stop): the money not used goes back.
function Sessions.closeAll()
    for source, session in pairs(sessions) do
        Sessions.finish(source, session.id, true)
    end
end

function Sessions.register()
    lib.callback.register(K.EVENT .. 'fuel:start', Sessions.start)
    lib.callback.register(K.EVENT .. 'fuel:finish', function(source, sessionId, stopped)
        local s = sessions[source]
        if s and s.deferred then
            return false -- a plugged nozzle: ended by the server only (unplug, end, torn off), never by the client
        end
        return Sessions.finish(source, sessionId, stopped)
    end)
    lib.callback.register(K.EVENT .. 'can:buy', Sessions.canBuy)
    lib.callback.register(K.EVENT .. 'can:fill', Sessions.canFill)
    lib.callback.register(K.EVENT .. 'can:pour', Sessions.canPour)
end

AddEventHandler('playerDropped', function()
    local src = source
    starting[src] = nil
    local session = sessions[src]
    if session then
        Sessions.finish(src, session.id, true, true) -- what was not poured goes back offline, by identifier
    end
end)

-- a character loaded on a client that has a session (character switch): closed, refunded to the payer offline
Fw.onPlayerLoaded(function(src)
    local session = sessions[src]
    if session then
        Sessions.finish(src, session.id, true)
    end
end)
