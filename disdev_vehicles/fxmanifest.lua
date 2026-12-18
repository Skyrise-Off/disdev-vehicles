-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP
-- Free and open source: see LICENSE. Not affiliated with Rockstar Games, Take-Two Interactive or Overextended.

fx_version('cerulean')
game('gta5')
lua54('yes')
use_experimental_fxv2_oal('yes')

name('disdev_vehicles')
author('DisDev Studio')
description(
    'DisDev Vehicles - keys, doors, seats, trunks, fuel, mileage, seatbelt, cruise control and indicators for ESX, QBCore and Qbox (ox_target)'
)
version('1.1.0')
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
    'shared/takeover.lua',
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
    'client/fuel_chargers.lua',
    'client/fuel_refuel.lua',
    'client/keys.lua',
    'client/enter_watch.lua',
    'client/theft_screen.lua',
    'client/theft.lua',
    'client/beacon.lua',
    'client/mileage.lua',
    'client/seatbelt.lua',
    'client/cruise.lua',
    'client/indicators.lua',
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
    'server/mileage_compat.lua',
    'server/mileage.lua',
    'server/mileage_panel.lua',
    'server/seatbelt.lua',
    'server/drive_aids.lua', -- cruise control and indicators (vehicle state bags)
    'server/takeover.lua', -- known competing scripts stopped while ours run (esx_cruisecontrol)
    'server/plate_change.lua',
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

-- stream/ (sent to the players by FiveM): EV charging station prop disdev_ev_charger (disdev_ev_charger_empty: the same
-- without plug nor cable) and its hand-held connector disdev_ev_connector, made from "Simple Low Poly EV Charging
-- Station" by BarrySArt (CC BY 4.0, modified by DisDev: docs/licences/CC-BY-4.0-ev-charger.txt). The ytyp declares the
-- three models to the game.
data_file('DLC_ITYP_REQUEST')('stream/disdev_ev_props.ytyp')

-- Started before us by the server whatever the `ensure` order. Everything else (framework, inventory, oxmysql,
-- disdev_core, other fuel or key scripts) is optional and followed while the server runs (server/main.lua).
dependencies({
    '/onesync',
    'ox_lib',
    'ox_target',
})
