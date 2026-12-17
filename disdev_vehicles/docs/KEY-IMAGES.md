# Key images

One key per make and per kind of vehicle, like in real life. The server writes the image name in the `image` metadata
of the key item (file name without `.png`, `shared/key_rules.lua`, `KeyRules.image`). The pictures are in
`install/images/` and are read by ox_inventory from this resource (nothing to copy).

| Kind (game class) | File |
|---|---|
| Car (every class except the ones below) | `vehicle_key_<make>.png` |
| Motorcycle (class 8) | `vehicle_key_<make>_moto.png` |
| Boat (class 14) | `vehicle_key_<make>_boat.png` |
| Aircraft (classes 15 helicopters and 16 planes) | `vehicle_key_<make>_air.png` |

`<make>` is the make of the game in lower case, without accent, letters and digits only ("Vom Feuer" is `vomfeuer`,
"Ubermacht" is `ubermacht`). Order of choice: 1) your own image for the make (`Keys.makeImages`, all kinds); 2) the key
of the make and kind; 3) a vehicle **without a make** (no-brand service vehicles, trailers, addons): a fallback image
by class (`Keys.classFamilies`, below).

Pictures: PNG, transparent background, made for DisDev and released under the same MIT License as the code.
The makes are the fictional makes of Grand Theft Auto V, used only to name and recognise the vehicles of the game (not affiliated with Rockstar Games). The offline test `tests/lua/keys.lua` checks that
every vehicle of the game list gives a file of this list.

## The 77 make keys

