-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Class of the vanilla automobiles, for the server (GetVehicleClass is a client native: the server cannot read it, and
-- never takes a class from a client). Closed list built from docs/gta-data/vehicles.json (ClassId of the types CAR,
-- AMPHIBIOUS_AUTOMOBILE and SUBMARINECAR). An addon model is unknown (nil): each caller has its own default.
--   ModelClasses.of(model)   class 0-22 of this model hash, nil when unknown
local ModelClasses = DisDev.module('ModelClasses')

-- class -> model names (one string per class, read once at start)
local NAMES = {
    [0] = table.concat({
        'asbo blista brioso brioso2 brioso3 club dilettante dilettante2 issi2 issi3 issi4 issi5 issi6 kanjo',
        'panto prairie rhapsody weevil',
    }, ' '),
    [1] = table.concat({
        'asea asea2 asterope asterope2 chavosv6 cinquemila cog55 cog552 cognoscenti cognoscenti2 deity',
        'driftchavosv6 drifthardy driftvorschlag emperor emperor2 emperor3 fugitive glendale glendale2 hardy',
        'ingot intruder limo2 minimus premier primo primo2 regina rhinehart romero schafter2 schafter5',
        'schafter6 sentinel6 stafford stanier stratum stretch superd surge tailgater tailgater2',
        'vorschlaghammer warrener warrener2 washington',
    }, ' '),
    [2] = table.concat({
        'aleutian astron astron2 baller baller2 baller3 baller4 baller5 baller6 baller7 baller8 bjxl',
        'castigator cavalcade cavalcade2 cavalcade3 contender dorado dubsta dubsta2 everon3 fq2 granger',
        'granger2 gresley habanero huntley issi8 iwagen jubilee landstalker landstalker2 mesa mesa2 novak',
        'patriot patriot2 radi rebla rocoto seminole seminole2 serrano squaddie toros vivanite woodlander xls',
        'xls2',
    }, ' '),
    [3] = table.concat({
        'cogcabrio driftfr36 driftsentinel2 eurosx32 exemplar f620 felon felon2 fr36 jackal kanjosj oracle',
        'oracle2 postlude previon sentinel sentinel2 windsor windsor2 zion zion2',
    }, ' '),
    [4] = table.concat({
        'arbitergt blade brigham broadway buccaneer buccaneer2 buffalo4 buffalo5 chino chino2 clique clique2',
        'coquette3 deviant dominator dominator10 dominator2 dominator3 dominator4 dominator5 dominator6',
        'dominator7 dominator8 dominator9 driftdominator10 driftdominator9 driftgauntlet4 driftyosemite dukes',
        'dukes2 dukes3 ellie eudora faction faction2 faction3 gauntlet gauntlet2 gauntlet3 gauntlet4',
        'gauntlet5 greenwood hermes hotknife hustler impaler impaler2 impaler3 impaler4 impaler5 impaler6',
        'imperator imperator2 imperator3 lurcher manana2 moonbeam moonbeam2 nightshade peyote2 phoenix',
        'picador ratloader ratloader2 ruiner ruiner2 ruiner3 ruiner4 sabregt sabregt2 slamvan slamvan2',
        'slamvan3 slamvan4 slamvan5 slamvan6 stalion stalion2 tahoma tampa tampa3 tampa4 tulip tulip2 vamos',
        'vigero vigero2 vigero3 virgo virgo2 virgo3 voodoo voodoo2 weevil2 yosemite yosemite2',
    }, ' '),
    [5] = table.concat({
        'ardent astrale btype btype2 btype3 casco cheburek cheetah2 cheetah3 coquette2 coquette5 deluxo',
        'driftcheburek driftjester3 driftnebula dynasty fagaloa feltzer3 gt500 gt750 infernus2 itali2 jb700',
        'jb7002 mamba manana michelli monroe nebula peyote peyote3 pigalle rapidgt3 retinue retinue2 savestra',
        'stinger stingergt stromberg swinger toreador torero tornado tornado2 tornado3 tornado4 tornado5',
        'tornado6 turismo2 uranus viseris z190 zion3 ztype',
    }, ' '),
    [6] = table.concat({
        'alpha banshee banshee3 bestiagts blista2 blista3 buffalo buffalo2 buffalo3 calico carbonizzare',
        'comet2 comet3 comet4 comet5 comet6 comet7 coquette coquette4 coquette6 corsita coureur cypher',
        'drafter driftcypher drifteuros driftfuto driftfuto2 driftjester driftremus driftrt3000 driftsentinel',
        'drifttampa driftzr350 elegy elegy2 envisage euros everon2 feltzer2 flashgt furoregt fusilade futo',
        'futo2 gauntlet6 gb200 growler hotring imorgon issi7 italigto italirsx jester jester2 jester3 jester4',
        'jester5 jugular khamelion komoda kuruma kuruma2 locust lynx massacro massacro2 neo neon ninef ninef2',
        'niobe omnis omnisegt panthere paragon paragon2 paragon3 pariah penumbra penumbra2 r300 raiden',
        'rapidgt rapidgt2 rapidgt4 raptor remus revolter rt3000 ruston s95 schafter3 schafter4 schlagen',
        'schwarzer sentinel3 sentinel4 sentinel5 seven70 sm722 specter specter2 stingertt streiter sugoi',
        'sultan sultan2 sultan3 surano tampa2 tenf tenf2 tropos vectre verlierer2 veto veto2 vstr zr350 zr380',
        'zr3802 zr3803',
    }, ' '),
    [7] = table.concat({
        'adder autarch banshee2 bullet champion cheetah cyclone cyclone2 deveste emerus entity2 entity3',
        'entityxf fmj fmj2 furia gp1 ignus ignus2 infernus italigtb italigtb2 krieger le7b lm87 luiva nero',
        'nero2 osiris penetrator pfister811 pipistrello prototipo reaper s80 sc1 scramjet sheava sultanrs',
        'suzume t20 taipan tempesta tezeract thrax tigon torero2 turismo3 turismor tyrant tyrus vacca vagner',
        'vigilante virtue visione voltic voltic2 xa21 xtreme zeno zentorno zorrusso',
    }, ' '),
    [9] = table.concat({
        'bfinjection bifta bodhi2 boor brawler bruiser bruiser2 bruiser3 brutus brutus2 brutus3 caracara',
        'caracara2 dloader draugur driftl352 dubsta3 dune dune2 dune3 dune4 dune5 everon firebolt freecrawler',
        'hellion insurgent insurgent2 insurgent3 kalahari kamacho l35 l352 marshall menacer mesa3 monster',
        'monster3 monster4 monster5 monstrociti nightshark outlaw patriot3 rancherxl rancherxl2 ratel',
        'rcbandito rebel rebel2 riata sandking sandking2 technical technical2 technical3 terminus trophytruck',
        'trophytruck2 vagrant winky yosemite1500 yosemite3 zhaba',
    }, ' '),
    [10] = table.concat({
        'bulldozer cutter dump flatbed flatbed2 guardian handler mixer mixer2 rubble tiptruck tiptruck2',
    }, ' '),
    [11] = table.concat({
        'airtug caddy caddy2 caddy3 docktug driftkeitora forklift keitora mower ripley sadler sadler2 scrap',
        'slamtruck towtruck towtruck2 towtruck3 towtruck4 tractor tractor2 tractor3 utillitruck utillitruck2',
        'utillitruck3',
    }, ' '),
    [12] = table.concat({
        'bison bison2 bison3 bobcatxl boxville boxville2 boxville3 boxville4 boxville5 boxville6 burrito',
        'burrito2 burrito3 burrito4 burrito5 camper gburrito gburrito2 journey journey2 minivan minivan2',
        'paradise pony pony2 rumpo rumpo2 rumpo3 speedo speedo2 speedo4 speedo5 surfer surfer2 surfer3 taco',
        'youga youga2 youga3 youga4 youga5',
    }, ' '),
    [17] = table.concat({
        'airbus brickade brickade2 bus coach pbus2 rallytruck rentalbus taxi tourbus trash trash2 vivanite2',
        'wastelander',
    }, ' '),
    [18] = table.concat({
        'ambulance fbi fbi2 firetruk lguard pbus polbuffalo polbuffalo6 polcaracara polcoquette4',
        'poldominator10 poldorado polfaction2 polgauntlet polgreenwood police police2 police3 police4 police5',
        'policeold1 policeold2 policet policet3 polimpaler5 polimpaler6 polterminus pranger riot riot2',
        'sheriff sheriff2',
    }, ' '),
    [19] = table.concat({
        'apc barracks barracks2 barracks3 barrage chernobog crusader halftrack khanjali minitank rhino scarab',
        'scarab2 scarab3 vetir',
    }, ' '),
    [20] = table.concat({
        'benson benson2 biff cerberus cerberus2 cerberus3 hauler hauler2 mule mule2 mule3 mule4 mule5 packer',
        'phantom phantom2 phantom3 phantom4 pounder pounder2 stockade stockade3 stockade4 terbyte',
    }, ' '),
    [22] = table.concat({
        'formula formula2 openwheel1 openwheel2',
    }, ' '),
}

local byHash = {} ---@type table<integer, integer>
for class, names in pairs(NAMES) do
    for name in names:gmatch('%S+') do
        byHash[joaat(name) & 0xFFFFFFFF] = class
    end
end

---@param model any hash of the model
---@return integer? class
function ModelClasses.of(model)
    local hash = math.tointeger(model)
    return hash and byHash[hash & 0xFFFFFFFF] or nil
end
