-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Pure rules of the takeover of known competing scripts (K.TAKEOVER) and of the indicator lights, tested offline
-- (tests/lua/drive.lua). The calls (StopResource, natives) live in server/takeover.lua and client/indicators.lua.
local Takeover = DisDev.module('Takeover')
local K = DisDev.module('K')

---Should this competing script be stopped with these settings? Yes while one of the sections it covers is on.
---@param entry { name: string, covers: string[] } line of K.TAKEOVER
---@param s table effective settings (DisDev.S)
---@return boolean
function Takeover.wanted(entry, s)
    for _, sectionName in ipairs(entry.covers) do
        local section = s[sectionName]
        if type(section) == 'table' and section.enabled == true then
            return true
        end
    end
    return false
end

---May this script be stopped again now? Keeps only the stops of the window in `history` (GetGameTimer() values).
---@param history integer[]
---@param now integer
---@return boolean
function Takeover.mayStop(history, now)
    local kept = 0
    for i = 1, #history do
        local at = history[i]
        if now - at < K.TAKEOVER_WINDOW_MS then
            kept = kept + 1
            history[kept] = at
        end
    end
    for i = #history, kept + 1, -1 do
        history[i] = nil
    end
    return kept < K.TAKEOVER_MAX
end

---Mode of the indicators from a state bag value: 1 left, 2 right, 3 hazard, 0 off (anything else).
---@param value any
---@return integer
function Takeover.indicatorMode(value)
    local mode = type(value) == 'number' and math.tointeger(value) or nil
    if not mode or mode < 1 or mode > 3 then
        return 0
    end
    return mode
end

---Lights to apply again when another script changed them (the keys of a hidden HUD): ours win.
---@param wanted any state bag value (nil = off)
---@param current integer GetVehicleIndicatorLights (0 off, 1 left, 2 right, 3 both; checked in game 18/12)
---@return integer? mode to apply, nil = already right
function Takeover.indicatorFix(wanted, current)
    local mode = Takeover.indicatorMode(wanted)
    if current == mode then
        return nil
    end
    return mode
end

---Mode asked by a key: the same key again turns it off.
---@param current integer mode now (0-3)
---@param pressed integer 1 left, 2 right, 3 hazard
---@return integer
function Takeover.nextIndicator(current, pressed)
    return current == pressed and 0 or pressed
end

---Turn taken: the heading moved at least K.INDICATOR_TURN_DEG since the indicator was set.
---@param start number heading when the indicator was set
---@param now number heading now
---@return boolean
function Takeover.turned(start, now)
    return math.abs(((now - start + 180) % 360) - 180) >= K.INDICATOR_TURN_DEG
end
