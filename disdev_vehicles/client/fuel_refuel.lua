-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- At the filler cap (bones petroltank, petroltank_l, petroltank_r; else the back left of the vehicle):
--   nozzle of a pump in hand: « Faire le plein » / « Choisir la quantité »; cable of a charging station in hand:
--   « Recharger » / « Choisir la charge » (the server refuses the wrong kind of vehicle with a clear message);
--   jerrican in hand: « Verser le jerrican ».
-- Nozzle / cable (18/12, like a real pump): « Faire le plein » plugs it into the vehicle; the server plans the litres
-- and runs the session; the player waits where he likes (the litres climbing are shown within K.PLUG_REACH of the
-- vehicle), and « Débrancher » ends it at any time; the server takes from the card the price of what was poured and
-- tells the result (fuel:done). Jerrican: the server takes the money first, this file plays the animation (ox_lib
-- progress, cancelled with X), shows the litres climbing, then tells the server it ended (or was stopped).
local FuelRefuel = DisDev.module('FuelRefuel')
local FuelClient = DisDev.module('FuelClient')
local FuelPump = DisDev.module('FuelPump')
local ClientSettings = DisDev.module('ClientSettings')
local Bones = DisDev.module('VehicleBones')
local TargetOptions = DisDev.module('TargetOptions')
local Rules = DisDev.module('FuelRules')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local CAP_BONES = { 'petroltank', 'petroltank_l', 'petroltank_r' }
local CAP_FALLBACK = vec3(0.0, 0.25, 0.5) -- back left quarter (model dimensions) when the model has no cap bone
local DISTANCE = 2.0
local COUNTER_MS = 200
local ICON_FILL, ICON_AMOUNT, ICON_CHARGE, ICON_POUR, ICON_UNPLUG =
    'fa-solid fa-gas-pump',
    'fa-solid fa-sliders',
    'fa-solid fa-charging-station',
    'fa-solid fa-fill-drip',
    'fa-solid fa-plug-circle-xmark'

local capModels = {} ---@type table<integer, boolean> model -> has a cap bone
local busy = false
local filling = nil ---@type table? running plugged session { plan, vehicle, kwh, started }
local names = {} ---@type string[]

---Has the model of this vehicle a filler cap bone? Kept per model.
---@param vehicle integer
---@return boolean
local function hasCapBone(vehicle)
    local model = GetEntityModel(vehicle)
    local known = capModels[model]
    if known == nil then
        known = false
        for _, bone in ipairs(CAP_BONES) do
            if Bones.has(vehicle, bone) then
                known = true
                break
            end
        end
        capModels[model] = known
    end
    return known
end

---@param vehicle integer
---@return boolean
local function electric(vehicle)
    return ClientSettings.isElectric(GetEntityModel(vehicle))
end

---Common filter: our fuel runs, on foot, a fuel vehicle, nothing running.
---@param vehicle integer
---@return boolean
local function base(vehicle)
    return DisDev.C.fuel and not busy and not cache.vehicle and FuelClient.usesFuel(vehicle)
end

---Litres climbing during the progress bar (text UI updated 5 times a second, only during the action).
---@param plan table { litres, price, seconds }
---@param unit string locale key of the line
---@return fun() stop
local function counter(plan, unit)
    local running = true
    local started = GetGameTimer()
    CreateThread(function()
        while running do
            local ratio = math.min(1.0, (GetGameTimer() - started) / (plan.seconds * 1000))
            local litres = plan.litres * ratio
            local price = plan.price > 0 and Rules.moneyText(math.ceil(plan.price * ratio - 1e-9))
                or locale('fuel_free')
            lib.showTextUI(locale(unit, Rules.litresText(litres), price), { position = 'bottom-center' })
            Wait(COUNTER_MS)
        end
        lib.hideTextUI()
    end)
    return function()
        running = false
    end
end

---Plays a session the server accepted, then ends it on the server. Returns its result.
---@param plan table answer of the server { sessionId, litres, price, seconds }
---@param anim table { dict, clip }
---@param label string
---@param line string locale key of the counter
---@return boolean completed
---@return table? result
local function play(plan, anim, label, line)
    local stop = counter(plan, line)
    local completed = lib.progressBar({
        duration = math.floor(plan.seconds * 1000),
        label = label,
        canCancel = true, -- X (ox_lib: cancelprogress), rule of 07/12 for animated actions
        disable = { move = true, car = true, combat = true },
        anim = { dict = anim.dict, clip = anim.clip, flag = 49 },
    })
    stop()
    local ok, result = lib.callback.await(K.EVENT .. 'fuel:finish', false, plan.sessionId, not completed)
    return completed == true, ok and result or nil
end

---A refusal of the server (or of a local check): its text, else the generic one.
---@param err any locale key
---@param arg any format argument of the text
local function refuse(err, arg)
    Fw.notify(DisDev.text(err, arg), 'error')
