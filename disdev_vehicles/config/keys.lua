-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- VEHICLE KEYS. The key is an item of the inventory (ox_inventory): whoever carries it locks and unlocks the vehicle
-- (remote, "Lock" option at the doors, click on the key) and its trunk. Starting the engine does not need the key,
-- unless you turn `engine` on. Cars of the street (NPCs) have no key.
-- If another key script runs (qb-vehiclekeys, wasabi_carlock...), this system switches itself off.

Config.Keys = {
    enabled = true, -- the key of the vehicle is needed to lock it and to lock its trunk
    item = 'vehicle_key', -- name of the key item in the inventory (letters, digits and _ only)
    lockVehicle = true, -- the key also locks the doors (remote, item, option of the front doors)
    range = 25, -- range of the remote in metres (key and click on the key item) [5 - 50]
    -- Remote key proposed to the players (each one changes it in Settings > Key Bindings > FiveM).
    -- Name of a keyboard key (e.g. 'U', 'L', 'F5'); '' = no key, each player chooses his own.
    -- U (factory): the same key as "Lock" at the doors and at the trunk. Locking also works at the doors.
    remoteKey = 'U',
    engine = false, -- the key is needed to start the engine of a vehicle that has a key (never for an NPC car)
    giveOnSpawn = 'script', -- who gets a key when a vehicle comes out: 'script' (whoever brings it out, job vehicles
    -- included), 'owned' (only his owned vehicles) or 'none' (your garages give the key themselves)
    dropTempKeys = false, -- the key of a vehicle nobody owns (service, rental) disappears when this vehicle is gone
    duplicate = true, -- the owner can make a duplicate at the garage (esx_garage: vehicleKeys = true)
    duplicatePrice = 50, -- price of a duplicate key ($) [0 - 5000]
    lockFx = true, -- horn beep and indicators when locking

    -- Key image: like in real life, every vehicle has the key of its make and type, already provided
    -- (vehicle_key_pegassi, vehicle_key_pegassi_moto, vehicle_key_shitzu_boat, vehicle_key_buckingham_air...).
    -- Vehicle without a make (service, trailer, addon): image by type (game class) among luxury, supercar,
    -- muscle, utility, classic, moto, service or standard. Without the `classFamilies` line, the factory table is used.
    -- e.g. classFamilies = { [18] = 'service', [8] = 'moto' },
    -- Your own image for a make (replaces its key, all types): drop my_image.png in the images of the inventory
    -- (ox_inventory/web/images) and write its name without .png. Make in lower case, without space or accent
    -- (e.g. vomfeuer). Letters, digits, _ and - only, 64 characters at most, 200 makes at most.
    -- e.g. makeImages = { karin = 'karin_key' },
    makeImages = {},

    -- Scripts allowed to change the plate of a vehicle (export ChangePlate): the keys, the trunk and the mileage follow the
    -- new plate. Resource names; { } = none. Factory: the DisDev garage script.
    plateCallers = { 'disdev_mechanicworks' },
}
