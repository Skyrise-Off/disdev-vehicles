-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Fixed rules of the resource (never settings). Read on both sides.
local K = DisDev.module('K')

K.EVENT = 'disdev_vehicles:' -- prefix of the callbacks and net events
K.GLOBAL = 'disdevVehicles' -- GlobalState key: settings published to the players (written by the server only)

---------------------------------------------------------------- state bags (written by the server only)
K.STATE_FUEL = 'fuel' -- vehicle, 0-100: the key read by ox_fuel, JG Garages and the Qbox garages
K.STATE_LOCKED = 'disdevTrunkLocked' -- vehicle, boolean (display only: the server memory decides)
K.STATE_BEACON = 'disdevBeacon' -- vehicle, 'idle' | 'active': tracker of a stolen vehicle (display: HUD of the occupants)
K.STATE_INSIDE = 'disdevInTrunk' -- player, netId of the vehicle or false
K.STATE_NOZZLE = 'disdevFuelNozzle' -- player, { x, y, z } of the pump or nil: draws the nozzle and the hose

---------------------------------------------------------------- doors
K.DOOR_FRONT_LEFT, K.DOOR_FRONT_RIGHT, K.DOOR_REAR_LEFT, K.DOOR_REAR_RIGHT = 0, 1, 2, 3
K.BONNET_DOOR = 4
K.BOOT_DOOR = 5
K.LID_OPEN = 0.1 -- client: a door opened more than this ratio counts as open
K.BOOT_BONE = 'boot'
K.BONNET_BONE = 'bonnet'
K.MAX_DOOR_DISTANCE = 6.0 -- server: player to vehicle for a door relay (option distance 2 m + the size of a van)
K.DOOR_RATE_MS = 300 -- server: one door request per 300 ms per player
-- door index -> bone suffix (door_<suffix>, seat_<suffix>), as the door options of ox_target
K.DOOR_BONES = { [0] = 'dside_f', [1] = 'pside_f', [2] = 'dside_r', [3] = 'pside_r' }

---------------------------------------------------------------- seats
K.MAX_REAR_SEATS = 14 -- seat indexes 1..14 (a bus has 16 seats, driver included)
K.MAX_BACK_SEATS = 10 -- seats reached from the back: « Place 1 »… (pbus 11 seats, barracks 10, riot 8, stockade 8)
K.SEAT_DISTANCE = 2.0
K.FLAG_NO_SHUFFLE = 184 -- CPED_CONFIG_FLAG_PreventAutoShuffleToDriversSeat
K.ENTER_WATCH_MS = 100 -- client, after F only: how often the ped is checked for « trying to enter a vehicle »

---------------------------------------------------------------- layout of the lids (trunk, hood) per model
-- game classes that have a trunk of their own (never 8 motorcycles, 13 cycles, 14 boats, 15/16 aircraft, 21 trains)
K.TRUNK_CLASSES = { 0, 1, 2, 3, 4, 5, 6, 7, 9, 10, 11, 12, 17, 18, 19, 20, 22 }
K.LAYOUT_TRUNK = { rear = true, front = true, both = true, none = true }
K.LAYOUT_HOOD = { front = true, rear = true, none = true }
K.MAX_LAYOUTS = 300 -- models of the setting Trunk.models
-- storage of a trunk the game model cannot open (no lid, or a lid at the front ox_inventory looks for at the back):
-- an ox_inventory stash `trunkx_<plate>` opened by the server. Size by game class, like the trunks of ox_inventory
-- (data/vehicles.lua of ox_inventory 2.4x): { slots, max weight in grams }
K.STASH_PREFIX = 'trunkx_'
K.STASH_SIZE = {
    [0] = { 21, 168000 },
    [1] = { 41, 328000 },
    [2] = { 51, 408000 },
    [3] = { 31, 248000 },
    [4] = { 41, 328000 },
    [5] = { 31, 248000 },
    [6] = { 31, 248000 },
    [7] = { 21, 168000 },
    [9] = { 51, 408000 },
    [10] = { 51, 408000 },
    [11] = { 41, 328000 },
    [12] = { 61, 488000 },
    [17] = { 41, 328000 },
    [18] = { 41, 328000 },
    [19] = { 41, 328000 },
    [20] = { 61, 488000 },
    [22] = { 11, 88000 },
}
K.STASH_DEFAULT_SIZE = { 21, 168000 }

