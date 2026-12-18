# DisDev Vehicles: API, keys, fuel, seatbelt, cruise control and indicators compatibility

Everything another script can call. Fuel levels are always **0 to 100** (like LegacyFuel, ox_fuel and the game).

## Fuel

| What | Side | Name | Behaviour |
|---|---|---|---|
| `provide` | manifest | `provide 'LegacyFuel'` | scripts that check `GetResourceState('LegacyFuel')` see a fuel script |
| Export | client | `exports['disdev_vehicles']:GetFuel(vehicle)` | level 0-100; `0.0` when `vehicle` is not a vehicle |
| Export | client | `exports['disdev_vehicles']:SetFuel(vehicle, level)` | bounded 0-100; native set at once on the caller; the server writes the level only for a vehicle this client simulates (network owner) and nobody else drives; a lower level only from its driver or within 10 s of its first level (garage spawn); rate limited, raises summed per player in the journal |
| Same exports | client | `exports['LegacyFuel']:GetFuel` / `:SetFuel` | answered through the export events of FiveM (`__cfx_export_LegacyFuel_*`) |
| Aliases | client | same exports for `cdn-fuel`, `ps-fuel`, `lj-fuel`, `qb-fuel`, `lc_fuel` | only while no resource of that name is on the server |
| State | server -> all | `Entity(vehicle).state.fuel` | source of truth, written by the server only; every client applies it to the native |
| Third-party write | server | `Entity(vehicle).state.fuel = x` from another server script (garages, ox_fuel style) | accepted |
| Native | client | `GetVehicleFuelLevel` | always equal to the state (ESX, QBCore, Qbox and ox_lib save this native) |
| Decor | client | `_FUEL_LEVEL` | registered at start; read when a vehicle is first driven (old ESX garages); written by the network owner |
| Exports | server | `GetFuel(entityOrNetId)`, `SetFuel(entityOrNetId, level)` | read / write the state; a server script is trusted (also while another fuel script runs) |
| Not imitated | - | `setPaymentMethod`, `setMoneyCheck`, `ox_fuel:*` events | never; no `provide 'ox_fuel'` |

### Litres and kWh
The level is a percentage of the tank. Litres come from the handling of the game (`fPetrolTankVolume`); the server keeps
its own list of the vanilla tank sizes. Addon models: the setting `Fuel.tanks` (`{ model = litres }`), else 65 L until two
different characters report the same size. Electric vehicles without a tank in their handling count as a 60 kWh battery.

### Charging stations
Electric vehicles (setting `Electric.models`) charge only with the cable of a charging station, the others only with
the nozzle of a pump (the server refuses the wrong one: `fuel_use_charger` / `charge_use_pump`). The game has no
charger: DisDev Vehicles places its own as local objects of each client near the player (model `K.CHARGER_MODEL`,
never a network entity) at `Stations.chargers` (`{ x, y, z, h }`, /disdev « Placer ici »). A map that already
streams chargers: add their models to `Stations.extraChargers`; then any point of a station counts as a charger. The
player state `disdevFuelNozzle` carries `kind = 'pump' | 'charger'` (what the player holds).

### Another fuel script running
Detected by resource name: a real `LegacyFuel` (found in the resource list, not with `GetResourceState`, which our
`provide` answers), `ox_fuel`, `cdn-fuel`, `ps-fuel`, `lj-fuel`, `qb-fuel`, `lc_fuel`, `rcore_fuel`, `okokGasStation`,
`Renewed-Fuel`, `qs-fuelstations`, `ti_fuel`, `myFuel`, `nd_fuel`, `hyon_gas_station`.

Effect: our fuel turns itself off (no pump, no cap option, consumption left to the other script, a console line, the
status card of `/disdev`). Our exports keep answering as a **relay**: the native of the game, and with `ox_fuel` the
server writes `state.fuel` for it. When the other script stops, ours comes back by itself.

## Trunk

