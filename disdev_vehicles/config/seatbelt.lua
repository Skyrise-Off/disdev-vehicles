-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- SEATBELT. In a car (every seat; not bikes, boats or aircraft), the B key fastens or unfastens the seatbelt. It
-- unfastens by itself when you get out. Without a belt, a violent crash throws the player through the windscreen. The
-- DisDev HUD shows the icon and rings the alarm; other scripts read the belt with
-- exports.disdev_vehicles:IsSeatbeltOn() (docs/API-COMPAT.md).
-- esx_cruisecontrol has its own seatbelt on the same key: while ours is on, DisDev Vehicles stops it by itself
-- (nothing to do) and starts it again when DisDev Vehicles stops.

Config.Seatbelt = {
    enabled = true, -- the seatbelt key works in cars
    -- Default key (letter or FiveM key name, empty = none). Each player changes it in Settings > Key Bindings >
    -- FiveM; a new value only applies to players who never played here before.
    key = 'B',
    eject = true, -- without a belt, go through the windscreen in a violent crash
    ejectSpeed = 70, -- km/h: forward speed from which a crash can eject (30 to 200)
    ejectDrop = 45, -- % of that speed lost at once (in 0.1 s) to count as a crash (20 to 90)
    ejectDamage = 25, -- health points lost when ejected (0 to 100; the player never dies of it)
    blockExit = true, -- belt fastened: no way to get out before unfastening it
    volume = 60, -- %: volume of the buckle "click", heard by that player only (0 = mute)
}