---------------------------------------------------------------- trunk
K.MAX_ENTER_DISTANCE = 5.0
K.MAX_LID_DISTANCE = 5.0
K.MAX_LOCK_DISTANCE = 5.0
K.MAX_OWNER_DISTANCE = 10.0
K.MAX_EXIT_DISTANCE = 6.0 -- after an exit, farther = « suspicious position » in the journal
K.MAX_ENTER_SPEED = 1.0
K.MAX_EXIT_SPEED = 2.0
K.RATE_MS = 1000 -- one request per second per player and per callback
K.REENTER_MS = 3000
-- longest client path before the attach: two dictionary loads (2 x 1500) + entry gesture (1500) + 1.5 s margin
K.ATTACH_CHECK_MS = 6200
K.EXIT_CHECK_MS = 2000
K.LOOP_MS = 5000 -- server watch, only while somebody is inside a trunk
K.OWNER_CACHE_MS = 60000
K.CLIENT_OWNER_CACHE_MS = 60000
K.RESTORE_MS = 30 * 60000
K.WATCH_MS = 500
K.GUARD_MS = 500
K.GUARD_RADIUS = 25.0
K.CONFIRM_MS = 5000
K.PLATE_SETTLE_MS = 10000
K.PLATE_TRANSIT_MS = 10000 -- ChangePlate: the old plate stays valid while the clients receive the new one
K.PLATE_MOVE_DAYS = 90 -- a key not updated after a plate change follows it for this long, then opens nothing
K.PLATE_MARK_DAYS = 365 -- after that, the mark of the change (old keys open nothing) is kept until this age
K.PLATE_MOVE_MAX_HOPS = 8 -- successive changes of one plate followed by a key
K.PLATE_FOLLOW_BATCH = 10 -- connected players whose keys are updated per server tick after a change
K.PLATE_MOVES_MAX = 20000 -- plate changes loaded in memory at most (the newest first; a console line beyond)
K.PLATE_STASH_PENDING_MAX = 200 -- trunk storages waiting to be moved after a change, kept in memory at most
K.PLATE_OWNER_PROOF_MS = 600000 -- an owner of the old plate read this recently (cache) proves the link of a change
K.PLATE_RETRY_S = 600 -- a call again of a recorded change within this time is a retry (no new link proof needed)
-- resources allowed to call ChangePlate by default (/disdev › Clés › Changement de plaque)
K.PLATE_CALLERS = { 'disdev_mechanicworks' }
K.OWNER_ASK_MS = 1100
K.OWNER_PENDING_MS = 5000
K.MAX_OWNER_CACHE = 2000
K.MAX_RESTORE = 500
K.MAX_DENIED = 100
K.MAX_SEEN = 4000
K.MAX_CLIENT_OWNERS = 64
K.RESTORE_RADIUS = 25.0
K.WATER_STOPPED_SPEED = 0.5
K.WATER_LEVEL = 0.6
K.UNLOCKED = { [0] = true, [1] = true, [8] = true } -- lock status that lets the lid open (0 none, 1 open, 8 boot)
-- Game classes offered for « hide in the trunk »: never 8 motorcycles, 13 cycles, 14 boats, 15/16 aircraft, 21 trains
K.CLASSES = { 0, 1, 2, 3, 4, 5, 6, 7, 9, 10, 11, 12, 17, 18, 19, 20, 22 }
K.ANIM = {
    enter = { dict = 'anim@heists@fleeca_bank@scope_out@return_case', clip = 'trunk_action' },
    enterFallback = { dict = 'anim@heists@prison_heiststation@cop_reactions', clip = 'cop_b_idle' },
    exit = { dict = 'move_jump', clip = 'land_stop_r' },
    fob = { dict = 'anim@mp_player_intmenu@key_fob@', clip = 'fob_click' },
    refuel = { dict = 'timetable@gardener@filling_can', clip = 'gar_ig_5_filling_can' },
    pour = { dict = 'weapons@misc@jerrycan@', clip = 'fire' },
    card = { dict = 'mp_common', clip = 'givetake1_a' }, -- card held out at the pump (docs/gta-data/animDictsCompact)
}
K.ANIM_TIMEOUT = 1500
K.ENTER_ANIM_MAX_MS = 1500
K.EXIT_ANIM_MAX_MS = 900
K.HOLD = { y = 1.0, z = 0.2 } -- the hidden passenger is held here (invisible: no tuning per model)

