-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- INDICATORS AND HAZARD LIGHTS. At the wheel of a car or a bike, the left and right arrows switch on the turn signal,
-- the up arrow the hazard lights; the same key switches them off. Everybody sees them blink. A turn signal stops by
-- itself once the turn is taken (setting). Hazard lights stay on when you get out (broken-down car); a turn signal
-- does not. Other scripts read the vehicle state bag disdevIndicators (docs/API-COMPAT.md).

Config.Indicators = {
    enabled = true, -- the indicator keys work at the wheel
    -- Default keys (FiveM key names, empty = none). Each player changes them in Settings > Key Bindings > FiveM; a new
    -- value only applies to players who never played here before.
    keyLeft = 'LEFT',
    keyRight = 'RIGHT',
    keyHazard = 'UP',
    autoCancel = true, -- the turn signal stops by itself once the turn is taken
}