| # | File | Make | Kind | Models |
|---|---|---|---|---|
| 1 | `vehicle_key_albany.png` | Albany | Car | 22 |
| 2 | `vehicle_key_annis.png` | Annis | Car | 20 |
| 3 | `vehicle_key_benefactor.png` | Benefactor | Car | 31 |
| 4 | `vehicle_key_bf.png` | BF | Car | 11 |
| 5 | `vehicle_key_bollokan.png` | Bollokan | Car | 2 |
| 6 | `vehicle_key_bravado.png` | Bravado | Car | 40 |
| 7 | `vehicle_key_brute.png` | Brute | Car | 12 |
| 8 | `vehicle_key_canis.png` | Canis | Car | 13 |
| 9 | `vehicle_key_chariot.png` | Chariot | Car | 1 |
| 10 | `vehicle_key_cheval.png` | Cheval | Car | 5 |
| 11 | `vehicle_key_classique.png` | Classique | Car | 1 |
| 12 | `vehicle_key_coil.png` | Coil | Car | 6 |
| 13 | `vehicle_key_declasse.png` | Declasse | Car | 67 |
| 14 | `vehicle_key_dewbauchee.png` | Dewbauchee | Car | 14 |
| 15 | `vehicle_key_dinka.png` | Dinka | Car | 21 |
| 16 | `vehicle_key_dundreary.png` | Dundreary | Car | 6 |
| 17 | `vehicle_key_emperor.png` | Emperor | Car | 3 |
| 18 | `vehicle_key_enus.png` | Enus | Car | 15 |
| 19 | `vehicle_key_fathom.png` | Fathom | Car | 3 |
| 20 | `vehicle_key_gallivanter.png` | Gallivanter | Car | 8 |
| 21 | `vehicle_key_grotti.png` | Grotti | Car | 22 |
| 22 | `vehicle_key_hijak.png` | Hijak | Car | 2 |
| 23 | `vehicle_key_hvy.png` | HVY | Car | 17 |
| 24 | `vehicle_key_imponte.png` | Imponte | Car | 11 |
| 25 | `vehicle_key_invetero.png` | Invetero | Car | 7 |
| 26 | `vehicle_key_jobuilt.png` | JoBuilt | Car | 7 |
| 27 | `vehicle_key_karin.png` | Karin | Car | 32 |
| 28 | `vehicle_key_lampadati.png` | Lampadati | Car | 13 |
| 29 | `vehicle_key_maibatsu.png` | Maibatsu | Car | 8 |
| 30 | `vehicle_key_mammoth.png` | Mammoth | Car | 5 |
| 31 | `vehicle_key_maxwell.png` | Maxwell | Car | 2 |
| 32 | `vehicle_key_mtl.png` | MTL | Car | 13 |
| 33 | `vehicle_key_nagasaki.png` | Nagasaki | Car | 6 |
| 34 | `vehicle_key_obey.png` | Obey | Car | 11 |
| 35 | `vehicle_key_ocelot.png` | Ocelot | Car | 13 |
| 36 | `vehicle_key_overflod.png` | Overflod | Car | 9 |
| 37 | `vehicle_key_pegassi.png` | Pegassi | Car | 16 |
| 38 | `vehicle_key_penaud.png` | Penaud | Car | 1 |
| 39 | `vehicle_key_pfister.png` | Pfister | Car | 13 |
| 40 | `vehicle_key_principe.png` | Principe | Car | 1 |
| 41 | `vehicle_key_progen.png` | Progen | Car | 8 |
| 42 | `vehicle_key_rune.png` | RUNE | Car | 3 |
| 43 | `vehicle_key_schyster.png` | Schyster | Car | 2 |
| 44 | `vehicle_key_shitzu.png` | Shitzu | Car | 2 |
| 45 | `vehicle_key_stanley.png` | Stanley | Car | 2 |
| 46 | `vehicle_key_toundra.png` | Toundra | Car | 1 |
| 47 | `vehicle_key_truffade.png` | Truffade | Car | 5 |
| 48 | `vehicle_key_ubermacht.png` | Ubermacht | Car | 20 |
| 49 | `vehicle_key_vapid.png` | Vapid | Car | 74 |
| 50 | `vehicle_key_vomfeuer.png` | Vom Feuer | Car | 1 |
| 51 | `vehicle_key_vulcar.png` | Vulcar | Car | 6 |
| 52 | `vehicle_key_vysser.png` | Vysser | Car | 1 |
| 53 | `vehicle_key_weeny.png` | Weeny | Car | 8 |
| 54 | `vehicle_key_western.png` | Western | Car | 1 |
| 55 | `vehicle_key_willard.png` | Willard | Car | 5 |
| 56 | `vehicle_key_zirconium.png` | Zirconium | Car | 3 |
| 57 | `vehicle_key_dinka_moto.png` | Dinka | Moto | 5 |
| 58 | `vehicle_key_lcc_moto.png` | LCC | Moto | 4 |
| 59 | `vehicle_key_maibatsu_moto.png` | Maibatsu | Moto | 5 |
| 60 | `vehicle_key_nagasaki_moto.png` | Nagasaki | Moto | 6 |
| 61 | `vehicle_key_pegassi_moto.png` | Pegassi | Moto | 13 |
| 62 | `vehicle_key_principe_moto.png` | Principe | Moto | 4 |
| 63 | `vehicle_key_shitzu_moto.png` | Shitzu | Moto | 5 |
| 64 | `vehicle_key_western_moto.png` | Western | Moto | 17 |
| 65 | `vehicle_key_dinka_boat.png` | Dinka | Boat | 1 |
| 66 | `vehicle_key_kraken_boat.png` | Kraken | Boat | 1 |
| 67 | `vehicle_key_lampadati_boat.png` | Lampadati | Boat | 2 |
| 68 | `vehicle_key_nagasaki_boat.png` | Nagasaki | Boat | 5 |
| 69 | `vehicle_key_pegassi_boat.png` | Pegassi | Boat | 2 |
| 70 | `vehicle_key_rune_boat.png` | RUNE | Boat | 1 |
| 71 | `vehicle_key_shitzu_boat.png` | Shitzu | Boat | 6 |
| 72 | `vehicle_key_speedophile_boat.png` | Speedophile | Boat | 3 |
| 73 | `vehicle_key_buckingham_air.png` | Buckingham | Aircraft | 17 |
| 74 | `vehicle_key_eberhard_air.png` | Eberhard | Aircraft | 1 |
| 75 | `vehicle_key_mammoth_air.png` | Mammoth | Aircraft | 9 |
| 76 | `vehicle_key_nagasaki_air.png` | Nagasaki | Aircraft | 2 |
| 77 | `vehicle_key_western_air.png` | Western | Aircraft | 4 |

## Fallback: vehicles without a make (8 files)

Used only for a vehicle without a make (or an addon missing from the list), by class (setting `Keys.classFamilies`);
an aircraft or boat without a make uses `vehicle_key`.

| File | Family | Accent |
|---|---|---|
| `vehicle_key.png` | Standard (default: addons, aircraft and boats without a make, other classes) | light grey |
| `vehicle_key_luxury.png` | Luxury (no factory class, available for the setting) | gold |
| `vehicle_key_supercar.png` | Supercar (class Super) | red |
| `vehicle_key_muscle.png` | Muscle (class Muscle) | orange |
| `vehicle_key_utility.png` | Utility (classes Industrial, Utility, Commercial) | yellow |
| `vehicle_key_classic.png` | Classic (class Sports classics) | brown |
| `vehicle_key_moto.png` | Motorcycle (classes Motorcycles and Cycles) | blue |
| `vehicle_key_service.png` | Service (classes Service, Emergency, Military) | green |

The item `key_cloner` has its own picture, `key_cloner.png`.