---------------------------------------------------------------- fuel
K.PUMP_MODELS = {
    'prop_gas_pump_1a',
    'prop_gas_pump_1b',
    'prop_gas_pump_1c',
    'prop_gas_pump_1d',
    'prop_gas_pump_old2',
    'prop_gas_pump_old3',
    'prop_vintage_pump',
}
-- Charging stations of electric vehicles. No charger exists in the game (docs/fivem/bornes-recharge-electrique.md):
-- this resource places its own ones (client/fuel_chargers.lua, local objects, factory positions + /disdev).
-- K.CHARGER_MODEL = the model placed, streamed by this resource (stream/, CC BY 4.0, docs/licences/):
-- 1.07 x 0.63 x 1.70 m, origin on the ground at the centre of its base plate, screen towards -Y (the front of the props
-- of the game), plug and cable hung on its +X side. K.CHARGER_EMPTY_MODEL = the same without plug nor cable (while the
-- plug is in a hand); parked plug = K.CHARGER_PLUG_MODEL at K.CHARGER_PLUG_PARKED from the charger, same heading.
K.CHARGER_MODEL = 'disdev_ev_charger'
K.CHARGER_EMPTY_MODEL = 'disdev_ev_charger_empty'
K.CHARGER_PLUG_PARKED = vec3(0.553, 0.004, 0.877)
-- models of chargers already placed by a map (streamed by another resource): options added to every such object.
-- Never a model of the base game that stands elsewhere in the world (every copy would become a charger).
K.CHARGER_MODELS = {}
K.CHARGER_PLUG_MODEL = 'disdev_ev_connector' -- in the hand: the plug of the charger, origin on its handle, socket at -X
-- the plug in the RIGHT hand (bone SKEL_R_Hand 57005), offset and rotation (tuned in game with dd_borne <id> main)
K.CHARGER_HAND = { bone = 57005, x = 0.12, y = 0.02, z = -0.02, rx = -90.0, ry = 0.0, rz = 0.0 }
K.CHARGER_STREAM_RADIUS = 120.0 -- m: our chargers exist on a client only this close (no network entity)
K.CHARGER_REACH = 1.5 -- m: server, a charger taken this close to a known position (the object is ~0.7 m deep)
K.MAX_CHARGERS = 100
K.NOZZLE_MODEL = 'prop_cs_fuel_nozle'
K.NOZZLE_BONE = 18905 -- left hand
K.CAN_WEAPON = 'WEAPON_PETROLCAN'
K.CAN_META = 'disdevFuel' -- metadata key of the real jerrican level, written by the server only
K.CAN_LITRES = 20.0
K.CAN_SECONDS = 8.0 -- a full jerrican is poured (or filled) in 8 s
K.HOSE_LENGTH = 5.0 -- m: a real pump hose / charging cable; the nozzle goes back to the pump farther than this
-- hose drawn with a rope of the game (docs/natives-gta/PHYSICS/AddRope.md): type 7 = RopeWire64, 64 vertices (smooth
-- curve), radius 0.025 m (a hose 5 cm thick), texture steel_cable (smooth, grey: the game has no black hose texture)
K.HOSE_ROPE_TYPE = 7
K.HOSE_SLACK = 1.12 -- rope length = distance x this + K.HOSE_EXTRA: it hangs a little, never down to the ground
K.HOSE_EXTRA = 0.25
K.HOSE_MIN = 0.5
K.HOSE_SPARE = 0.5 -- m of rope past K.HOSE_LENGTH: the rope never pulls the hand before the nozzle goes back
K.HOSE_STEP = 0.15 -- m: the length is set again only past this change (no shaking)
K.HOSE_FOLLOW_MS = 250 -- while a hose is held near: its length follows the player
K.PLUG_TEAR_M = 0.8 -- m: a plugged vehicle that moved this far tears the hose off (server, every K.PLUG_WATCH_MS)
K.PLUG_WATCH_MS = 500
K.PLUG_REACH = 6.0 -- m: player to the plugged vehicle to unplug (origin of the vehicle; trucks have their cap far back)
K.FUNDS_CHECK_MS = 2000 -- server: the account of a running pump session is read this often (stops when it is empty)
K.TORN_SOUND = { name = 'Drill_Pin_Break', set = 'DLC_HEIST_FLEECA_SOUNDSET', range = 30 } -- docs/gta-data/soundNames
K.CARD_MS = 1200 -- « carte insérée » before the nozzle is given (animation only: the server checks the account)
K.PLUG_ROT = { x = 0.0, y = 0.0, z = 90.0 } -- rotation of the plugged nozzle / plug on the vehicle (to tune in game)
K.PUMP_REACH = 2.5 -- m: player to pump to take the nozzle / buy a can
K.MAX_FUEL_DISTANCE = 6.0 -- m: player to vehicle while filling (origin of the vehicle)
K.FUEL_RATE_MS = 1000
K.REPORT_MS = 2000 -- server: one drive report per 2 s per player
K.SET_RATE_MS = 2000
K.TANK_AGREE = 2 -- different characters who must report the same addon tank size before it is used
K.SESSION_GRACE_S = 10 -- a session nobody finished is closed this long after its end
K.TANK_DEFAULT = 65.0 -- litres of the game when nothing else is known
K.BATTERY_DEFAULT = 60.0 -- kWh of an electric vehicle whose handling has no tank (voltic, surge, caddy…)
K.TANK_MIN, K.TANK_MAX = 15.0, 200.0 -- bounds of a tank size reported by a client (addon vehicles)
K.EMERGENCY_CLASS = 18
K.DRIVE_TICK_MS = 1000 -- client: fuel watch while driving (report, stall at 0, leak)
K.LEAK_HEALTH = 700.0 -- petrol tank health under which the tank leaks
K.LEAK_PER_S = 0.08 -- level points lost per second by a leaking tank
K.NOZZLE_DRAW_RADIUS = 50.0
-- consumption calibration: native multiplier 1 empties a 0-100 tank in about 420 min of mixed driving (to measure in
-- game); the multiplier is BASE_TANK_MINUTES / the tank-duration setting
K.BASE_TANK_MINUTES = 420.0
-- heavy vehicles burn more (« heavyUseMore »): factor of fPetrolConsumptionRate by game class
K.HEAVY_FACTOR = { [2] = 1.25, [7] = 1.3, [10] = 1.5, [11] = 1.3, [12] = 1.3, [17] = 1.4, [19] = 1.5, [20] = 1.5 }
-- other fuel scripts: when one runs, our fuel turns itself off and our LegacyFuel exports relay to it
K.OTHER_FUEL = {
    'LegacyFuel',
    'ox_fuel',
    'cdn-fuel',
    'ps-fuel',
    'lj-fuel',
    'qb-fuel',
    'lc_fuel',
    'rcore_fuel',
    'okokGasStation',
    'Renewed-Fuel',
    'qs-fuelstations',
    'ti_fuel',
    'myFuel',
    'nd_fuel',
    'hyon_gas_station',
}
-- export aliases of the LegacyFuel family (no provide: only when the real resource is not started)
K.FUEL_ALIASES = { 'cdn-fuel', 'ps-fuel', 'lj-fuel', 'qb-fuel', 'lc_fuel' }

