-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Panel « Corriger un compteur » of the Admin Center (/disdev › Véhicules). Two steps: the admin types a plate and
-- the new value, sees « from X km to Y km ? », then confirms. Reading: level view; every action: level edit read
-- again, one per second per admin, plate and value bounded, the confirmation kept 60 s for this admin only.
local MileagePanel = DisDev.module('MileagePanel')
local Mileage = DisDev.module('Mileage')
local Rate = DisDev.module('Rate')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local CONFIRM_MS = 60000
local pendingOf = {} ---@type table<integer, { plate: string, km: integer, from: number, at: integer }>

---@param n number
---@return string « 12 345 » (no-break space between the thousands)
local function group(n)
    local digits = tostring(math.max(0, math.floor(n)))
    local head = #digits % 3
    local parts = head > 0 and { digits:sub(1, head) } or {}
    for i = head + 1, #digits, 3 do
        parts[#parts + 1] = digits:sub(i, i + 2)
    end
    return table.concat(parts, '\u{00A0}')
end
MileagePanel.group = group

---@param admin integer
---@return table?
local function pending(admin)
    local p = pendingOf[admin]
    if p and GetGameTimer() - p.at > CONFIRM_MS then
        pendingOf[admin] = nil
        return nil
    end
    return p
end

---@param text string
---@return table
local function textBlock(text)
    return { type = 'text', text = text }
end

---Why the tool cannot be used now (nil = usable).
---@return string?
local function unavailable()
    local st = Mileage.status()
    if not DisDev.S.Mileage.enabled then
        return locale('cfg_mileage_tool_off')
    end
    if st.relay then
        return locale('cfg_mileage_handled_by', st.other)
    end
    if st.db ~= true then
        return locale('cfg_mileage_no_db')
    end
    return nil
end

---@param ctx table { source }
---@return table view
local function view(ctx)
    local admin = math.tointeger(ctx and ctx.source) or -1
    local reason = unavailable()
    if reason then
        return { blocks = { textBlock(reason) } }
    end
    local p = pending(admin)
    if p then
        return {
            blocks = {
                textBlock(locale('cfg_mileage_tool_confirm', p.plate, group(p.from), group(p.km))),
                {
                    type = 'actions',
                    items = {
                        { actionId = 'cancel', label = locale('cfg_mileage_tool_cancel'), style = 'secondary' },
                        { actionId = 'apply', label = locale('cfg_mileage_tool_apply'), style = 'primary' },
                    },
                },
            },
        }
    end
    return {
        blocks = {
            textBlock(locale('cfg_mileage_tool_text')),
            {
                type = 'form',
                id = 'fix',
                fields = {
                    {
                        key = 'plate',
                        label = locale('cfg_mileage_tool_plate'),
                        type = 'text',
                        required = true,
                        maxLength = 16,
                        help = locale('cfg_mileage_tool_plate_help'),
                    },
                    {
                        key = 'km',
                        label = locale('cfg_mileage_tool_value'),
                        type = 'number',
                        required = true,
                        min = 0,
                        max = K.MILEAGE_MAX_KM,
                        unit = 'km',
                        help = locale('cfg_mileage_tool_value_help'),
                    },
                },
                submit = { actionId = 'check', label = locale('cfg_mileage_tool_check') },
            },
        },
    }
end

---@return table panel definition (given to disdev_core by server/disdev.lua)
function MileagePanel.definition()
    return {
        id = 'mileage_fix',
        level = 'view',
        fetch = function(ctx)
            return view(ctx)
        end,
        action = function(ctx, actionId, payload)
            return MileagePanel.action(ctx, actionId, payload)
        end,
    }
end

---@param code string
---@param message string
---@param field string?
---@return table
local function refuse(code, message, field)
    return { ok = false, error = code, message = message, field = field }
end

---@param admin integer
---@param payload table?
---@return table result
local function check(admin, payload)
    local plate = Mileage.plateKey(type(payload) == 'table' and payload.plate or nil)
    local km = math.tointeger(type(payload) == 'table' and tonumber(payload.km) or nil)
    if not plate or not plate:match('^[%w %-]+$') then
        return refuse('invalid', locale('cfg_mileage_tool_invalid'), 'plate')
    end
    if not km or km < 0 or km > K.MILEAGE_MAX_KM then
        return refuse('invalid', locale('cfg_mileage_tool_bounds', group(K.MILEAGE_MAX_KM)), 'km')
    end
    local owned = Fw.ownedPlateModel(plate)
    if owned == nil then
        return refuse('unknown', locale('cfg_mileage_tool_failed'))
    end
    if not owned then
        return refuse('not_owned', locale('cfg_mileage_tool_unknown'), 'plate')
    end
    pendingOf[admin] = { plate = plate, km = km, from = Mileage.read(plate) or 0, at = GetGameTimer() }
    return { ok = true, refresh = true }
end

---@param admin integer
---@return table result
local function apply(admin)
    local p = pending(admin)
    if not p then
        return refuse('gone', locale('cfg_mileage_tool_expired'), nil)
    end
    pendingOf[admin] = nil
    local ok, code = Mileage.set(p.plate, p.km, 'admin:' .. Fw.name(admin), admin)
    if not ok then
        local key = code == 'not_owned' and 'cfg_mileage_tool_unknown' or 'cfg_mileage_tool_failed'
        return { ok = false, error = code or 'unknown', message = locale(key), refresh = true }
    end
    return { ok = true, message = locale('cfg_mileage_tool_done', p.plate, group(p.km)), refresh = true }
end

---Actions of the panel: right read again, one per admin every second.
---@param ctx table { source }
---@param actionId string
---@param payload table?
---@return table result
function MileagePanel.action(ctx, actionId, payload)
    local admin = math.tointeger(ctx and ctx.source) or -1
    if admin < 0 or not Fw.hasAccess(admin, 'edit') then
        return refuse('no_right', locale('cfg_err_no_right'))
    end
    if actionId == 'cancel' then
        pendingOf[admin] = nil
        return { ok = true, refresh = true }
    end
    if actionId ~= 'check' and actionId ~= 'apply' then
        return refuse('unknown', locale('cfg_err_unknown'))
    end
    local reason = unavailable()
    if reason then
        pendingOf[admin] = nil
        return { ok = false, error = 'off', message = reason, refresh = true }
    end
    if not Rate.hit('admin:' .. admin, 'mileage', 1, 1000) then
        return refuse('rate', locale('err_wait'))
    end
    if actionId == 'check' then
        return check(admin, payload)
    end
    return apply(admin)
end

AddEventHandler('playerDropped', function()
    pendingOf[source] = nil
end)