| What | Side | Name | Returns |
|---|---|---|---|
| Export | client | `exports['disdev_vehicles']:IsInTrunk()` | `boolean`, the local player is hidden in a trunk |
| Export | server | `exports['disdev_vehicles']:IsInTrunk(playerId)` | `boolean` |
| Export | server | `exports['disdev_vehicles']:GetTrunkOccupant(netId)` | `playerId` or `nil` |
| Export | server | `exports['disdev_vehicles']:IsTrunkLocked(netId)` | `boolean` (server memory, never the state bag) |
| State | server -> all | `Entity(vehicle).state.disdevTrunkLocked` | `true` while the trunk is locked (display only) |
| State | server -> all | `Player(id).state.disdevInTrunk` | netId of the vehicle, or `false` |
| Export | server | `exports['disdev_vehicles']:SetTrunkForeign(vehicle, foreign)` | `boolean` ; vehicle = entity or netId. The trunk belongs to another resource (loot of a mission): every trunk option of ours hidden and refused, ox_inventory trunk storage included; doors and seats stay |
| State | server -> all | `Entity(vehicle).state.disdevNoTrunk` | `true` on such a vehicle (display; trusted by the server only with `sv_stateBagStrictMode`, else the export decides and a client value is put back) |

With **qb-inventory**, its own trunk opening has no hook: the refusal of a foreign trunk is not enforced there (our options stay hidden; DisDev Convoy Heist keeps its loot in its own stash, the game trunk of its vehicles is empty).

## Keys

The key is the item `vehicle_key` (name set in `Keys.item`), metadata written by the server only:
`{ plate, model, vid?, label, image, description }` (plate upper case, trimmed; model = unsigned hash; image = `vehicle_key_<make>` + `_moto` / `_boat` / `_air`, list in `docs/KEY-IMAGES.md`). Whoever carries
the key of a vehicle (same plate **and** same model) locks it, locks its trunk and starts its engine. The plate of the
vehicle is compared with the plate seen at its first sight: a plate changed by a client never opens anything.
`vid` is set for a vehicle **nobody owns** (job, rental, mission): an opaque id of that entity made by the server, so the
key opens only that vehicle (a plate is not unique). Do not write `vid` yourself: give keys with `GiveKey`. When the
owner of a plate cannot be read (database error), no key is given and no key opens: the action is refused.

| What | Side | Name | Returns |
|---|---|---|---|
| Export | server | `exports['disdev_vehicles']:GiveKey(playerId, vehicle)` | `ok, code`: one key for this vehicle (entity or netId); `'already'` when he carries one, never a second |
| Export | server | `exports['disdev_vehicles']:GiveDuplicateKey(playerId, plate)` | `ok, code`: paid duplicate (`Keys.duplicatePrice`), owner only, refunded if the key could not be given |
| Export | server | `exports['disdev_vehicles']:HasKey(playerId, vehicleOrPlate)` | `boolean` (entity/netId: plate and model; string: plate) |
| Export | server | `exports['disdev_vehicles']:CanStartEngine(playerId, vehicle)` | `boolean`: our engine rule. Setting « key needed to start the engine » off (factory) = always `true`; on = his key (or `HasVehicleAccess`) for a vehicle with a key system, a car of the street never needs one. Call it from a thread when the setting is on |
| Export | server | `exports['disdev_vehicles']:ToggleEngine(playerId, vehicle, on)` | `true` or `false, code`: starts or stops the engine of the vehicle he **drives** (applied on his client, like our rule). Start follows `CanStartEngine`, stop is always allowed. Codes: `invalid`, `not_driver`, `no_key` |
| Export | server | `exports['disdev_vehicles']:RemoveKey(playerId, plate)` | `ok, code`: removes one key (never done by DisDev itself) |
| Export | server | `exports['disdev_vehicles']:SetVehicleLocked(vehicle, locked)` | `boolean` (server script: no key needed) |
| Export | server | `exports['disdev_vehicles']:IsVehicleLocked(vehicle)` | `boolean` (server memory) |
| Export | client | `exports['disdev_vehicles']:HasKey(vehicle?)` | `boolean` (display cache; the server decides) |
| Export | client | `exports['disdev_vehicles']:GiveKey(vehicle)` | `boolean` asked: the server gives it only if the rules allow (vehicle that just came out, owner) |
| Event | server (local) | `disdev_vehicles:keyIssued` | `source, plate, origin` (`'export'`, `'spawn'`, `'alias'`, `'drive'`, `'duplicate'`) |
| Event | server (local) | `disdev_vehicles:lockChanged` | `netId, locked, source?` |
| State | server -> all | `Entity(vehicle).state.disdevLocked` | `true` while locked by a key (display only) |
| Key mapping | client | `disdev_vehicles_remote` (default **U**, setting `Keys.remoteKey`) | lock / unlock the nearest keyed vehicle (15° aim first); with the DisDev ox_target, the « Verrouiller » option of a prompt on U goes first |

