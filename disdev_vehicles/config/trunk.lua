-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- TRUNKS. Hide in the trunk of a car; whoever has the key of the vehicle can lock its trunk.

Config.Trunk = {
    enter = true, -- players can hide in the trunk of a car
    autoClose = true, -- the lid closes by itself when someone got in
    lock = true, -- with the key of the vehicle, its trunk can be locked: the person inside can no longer get out
    lockBlocksStash = true, -- locked trunk: nobody opens its storage either (ox_inventory)
    stashNeedsLid = true, -- the storage (ox_inventory) opens only with the trunk open: "Open" then "Storage"

    -- Vehicle types that accept someone in the trunk (game classes): 0 Compacts, 1 Sedans, 2 SUVs, 3 Coupes,
    -- 4 Muscle, 5 Sports classics, 6 Sports, 7 Super, 9 Off-road, 10 Industrial, 11 Utility, 12 Vans, 17 Service,
    -- 18 Emergency, 19 Military, 20 Commercial, 22 Open wheel.
    classes = { 0, 1, 2, 3, 4, 5, 6, 7, 9, 12 },
    -- Refused models (model name, e.g. 'panto'): trunk too small or badly placed. 100 at most.
    denied = {},

    -- Emergency exit: after this time locked in (minutes), the player can force the trunk. 0 = never [0 - 60].
    emergencyMinutes = 0,

    -- Where the trunk and the engine of a model are, when the game model says it wrongly (lid-less trunk, front trunk,
    -- rear engine, no trunk, trunk too small to hide in). About a hundred models of the game are already set
    -- (shared/vehicle_layouts.lua); the others are read from the 3D model. A line here replaces the factory line of the
    -- same model. 300 models at most.
    --   trunk = 'rear', 'front', 'both' or 'none' (no trunk)
    --   hood  = 'front' or 'rear' (where the engine is), 'none' (no bonnet)
    --   climb = false : trunk too small, nobody can hide in it
    -- A model of this list that has a trunk keeps its items in a storage of its own (same size as a trunk).
    -- e.g. models = { myaddon = { trunk = 'front', hood = 'rear' }, mypickup = { climb = false } },
    models = {},
}