---------------------------------------------------------------- keys
K.STATE_VEH_LOCKED = 'disdevLocked' -- vehicle, boolean (display only: the server memory decides)
K.KEY_RECENT_MS = 120000 -- a script vehicle can be claimed this long after its creation (rule R2)
K.KEY_CLAIM_RADIUS = 15.0 -- player to vehicle for a claim (rule R1), unless seated in it
K.STATE_VID = 'disdevKeyVid' -- vehicle, server only (not replicated): id of the entity in the keys of a vehicle nobody owns
K.KEY_CLAIM_GLOBAL = 30 -- claims per second for all players together (counted only past the rules R1 and R2)
K.KEY_USE_GLOBAL = 30 -- keys used in the inventory per second for all players together
K.KEY_ENGINE_RETRIES = 3 -- client: owner unknown (base busy) = asked again this many times, then kept off
K.KEY_DOOR_RADIUS = 4.0 -- « Verrouiller » at a front door: player to vehicle
K.KEY_FX_RADIUS = 50.0 -- players who see and hear the lock effects
K.KEY_FIND_RADIUS = 100.0 -- a key given by plate (alias of a server script): vehicle of that plate near the player
K.KEY_POPULATION_SCRIPT = 7 -- GetEntityPopulationType: created by a script (mission)
K.KEY_MAX_TRACKED = 4096 -- vehicles noted at their creation (oldest forgotten)
K.KEY_HOOK_MS = 500 -- budget of HasVehicleAccess: later or failed = refused
K.KEY_DUPLICATE_MS = 10000 -- one duplicate per character every 10 s
K.KEY_ACTION_GAP_MS = 900 -- client: one lock action per press (remote and « Verrouiller » of a prompt share U)
K.KEY_REMOTE_DEFER_MS = 150 -- client: the remote waits this long, the option of the prompt on the same key goes first
K.KEY_LOCK_CHECK_MS = 400 -- the lock is a RPC of the network owner: read again and set again (3 times at most)
K.KEY_CONE_DEG = 15.0 -- client: the remote K aims at the vehicle within 15° of the camera
K.KEY_ENGINE_WATCH_MS = 500 -- client: engine kept off while driving without the key
K.KEY_HORN_MS = 80
-- other vehicle key scripts: when one runs, our keys turn themselves off (and no alias is answered)
K.OTHER_KEYS = {
    'qb-vehiclekeys',
    'qbx_vehiclekeys',
    'wasabi_carlock',
    'MrNewbVehicleKeys',
    'Renewed-Vehiclekeys',
    'vehicles_keys',
    'qs-vehiclekeys',
}

