# DisDev Vehicles

Keys, locks, doors, seats, trunks, theft, fuel, electric charging, mileage, seatbelt, cruise control and indicators for FiveM (ESX Legacy, QBCore, Qbox; ox_lib, ox_target). Free and open source, MIT.

- Install: put this folder in `resources/` and add `ensure disdev_vehicles` anywhere in `server.cfg`. That's it: the key items install themselves (ESX + ox_inventory: the console asks once for two restarts on the first start). Texts in game follow ox_lib (`setr ox:locale "<code>"`, default `en`): 14 languages in `locales/`.
- Optional: keep LegacyFuel, ox_fuel or another fuel script if you prefer it (our fuel turns itself off); Qbox or QBCore with ox_inventory: paste `install/ox_items.lua` into `ox_inventory/data/items.lua` (the console says it); security tip: `setr sv_stateBagStrictMode true`.
- Settings: `config.lua` and `config/` (commented), convars `setr disdev_vehicles:<Section>.<key> <value>`.
- Exports and hooks: `docs/API-COMPAT.md`.
- Full documentation, issues and source: https://github.com/Skyrise-Off/disdev-vehicles
- Support: https://discord.gg/DrSNm7w7tP

Not affiliated with or endorsed by Rockstar Games, Take-Two Interactive, Cfx.re or Overextended.
