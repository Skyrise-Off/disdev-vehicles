-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Police alerts of a vehicle theft (same path as the other DisDev scripts, disdev_convoy_heist / disdev_gangs):
--   1. DisDev Police Tablet when it runs (export SendAlert, kind « alarm »): its own dispatch, nothing else is sent;
--   2. the hook OnTheftAlert of server/editable.lua: return true when your own dispatch was called there;
--   3. else every officer on duty (setting Theft.policeJobs) gets a notification and a mark on his map.
-- An alert never goes to the thief himself (rule of 04/12). The position of a tracker goes the same way, without the
-- tablet (a position every few seconds is not a call): hook OnTrackerPing, else the officers on duty.
local Police = DisDev.module('Police')
local Fw = DisDev.module('Fw')
local K = DisDev.module('K')

local MDT, MDT_TITLE_MAX = 'disdev_police_tablet', 40

local officers, readAt, readKey = {}, nil, nil ---@type table<integer, boolean>, integer?, string?

-- a job or duty changed: the list is read again at the next alert
Fw.onJobChange(function()
    readAt = nil
end)
AddEventHandler('playerDropped', function()
    readAt = nil
end)

---Officers on duty (jobs of the setting), read again at most every K.POLICE_CACHE_MS (or after a job change).
---@return table<integer, boolean>
function Police.onDuty()
    local jobs = DisDev.S.Theft.policeJobs
    local key = table.concat(jobs, ',')
    local now = GetGameTimer()
    if not readAt or now - readAt >= K.POLICE_CACHE_MS or key ~= readKey then
        officers, readAt, readKey = Fw.dutySources(jobs), now, key
    end
    return officers
end

---@param text string
---@param max integer
---@return string
local function cut(text, max)
    if (utf8.len(text) or 0) <= max then
        return text
    end
    return text:sub(1, (utf8.offset(text, max + 1) or (#text + 1)) - 1)
end

---Plain copy of an alert for a hook (it may change its copy, never ours).
---@param t table
---@return table
local function copy(t)
    local out = {}
    for k, v in pairs(t) do
        out[k] = type(v) == 'table' and copy(v) or v
    end
    return out
end

---Call in the dispatch of DisDev Police Tablet when it runs.
---@param alert table
---@param thief integer
---@return boolean sent the tablet took the alert (no second notification then)
local function mdt(alert, thief)
    if GetResourceState(MDT) ~= 'started' then
        return false
    end
    local ok, result = pcall(function()
        return exports[MDT]:SendAlert({
            kind = 'alarm',
            title = cut(alert.title, MDT_TITLE_MAX),
            coords = alert.coords,
            ref = ('vehicles:%s'):format(alert.ref),
            exclude = { thief },
        })
    end)
    if not ok then
        DisDev.debug('%s: %s', MDT, tostring(result))
        return false
    end
    return result == true -- SendAlert answers true, callId or false, code
end

---A vehicle alarm (smashed window): tablet, hook, else the officers on duty. In a thread (hooks may wait).
---@param alert { ref: string, title: string, message: string, coords: { x: number, y: number, z: number }, plate: string, seconds: integer }
---@param thief integer source of the thief (never told)
function Police.alert(alert, thief)
    CreateThread(function()
        if mdt(alert, thief) then
            return
        end
        local called, handled = DisDev.callHook('OnTheftAlert', copy(alert))
        if called and handled == true then
            return
        end
        for src in pairs(Police.onDuty()) do
            if src ~= thief then
                TriggerClientEvent(K.EVENT .. 'theft:alert', src, alert)
            end
        end
    end)
end

---Position of a stolen vehicle with a tracker (coords nil = the tracker ended): hook, else the officers on duty.
---@param id integer tracker id
---@param coords { x: number, y: number, z: number }?
---@param label string
---@param thief integer
function Police.tracker(id, coords, label, thief)
    CreateThread(function() -- the hook may wait: never inside the loop of the trackers
        local called, handled = DisDev.callHook('OnTrackerPing', { id = id, coords = coords, label = label })
        if called and handled == true then
            return
        end
        for src in pairs(Police.onDuty()) do
            if src ~= thief then
                TriggerClientEvent(K.EVENT .. 'theft:tracker', src, id, coords, label)
            end
        end
    end)
end
