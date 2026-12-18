# DisDev Vehicles: API, keys and fuel compatibility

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

**Engine.** `Keys.engine` (default off): a vehicle with a key (owned, key given or locked by a key) does not start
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

## Hooks for your server (open files)

`server/editable.lua`: `CanEnterTrunk(source, netId, plate)`, `HasVehicleAccess(source, netId, plate, action)`
(`'lock_vehicle'`, `'lock_trunk'`, `'engine'`: return `true` to allow a player without the key, e.g. vehicles shared by
a gang; 0.5 s budget, an error = refused), `CanIssueKey(source, plate, origin)` (return `false` to refuse a key),
`CanRefuel(source, netId?, action)` (`'pump'`, `'can_buy'`, `'can_fill'`, `'can_pour'`),
`OnVehicleEvent(event, data)` (logs).
`client/editable.lua`: `OnInsideChanged(inside)` (hide the HUD of your scripts), `GarageFuel(vehicle)` (level saved by
a garage that does not use the native).

Each hook is called in `pcall`; an error or a wrong type is ignored and never opens a security check.