end

---@param result table?
---@param kwh boolean
local function tellResult(result, kwh)
    if not result then
        return refuse('err_generic')
    end
    local litres = Rules.litresText(result.litres)
    local price = result.price > 0 and Rules.moneyText(result.price) or locale('fuel_free')
    if result.litres <= 0 then
        return Fw.notify(locale('fuel_nothing'), 'inform')
    end
    if result.stopped then
        return Fw.notify(locale(kwh and 'charge_stopped' or 'fuel_stopped', litres, price), 'inform')
    end
    local account = result.account == 'bank' and locale('account_bank')
        or result.account == 'cash' and locale('account_cash')
        or locale('fuel_free')
    Fw.notify(locale(kwh and 'charge_done' or 'fuel_done', litres, price, account), 'success')
end

---« Faire le plein » / « Recharger » (full) or « Choisir la quantité » (amount).
---@param vehicle integer
---@param mode string 'full' | 'amount'
local function refuel(vehicle, mode)
    if busy then
        return
    end
    local kwh = electric(vehicle)
    if DisDev.C.engineOff and GetIsVehicleEngineRunning(vehicle) then
        return refuse('fuel_engine_on')
    end
    if not FuelPump.reaches(vehicle) then
        return refuse('fuel_hose_short') -- the hose would be stretched past its length
    end
    local litres = nil
    if mode == 'amount' then
        local missing = math.floor(Rules.missing(FuelClient.level(vehicle), FuelClient.tank(vehicle)))
        if missing < 1 then
            return refuse('fuel_full')
        end
        local unit = kwh and DisDev.C.kwh or DisDev.C.litre
        local input = lib.inputDialog(locale(kwh and 'charge_amount_title' or 'fuel_amount_title'), {
            {
                type = 'slider',
                label = locale(kwh and 'charge_amount_label' or 'fuel_amount_label'),
                description = locale(
                    'fuel_amount_help',
                    Rules.unitText(unit),
                    Rules.moneyText(Rules.price(missing, unit))
                ),
                min = 1,
                max = missing,
                default = missing,
                step = 1,
            },
        })
        litres = input and tonumber(input[1])
        if not litres then
            return
        end
    end
    busy = true
    local ok, plan, arg =
        lib.callback.await(K.EVENT .. 'fuel:start', false, NetworkGetNetworkIdFromEntity(vehicle), mode, litres)
    if not ok then
        busy = false
        return refuse(plan, arg)
    end
    busy = false
    if plan.free then
        Fw.notify(locale('fuel_free_service'), 'inform')
    elseif plan.partial then
        Fw.notify(locale('fuel_partial', Rules.litresText(plan.litres)), 'inform')
    end
    TaskTurnPedToFaceEntity(cache.ped, vehicle, 800)
    FuelPump.plugInto(vehicle)
    Fw.notify(locale(kwh and 'charge_plugged' or 'fuel_plugged'), 'inform')
    FuelRefuel.follow(plan, vehicle, kwh)
end

---While a plugged session runs: the litres climbing, shown only near the vehicle (text UI 5 times a second).
---@param plan table { litres, price, seconds }
---@param vehicle integer
---@param kwh boolean
function FuelRefuel.follow(plan, vehicle, kwh)
    local session = { plan = plan, vehicle = vehicle, kwh = kwh, started = GetGameTimer() }
    filling = session
    CreateThread(function()
        local shown = false
        while filling == session do
            local near = DoesEntityExist(vehicle)
                and #(GetEntityCoords(cache.ped) - GetEntityCoords(vehicle)) <= K.PLUG_REACH
            if near then
                local ratio = math.min(1.0, (GetGameTimer() - session.started) / (plan.seconds * 1000))
                local price = plan.price > 0 and Rules.moneyText(math.ceil(plan.price * ratio - 1e-9))
                    or locale('fuel_free')
                local line =
                    locale(kwh and 'charge_counter' or 'fuel_counter', Rules.litresText(plan.litres * ratio), price)
                lib.showTextUI(line, { position = 'bottom-center' })
                shown = true
            elseif shown then
                lib.hideTextUI()
                shown = false
            end
            Wait(near and COUNTER_MS or 1000)
        end
        if shown then
            lib.hideTextUI()
        end
    end)
end

---The server ended the plugged session (served to the end, account empty, torn off): its result.
---@param result table?
---@param reason string? locale key
function FuelRefuel.done(result, reason)
    local kwh = filling and filling.kwh or (FuelPump.kind() == 'charger')
    filling = nil
    if reason and DisDev.isKey(reason) then
        Fw.notify(locale(reason), 'inform')
    end
    tellResult(result, kwh)
end