---------------------------------------------------------------- theft of a locked vehicle (break in)
K.LOCK_BREAKABLE = 7 -- eVehicleLockState LOCKED_BUT_CAN_BE_DAMAGED: the game smashes the window on F
K.LOCK_LOCKED = 2 -- eVehicleLockState LOCKED: the ped pulls the handle and the vehicle stays locked
K.LOCK_UNLOCKED = 1
K.LOCK_BOOT_OPEN = 8 -- eVehicleLockState LOCKED_BUT_BOOT_UNLOCKED: doors locked, trunk open (trunk broken into)
-- read back after any SetVehicleIndividualDoorsLocked (checked in game 18/12): the whole status says « partial » until
-- the next SetVehicleDoorsLocked; the doors keep their own status (Doors.lockStatus reads the driver door then)
K.LOCK_PARTIAL = 11
K.PED_FLAG_NO_FORCED_ENTRY = 448 -- CPED_CONFIG_FLAG_DisableForcedEntryForOpenVehiclesFromTryLockedDoor
K.THEFT_DISTANCE = 4.0 -- server: player to vehicle for a break in (option distance 2 m + half a long car)
K.THEFT_NORMALISE_DISTANCE = 12.0 -- server: player to vehicle for « make this NPC car locked » (F pressed far away)
K.THEFT_SMASH_MS = 15000 -- server: a smashed window leaves the vehicle unlocked at the latest after this
K.THEFT_STATUS_WAIT_MS = 1500 -- server: the lock is a RPC of the network owner, read again during this time
K.THEFT_TOKEN_MAX_MS = 60000 -- server: a lock pick / key cloning must end within this time
K.THEFT_PICK_ROUNDS = 3 -- rounds of the lock game (client/theft.lua, web/src/main.js)
K.THEFT_PICK_ROUND_MIN_MS = 800 -- a round never ends sooner (dial shown 300 ms, the lit part starts at 120°, result 350 ms)
K.THEFT_LOCK_LEVELS = { 'easy', 'easy', 'medium' }
K.THEFT_ALARM_AFTER_MS = 400 -- server: the alarm sounds this long after the glass broke on the client of the thief
K.THEFT_ALARM_MAX_MS = 6000 -- server: ... and at the latest this long after « Briser la vitre » (client silent)
K.THEFT_FORCE_MS = 6000 -- « Forcer le coffre »: length of the gesture (server: never faster, minus 500 ms)
K.THEFT_GLASS_WATCH_MS = 8000 -- client: the entry is watched this long for the broken window
K.THEFT_ALLOW_SMASH_MS = 8000 -- client: the window may be smashed by this player during this time
K.THEFT_RATE_MS = 1000 -- server: one break in request per second per player
K.THEFT_GLOBAL = 20 -- server: break in requests per second, every player together
K.THEFT_ICON_COLOR = '#e5484d' -- every break in option: red icon (an act against the law)
K.THEFT_ANIM = {
    force = { dict = 'mini@repair', clip = 'fixing_a_player' }, -- « Forcer le coffre »: bent over the lid
    pick = { dict = 'anim@amb@clubhouse@tutorial@bkr_tut_ig3@', clip = 'machinic_loop_mechandplayer' },
    clone = { dict = 'amb@world_human_stand_mobile@male@text@base', clip = 'base' },
}
K.BEACON_LOOP_MS = 250 -- client: chip of the beacon (pause menu, beep), only while sitting in a vehicle with one
K.BEACON_SOUND = { name = '5_SEC_WARNING', set = 'HUD_MINI_GAME_SOUNDSET' } -- frontend sound of the game (soundNames.json)
K.TRACKER_TICK_MS = 4000 -- server: position of the trackers sent to the police (only while one runs)
K.POLICE_CACHE_MS = 15000 -- server: officers on duty read again at most this often
K.ALERT_SPRITE = 326 -- radar_getaway_car (docs/fivem/game-references/blips.md)
K.ALERT_COLOUR = 1 -- red
K.ALERT_RADIUS = 60.0 -- m: area of an alarm on the map of the police
K.MAX_TRACKERS = 64

