# Changelog

All notable changes are listed here ([Keep a Changelog](https://keepachangelog.com/en/1.1.0/), [SemVer](https://semver.org/)).
The version on top matches `fxmanifest.lua` and `config.lua`.

## [1.1.0] - 2026-12-18

### Added
- **Mileage**: every owned vehicle has a counter counted by the server (nobody can lower it), shown for a few seconds above the minimap when the driver takes the wheel (km or miles, as in each player's game settings). Exports `GetMileage`, `GetMileages`, `SetMileage`, `ProveVehicle` for garages and dealerships. The mileage esx_hud had saved is taken once at the first start. Correction tool in `/disdev` when disdev_core runs. Settings in `config/mileage.lua`.
- **Seatbelt**: key **B** in a car, every seat, decided and written by the server (state bag `disdevBelt`), unfastened when getting out. Without it a violent crash throws the player through the windscreen; belted, the player cannot get out before unfastening (setting). A buckle click and a webbing sound heard by that player only. Exports `IsSeatbeltOn`, GlobalState `disdevBeltActive`, local event `disdev_vehicles:seatbeltChanged`. Settings in `config/seatbelt.lua`.
- **Cruise control**: **Caps Lock** at the wheel of a car holds the current speed by itself (no pedal needed). Accelerating takes over, letting go comes back to the speed set; two optional keys move it by 5 km/h. It switches off with the brake, the handbrake, a crash, leaving the road, the engine off, leaving the seat or the key again. Vehicle state bag `disdevCruise`, exports `GetCruiseSpeed`. Settings in `config/cruise.lua`.
- **Indicators and hazard lights**: **left / right arrows** and **up arrow**, seen by every client (also when the vehicle streams in); a turn signal stops by itself after the turn, hazard lights stay on when the driver gets out. Vehicle state bag `disdevIndicators`, exports `GetIndicators`. Settings in `config/indicators.lua`.
- **Electric charging stations**: electric vehicles charge only at a charging station, petrol vehicles only at a pump. The game has none, so the script places its own (14 in the factory, more in `/disdev` with "Place here", or the models of a custom map in `Stations.extraChargers`). Streamed charging station models based on "Simple Low Poly EV Charging Station" by BarrySArt (CC BY 4.0, modified by DisDev), credited in `THIRD-PARTY-NOTICES.md` and `docs/licences/CC-BY-4.0-ev-charger.txt`.
- **Plate change**: exports `ChangePlate` and `IsPlateRetired` for a garage or a plate shop; the keys, the trunk storage, the locks and the mileage follow the new plate. Allowed resources in `Keys.plateCallers`.
- esx_cruisecontrol (and a second cruise control or seatbelt script) is stopped automatically while ours run, and started again when DisDev Vehicles stops.
- Server exports `CanStartEngine(playerId, vehicle)` and `ToggleEngine(playerId, vehicle, on)` for HUDs and engine scripts.
- Offline test suites `mileage`, `plate_change`, `seatbelt`, `drive`, `locks` and `items`.

### Changed
- **Pumps and chargers like the real ones**: taking the nozzle or the cable inserts the card (the account must hold at least one litre or kWh, `Price.account`); "Refuel" / "Charge" plugs it into the vehicle, the player waits where he likes while the litres climb, "Unplug" ends it and the player pays what was really poured (server clock), never more than the account holds. Driving off plugged in tears the hose off: the vehicle is damaged and the pump or charger is out of service for a few minutes (`Fuel.tearBody`, `Fuel.tearEngine`, `Fuel.tearOutMinutes`). The hose is a smooth rope of the game, 5 m at most. A player who leaves or switches character pays what was poured when disdev_core is there.
- **Installation without a gesture**: drop the folder and add `ensure disdev_vehicles` anywhere in `server.cfg`. The vehicle key and the key cloner install themselves without disdev_core too (ESX: rows added to the table `items`, the restarts left said once in the console; QBCore + qb-inventory: shared items added while the server runs; Qbox / QBCore with ox_inventory: one console line). A framework started (or restarted) after us makes the key usable at its start.
- LegacyFuel no longer has to be removed: while it (or another fuel script) runs, our fuel turns itself off and says so in the console and `/disdev`.
- One factory configuration: the server profiles are gone.
- `sv_stateBagStrictMode` is now an optional security tip of the README (the console line stays).
- Config files and documentation are in English; the player texts added in this version exist in French and English, the other languages show them in English until translated.
- The Obey Omnis e-GT has a trunk at each end; a foreign trunk is decided by the server's memory; the storage is accepted on a trunk opened by our own option.

### Fixed
- Natives called on vehicles deleted before use are guarded.
- Plate change: the audit minors (new storage blocked, stuck without undo, short retry window) are closed.

### Security
- Seatbelt, cruise control, indicators, mileage, plate change and the charging sessions are all decided by the server (driver, alive, vehicle, setting, rate limit); the client only asks. Mileage and plate change were audited for security and performance before release.

### Known limits
- Tested in game on ESX Legacy only; QBCore, Qbox, the original ox_target and qb-inventory are covered by the offline tests, not by a game session yet.
- The feel of the cruise control, of the ejection without a seatbelt and of the nozzle in hand will be refined: every value is a setting.
- Texts added in 1.1.0 are not translated beyond French and English yet.
- Resource monitor figures are not measured yet.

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

[1.1.0]: https://github.com/Skyrise-Off/disdev-vehicles/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/Skyrise-Off/disdev-vehicles/releases/tag/v1.0.0