---« Débrancher » (on the filler cap of the vehicle the nozzle is in): the session ends, the nozzle back in the hand.
local function unplug()
    if busy then
        return
    end
    busy = true
    local ok, result = lib.callback.await(K.EVENT .. 'pump:unplug', false)
    busy = false
    if not ok then
        return refuse(result)
    end
    local kwh = filling and filling.kwh or (FuelPump.kind() == 'charger')
    filling = nil
    FuelPump.unplugged()
    if result then
        tellResult(result, kwh)
    end
end

---« Verser le jerrican ».
---@param vehicle integer
local function pour(vehicle)
    if busy then
        return
    end
    busy = true
    local ok, plan = lib.callback.await(K.EVENT .. 'can:pour', false, NetworkGetNetworkIdFromEntity(vehicle))
    if not ok then
        busy = false
        return refuse(plan)
    end
    TaskTurnPedToFaceEntity(cache.ped, vehicle, 800)
    local _, result = play(plan, K.ANIM.pour, locale('can_pour_progress'), 'can_counter')
    busy = false
    if result and result.litres > 0 then
        Fw.notify(locale('can_poured', Rules.litresText(result.litres)), 'success')
    else
        Fw.notify(locale('fuel_nothing'), 'inform')
    end
end

---« Remplir le jerrican » at a pump (option of client/fuel_pump.lua).
---@param pump integer pump object
function FuelRefuel.fillCan(pump)
    if busy then
        return
    end
    busy = true
    local ok, plan, arg = lib.callback.await(K.EVENT .. 'can:fill', false, GetEntityCoords(pump))
    if not ok then
        busy = false
        return refuse(plan, arg)
    end
    if plan.partial then
        Fw.notify(locale('fuel_partial', Rules.litresText(plan.litres)), 'inform')
    end
    local _, result = play(plan, K.ANIM.refuel, locale('can_fill_progress'), 'fuel_counter')
    busy = false
    if result and result.litres > 0 then
        local price = result.price > 0 and Rules.moneyText(result.price) or locale('fuel_free')
        Fw.notify(locale('can_filled', Rules.litresText(result.litres), price), 'success')
    else
        Fw.notify(locale('fuel_nothing'), 'inform')
    end
end

---The options of one place (cap bones, or the fallback point when the model has none).
---@param where string 'bone' | 'point'
---@param out table[]
local function capOptions(where, out)
    local suffix = where == 'point' and '_point' or ''
    local function add(name, label, icon, onF, test, select)
        local option = {
            name = ('%s%s%s'):format(K.EVENT, name, suffix),
            label = label,
            icon = icon,
            distance = DISTANCE,
            defaultKey = onF and 'F' or nil, -- DisDev fork: key suggested until the player picks one (« Montant » on F)
            canInteract = function(entity)
                if not (FuelPump.pump() or FuelPump.holdingCan()) then
                    return false -- nothing in hand nor plugged: the cheapest test first
                end
                if hasCapBone(entity) ~= (where == 'bone') then
                    return false
                end
                return base(entity) and test(entity)
            end,
            onSelect = function(data)
                select(data.entity)
            end,
        }
        if where == 'bone' then
            option.bones = CAP_BONES
        else
            option.offset = CAP_FALLBACK
        end
        out[#out + 1] = option
    end
    -- what is held decides the options (nozzle: fill, cable: charge); the wrong vehicle gets a clear refusal from the
    -- server (« utilise une borne de recharge » / « une pompe à essence »)
    local function nozzle(_, wantElectric)
        return FuelPump.holding() and FuelPump.kind() == (wantElectric and 'charger' or 'pump')
    end
    add('fuel_unplug', locale('target_fuel_unplug'), ICON_UNPLUG, false, function(e)
        return FuelPump.plugged() == e
    end, unplug)
    add('fuel_fill', locale('target_fuel_fill'), ICON_FILL, false, function(e)
        return nozzle(e, false)
    end, function(e)
        refuel(e, 'full')
    end)
    add('fuel_amount', locale('target_fuel_amount'), ICON_AMOUNT, true, function(e)
        return nozzle(e, false)
    end, function(e)
        refuel(e, 'amount')
    end)
    add('fuel_charge', locale('target_fuel_charge'), ICON_CHARGE, false, function(e)
        return nozzle(e, true)
    end, function(e)
        refuel(e, 'full')
    end)
    add('charge_amount', locale('target_charge_amount'), ICON_AMOUNT, true, function(e)
        return nozzle(e, true)
    end, function(e)
        refuel(e, 'amount')
    end)
    add('can_pour', locale('target_can_pour'), ICON_POUR, false, function(e)
        return DisDev.C.cans and not FuelPump.holding() and FuelPump.holdingCan() and not electric(e)
    end, pour)
end

function FuelRefuel.start()
    local options = {}
    capOptions('bone', options)
    capOptions('point', options)
    names = TargetOptions.addVehicle(options)
end

function FuelRefuel.stop()
    TargetOptions.removeVehicle(names)
    names = {}
    filling = nil
    if busy and lib.progressActive() then
        lib.cancelProgress()
    end
end