-- break in, limits of the audit of 13/12
K.STATE_NO_THEFT = 'disdevNoTheft' -- server-only state bag: nobody may break into this vehicle (export SetTheftExcluded)
-- public contract: a vehicle whose trunk belongs to another resource (loot of a mission, e.g. DisDev Convoy Heist):
-- server export SetTrunkForeign(vehicle, true) (the server memory decides; this replicated state bag shows it to the
-- clients, trusted by the server only with sv_stateBagStrictMode). Our trunk options (open, close, storage, lock, get
-- in, forcing the trunk) are hidden and refused, the doors and seats stay.
K.STATE_NO_TRUNK = 'disdevNoTrunk'
K.TRACKERS_PER_PLAYER = 3 -- a thief with more loses his oldest tracker
K.THEFT_ALERTS_PER_MIN = 3 -- police alerts of one thief per minute at most
K.TRACKER_CLIENT_TTL_MS = 15000 -- a tracker mark not updated for this long leaves the map of the officer
K.STASH_GRANT_MS = 30 * 60000 -- a stash opened by the server stays usable this long at most
K.LOCK_ROUND_MAX_MS = 4000 -- Lua side: longest round of the lock game (lap 1440 ms + result + dial)
K.LOCK_MARGIN_MS = 3000
K.ENTER_WATCH_WINDOW_MS = 2500 -- after F, the entry is watched this long
K.CREATED_READ_MS = 1000 -- after entityCreated: the plate and the lock set by the server are read then