**Rules of a remise** (every path): a key only if the player carries none for this plate; a key given is never taken
back (setting `Keys.dropTempKeys`: the key of a vehicle nobody owns goes when the vehicle goes). Unreadable inventory =
nothing given. `Keys.giveOnSpawn`: `'script'` (default, every vehicle that comes out), `'owned'`, `'none'` (only
`GiveKey` of a server script).

**Client requests** (aliases, first driver) are checked by the server: the vehicle was created less than 2 min ago by a
script (population type 7), the player is within 15 m in the same instance, an owned vehicle only for its owner, a
vehicle nobody owns only for the client that created it (a vehicle of the server: its driver only) and never while another
vehicle carries the same plate, an owned vehicle only when its model is the saved one, the plate unchanged since its
first sight, once per vehicle, one request per second per player. A refusal is silent.

**Engine.** `Keys.engine` (default on): a vehicle with a key (owned, key given or locked by a key) does not start
without its key; cars of the street are unchanged. The engine is kept off by the client of the driver: a roleplay comfort,
not a security barrier.

### Names of the other key scripts (answered while they are absent)

Never a `provide`: each name is answered through the export events of FiveM only while no resource of that name is on
the server, and every alias goes through the rules above. If one of the key scripts below **runs**, our keys turn
themselves off and no alias is answered.

| Script | Server | Client |
|---|---|---|
| qb-vehiclekeys | `GiveKeys(id, plate)`, `RemoveKeys(id, plate)`, `HasKeys(id, plate)`, net event `qb-vehiclekeys:server:AcquireVehicleKeys(netId or plate)` | `HasKeys(plate)`, events `vehiclekeys:client:SetOwner(plate)`, `qb-vehiclekeys:client:AddKeys(plate)` |
| qbx_vehiclekeys | `GiveKeys(source, vehicle)`, `RemoveKeys(source, vehicle)`, `HasKeys(source, vehicle)`, `SetLockState(vehicle, 'lock' or 'unlock')` | `HasKeys(vehicle)` |
| wasabi_carlock | `GiveKeys` / `GiveKey(id, plate)`, `RemoveKeys` / `RemoveKey(id, plate)`, `HasKey(id, plate)` | `GiveKey(plate)`, `HasKey(plate)` |
| MrNewbVehicleKeys | `GiveKeys(id, netId)`, `GiveKeysByPlate`, `RemoveKeys`, `RemoveKeysByPlate`, `HaveKeys`, `HasKeysByPlate`, `SetVehicleLock(netId, 1 or 2)` | `GiveKeys(vehicle)`, `GiveKeysByPlate(plate)`, `HaveKeys(vehicle)`, `HasKeysByPlate(plate)` |
| Renewed-Vehiclekeys | `addKey(source, plate)`, `removeKey`, `hasKey` | `hasKey()` |
| vehicles_keys (jaksam) | `giveVehicleKeysToPlayerId(id, plate)`, `removeKeysFromPlayerId`, net event `vehicles_keys:selfGiveVehicleKeys(plate)` | `doesPlayerOwnPlate(plate)` |
| cd_garage | (not detected) | event `cd_garage:AddKeys(plate)`, `DoesPlayerHaveKeys(plate)` |

