-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Factory lists (data of the game, measured by the studio), used when the settings file leaves them out:
-- the stations of the map and the electric models. config/stations.lua carries the same lists as an editable copy
-- (tests/lua/fuel.lua checks that both stay equal).
local Factory = DisDev.module('Factory')

-- the 32 groups of pumps of the map: centre + radius in metres
Factory.STATIONS = {
    { x = 1246.3, y = -1485.5, z = 33.9, radius = 16.0 },
    { x = 1208.6, y = -1402.5, z = 34.4, radius = 17.0 },
    { x = 819.0, y = -1028.6, z = 25.5, radius = 21.0 },
    { x = 1181.1, y = -330.3, z = 68.3, radius = 22.0 },
    { x = -66.5, y = -2532.3, z = 5.2, radius = 16.0 },
    { x = 265.1, y = -1261.1, z = 28.3, radius = 24.0 },
    { x = -319.8, y = -1471.7, z = 29.7, radius = 22.0 },
    { x = 175.5, y = -1562.1, z = 28.3, radius = 19.0 },
    { x = -70.7, y = -1761.5, z = 28.5, radius = 22.0 },
    { x = -1436.8, y = -276.7, z = 45.4, radius = 21.0 },
    { x = -724.0, y = -935.9, z = 18.2, radius = 22.0 },
    { x = -525.4, y = -1211.1, z = 17.3, radius = 20.0 },
    { x = -1628.7, y = -799.9, z = 9.2, radius = 15.0 },
    { x = -2096.7, y = -319.5, z = 12.2, radius = 24.0 },
    { x = -764.9, y = -1434.5, z = 4.0, radius = 15.0 },
    { x = -705.3, y = -1465.0, z = 4.0, radius = 15.0 },
    { x = -2555.3, y = 2334.3, z = 32.2, radius = 21.0 },
    { x = -1799.8, y = 803.2, z = 137.7, radius = 22.0 },
    { x = 621.0, y = 268.9, z = 102.3, radius = 22.0 },
    { x = 2539.8, y = 2594.8, z = 37.0, radius = 15.0 },
    { x = 2581.1, y = 361.6, z = 107.7, radius = 20.0 },
    { x = 169.9, y = 6614.9, z = 31.0, radius = 35.0 },
    { x = -94.2, y = 6419.7, z = 30.6, radius = 17.0 },
    { x = 1687.3, y = 4929.7, z = 41.2, radius = 16.0 },
    { x = 1701.7, y = 6416.5, z = 31.8, radius = 17.0 },
    { x = 2679.7, y = 3264.4, z = 54.4, radius = 15.0 },
    { x = 1785.6, y = 3330.7, z = 40.4, radius = 15.0 },
    { x = 2005.2, y = 3774.4, z = 31.4, radius = 17.0 },
    { x = 264.0, y = 2607.0, z = 44.0, radius = 15.0 },
    { x = 1039.3, y = 2671.2, z = 38.7, radius = 18.0 },
    { x = 1208.0, y = 2659.9, z = 36.9, radius = 15.0 },
    { x = 49.6, y = 2779.1, z = 57.0, radius = 15.0 },
}

-- the electric models of the game
Factory.ELECTRIC = {
    'airtug',
    'buffalo5',
    'caddy',
    'caddy2',
    'caddy3',
    'coureur',
    'cyclone',
    'cyclone2',
    'imorgon',
    'inductor',
    'iwagen',
    'khamelion',
    'minitank',
    'neon',
    'omnisegt',
    'powersurge',
    'raiden',
    'rcbandito',
    'surge',
    'tezeract',
    'virtue',
    'vivanite',
    'vivanite2',
    'voltic',
    'voltic2',
}

-- break in (shared/theft_rules.lua): modern classes (compacts, sedans, SUV, coupes, sports, super, emergency) and the
-- old cars of those classes (mechanical locks)
Factory.THEFT_NEW_CLASSES = { 0, 1, 2, 3, 6, 7, 18 }
Factory.THEFT_OLD_MODELS = {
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
}