---------------------------------------------------------------- mileage
-- public contract: km driven by an owned vehicle, whole kilometres, written by the server only, changed only when the
-- kilometre changes (a HUD may follow it with AddStateBagChangeHandler)
K.STATE_MILEAGE = 'disdevMileage'
K.MILEAGE_TICK_MS = 2000 -- server: positions of the driven vehicles read this often
K.MILEAGE_MAX_GAP_MS = 6000 -- a sample older than this (lag, left the seat) is ignored: the next one starts again
K.MILEAGE_MAX_SPEED = 100.0 -- m/s (360 km/h): faster = teleport, garage, admin: nothing counted
K.MILEAGE_MIN_STEP = 0.5 -- m: below, the engine idles (GPS noise), nothing counted
K.MILEAGE_SAVE_MS = 5 * 60000 -- metres not saved yet are written in one batch this often (and at the stop)
K.MILEAGE_BATCH = 200 -- rows per query (save, purge, GetMileages)
K.MILEAGE_PURGE_DAYS = 30 -- rows of plates nobody owns any more, untouched this long, are deleted at start
K.MILEAGE_MAX_KM = 9999999 -- highest value of SetMileage and of the admin tool
K.MILEAGE_RETRY_MS = 30000 -- an ownership that could not be read is asked again after this
K.MILEAGE_NOT_OWNED_MS = 5 * 60000 -- a vehicle nobody owns is checked again after this (plate given later)
K.MILEAGE_IDLE_MS = 30 * 60000 -- a plate not driven for this long and fully saved leaves the memory
K.MILES_KM = 1.609344 -- 1 mile in km
K.MILEAGE_TYPES = { automobile = true, bike = true } -- GetVehicleType of the server; boats, aircraft: not counted
-- bicycles (class 13 of docs/gta-data/vehicles.json, type BICYCLE): GetVehicleType says 'bike' for them too
K.BICYCLES = { 'bmx', 'cruiser', 'fixter', 'inductor', 'inductor2', 'scorcher', 'tribike', 'tribike2', 'tribike3' }
-- other mileage counters: read for the one-time import (source 'disdev') or relayed (source 'other')
K.OTHER_MILEAGE = { 'esx_hud' }
K.MILEAGE_SHOW_MS = 6000 -- client: the chip stays this long when the player takes the wheel
K.MILEAGE_WAIT_MS = 10000 -- client: a first value of the server arriving within this time after entering is shown
K.MILEAGE_RECHECK_MS = 10 * 60000 -- server: the ownership of a counted plate is read again this often
K.MILEAGE_FRESH_RECHECK_MS = 60000 -- ... and at each new handling when it was read longer ago than this
K.MILEAGE_LOCK_WAIT_MS = 5000 -- a correction waits this long at most for the plate (save in flight, other correction)
K.MILEAGE_SLICE_NS = 500000 -- server: 0.5 ms of samples per server tick at most, the next drivers at the next tick
K.MILEAGE_ABSENT_MS = 60000 -- GetMileage of a plate without a counter: not read again in the base before this
K.MILEAGE_MAX_ABSENT = 2000
K.MILEAGE_RELAY_MS = 10000 -- relay mode: value of the other counter kept this long per plate
K.MILEAGE_MAX_RELAY = 1000
K.MILEAGE_RECOUNT_MS = 60 * 60000 -- rows of the table counted again (status card) at most this often
K.MILEAGE_PURGE_GUARD = 100 -- purge suspended when it would remove more than this AND more than half of the candidates
K.MILEAGE_MAX_CANDIDATES = 5000 -- rows read per purge at start
K.MILEAGE_IMPORT_KVP = 'mileage_import_done' -- resource KVP: the history of esx_hud was imported (once, first start)
K.MILEAGE_IMPORT_MAX_KM = 2000000 -- a value imported from esx_hud above this is capped (written by its clients)
K.MILEAGE_FLIGHT_MAX_MS = 60000 -- a batch the base never answered is dropped after this (never counted as saved)

---------------------------------------------------------------- seatbelt (docs/API-COMPAT.md › Seatbelt)
K.STATE_BELT = 'disdevBelt' -- player, replicated: true while the seatbelt is fastened, nil otherwise
K.GLOBAL_BELT = 'disdevBeltActive' -- GlobalState: true while our seatbelt runs (setting on), nil otherwise
K.BELT_EVENT = 'disdev_vehicles:seatbeltChanged' -- local event: client (on), server (source, on)
K.BELT_EJECTED_EVENT = 'disdev_vehicles:seatbeltEjected' -- local event, client: this player went through the windscreen
K.BELT_TYPES = { automobile = true } -- GetVehicleType: the vehicles with a seatbelt
K.BELT_RATE, K.BELT_RATE_MS = 4, 1000 -- server: seatbelt requests per player
K.BELT_SAMPLE_MS = 100 -- client: speed read this often while unbuckled above the ejection speed
K.BELT_IDLE_MS = 250 -- client: ... and this often below it
K.BELT_RAGDOLL_MS = 1000 -- client: ragdoll after an ejection
K.BELT_EJECT_DZ = -0.47 -- client: the ped is put this much lower when thrown (then the car velocity)
K.PED_FLAG_WINDSCREEN = 32 -- CPED_CONFIG_FLAG_WillFlyThroughWindscreen (docs/natives-gta/PED/SetPedConfigFlag.md)
K.BELT_MIN_HEALTH = 101 -- client: the damage of an ejection never kills (100 = dead ped)
K.BELT_EXIT_WARN_MS = 3000 -- client: reminder « unfasten first » at most this often
K.CONTROL_VEH_EXIT = 75 -- INPUT_VEH_EXIT (docs/fivem/game-references/controls.md)
K.KMH = 3.6 -- m/s -> km/h

