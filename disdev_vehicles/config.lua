-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP
-- Script version: 1.1.0 (same as fxmanifest.lua)

-- =====================================================================================================================
-- DISDEV VEHICLES SETTINGS: START HERE
-- =====================================================================================================================
-- Everything works at the first `ensure`, without changing anything. The settings are in the config/ folder:
--   config/keys.lua       Keys: locking (remote), engine, duplicate key
--   config/theft.lua      Theft: smash the window, lock pick, clone the key, alarm, police, tracker
--   config/doors.lua      Doors, bonnet, rear doors of vans, seat choice
--   config/trunk.lua      Trunks: hide inside, lock (with the key of the vehicle)
--   config/fuel.lua       Fuel: consumption, prices, jerrycan
--   config/stations.lua   Petrol stations and electric vehicles
--   config/mileage.lua    Mileage of the owned vehicles (counter)
--   config/seatbelt.lua   Seatbelt (B key, ejection through the windscreen)
--   config/cruise.lua     Cruise control (Caps Lock key)
--   config/indicators.lua Indicators and hazard lights (arrow keys)
--
-- Three ways to set things, the last one wins:
--   1. these files (then restart the resource);
--   2. a convar in server.cfg, for switches and numbers:
--        setr disdev_vehicles:<Section>.<name> <value>     e.g. setr disdev_vehicles:Fuel.tankMinutes 90
--   3. if the optional resource disdev_core runs: the /disdev > Vehicles page, applied live.
-- A missing or wrong value falls back to its factory value (shared/settings.lua): an old file always works.

Config = {}

-- Diagnostic lines in the consoles (F8 and server). Always false on a live server.
Config.Debug = false