Never imitated: a lock state or a key decided by a client (`qb-vehiclekeys:server:setVehLockState`,
`qb-vehiclekeys:server:GiveVehicleKeys`). Client remove exports answer `false` (a client never removes a key).

**ESX.** `esx:createdExtendedVehicle` (fired by es_extended, used by esx_garage) gives the key to the owner online.
`esx_garage:giveKeys` (button "Give keys", `Config.Settings.vehicleKeys = true` in esx_garage) makes a paid duplicate.
**JG Advanced Garages**: `Config.VehicleKeys = "qb-vehiclekeys"`. **cd_garage**: if you use its keys, set
`Keys.enabled = false`. **qb-inventory**: one image for every key (porting phase: our keys need ox_inventory for now).

## Mileage

Owned vehicles (automobiles and motorbikes, never bicycles, boats or aircraft) have a counter, counted by the **server**
from the positions of the driven vehicles (no client event: nobody can lower it). Stored in metres in the table
`disdev_vehicle_mileage` (created at start), one row per plate (trimmed, upper case). Every API speaks **kilometres**.

| Server export | Returns | Rules |
|---|---|---|
| `GetMileage(plate)` | `number?` km, one decimal (metres not saved yet included) | `nil` = unknown plate or counter off. Reads the base for a plate not in memory: call it from a thread |
| `GetMileages(plates)` | `{ [plate] = km }` | 200 plates at most per call (one query), unknown plates absent |
| `SetMileage(plate, km)` | `true` or `false, code` | 0 to 9 999 999 km, owned plates only, journal + hook `OnVehicleEvent('mileage_set', { plate, from, to, by })`. Codes: `invalid`, `not_owned`, `relay`, `off`, `busy`, `unknown` (base), `no_thread` |
| `ProveVehicle(entity, plate)` | `true` or `false, code` | call it from your garage right after spawning an owned vehicle for its owner (not needed with `ESX.CreateExtendedVehicle`): the counter, the trunk storage and the key rules then trust this plate. Checked: the entity is a vehicle with this plate, owned with its model. Codes: `invalid`, `plate_mismatch`, `not_owned`, `unknown` (base), `no_thread` |
| `RenamePlate(oldPlate, newPlate)` | `true` or `false, code` | moves the counter (call it from your plate script). The new plate must be owned with the model of the counter. Codes: `invalid`, `exists` (the new plate has a counter), `not_found`, `not_owned`, `off`, `busy`, `unknown`, `no_thread` |

| Client export | Returns |
|---|---|
| `GetMileage(vehicle)` | whole km from the state `disdevMileage`, `nil` when the vehicle has no counter |
| `GetMileageUnit()` | `'km'` or `'mi'` for this player (forced by the server, else his game setting) |

State of the vehicle `disdevMileage` (whole km, written by the server only, only when the kilometre changes): a HUD
can show it live.

```lua
-- client: odometer of your HUD
AddStateBagChangeHandler('disdevMileage', nil, function(bagName, _, km)
    local vehicle = GetEntityFromStateBagName(bagName)
    if vehicle ~= 0 and vehicle == cache.vehicle and km then
        local unit = exports.disdev_vehicles:GetMileageUnit()
        local value = unit == 'mi' and math.floor(km / 1.609344) or km
        print(('%d %s'):format(value, unit))
    end
end)

-- server: a dealership lowers the price of a used car
local km = exports.disdev_vehicles:GetMileage(plate) or 0
local price = math.floor(basePrice * math.max(0.5, 1 - km / 400000))
```

**Other counters.** Setting `Mileage.source`: `'disdev'` (factory) = our counter. At its **first start only**, the
mileage esx_hud saved in `owned_vehicles.mileage` (miles) is imported in one batch; afterwards every new plate starts
from 0 (esx_hud takes its values from its clients: they are never imported on the fly). Hide the counter of esx_hud.
`'other'` = while esx_hud runs, our counter stops and our exports return its value in km. **That value is written by
the clients of esx_hud: never use it for a price.** Never two counters behind our exports. jg-vehiclemileage is not read:
keep it alone or set `Mileage.enabled = false`.

