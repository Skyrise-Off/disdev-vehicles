-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- CRUISE CONTROL. At the wheel of a car, the key (Caps Lock) stores the current speed and the car holds it by itself,
-- with no pedal (it accelerates uphill and does not overspeed downhill). Accelerating takes over for a moment; on
-- release the car comes back to the stored speed. It switches off with the brake, the handbrake, the first crash,
-- leaving the road, getting out or changing seat, and with the same key. Two hidden keys (no factory key, each
-- player picks them in the FiveM settings) add or remove a few km/h. The DisDev HUD shows the stored speed, to the
-- passengers too; other scripts read the vehicle state bag disdevCruise (docs/API-COMPAT.md).
-- esx_cruisecontrol does the same on the same key: while this cruise control or the seatbelt is on, DisDev Vehicles
-- stops it by itself (nothing to do) and starts it again when DisDev Vehicles stops.

Config.Cruise = {
    enabled = true, -- the cruise control key works at the wheel of a car
    -- Default key (FiveM key name, empty = none). Each player changes it in Settings > Key Bindings > FiveM; a new
    -- value only applies to players who never played here before.
    key = 'CAPITAL',
    minSpeed = 30, -- km/h: below it, the key does nothing (10 to 120)
    step = 5, -- km/h added or removed by the "faster" / "slower" keys (1 to 20)
}
