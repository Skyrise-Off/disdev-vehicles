<div align="center">

<img src=".github/assets/cover.webp" alt="DisDev Vehicles: keys, locks, trunks, fuel and driving aids for FiveM" width="100%">

# DisDev Vehicles

**Keys, locks, doors, seats, trunks, theft, fuel, mileage, seatbelt, cruise control and indicators for FiveM: everything a player does with a vehicle, in one free resource.**

[![Release](https://img.shields.io/github/v/release/Skyrise-Off/disdev-vehicles?style=for-the-badge&color=7C3AED&label=release)](https://github.com/Skyrise-Off/disdev-vehicles/releases/latest)
[![License](https://img.shields.io/badge/license-MIT-7C3AED?style=for-the-badge)](LICENSE)
[![Discord](https://img.shields.io/badge/Discord-join%20us-5865F2?style=for-the-badge&logo=discord&logoColor=white)](https://discord.gg/DrSNm7w7tP)
[![Patreon](https://img.shields.io/badge/Patreon-support-F96854?style=for-the-badge&logo=patreon&logoColor=white)](https://www.patreon.com/disdevoff)

[Install](#install) · [What it does](#what-it-does) · [Settings](#settings) · [Use it in your scripts](#use-it-in-your-scripts) · [Good to know](#good-to-know) · [Francais](README.fr.md)

</div>

> **Not affiliated with or endorsed by Rockstar Games, Take-Two Interactive, Cfx.re or Overextended.** This resource ships no file of the game.

## Status

Version 1.1.0. Tested in game on **ESX Legacy** with ox_inventory and [DisDev ox_target](https://github.com/Skyrise-Off/disdev-ox-target). The bridge for **QBCore** and **Qbox**, the original ox_target and qb-inventory are covered by the offline tests (`node tools/test.mjs`) and by the studio's security reviews, **not by a game session yet**: please report what you see. The resource monitor figures are not measured yet (the code is built to do nothing at rest: no loop on foot).

> **Languages.** The player texts ship in 14 languages (`locales/`): fr, en, de, es, pt-br, nl, pl, tr, it, cs, sv, da, ro, hu. The language follows ox_lib: set it with `setr ox:locale "de"` in your `server.cfg` (default `en`). The translations beyond French and English are machine-assisted and not yet proofread by native speakers: corrections are welcome. The texts added in 1.1.0 (electric charging, mileage, seatbelt, cruise control, indicators) exist in French and English; the other languages show them in English until they are translated.
>
> **Feel of the driving aids.** The handling settings of the cruise control, the seatbelt ejection and the nozzle in hand were tuned on one test server and will be refined in the next versions: every value is in `config/` or in `/disdev`.

## What it does

Short labels on the part of the vehicle the player aims at, with ox_target: "Open" or "Close" on a door, the bonnet or the trunk, "Get in", "Storage".

- **Vehicle keys**: a vehicle that comes out of a garage or a script gives its key, an item of the inventory (a key per make and kind, like real life: "Pegassi Zentorno key, 12ABC345"). Whoever carries it locks the vehicle (key **U**, changeable in the FiveM settings, "Lock" at the front doors, or a click on the key) and its trunk. Central locking: doors and trunk lock together. Paid duplicate for the owner at the garage. Optional "key needed to start the engine" (off by default).
- **Theft**: without the key, F only pulls the handle. At the front doors: smash the window (alarm, police warned), pick the lock (old vehicles, lock pick item) or clone the key (recent vehicles, key cloner item, no alarm). At a locked trunk the same choices only open the trunk. Recent vehicles have a tracker: the police see them while the thief drives too slowly. Theft of NPC cars and of player vehicles can be set separately.
- **Doors, bonnet, trunk**: each one opens and closes from its own spot; the rear doors of vans open together. They replace the generic door options of ox_target.
- **Pick your seat**: one "Get in" per free seat, at the place where you get in for that seat. No more sliding to the driver seat.
- **Trunk**: open, close, storage (ox_inventory trunk, only with the lid open), lock with the key, and hide inside (black screen, centred "[F] GET OUT" prompt; thrown out when the car is wrecked, sinks or disappears). A table of about a hundred models says where the trunk and the engine really are (front trunk, rear engine, no trunk, too small).
- **Fuel**: consumption tuned on how long a full tank lasts, heavier vehicles use more, a damaged tank leaks, 32 stations of the map with blips, jerrycan. At the pump the card goes in, the nozzle plugs into the vehicle, litres climb while you wait where you like, and you pay what was really poured; driving off plugged in tears the hose off (damage, pump out of service for a few minutes).
- **Electric vehicles** charge only at a charging station (the game has none: the script places 14, more in `/disdev`, with a free low-poly model credited in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)), cable and price per kWh; petrol vehicles only at a pump.
- **Mileage**: owned vehicles have a counter, counted by the server (nobody can lower it), shown for a few seconds when you take the wheel (km or miles, as in each player's game settings) and readable by garages through exports. The mileage esx_hud had saved is taken once at the first start.
- **Seatbelt**: key **B** in a car, every seat, checked by the server and unfastened when you get out. Without it, a violent crash throws you through the windscreen; belted, you cannot get out before unfastening (setting). Other scripts and HUDs read `IsSeatbeltOn`.
- **Cruise control**: **Caps Lock** holds the current speed by itself, with no pedal; accelerate to overtake and the car comes back to the speed set. Off with the brake, the handbrake, a crash, leaving the road or the key again.
- **Indicators**: **left / right arrows** for the turn signals, **up arrow** for the hazard lights, seen blinking by everyone; a turn signal stops by itself once the turn is taken.
- **Plate change**: a garage or plate shop calls `ChangePlate` and the keys, the trunk contents, the locks and the mileage follow the new plate.
- **Server authority**: distance, instance, speed, lock, money and every price are checked and computed by the server. The client is never trusted.
- **Plays well with your scripts**: it provides the exports of LegacyFuel and `state.fuel` like ox_fuel; if another fuel script runs, our fuel part switches itself off and relays to it; if another key script runs (qb-vehiclekeys, qbx_vehiclekeys, wasabi_carlock...), our keys switch themselves off.


## Install

Takes two minutes.

1. Download **`disdev_vehicles-1.1.0.zip`** from the [latest release](https://github.com/Skyrise-Off/disdev-vehicles/releases/latest) (not "Source code") and put the `disdev_vehicles` folder in your `resources/`.
2. Add `ensure disdev_vehicles` to `server.cfg`, anywhere: ox_lib and ox_target are started before it by the server, and your framework, inventory and other scripts are followed while the server runs.

That's it. The vehicle key and the key cloner install themselves (with or without `disdev_core`); on ESX + ox_inventory the console asks you once to restart the server twice on the very first start (ox_inventory reads new items only at its start). The pictures are read from this resource: nothing to copy.

> **Optional**
> - **Another fuel script** (LegacyFuel, ox_fuel, cdn-fuel…): keep it if you prefer it. While it runs, our fuel part turns itself off, says so in the console and in `/disdev`, and our LegacyFuel exports relay to it.
> - **Qbox, or QBCore with ox_inventory**: ox_inventory reads its items only from `data/items.lua` there; the console tells you to paste [`install/ox_items.lua`](disdev_vehicles/install/ox_items.lua) into it.
> - **Security tip**: `setr sv_stateBagStrictMode true` in `server.cfg`. Without it FiveM lets the client that simulates a vehicle write its state bags, and the fuel level (`state.fuel`, shared with other scripts) is one of them. Trunk locks are safe either way. The console reminds you at start.

Needs `ox_lib`, `ox_target` and OneSync. Optional: `oxmysql` (vehicle owner without disdev_core), `ox_inventory` (keys and trunk storage), `disdev_core`.

| | Status |
|---|---|
| ESX Legacy | Tested in game |
| QBCore / Qbox | Bridge included (detection `qbx_core` > `qb-core` > `es_extended`), offline tests only |
| No framework | Runs (no paid fuel, no duplicate key) |
| ox_target | The original and [DisDev ox_target](https://github.com/Skyrise-Off/disdev-ox-target) (official API only); with ours each door has its own prompt and each player picks the key of each action |
| ox_inventory | Keys and trunk storage |
| qb-inventory | Fuel, doors, seats and hiding in a trunk; keys and the storage lock are not supported (keys turn themselves off) |

## Settings

Everything works at the first `ensure`. Three layers, the last one wins:

1. the commented files [`config.lua`](disdev_vehicles/config.lua) and [`config/*.lua`](disdev_vehicles/config) (keys, theft, doors, trunk, fuel, stations, mileage, seatbelt, cruise control, indicators);
2. convars in `server.cfg`: `setr disdev_vehicles:<Section>.<key> <value>`, for example `setr disdev_vehicles:Fuel.tankMinutes 90`;
3. if the optional resource `disdev_core` (the DisDev Admin Center, sold separately) runs: the `/disdev` > Vehicles page, applied live.

A missing or wrong value falls back to its factory value.

## Use it in your scripts

Exports, states, events and hooks are listed in [disdev_vehicles/docs/API-COMPAT.md](disdev_vehicles/docs/API-COMPAT.md): fuel (`GetFuel`, `SetFuel`, the same names as LegacyFuel and the aliases of the usual fuel scripts), keys (`GiveKey`, `HasKey`, `GiveDuplicateKey`, `SetVehicleLocked`...), engine (`CanStartEngine`, `ToggleEngine`: our engine rule, for a HUD), seatbelt (`IsSeatbeltOn`), cruise control and indicators (`GetCruiseSpeed`, `GetIndicators`), mileage (`GetMileage`, `SetMileage`, `ProveVehicle`), plate change (`ChangePlate`), trunk (`IsInTrunk`, `IsTrunkLocked`, `SetTrunkForeign`), and the hooks of `server/editable.lua` and `client/editable.lua` (`HasVehicleAccess`, `CanIssueKey`, `CanRefuel`, `CanStealVehicle`...). The key item pictures are listed in [KEY-IMAGES.md](disdev_vehicles/docs/KEY-IMAGES.md).

```lua
-- server: give the key of a vehicle your script just created
exports.disdev_vehicles:GiveKey(source, vehicle)

-- server: a HUD starts the engine of the vehicle the player drives (our engine rule checked)
local ok, code = exports.disdev_vehicles:ToggleEngine(source, NetworkGetNetworkIdFromEntity(vehicle), true)

-- client: the fuel level, 0 to 100, like LegacyFuel
local level = exports.disdev_vehicles:GetFuel(vehicle)
```

## Good to know

- **Keys and your garage.** A key is given when a vehicle comes out: through our `GiveKey` export, the ESX event of `ESX.CreateExtendedVehicle` (esx_garage), the names of the usual key scripts while they are not installed, and the first player who drives a vehicle that just came out of a script. Never a second key for the same plate; a key is never taken back. esx_garage: set `Config.Settings.vehicleKeys = true` in `esx_garage/config.lua` to show its "Give keys" button (a paid duplicate, 50 $ by default). JG Advanced Garages: set `Config.VehicleKeys = "qb-vehiclekeys"`. cd_garage is not detected: if you use its keys, set `Keys.enabled = false`.
- **Key to start** (setting `Keys.engine`, off by default). The engine is kept off by the driver's own game when he has no key: a roleplay comfort, not a security barrier (a modified client can start without the key). Door and trunk locks are decided by the server.
- **Keys of vehicles nobody owns** (job, rental, mission cars) open only the vehicle they were made for. Keys of owned vehicles follow the plate and the model.
- **The ox_inventory trunk option.** ox_inventory adds its own "Open trunk" option when `inventory:target` is on. We show "Storage" only while the lid is open, and the server refuses trunk storage while the lid is closed or locked, from any option. With DisDev ox_target the ox_inventory option is hidden; with the original ox_target it stays visible but never opens a closed or locked trunk.
- **Door options of ox_target.** The resource sets the replicated convar `ox_target:defaults` to `0` and puts it back at the stop. Players already connected when it starts see both options until they reconnect.
- **Addon vehicles.** The tank size makes the price of a full tank. Vanilla vehicles are known by the server. For addon models set their size in `Fuel.tanks`; without it, 65 L are used until two different characters report the same size.
- **Money.** A payment or refund whose result is unknown (framework error) is never repeated: the player is told it is being checked and the console tells you to check the balance first.

## Repository

| Folder | Content |
|---|---|
| `disdev_vehicles/` | the resource, copied as is into `resources/` (settings in `config.lua` and `config/`, factory data in `shared/` and `server/data/`) |
| `disdev_vehicles/tests/` | offline Lua tests, run with `node tools/test.mjs` (Lua 5.4) |
| `tools/` | `test.mjs` (offline tests), `release.mjs` (builds the release zip) |
| `docs/` | release checklist |

## Contributing and support

- Bug, idea: open an [issue](https://github.com/Skyrise-Off/disdev-vehicles/issues/new/choose). See [CONTRIBUTING.md](CONTRIBUTING.md).
- Help with your server: [DisDev Discord](https://discord.gg/DrSNm7w7tP) (open a ticket).
- Security: [SECURITY.md](SECURITY.md).

If DisDev Vehicles is useful to you, a star helps others find it. You can also support our free work on [Patreon](https://www.patreon.com/disdevoff): it is optional, and the resource stays free for everyone.

## More from DisDev

Free and open source projects from the same team:

- [DisDev ox_target](https://github.com/Skyrise-Off/disdev-ox-target): proximity prompts for ox_target: walk up and press E (MIT).
- [DisDev IPL](https://github.com/Skyrise-Off/disdev-ipl): every GTA V and GTA Online interior in one resource (MIT).
- [DisDev GTA5 Minigames](https://github.com/Skyrise-Off/disdev-gta5-minigames): the GTA V minigames for FiveM developers (MIT).
- [DisDev Item Images](https://github.com/Skyrise-Off/disdev-item-images): free item icons for FiveM inventories (CC0).
- [DisDev GTA Docs](https://github.com/Skyrise-Off/disdev-gta-docs): documentation for FiveM developers, in 14 languages (CC0).

## License

[MIT](LICENSE), by DisDev. Usable in free and paid scripts; keep the license notice. Credits and fonts: [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