**Plates.** The counter follows a plate the server trusts: the plate of a vehicle the framework created for its owner
(`ESX.CreateExtendedVehicle`, esx_garage, or our export `ProveVehicle` from any other garage), else the first plate under which the vehicle was counted as an owned
vehicle with its model (other garages: only an owned plate of this model is adopted while the spawn settles). Any other
plate counts nothing (journal line `mileage_plate_changed`): a plate script calls `RenamePlate(old, new)` (the new plate
must be owned with the same model) and the counter follows. If you relay a request of a player to `GetMileage`, limit
it (one per second per player).

## Seatbelt

In a car (server `GetVehicleType` = `automobile`, every seat; never bikes, boats or aircraft), the key **B** (setting
`Seatbelt.key`, each player changes it in the FiveM settings) fastens or unfastens the seatbelt. The **server** checks
(alive, in a car, setting on, 4 requests per second) and writes the state; it is unfastened when the player leaves the
vehicle. Unbuckled, a hard crash throws the player through the windscreen (forward speed above `Seatbelt.ejectSpeed`,
then `Seatbelt.ejectDrop` % of it lost in 0.1 s with body damage or a collision; `Seatbelt.ejectDamage` health lost,
never fatal). The ejection looks like the game: the ped flag 32 `WillFlyThroughWindscreen` is on while unbuckled in a
car (off buckled, on foot and when the resource stops), and the thrown player keeps the world velocity the car had just
before the crash. `Seatbelt.blockExit` (on in the factory): buckled, the exit key does nothing.

| Where | Name | Value |
|---|---|---|
| Player state bag (replicated, written by the server only) | `disdevBelt` | `true` while fastened, `nil` otherwise |
| GlobalState | `disdevBeltActive` | `true` while our seatbelt runs (setting on), `nil` otherwise |
| Client export | `IsSeatbeltOn()` | `boolean` (this player) |
| Server export | `IsSeatbeltOn(playerId)` | `boolean`, read from the server memory (never the state bag); a player found out of his car is unbuckled now |
| Local event, client | `disdev_vehicles:seatbeltChanged` | `(on: boolean)` after each change of this player |
| Local event, server | `disdev_vehicles:seatbeltChanged` | `(playerId: integer, on: boolean)` after each change |
| Local event, client | `disdev_vehicles:seatbeltEjected` | `()` this player just went through the windscreen |

Listen with `AddEventHandler` only (never `RegisterNetEvent`: a client could fire it). Read the state bag rather than
calling an export every frame.

```lua
-- client: seatbelt icon of a HUD (resource name: disdev_vehicles)
local function beltShown()
    if not GlobalState.disdevBeltActive then
        return nil -- DisDev Vehicles is not running its seatbelt: show the one of your framework, or nothing
    end
    return LocalPlayer.state.disdevBelt == true
end
AddStateBagChangeHandler('disdevBelt', ('player:%d'):format(GetPlayerServerId(PlayerId())), function(_, _, value)
    print('seatbelt', value == true)
end)
AddStateBagChangeHandler('disdevBeltActive', 'global', function(_, _, value)
    print('DisDev seatbelt running', value == true)
end)

-- server: a fine for driving without a seatbelt
if not exports.disdev_vehicles:IsSeatbeltOn(playerId) then
    -- ...
end
```

**esx_cruisecontrol** has its own seatbelt and cruise control on the same keys: see « Competing scripts » below.

## Cruise control

At the wheel of a car (server `GetVehicleType` = `automobile`, driver seat), the key **Caps Lock** (setting
`Cruise.key`) asks the server with the forward speed; the server checks (alive, driver, setting on, between
`Cruise.minSpeed` and 400 km/h, 4 requests per second) and writes the vehicle state. The driver's client then holds the
speed: it presses the accelerator for the driver (`SetControlNormal`, more on a hill) and caps the speed downhill
(`SetEntityMaxSpeed`). The driver accelerating takes over (no cap); when he lets go the car rolls back to the speed set.
Two hidden keys (no default key, FiveM settings) move the speed by `Cruise.step` km/h (asked to the server again).
Turned off at once by the brake, the handbrake, a crash, leaving the road (not on its wheels or sliding for 0.6 s), the
engine off, leaving the seat or the key again; the server also turns it off when nobody drives the vehicle any more.

