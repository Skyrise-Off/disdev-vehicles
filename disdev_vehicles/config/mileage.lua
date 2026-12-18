-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- MILEAGE. Every owned vehicle has a counter: the distance really driven, counted by the server (no player can lower
-- it). The driver sees it for a few seconds when he takes the wheel, above the minimap. Other scripts read it:
-- exports.disdev_vehicles:GetMileage(plate) (docs/API-COMPAT.md).
-- The table disdev_vehicle_mileage is created by itself at start: no SQL to paste.
-- To correct a counter: /disdev > Vehicles > Correct a counter (when disdev_core runs), or the export SetMileage from
-- another server script.

Config.Mileage = {
    enabled = true, -- owned vehicles have a kilometre counter
    -- Who counts:
    --   'disdev' : our counter (recommended). At the very first start, the mileage esx_hud had saved is taken once;
    --              after that every new vehicle starts at 0. Hide the counter of esx_hud.
    --   'other'  : if esx_hud runs, its counter is read and ours stops (our exports relay it). Careful: players can
    --              change the value of esx_hud, never use it for a price.
    source = 'disdev',
    -- Unit shown: 'auto' (the game setting of each player, like his speedometer), 'km' or 'mi'.
    unit = 'auto',
    showOnEnter = true, -- show the counter for a few seconds when taking the wheel
}