---------------------------------------------------------------- cruise control and indicators (docs/API-COMPAT.md)
K.STATE_CRUISE = 'disdevCruise' -- vehicle, replicated: speed set (km/h, integer) while the cruise control is on, nil off
K.STATE_INDICATORS = 'disdevIndicators' -- vehicle, replicated: 1 left, 2 right, 3 hazard lights, nil off
K.GLOBAL_CRUISE = 'disdevCruiseActive' -- GlobalState: true while our cruise control runs (setting on), nil otherwise
K.GLOBAL_INDICATORS = 'disdevIndicatorsActive' -- GlobalState: true while our indicators run (setting on), nil otherwise
K.CRUISE_EVENT = 'disdev_vehicles:cruiseChanged' -- local event: client (kmh | false), server (source, netId, kmh | false)
K.INDICATORS_EVENT = 'disdev_vehicles:indicatorsChanged' -- local event: client (vehicle, mode), server (netId, mode)
K.CRUISE_TYPES = { automobile = true } -- GetVehicleType: the vehicles with a cruise control
K.INDICATOR_TYPES = { automobile = true, bike = true } -- GetVehicleType: the vehicles with indicators
K.CRUISE_RATE, K.CRUISE_RATE_MS = 4, 1000 -- server: cruise control requests per player
K.INDICATOR_RATE, K.INDICATOR_RATE_MS = 6, 1000 -- server: indicator requests per player
K.CRUISE_MAX_KMH = 400 -- server: a speed above this is refused
K.CRUISE_NO_CAP = 999.0 -- client: SetEntityMaxSpeed without a limit (m/s)
K.CRUISE_CHECK_MS = 100 -- client: seat, vehicle and crash read this often while the cruise control is on
K.CONTROL_VEH_BRAKE = 72 -- INPUT_VEH_BRAKE (docs/fivem/game-references/controls.md)
K.CONTROL_VEH_HANDBRAKE = 76 -- INPUT_VEH_HANDBRAKE
K.CONTROL_VEH_ACCELERATE = 71 -- INPUT_VEH_ACCELERATE (pressed for the driver by the cruise control)
K.CRUISE_GAS_MIN = 0.3 -- client: gas pressed at the speed set (the cap keeps the car from going above)
K.CRUISE_GAS_PER_KMH = 0.08 -- client: more gas per km/h below the speed set (full at about 9 km/h below)
K.CRUISE_PEDAL = 0.1 -- client: the driver's pedal above our gas by this = he takes over
K.CRUISE_CAP_MARGIN_KMH = 2 -- client: the cap comes back once the car is no more than this above the speed set
K.CRUISE_GRIP_MS = 600 -- client: off the wheels or sliding this long = off the road, the cruise control stops
K.CRUISE_SLIDE_MS = 6.0 -- client: sideways speed (m/s) that counts as sliding
K.INDICATOR_TURN_DEG = 60 -- client: heading change that counts as a turn taken (automatic stop of the indicator)
K.INDICATOR_STRAIGHT_DEG = 5 -- client: steering angle under which the wheels are straight again
K.INDICATOR_TURN_MS = 100 -- client (driver): sample while a turn indicator is on
K.INDICATOR_IDLE_MS = 250 -- client (driver): sample otherwise (lights put back when another script changed them)
K.INDICATOR_STREAM_MS = 2000 -- client: a vehicle whose state arrives before its entity is waited for this long
K.DRIVE_SWEEP_MS = 2000 -- server: vehicles with a cruise control or a turn indicator read this often (driver gone?)

---------------------------------------------------------------- takeover of known competing scripts
-- Known scripts that do what we do on the same keys. While one of the sections it covers is on, our server stops it
-- (StopResource, no ace needed) and starts it again when we stop or when every covered section is turned off; never
-- its files. Stopped TAKEOVER_MAX times in TAKEOVER_WINDOW_MS (something starts it again): left running, one line
-- « À traiter » in /disdev. Names from the public documentation of each script only.
K.TAKEOVER = {
    { name = 'esx_cruisecontrol', covers = { 'Cruise', 'Seatbelt' } }, -- cruise control (Caps Lock) and seatbelt (B)
}
K.TAKEOVER_MAX = 3
K.TAKEOVER_WINDOW_MS = 10 * 60 * 1000