## Indicators

Driver of a car or a bike: **left arrow** / **right arrow** turn signals, **up arrow** hazard lights (settings
`Indicators.keyLeft`, `keyRight`, `keyHazard`); the same key again turns them off. The server checks (driver, mode 0-3,
setting on, 6 requests per second) and writes the vehicle state; **every** client applies it to the lights
(`SetVehicleIndicatorLights`, also when the vehicle streams in), so everybody sees them blink. A turn signal stops by
itself once the turn is taken (`Indicators.autoCancel`); hazard lights stay on when the driver gets out (a broken-down
car), a turn signal does not. While driving, lights changed by another script (keys of a hidden HUD) are put back.

| Where | Name | Value |
|---|---|---|
| Vehicle state bag (replicated, written by the server only) | `disdevCruise` | speed set in km/h (integer) while on, `nil` off |
| Vehicle state bag (replicated, written by the server only) | `disdevIndicators` | `1` left, `2` right, `3` hazard, `nil` off |
| GlobalState | `disdevCruiseActive` | `true` while our cruise control runs (setting on), `nil` otherwise |
| GlobalState | `disdevIndicatorsActive` | `true` while our indicators run (setting on), `nil` otherwise |
| Client export | `GetCruiseSpeed()` | km/h of the vehicle this player is in, `nil` off |
| Client export | `GetIndicators(vehicle?)` | `0`-`3` (default: the vehicle this player is in) |
| Server export | `GetCruiseSpeed(vehicle)` | km/h or `nil`, server memory; `vehicle` = entity or network id |
| Server export | `GetIndicators(vehicle)` | `0`-`3`, server memory |
| Local event, client | `disdev_vehicles:cruiseChanged` | `(kmh: integer | false)` this player's cruise control |
| Local event, server | `disdev_vehicles:cruiseChanged` | `(playerId: integer, netId: integer, kmh: integer | false)` (`playerId` 0 = the server) |
| Local event, client | `disdev_vehicles:indicatorsChanged` | `(vehicle: integer, mode: integer)` the vehicle this player is in |
| Local event, server | `disdev_vehicles:indicatorsChanged` | `(netId: integer, mode: integer)` |

```lua
-- client: cruise and indicators of a HUD (shown for passengers too)
local function driveAids(vehicle)
    local state = Entity(vehicle).state
    local cruise = GlobalState.disdevCruiseActive and state.disdevCruise or nil -- km/h or nil
    local lights = GlobalState.disdevIndicatorsActive and (state.disdevIndicators or 0) or nil -- 0-3, nil = not ours
    return cruise, lights
end
AddStateBagChangeHandler('disdevIndicators', nil, function(bagName, _, value)
    local vehicle = GetEntityFromStateBagName(bagName)
    if vehicle ~= 0 and vehicle == GetVehiclePedIsIn(PlayerPedId(), false) then
        print('indicators', value or 0) -- play your tick sound here; the lights are already applied
    end
end)
```

A HUD never sets the lights or the speed cap itself: DisDev Vehicles does it for every player.

## Competing scripts

Our vehicle functions win from the installation. A known script doing the same on the same keys is stopped by our
server (`StopResource`, never its files) while one of the functions it covers is on, and started again when DisDev
Vehicles stops or when those functions are all turned off in the settings:

| Script | Covers | Stopped while |
|---|---|---|
| esx_cruisecontrol | cruise control (Caps Lock), seatbelt (B) | `Cruise.enabled` or `Seatbelt.enabled` |

The status card of `/disdev` › Véhicules says it is stopped. If something starts it again 3 times within 10 minutes it is
left running and an urgent « À traiter » line asks to remove its `ensure`.

## Plate change

