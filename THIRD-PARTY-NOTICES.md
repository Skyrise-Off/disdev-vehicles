# Third-party notices

DisDev Vehicles is released under the MIT License (see [LICENSE](LICENSE)). This file lists what it builds on.

## Game facts

- Vehicle model names, makes, classes, bones, animations, controls and the position of the petrol stations are **facts of the game** Grand Theft Auto V. They are used as names and coordinates only: the resource ships **no file of the game** and loads everything from the player's own game. Grand Theft Auto, GTA V and related names are trademarks and/or (c) Take-Two Interactive / Rockstar Games. DisDev Vehicles is not affiliated with, approved, sponsored or endorsed by Rockstar Games or Take-Two Interactive.
- The key pictures (`disdev_vehicles/install/images`) were made for DisDev. The makes shown are the fictional makes of GTA V; their names (and, on some keys, a mark that recalls them) only identify the vehicles of the game.

## Frameworks and libraries it talks to (nothing is bundled)

ox_lib, ox_target and oxmysql (Overextended, LGPL-3.0), ox_inventory (Overextended, GPL-3.0), ESX Legacy, QBCore, Qbox. They are called through their public APIs and exports; no code of these projects is included. Compatibility names of other resources (LegacyFuel, ox_fuel, qb-vehiclekeys, wasabi_carlock...) are answered through their documented export names only.

## Trunk prompt (`disdev_vehicles/web`)

A static page, no framework and no dependency. It ships one font:

- **Rajdhani** (weight 700, Latin and Latin Extended), Copyright (c) 2014 Indian Type Foundry, **SIL Open Font License 1.1**. The full license text and copyright notice are in [disdev_vehicles/docs/licences/OFL-Rajdhani.txt](disdev_vehicles/docs/licences/OFL-Rajdhani.txt) and ship in the release zip.
