-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Generation of a vehicle for a break in (pure, both sides: the client shows the options, the server decides):
--   'old' : mechanical lock, no tracker: a lock pick opens it;
--   'new' : electronic lock and a tracker: the key cloner opens it without the alarm, the tracker still runs.
-- Rule, the first that answers wins: Theft.oldModels, Theft.newModels, then the class of the game (Theft.newClasses:
-- new, any other class: old). The server knows the class of the vanilla models only (server/model_classes.lua): an
-- addon model (class nil) is new, most addon cars being recent ones.
local TheftRules = DisDev.module('TheftRules')
local Settings = DisDev.module('Settings')

---@param t table section Theft of the effective settings
---@param model any hash of the model
---@param class any game class
---@return string 'old' | 'new'
function TheftRules.generation(t, model, class)
    if Settings.hasModel(t.oldModels, model) then
        return 'old'
    end
    if Settings.hasModel(t.newModels, model) then
        return 'new'
    end
    local c = math.tointeger(class)
    if not c then
        return 'new'
    end
    for _, n in ipairs(t.newClasses) do
        if n == c then
            return 'new'
        end
    end
    return 'old'
end

---Method allowed on this generation: smash on every vehicle, lock pick on old ones, key cloner on new ones.
---@param method string 'smash' | 'pick' | 'clone'
---@param generation string
---@return boolean ok
---@return string? err refusal key
function TheftRules.fits(method, generation)
    if method == 'pick' and generation ~= 'old' then
        return false, 'theft_pick_new'
    end
    if method == 'clone' and generation ~= 'new' then
        return false, 'theft_clone_old'
    end
    return true
end
