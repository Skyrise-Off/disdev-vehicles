-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- =====================================================================================================================
-- CLIENT HOOKS (edit freely)
-- =====================================================================================================================
-- Keep the names and the parameters. Every hook runs inside pcall: an error here is printed in the F8 console and the
-- resource goes on as usual. Display only: nothing here can change what the server allows.
-- FR : fonctions à adapter à votre serveur. Gardez les noms et les paramètres.

local Editable = DisDev.Editable

---The player gets in (true) or out (false) of a trunk. The game HUD, the radar and (with disdev_core) the HUD of the
---framework are already hidden and given back. Hide here the HUD of your other scripts.
---Example: exports['my_hud']:SetVisible(not inside)
---@param inside boolean
function Editable.OnInsideChanged(inside)
    local _ = inside
end

---Level of fuel saved by your garage for this vehicle, read once when somebody first drives it (0-100), or nil.
---Most garages need nothing here: they set the level with the native, the decor `_FUEL_LEVEL` or
---exports['LegacyFuel']:SetFuel, all read by this resource. Example: return Entity(vehicle).state.myGarageFuel
---@param vehicle integer
---@return number?
function Editable.GarageFuel(vehicle)
    local _ = vehicle
    return nil
end
