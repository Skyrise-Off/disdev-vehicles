-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Adds and removes our ox_target options with its official API only, so the resource works the same with the original
-- ox_target and with the DisDev fork. ox_target forgets the options of a resource that stops, and all options when it
-- restarts itself (client/main.lua adds them again).
local TargetOptions = DisDev.module('TargetOptions')

---@param options table[]
---@return string[] names
local function namesOf(options)
    local names = {}
    for i = 1, #options do
        names[i] = options[i].name
    end
    return names
end
TargetOptions.namesOf = namesOf

---Adds options on every vehicle.
---@param options table[]
---@return string[] names to give to TargetOptions.removeVehicle
function TargetOptions.addVehicle(options)
    exports.ox_target:addGlobalVehicle(options)
    return namesOf(options)
end

---Removes options added by TargetOptions.addVehicle (nothing to do when ox_target is not running).
---@param names string[]
function TargetOptions.removeVehicle(names)
    if names[1] and GetResourceState('ox_target') == 'started' then
        pcall(function()
            exports.ox_target:removeGlobalVehicle(names)
        end)
    end
end

---Removes options added on models with exports.ox_target:addModel.
---@param models (string|integer)[]
---@param names string[]
function TargetOptions.removeModel(models, names)
    if models[1] and names[1] and GetResourceState('ox_target') == 'started' then
        pcall(function()
            exports.ox_target:removeModel(models, names)
        end)
    end
end
