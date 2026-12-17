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
K.NOZZLE_MODEL = 'prop_cs_fuel_nozle'
K.NOZZLE_BONE = 18905 -- left hand
K.CAN_WEAPON = 'WEAPON_PETROLCAN'
K.CAN_META = 'disdevFuel' -- metadata key of the real jerrican level, written by the server only
K.CAN_LITRES = 20.0
K.CAN_SECONDS = 8.0 -- a full jerrican is poured (or filled) in 8 s
K.HOSE_LENGTH = 8.0 -- m: the nozzle goes back to the pump farther than this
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
-- game); the multiplier is BASE_TANK_MINUTES / setting « durée d'un plein »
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
