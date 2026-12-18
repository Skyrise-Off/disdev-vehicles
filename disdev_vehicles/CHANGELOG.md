# Changelog

All notable changes are listed here ([Keep a Changelog](https://keepachangelog.com/en/1.1.0/), [SemVer](https://semver.org/)).
The version on top matches `fxmanifest.lua` and `config.lua`.

## [Unreleased]

### Changed
- **Installation without a gesture**: drop the folder and add `ensure disdev_vehicles` anywhere in `server.cfg`. The vehicle key and the key cloner now install themselves without disdev_core too (ESX: rows added to the table `items`, the restarts left said once in the console; QBCore + qb-inventory: shared items added while the server runs; Qbox / QBCore with ox_inventory: one console line). The key cloner gets its picture from a createItem hook. A framework started (or restarted) after us makes the key usable at its start.
- LegacyFuel no longer has to be removed: while it (or another fuel script) runs, our fuel turns itself off and says so in the console and `/disdev`.
- `sv_stateBagStrictMode` is now an optional security tip of the README (the console line stays).

### Added
- Server exports `CanStartEngine(playerId, vehicle)` (our engine rule: always true while « key needed to start the engine » is off) and `ToggleEngine(playerId, vehicle, on)` (the driver only, start checked by that rule) for HUDs and engine scripts.

## [1.0.0] - 2026-12-18

First public release.

### Added
- **Vehicle keys**: item `vehicle_key` (plate, model, label and picture written by the server; one picture per make and kind), remote key **U** (changeable by each player), "Lock" / "Unlock" at the front doors and the trunk, click on the key in the inventory, lock effects (horn, indicators). Central locking: doors and trunk lock together. Optional "key needed to start the engine" (`Keys.engine`, off by default). Keys given when a vehicle comes out (export `GiveKey`, ESX `esx:createdExtendedVehicle`, names of the usual key scripts while they are absent, first driver of a vehicle that just came out), never twice for a plate, never taken back; paid duplicate for the owner (export `GiveDuplicateKey`, esx_garage "Give keys").
- Another key script running (qb-vehiclekeys, qbx_vehiclekeys, wasabi_carlock, MrNewbVehicleKeys, Renewed-Vehiclekeys, vehicles_keys, qs-vehiclekeys): our keys turn themselves off; hooks `HasVehicleAccess` and `CanIssueKey`.
- **Theft**: without the key F only pulls the handle; at the front doors "Smash the window" (alarm, police alert, tracker on recent vehicles), "Pick the lock" (item `lockpick`, old vehicles, lock game) and "Clone the key" (item `key_cloner`, recent vehicles, no alarm); the same at a locked trunk ("Force the trunk"), which opens only the trunk. Old or recent by model lists and class. Settings `Theft.npc` and `Theft.players`; beacon on the HUD of the occupants of a stolen vehicle with a tracker. Police dispatch: DisDev Police Tablet when it runs, else hook `OnTheftAlert`, else a notification and a mark for the officers on duty; hooks `CanStealVehicle` and `OnTrackerPing`.
- **Doors, bonnet and trunk** with ox_target: each one opens and closes from its own spot, rear doors of vans together, one "Get in" per free seat at the place where you get in for it, no shuffle to the driver seat. Replaces the generic door options of ox_target (`ox_target:defaults`).
- **Trunk**: open, close, storage of ox_inventory only with the lid open, lock with the key, hide inside (black screen and a centred prompt of our own page, forced out when the vehicle is wrecked, sinks or disappears). Table of vehicle layouts (front trunks, rear engines, no trunk, too small to climb in) and a stash for lid-less trunks. State bag `disdevNoTrunk` / export `SetTrunkForeign` for vehicles whose trunk belongs to another resource.
- **Fuel**: consumption tuned on the duration of a full tank, heavy vehicles, leaks, 32 stations with blips, nozzle and hose, paid per litre (computed by the server), electric charging, jerrycan. Exports of LegacyFuel (`provide`), `state.fuel` like ox_fuel, aliases of the usual fuel scripts; other fuel scripts detected (ours turns off and relays).
- **Settings**: commented files (`config.lua`, `config/`), convars (`setr disdev_vehicles:<Section>.<key>`), optional `/disdev` > Vehicles page of disdev_core.
- Bridge for ESX Legacy, QBCore, Qbox and no framework; offline test suites (`node tools/test.mjs`).

### Security
- The server never trusts the client: distance, instance, lock state, money, prices, item removal and the success roll of a lock pick are decided by the server; every client request goes through server rules, cooldowns and caps.
- Vehicle class from a closed model table built from the game data; server-side owner checks (a database error never counts as "nobody"); session-unique stashes for lid-less trunks; bounded memories.

### Known limits
- Tested in game on ESX Legacy only; QBCore, Qbox, the original ox_target and qb-inventory are covered by the offline tests, not by a game session yet.
- Player texts ship in 14 languages; apart from French and English they are not yet proofread by native speakers.
- Resource monitor figures are not measured yet.

[1.0.0]: https://github.com/Skyrise-Off/disdev-vehicles/releases/tag/v1.0.0
