-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Money of the fuel: which account pays, free service, the card of the pumps (authorisation, then the amount really
-- served taken at the end), the payment taken in advance of the jerricans and the refunds. Every amount is computed by
-- the server. A money call whose result is unknown (framework error) is never repeated: the player reads
-- that it is being checked and the staff gets a console line and a « À traiter » line of the Admin Center that says to
-- check the balance before refunding by hand.
local Payment = DisDev.module('FuelPayment')
local Rules = DisDev.module('FuelRules')
local TrunkClasses = DisDev.module('TrunkClasses')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local OFFLINE_TRIES, OFFLINE_RETRY_MS = 5, 3000

---A money result the staff must check: console line (journal) + « À traiter » line of the Admin Center.
---@param event string journal event
---@param data table
local function staffCheck(event, data)
    Fw.log('warn', event, data)
    Fw.todo({
        key = 'fuel_money_check',
        severity = 'warning',
        title = locale('todo_money_check'),
        text = locale('todo_money_check_text'),
        link = { module = Fw.MODULE_ID, section = 'price' },
    })
end

---The account that pays this amount: 'auto' = the first account that covers it (cash, then bank). When none covers it,
---the account with the most money (partial refuel) and its balance. nil when no balance can be read (no framework,
---character not loaded): « paiement indisponible », never « pas assez d'argent ».
---@param source integer
---@param amount integer
---@return string? account
---@return integer balance
function Payment.chooseAccount(source, amount)
    local setting = DisDev.S.Price.account
    if setting ~= 'auto' then
        local balance = Fw.money(source, setting)
        if balance == nil then
            return nil, 0
        end
        return setting, balance
    end
    local cashRead, bankRead = Fw.money(source, 'cash'), Fw.money(source, 'bank')
    if cashRead == nil and bankRead == nil then
        return nil, 0
    end
    local cash, bank = cashRead or 0, bankRead or 0
    if cash >= amount then
        return 'cash', cash
    end
    if bank >= amount then
        return 'bank', bank
    end
    if bank > cash then
        return 'bank', bank
    end
    return 'cash', cash
end

---Free service: an emergency vehicle (class 18, server list of the vanilla models) and an on-duty job of the list.
---@param source integer
---@param model integer
---@return boolean
function Payment.freeService(source, model)
    return TrunkClasses.of(model) == K.EMERGENCY_CLASS and Payment.freeJob(source)
end

---Is the player on duty in a job of the list Price.freeJobs?
---@param source integer
---@return boolean
function Payment.freeJob(source)
    local job = Fw.job(source)
    if not job or not job.onDuty then
        return false
    end
    for _, name in ipairs(DisDev.S.Price.freeJobs) do
        if name == job.name then
            return true
        end
    end
    return false
end

---A payment that failed: certain (nothing taken) or uncertain (the money may have left: the player is told it is
---being checked, the staff gets a line that says to check the balance before refunding).
---@param source integer
---@param account string
---@param price integer
---@param code string?
---@return string localeKey
function Payment.failed(source, account, price, code)
    if not Fw.uncertain(code) then
        return 'fuel_pay_failed'
    end
    staffCheck('fuel_pay_uncertain', {
        source = source,
        identifier = Fw.identifier(source),
        account = account,
        amount = price,
        code = tostring(code),
    })
    return 'fuel_pay_uncertain'
end

---Plans the litres and the price, then takes the money. nil + locale key (+ format argument) when refused.
---@param source integer
---@param wanted number litres asked (already bounded by what is missing)
---@param unit number price of one litre / kWh
---@param free boolean
---@param reason string money reason (bank statements)
---@return table? plan { litres, price, account, partial, free }
---@return string? err
---@return any arg
function Payment.take(source, wanted, unit, free, reason)
    if free or unit <= 0 then
        return { litres = wanted, price = 0, account = nil, partial = false, free = free }
    end
    local litres = math.floor(wanted * 10 + 1e-6) / 10
    local price = Rules.price(litres, unit)
    local account, balance = Payment.chooseAccount(source, price)
    if not account then
        return nil, 'fuel_pay_unavailable'
    end
    local partial = false
    if balance < price then
        litres = math.min(litres, Rules.affordable(balance, unit))
        if litres < 1.0 then
            return nil, 'fuel_no_money', Rules.moneyText(Rules.price(1.0, unit))
        end
        price = Rules.price(litres, unit)
        partial = true
    end
    if price <= 0 then
        return { litres = litres, price = 0, account = nil, partial = partial }
    end
    local ok, code = Fw.pay(source, account, price, reason)
    if not ok then
        return nil, Payment.failed(source, account, price, code)
    end
    return { litres = litres, price = price, account = account, partial = partial }
end

