-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- =====================================================================================================================
-- SERVER HOOKS (edit freely)
-- =====================================================================================================================
-- Functions you may adapt to your server: a vehicle key script, your own conditions, your logs. Keep the names and the
-- parameters. Every hook runs inside pcall: an error here is printed in the console and the default is used, except
-- for the « Can… » hooks (CanEnterTrunk, CanRefuel, CanStealVehicle): a Can… hook in error REFUSES. A hook
-- can only ADD a refusal or an effect: distance, instance, lock, price and every other check always run first.
-- This file is read by the server only. Still, keep a webhook URL or an API key in a server convar (`set`, never
-- `setr`) and read it with GetConvar.
--
-- FR : fonctions à adapter à votre serveur (script de clés, conditions en plus, journaux). Gardez les noms et les
-- paramètres. Une erreur ici n'arrête pas la ressource ; une fonction « Can… » en erreur refuse l'action.

local Editable = DisDev.Editable

---Last condition before a player gets in a trunk (every check already passed). Return false to refuse, with a key of
---locales/*.json if you want a message (unknown key = « Action impossible pour le moment. »).
---@param source integer
---@param netId integer network id of the vehicle
---@param plate string
---@return boolean allowed
---@return string? localeKey
function Editable.CanEnterTrunk(source, netId, plate)
    local _, _, _ = source, netId, plate
    return true
end

---A player WITHOUT the key of this vehicle tries an action: return true to allow it anyway (vehicles shared by a gang
---or a company, your own rules). Asked after the distance, the instance and the plate checks. Only `true` counts; an
---error or more than 0.5 s = refused. Example: return exports['my_gangs']:SharesVehicle(source, plate) == true
---@param source integer
---@param netId integer network id of the vehicle
---@param plate string plate of the vehicle (upper case, trimmed)
---@param action string 'lock_vehicle' | 'lock_trunk' | 'engine'
---@return boolean
function Editable.HasVehicleAccess(source, netId, plate, action)
    local _, _, _, _ = source, netId, plate, action
    return false
end

---Before a key is given: return false to refuse (your own rules). It can only refuse; the price of a duplicate is
---never changed here.
---@param source integer
---@param plate string
---@param origin string 'spawn' | 'export' | 'alias' | 'drive' | 'duplicate'
---@return boolean allowed
function Editable.CanIssueKey(source, plate, origin)
    local _, _, _ = source, plate, origin
    return true
end

---Asked before every fuel action: pump refuel or charge, jerrican bought, filled at a pump, poured in a vehicle.
---Return false to refuse, with a locale key. Asked FIRST (the player is reserved meanwhile, every check of the server
---is read after it): it may wait (SQL, another export). Never a price nor a quantity here: the server computes them.
---@param source integer
---@param netId integer? vehicle ('pump', 'can_pour'), nil for 'can_buy' and 'can_fill'
---@param action string 'pump' | 'can_buy' | 'can_fill' | 'can_pour'
---@return boolean allowed
---@return string? localeKey
function Editable.CanRefuel(source, netId, action)
    local _, _, _ = source, netId, action
    return true
end

---Last condition before a break in (every check already passed: distance, lock, generation, item). Return false to
---refuse, with a key of locales/*.json if you want a message. method: 'smash' | 'pick' | 'clone'.
---@param source integer
---@param netId integer
---@param plate string
---@param method string
---@return boolean allowed
---@return string? localeKey
function Editable.CanStealVehicle(source, netId, plate, method)
    local _, _, _, _ = source, netId, plate, method
    return true
end

---A window was smashed and the police is told. DisDev Police Tablet is already called when it runs. Return true ONLY
---when your own dispatch was called here: the default alert (notification + mark on the map of the officers on duty)
---is then not sent. FR : branchez ici la fonction SERVEUR de votre dispatch puis return true.
---@param alert { ref: string, title: string, message: string, coords: { x: number, y: number, z: number }, plate: string, seconds: integer }
---@return boolean handled
function Editable.OnTheftAlert(alert)
    local _ = alert
    return false
end

---Position of a stolen vehicle with a tracker, every few seconds while it drives slowly (coords nil = the signal is
---lost or the tracker ended). Return true ONLY when your own dispatch shows it: our mark is then not sent.
---@param data { id: integer, coords: { x: number, y: number, z: number }?, label: string }
---@return boolean handled
function Editable.OnTrackerPing(data)
    local _ = data
    return false
end

---Something happened (logs, Discord…). Read only. Keys: 'key_issued' (plate, origin), 'key_duplicated' (plate,
---price), 'veh_lock' | 'veh_unlock' (netId, plate), 'key_plate_changed' (plate). Trunk: 'enter' | 'exit' | 'lock' | 'unlock' | 'forced_out' (reason
---'gone' | 'wrecked' | 'water' | 'dead' | 'admin' | 'dropped' | 'detached' | 'script_stop' | 'emergency'). Fuel:
---'fuel_paid' (litres, price, account), 'can_bought' (price, account), 'can_filled' (litres, price, account).
---Theft: 'theft' (plate, method 'smash' | 'pick' | 'clone'). Trunk storage of a model without lid: 'stash' (plate).
---@param event string
---@param data table { source, netId?, plate?, reason?, litres?, price?, account? }
function Editable.OnVehicleEvent(event, data)
    local _, _ = event, data
end