For a script that changes the plate of a saved vehicle (a garage, a plate shop). Write the change in the
framework table first (`owned_vehicles.plate` and `vehicle.plate`), then call **one** export: everything of
DisDev Vehicles follows the new plate.

| Server export | Returns | Rules |
|---|---|---|
| `ChangePlate(oldPlate, newPlate, vehicle?)` | `true` or `false, code` | only the resources listed in `/disdev` › Clés › « Scripts qui changent les plaques » (setting `Keys.plateCallers`, `disdev_mechanicworks` by default). Call it from a thread, after your write. `newPlate`: 1 to 8 characters among A-Z, 0-9 and space (upper case, single spaces; anything else is refused, never converted). Checked in the base: the new plate is owned, the old one no longer is. The change must be **linked** to the old plate: a vehicle proven under the old plate (out of a garage, ProveVehicle, its key claimed by its owner), a mileage counter of the old plate with the same model, or the same owner as the old plate had just before your write. `vehicle` (entity or network id): the vehicle out, if any; only a vehicle proven under the old plate gets the new one (without it, the only such vehicle out is used; two = none). Codes: `invalid`, `not_allowed` (resource not in the list), `not_owned` (the change is not in the base), `not_linked` (nothing links the old plate to the new one; journaled), `busy` (a change of one of these plates runs, or 200 trunk storages still wait), `off`, `unknown` (base busy: try again, every step is safe to repeat), `unsupported` (qb-inventory, until the port), `no_thread` |
| `IsPlateRetired(plate, model)` | `boolean` | `true`: this old plate still has keys of this model that would follow its change (90 days). Do not give it again to that model meanwhile; another model is fine |

What follows, in this order: the vehicle out (its plate is set by the server; the old plate stays valid 10 s while the
clients receive the new one, nothing is flagged as a forged plate), the lock memories, the mileage counter (journal
line `mileage_rename`), our trunk storage `trunkx_<plate>` and the keys.

- **Trunk storage**: moved all or nothing, only into an empty storage, never twice. Until it has moved, the move waits
  in the base (table `disdev_vehicle_plate_moves`, `stash_pending`): it is tried again at each start, when ox_inventory
  starts and at each opening of the new storage, and the storage of the old plate is never opened for another vehicle
  meanwhile. When it cannot move (the new storage holds things, an item no longer exists), the staff gets an
  « À traiter » line; ids and owner are in the console.
- **Keys**: those of the connected players at once, the others (offline player, stash, ground) at their first use or
  when their player connects. Only keys of that model made **before** the change follow, along changes of increasing
  dates (a round trip never sends a key to a wrong plate): a key made later for another vehicle that took the old
  plate never does. After 90 days an old key that was never updated no longer follows and **opens nothing**, even a
  vehicle of the same model that took its plate since (kept one year; a copy at the garage solves it).

Journal lines `plate_changed` and `plate_change_refused`, hook `OnVehicleEvent('plate_changed', { old, new, model })`,
local server event `disdev_vehicles:plateChanged(old, new, model)`.

Not done by us: the trunk and glovebox of ox_inventory itself (`exports.ox_inventory:UpdateVehicle(old, new)`, your
inventory bridge) and the tables of your own scripts.

## Hooks for your server (open files)

`server/editable.lua`: `CanEnterTrunk(source, netId, plate)`, `HasVehicleAccess(source, netId, plate, action)`
(`'lock_vehicle'`, `'lock_trunk'`, `'engine'`: return `true` to allow a player without the key, e.g. vehicles shared by
a gang; 0.5 s budget, an error = refused), `CanIssueKey(source, plate, origin)` (return `false` to refuse a key),
`CanRefuel(source, netId?, action)` (`'pump'`, `'can_buy'`, `'can_fill'`, `'can_pour'`),
`OnVehicleEvent(event, data)` (logs; mileage: `'mileage_set'`, `'mileage_rename'`).
`client/editable.lua`: `OnInsideChanged(inside)` (hide the HUD of your scripts), `GarageFuel(vehicle)` (level saved by
a garage that does not use the native).

Each hook is called in `pcall`; an error or a wrong type is ignored and never opens a security check.