---« Carte insérée » at a pump or a charger: the account that will pay what is served, when it holds at least the price
---of one litre / kWh. Setting Price.account: 'bank' or 'cash' = that account; 'auto' = the bank (a card), else the cash.
---nil + locale key (+ format argument) when nothing can pay.
---@param source integer
---@param unit number price of one litre / kWh
---@return string? account
---@return string? err
---@return any arg
function Payment.authorize(source, unit)
    local least = Rules.price(1.0, unit)
    local setting = DisDev.S.Price.account
    local order = setting == 'auto' and { 'bank', 'cash' } or { setting }
    local read = false
    for _, account in ipairs(order) do
        local balance = Fw.money(source, account)
        if balance ~= nil then
            read = true
            if balance >= least then
                return account
            end
        end
    end
    if not read then
        return nil, 'fuel_pay_unavailable'
    end
    return nil, 'fuel_no_money', Rules.moneyText(least)
end

---Offline payment by identifier (bank), tried again while the character is still being saved. Cash, no disdev_core,
---or a failure: a staff line with the identifier and the amount (to take by hand).
---@param identifier string?
---@param account string?
---@param amount integer
local function payOffline(identifier, account, amount)
    CreateThread(function()
        local ok, code = false, 'unsupported'
        if account == 'bank' and identifier then
            for try = 1, OFFLINE_TRIES do
                ok, code = Fw.payOffline(identifier, amount, locale('reason_fuel'))
                if ok or (code ~= 'player_online' and code ~= 'timeout') then
                    break
                end
                if try < OFFLINE_TRIES then
                    Wait(OFFLINE_RETRY_MS)
                end
            end
        end
        if ok then
            Fw.audit(0, 'fuel_paid_offline', { identifier = identifier, amount = amount })
            return
        end
        local data = { identifier = identifier, account = account, amount = amount, code = tostring(code) }
        staffCheck(Fw.uncertain(code) and 'fuel_pay_uncertain' or 'fuel_unpaid', data)
    end)
end

---End of a pump session: takes the amount really served from the account of the card, never more than it holds (the
---session stops when it runs out). Once per session (the caller closed it first). Returns the amount taken (for a
---player gone or another character: the amount asked offline).
---@param source integer
---@param session table { identifier, account }
---@param amount integer computed by the server from the litres served
---@param sameCharacter boolean the character on this source is still the one who inserted the card
---@return integer taken
function Payment.charge(source, session, amount, sameCharacter)
    if amount <= 0 or not session.account then
        return 0
    end
    if not sameCharacter then
        payOffline(session.identifier, session.account, amount)
        return amount
    end
    local balance = Fw.money(source, session.account)
    if balance ~= nil then
        amount = math.min(amount, balance)
    end
    if amount <= 0 then
        return 0
    end
    local ok, code =
        Fw.pay(source, session.account, amount, locale(session.electric and 'reason_charge' or 'reason_fuel'))
    if ok then
        return amount
    end
    local data = { source = source, identifier = session.identifier, account = session.account, amount = amount }
    data.code = tostring(code)
    if Fw.uncertain(code) then
        staffCheck('fuel_pay_uncertain', data)
    else
        Fw.log('warn', 'fuel_unpaid', data)
    end
    return 0
end

---Offline refund by identifier (bank), tried again while the character is still being saved. Without disdev_core,
---or when it keeps failing: a warning with the identifier and the amount (refund by hand).
---@param identifier string?
---@param account string? account that paid
---@param amount integer
local function refundOffline(identifier, account, amount)
    CreateThread(function()
        local ok, code
        for try = 1, OFFLINE_TRIES do
            ok, code = Fw.refundOffline(identifier, amount, locale('reason_refund'))
            if ok or (code ~= 'player_online' and code ~= 'timeout') then
                break
            end
            if try < OFFLINE_TRIES then
                Wait(OFFLINE_RETRY_MS)
            end
        end
        if ok then
            Fw.audit(0, 'fuel_refund_offline', { identifier = identifier, amount = amount })
            return
        end
        local data = { identifier = identifier, account = account, amount = amount, code = tostring(code) }
        staffCheck(Fw.uncertain(code) and 'fuel_refund_uncertain' or 'fuel_refund_by_hand', data)
    end)
end

---Refund to the payer: online to the same character, else offline by identifier. An uncertain result is never
---repeated (the staff checks the balance first).
---@param source integer
---@param payer table { identifier, account } of the payment
---@param amount integer
---@param sameCharacter boolean the character on this source is still the one who paid
function Payment.refund(source, payer, amount, sameCharacter)
    if amount <= 0 then
        return
    end
    if not sameCharacter then
        return refundOffline(payer.identifier, payer.account, amount)
    end
    local ok, code = Fw.refund(source, payer.account, amount, locale('reason_refund'))
    if ok then
        return
    end
    if code == 'not_loaded' then
        return refundOffline(payer.identifier, payer.account, amount)
    end
    staffCheck(Fw.uncertain(code) and 'fuel_refund_uncertain' or 'fuel_refund_failed', {
        source = source,
        identifier = payer.identifier,
        account = payer.account,
        amount = amount,
        code = tostring(code),
    })
end
