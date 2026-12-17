-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Refuel at a pump, jerrican bought, filled and poured. The server computes every quantity and every price:
--   planned litres = min(missing according to the server level, what the player can pay, what he asked);
--   the planned price is taken IN ADVANCE, the session runs on the server clock;
--   at the end (or on X, or by itself `seconds` + K.SESSION_GRACE_S later), poured = planned x elapsed / seconds,
--   bounded again by what is missing now; the part not poured is refunded. A session closes once.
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
    SetTimeout(math.ceil((data.seconds + K.SESSION_GRACE_S) * 1000), function()
        local s = sessions[source]
        if s and s.id == id then
            Sessions.finish(source, id, true)
        end
    end)
    return data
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
    local entity, ped = FuelState.vehicleOf(source, netId)
    if not entity or not FUEL_TYPES[GetVehicleType(entity)] then
        return false, 'err_generic'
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
    local free = Payment.freeService(source, model)
    local plan, err, arg =
        Payment.take(source, wanted, unit, free, locale(electric and 'reason_charge' or 'reason_fuel'))
    if not plan then
        return false, err, arg
    end
    local session = open(source, {
        kind = 'pump',
        entity = entity,
        netId = math.tointeger(netId),
        litres = plan.litres,
        price = plan.price,
        unit = unit,
        account = plan.account,
        tank = tank,
        electric = electric,
        seconds = Rules.seconds(plan.litres, tank, s.Fuel.pumpSeconds),
    })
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
        if ped ~= 0 and #(GetEntityCoords(ped) - GetEntityCoords(e)) > MAX_PLAYER_TO_VEHICLE + 1.0 then
            return 0.0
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
    if session.price > 0 then
        paid = math.min(session.price, Rules.price(litres, session.unit))
        Payment.refund(source, session, session.price - paid, sameCharacter)
    end
    local result = {
        litres = litres,
        price = paid,
        account = session.account,
        refunded = session.price - paid,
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
    lib.callback.register(K.EVENT .. 'fuel:finish', Sessions.finish)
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
