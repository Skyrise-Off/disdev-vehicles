-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- THEFT OF A LOCKED VEHICLE. Without the key, F no longer smashes the window: the character pulls the handle and the
-- vehicle stays closed. At the front doors, a choice:
--   "Smash the window"   you get in at once, the alarm sounds and the police are warned;
--   "Pick the lock"      with a lock pick (item), only on an old vehicle;
--   "Clone the key"      with a key cloner (item), only on a recent vehicle, no alarm.
-- The same choices at a locked trunk only open the trunk ("Force the trunk" replaces "Smash the window").
-- A recent vehicle has a tracker: while the thief drives too slowly, the police see his position on the map.
-- No theft at all: npc = false and players = false (F still pulls the handle, no window breaks).

Config.Theft = {
    enabled = true, -- everything described above (false: the game keeps its original behaviour)
    npc = true, -- NPC vehicles can be stolen (cars of the street, no owner, no key)
    players = true, -- vehicles of the players can be stolen (owned, or someone has the key)
    trunk = true, -- a locked trunk alone can also be opened (force, pick or clone the key)
    smash = true, -- "Smash the window" (and "Force the trunk")
    pick = true, -- "Pick the lock"
    clone = true, -- "Clone the key"
    pickItem = 'lockpick', -- item of the lock pick (the one of the original ox_inventory). Letters, digits and _ only
    clonerItem = 'key_cloner', -- item of the key cloner (installs itself with disdev_core)
    pickBreak = 25, -- chance that the lock pick breaks on a failure (%) [0 - 100]
    pickChance = 85, -- chance that the lock gives way when the minigame is won, rolled by the server (%) [5 - 100]
    smashCooldown = 30, -- delay between two smashed windows by the same player (seconds) [0 - 600]
    -- Models that can never be stolen (show vehicles...). A resource can also exclude one particular vehicle:
    -- exports.disdev_vehicles:SetTheftExcluded(vehicle, true).
    excludedModels = {},
    clonerSeconds = 10, -- duration of the cloning (seconds) [3 - 60]
    clonerUsedUp = false, -- the cloner disappears after use (false: it can be used again)

    police = true, -- a smashed window warns the police (alarm)
    policeJobs = { 'police', 'sheriff' }, -- jobs warned (on duty). 20 at most
    alertSeconds = 120, -- duration of the alert on the map of the police (seconds) [10 - 900]
    tracker = true, -- recent vehicles have a tracker
    trackerSpeed = 80, -- under this speed (km/h), the police see the stolen vehicle [10 - 300]
    trackerMinutes = 10, -- duration of the tracker after the theft (minutes) [1 - 60]

    -- Recent or old vehicle: the first rule that answers wins.
    --   1. oldModels: these models are old;  2. newModels: these models are recent;
    --   3. newClasses: these vehicle types (game classes) are recent, all the others are old.
    -- Classes: 0 Compacts, 1 Sedans, 2 SUVs, 3 Coupes, 4 Muscle, 5 Sports classics, 6 Sports, 7 Super,
    -- 9 Off-road, 10 Industrial, 11 Utility, 12 Vans, 17 Service, 18 Emergency, 19 Military,
    -- 20 Commercial, 22 Open wheel. Without the line, the factory value is used.
    newClasses = { 0, 1, 2, 3, 6, 7, 18 },
    newModels = {}, -- e.g. { 'dominator7', 'gauntlet4' }
    oldModels = {
        'emperor',
        'emperor2',
        'emperor3',
        'regina',
        'ingot',
        'stratum',
        'glendale',
        'glendale2',
        'rhapsody',
        'issi3',
    },
}
