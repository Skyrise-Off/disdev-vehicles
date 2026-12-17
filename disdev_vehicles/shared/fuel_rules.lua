-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Fuel arithmetic (pure, both sides, tested offline). The public level is 0-100 like the whole ecosystem
-- (LegacyFuel, ox_fuel); litres and kWh come from the tank size of the model (fPetrolTankVolume).
local Rules = DisDev.module('FuelRules')
local K = DisDev.module('K')

local NBSP = '\u{A0}'

---@param level number 0-100
---@return number
function Rules.clamp(level)
    if type(level) ~= 'number' or level ~= level then
        return 0.0
    end
    return math.max(0.0, math.min(100.0, level + 0.0))
end

---Litres missing to fill the tank.
---@param level number 0-100
---@param tank number litres
---@return number
function Rules.missing(level, tank)
    return (100.0 - Rules.clamp(level)) / 100.0 * tank
end

---Level after adding these litres.
---@param level number
---@param litres number
---@param tank number
---@return number
function Rules.levelAfter(level, litres, tank)
    if tank <= 0 then
        return Rules.clamp(level)
    end
    return Rules.clamp(Rules.clamp(level) + litres / tank * 100.0)
end

---Price of these litres (or kWh): rounded up to the dollar.
---@param litres number
---@param unit number price of one litre / kWh
---@return integer
function Rules.price(litres, unit)
    if litres <= 0 or unit <= 0 then
        return 0
    end
    return math.ceil(litres * unit - 1e-9) // 1
end

---Litres this balance pays (tenths, rounded down), so that Rules.price(result, unit) <= balance.
---@param balance integer
---@param unit number
---@return number
function Rules.affordable(balance, unit)
    if balance <= 0 or unit <= 0 then
        return 0.0
    end
    local litres = math.floor(balance / unit * 10 + 1e-9) / 10
    while litres > 0 and Rules.price(litres, unit) > balance do
        litres = litres - 0.1
    end
    return math.max(0.0, litres)
end

---Global multiplier of the native consumption for « a full tank lasts N minutes of driving ».
---@param tankMinutes integer
---@return number
function Rules.multiplier(tankMinutes)
    return K.BASE_TANK_MINUTES / math.max(1, tankMinutes)
end

---Seconds to pour these litres at a pump that fills `tank` litres in `pumpSeconds`.
---@param litres number
---@param tank number
---@param pumpSeconds number
---@return number
function Rules.seconds(litres, tank, pumpSeconds)
    if tank <= 0 then
        return 2.0
    end
    return math.max(2.0, pumpSeconds * litres / tank)
end

---« 24,3 » (one decimal, French comma).
---@param litres number
---@return string
function Rules.litresText(litres)
    return (('%.1f'):format(math.max(0.0, litres)):gsub('%.', ','))
end

---« 1 250 $ » (no-break spaces).
---@param amount integer
---@return string
function Rules.moneyText(amount)
    local digits = tostring(math.max(0, math.floor(amount)))
    local head = (#digits - 1) % 3 + 1 -- 1 to 3 digits before the first group of three
    local groups = { digits:sub(1, head) }
    for i = head + 1, #digits, 3 do
        groups[#groups + 1] = digits:sub(i, i + 2)
    end
    return table.concat(groups, NBSP) .. NBSP .. '$'
end

---« 2,00 $ » (price of one litre or kWh, two decimals).
---@param unit number
---@return string
function Rules.unitText(unit)
    return (('%.2f'):format(math.max(0, unit)):gsub('%.', ',')) .. NBSP .. '$'
end
