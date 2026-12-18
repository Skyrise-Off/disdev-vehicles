-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- FUEL. Replaces LegacyFuel (same exports GetFuel / SetFuel, 0 to 100) and talks like ox_fuel (state "fuel").
-- If another fuel script runs (ox_fuel, cdn-fuel...), this part switches itself off and relays its values.

Config.Fuel = {
    enabled = true, -- vehicles use fuel and refuel at the pumps
    tankMinutes = 60, -- how long a full tank lasts in normal driving (minutes) [20 - 240]
    heavyUseMore = true, -- trucks, vans, SUVs and supercars use more
    leak = true, -- a damaged tank loses fuel
    streetMin = 20, -- level of a vehicle taken in the street: picked at random between these two values (0 to 100)
    streetMax = 60,
    engineOff = true, -- the engine must be off to refuel
    pumpSeconds = 25, -- time of a complete fill at the pump (seconds) [10 - 90]
    -- Driving off with the nozzle or the cable plugged tears it off: damage to the vehicle, the pump (or charger) is out of service.
    tearBody = 150, -- damage to the body (0 to 1000)
    tearEngine = 50, -- damage to the engine (0 to 1000)
    tearOutMinutes = 3, -- minutes the pump or charger stays out of service (0 = never) [0 - 30]
    -- Tank size of addon vehicles (litres, 15 to 200), which sets the price of their full tank. The vehicles of the
    -- game are already known. Without a line here: 65 L, until two different characters report the same size.
    -- e.g. tanks = { mycar = 80, mytruck = 150 },
    tanks = {},
}

Config.Price = {
    litre = 2.0, -- price of a litre of fuel ($); the total is rounded up to the next dollar [0.10 - 20]
    kwh = 1.0, -- price of a kWh of electric charging ($) [0.10 - 20]
    can = 150, -- price of a full jerrycan of 20 L ($) [0 - 5000]
    account = 'auto', -- 'auto' (the first account that covers the total: cash then bank), 'cash' or 'bank'
    -- These jobs, on duty, do not pay the fuel of emergency vehicles (class 18). 20 at most.
    freeJobs = { 'police', 'ambulance' },
}
