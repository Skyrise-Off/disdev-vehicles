-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Panel « Dans un coffre » of the Admin Center: the players hidden right now (RP name, plate, locked or not,
-- since when) and « Faire sortir » on each row (confirmation, journal). Rows carry an opaque id, never a source or an
-- identifier. Reading: level view; « Faire sortir »: level edit, read again at the action.
local Panel = DisDev.module('TrunkPanel')
local Trunks = DisDev.module('Trunks')
local Rate = DisDev.module('Rate')
local Fw = DisDev.module('Fw')

local MAX_ROWS = 50

---@param ms integer
---@return string
local function duration(ms)
    local minutes = math.floor(ms / 60000)
    if minutes < 1 then
        return locale('cfg_panel_since_now')
    end
    return locale('cfg_panel_since_min', minutes)
end

---@return table[] rows sorted by entry time (oldest first)
local function rows()
    local list = {}
    for source, inside in pairs(Trunks.all()) do
        list[#list + 1] = { source = source, inside = inside }
    end
    table.sort(list, function(a, b)
        return a.inside.since < b.inside.since
    end)
    local out, now = {}, GetGameTimer()
    for i = 1, math.min(#list, MAX_ROWS) do
        local inside, name = list[i].inside, Fw.name(list[i].source)
        local locked = DoesEntityExist(inside.entity) and Trunks.isLocked(inside.entity)
        out[#out + 1] = {
            id = inside.ref,
            tone = locked and 'warning' or 'success',
            cells = {
                name = name,
                plate = inside.plate,
                state = locale(locked and 'cfg_panel_locked' or 'cfg_panel_unlocked'),
                since = duration(now - inside.since),
            },
            actions = {
                {
                    actionId = 'free',
                    label = locale('cfg_free'),
                    style = 'danger',
                    confirm = locale('cfg_free_confirm', name),
                    confirmLabel = locale('cfg_free'),
                },
            },
        }
    end
    return out
end

---@return table panel definition (given to disdev_core by server/disdev.lua)
function Panel.definition()
    return {
        id = 'inside',
        level = 'view',
        fetch = function()
            return {
                blocks = {
                    { type = 'text', text = locale('cfg_panel_text') },
                    {
                        type = 'list',
                        columns = {
                            { key = 'name', label = locale('cfg_panel_col_name') },
                            { key = 'plate', label = locale('cfg_panel_col_plate') },
                            { key = 'state', label = locale('cfg_panel_col_state'), format = 'badge' },
                            { key = 'since', label = locale('cfg_panel_col_since') },
                        },
                        rows = rows(),
                        empty = locale('cfg_panel_empty'),
                        icon = 'car',
                        reserveActions = locale('cfg_free'),
                    },
                },
            }
        end,
        action = function(ctx, actionId, payload)
            return Panel.action(ctx, actionId, payload)
        end,
    }
end

---« Faire sortir »: right read again, row found again, one per admin every second.
---@param ctx table { source }
---@param actionId string
---@param payload table?
---@return table result
function Panel.action(ctx, actionId, payload)
    local admin = math.tointeger(ctx and ctx.source) or -1
    if actionId ~= 'free' then
        return { ok = false, error = 'unknown', message = locale('cfg_err_unknown') }
    end
    if admin < 0 or not Fw.hasAccess(admin, 'edit') then
        return { ok = false, error = 'no_right', message = locale('cfg_err_no_right') }
    end
    local target = Trunks.sourceOfRef(type(payload) == 'table' and payload.rowId or nil)
    if not target then
        return { ok = false, error = 'gone', message = locale('cfg_err_gone'), refresh = true }
    end
    if not Rate.hit('admin:' .. admin, 'free', 1, 1000) then
        return { ok = false, error = 'rate', message = locale('err_wait') }
    end
    local inside = Trunks.inside(target)
    local name = Fw.name(target)
    Trunks.forceOut(target, 'admin')
    Fw.audit(admin, 'tr_admin_free', { plate = inside and inside.plate, player = name })
    return { ok = true, message = locale('cfg_free_done', name), refresh = true }
end
