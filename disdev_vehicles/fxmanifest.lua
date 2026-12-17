-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP
-- Free and open source: see LICENSE. Not affiliated with Rockstar Games, Take-Two Interactive or Overextended.

fx_version('cerulean')
game('gta5')
lua54('yes')
use_experimental_fxv2_oal('yes')

name('disdev_vehicles')
author('DisDev Studio')
description('DisDev Vehicles - keys, doors, seats, trunks and fuel for ESX Legacy, QBCore and Qbox (ox_target)')
version('1.0.0')
repository('https://github.com/Skyrise-Off/disdev-vehicles')

-- Free MIT resource of the studio: settings in config.lua + config/ (optional /disdev page).
disdev_kind('example')

-- Drop-in replacement of LegacyFuel: resources that depend on it start, `exports['LegacyFuel']:GetFuel` answers
-- (client/fuel_exports.lua listens to __cfx_export_LegacyFuel_*). A real LegacyFuel (or another fuel script) may stay:
-- when it runs, our fuel turns itself off and the real one answers (server/fuel_compat.lua).
provide('LegacyFuel')

-- Every file is declared here (no require) and registers itself in the DisDev table (get-or-create).
shared_scripts({
    '@ox_lib/init.lua',
    'shared/init.lua',
    'shared/constants.lua',
    'shared/factory.lua',
    'shared/key_rules.lua',
    'shared/vehicle_layouts.lua',
    'shared/settings.lua',
    'shared/theft_rules.lua',
    'shared/fuel_rules.lua',
    'shared/seats.lua',
})

client_scripts({
    'bridge/client/framework.lua',
    'client/editable.lua',
    'client/settings.lua',
    'client/vehicle_bones.lua',
    'client/vehicle_layout.lua',
    'client/target_options.lua',
    'client/vehicle_marks.lua',
    'client/doors.lua',
    'client/seats.lua',
    'client/trunk_anims.lua',
    'client/trunk_geometry.lua',
    'client/trunk_guard.lua',
    'client/trunk_inside.lua',
    'client/trunk_target.lua',
    'client/fuel_state.lua',
    'client/fuel_exports.lua',
    'client/fuel_pump.lua',
    'client/fuel_refuel.lua',
    'client/keys.lua',
    'client/enter_watch.lua',
    'client/theft_screen.lua',
    'client/theft.lua',
    'client/beacon.lua',
    'client/main.lua',
})

server_scripts({
    'config.lua', -- settings file (server only: nothing here is sent to the players)
    'config/*.lua',
    'server/data/tanks.lua',
    'server/data/vehicle_makes.lua',
    'bridge/server/framework.lua',
    'bridge/server/inventory.lua',
    'server/editable.lua',
    'server/rate.lua',
    'server/settings.lua',
    'server/target_defaults.lua',
    'server/keys.lua',
    'server/keys_compat.lua',
    'server/doors.lua',
    'server/trunk_classes.lua',
    'server/model_classes.lua',
    'server/proven_vehicles.lua',
    'server/trunks.lua',
    'server/trunk_actions.lua',
    'server/trunk_panel.lua',
    'server/police.lua',
    'server/theft.lua',
    'server/fuel_compat.lua',
    'server/fuel_state.lua',
    'server/fuel_stations.lua',
    'server/fuel_payment.lua',
    'server/fuel_sessions.lua',
    'server/items.lua', -- the key item installs itself (through disdev_core when it runs, else by itself)
    'server/disdev.lua', -- optional page of the DisDev Admin Center (only while disdev_core is started)
    'server/main.lua',
})

-- centred prompt of the trunk (black screen inside): static page of web/src copied by `npm run build` (web/), never
-- takes the focus
ui_page('web/build/index.html')

files({
    'locales/*.json',
    'web/build/index.html',
    'web/build/style.css',
    'web/build/main.js',
    'web/build/fonts/*.woff2',
    'install/images/*.png', -- key pictures shown by ox_inventory through metadata.imageurl (nothing to copy)
})

-- Started before us by the server whatever the `ensure` order. Everything else (framework, inventory, oxmysql,
-- disdev_core, other fuel or key scripts) is optional and followed while the server runs (server/main.lua).
dependencies({
    '/onesync',
    'ox_lib',
    'ox_target',
})
