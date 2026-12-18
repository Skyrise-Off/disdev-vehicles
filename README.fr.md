<div align="center">

<img src=".github/assets/cover.webp" alt="DisDev Vehicles : clés, verrous, coffres, essence et aides à la conduite pour FiveM" width="100%">

# DisDev Vehicles

**Clés, verrous, portières, places, coffres, vol et essence pour FiveM : tout ce qu'un joueur fait autour d'un véhicule, dans une seule ressource gratuite.**

[![Release](https://img.shields.io/github/v/release/Skyrise-Off/disdev-vehicles?style=for-the-badge&color=7C3AED&label=release)](https://github.com/Skyrise-Off/disdev-vehicles/releases/latest)
[![License](https://img.shields.io/badge/license-MIT-7C3AED?style=for-the-badge)](LICENSE)
[![Discord](https://img.shields.io/badge/Discord-rejoignez--nous-5865F2?style=for-the-badge&logo=discord&logoColor=white)](https://discord.gg/DrSNm7w7tP)
[![Patreon](https://img.shields.io/badge/Patreon-soutenir-F96854?style=for-the-badge&logo=patreon&logoColor=white)](https://www.patreon.com/disdevoff)

[Installation](#installation) · [Ce que ça fait](#ce-que-ça-fait) · [Réglages](#réglages) · [L'utiliser dans vos scripts](#lutiliser-dans-vos-scripts) · [Bon à savoir](#bon-à-savoir) · [English](README.md)

</div>

> **Non affilié à Rockstar Games, Take-Two Interactive, Cfx.re ni Overextended, et non approuvé par eux.** Cette ressource ne contient aucun fichier du jeu.

## État

Version 1.1.0. Testée en jeu sur **ESX Legacy** avec ox_inventory et [DisDev ox_target](https://github.com/Skyrise-Off/disdev-ox-target). La passerelle **QBCore** et **Qbox**, l'ox_target d'origine et qb-inventory sont couverts par les tests hors ligne (`node tools/test.mjs`) et par les revues de sécurité du studio, **pas encore par une session en jeu** : dites-nous ce que vous constatez. Les chiffres du moniteur de ressources ne sont pas encore mesurés (le code est conçu pour ne rien faire au repos : aucune boucle à pied).

> **Langues.** Les textes des joueurs sont livrés en 14 langues (`locales/`) : fr, en, de, es, pt-br, nl, pl, tr, it, cs, sv, da, ro, hu. La langue suit ox_lib : réglez-la avec `setr ox:locale "fr"` dans votre `server.cfg` (`en` par défaut). Les traductions autres que le français et l'anglais sont assistées par machine et pas encore relues par des natifs : les corrections sont les bienvenues. Les textes ajoutés en 1.1.0 (recharge électrique, kilométrage, ceinture, régulateur, clignotants) existent en français et en anglais ; les autres langues les affichent en anglais en attendant leur traduction.
>
> **Prise en main des aides à la conduite.** Les réglages du régulateur, de l'éjection sans ceinture et du pistolet en main ont été réglés sur un seul serveur de test et seront affinés dans les prochaines versions : chaque valeur est dans `config/` ou dans `/disdev`.

## Ce que ça fait

Des libellés courts sur la partie du véhicule visée, avec ox_target : « Ouvrir » ou « Fermer » sur une portière, le capot ou le coffre, « Monter », « Stockage ».

- **Clés de véhicule** : un véhicule qui sort d'un garage ou d'un script donne sa clé, un objet de l'inventaire (une clé par marque et par type, comme dans la vraie vie : « Clé Pegassi Zentorno, 12ABC345 »). Qui la porte verrouille le véhicule (touche **U**, modifiable dans les paramètres de FiveM, « Verrouiller » aux portières avant, ou clic sur la clé) et son coffre. Verrouillage centralisé : portières et coffre ensemble. Double payant pour le propriétaire au garage. « Clé pour démarrer » en option (désactivé par défaut).
- **Vol** : sans la clé, F tire seulement la poignée. Aux portières avant : briser la vitre (alarme, police prévenue), crocheter la serrure (vieux véhicules, objet crochet) ou cloner la clé (véhicules récents, objet cloneur, sans alarme). Au coffre verrouillé, les mêmes choix n'ouvrent que le coffre. Les véhicules récents ont un traceur : la police les voit tant que le voleur roule trop lentement. Vol des voitures PNJ et des véhicules des joueurs réglables séparément.
- **Portières, capot, coffre** : chacun s'ouvre et se ferme depuis sa place, les portes arrière des fourgons ensemble. Ils remplacent les options génériques d'ox_target.
- **Choix de la place** : un « Monter » par place libre, là où l'on monte pour cette place. Plus de glissement vers la place du conducteur.
- **Coffre** : ouvrir, fermer, stockage (coffre d'ox_inventory, seulement couvercle ouvert), verrou avec la clé, et se cacher dedans (écran noir, invite « [F] SORTIR » au centre ; éjecté si la voiture est détruite, coule ou disparaît). Une table d'une centaine de modèles dit où sont vraiment le coffre et le moteur (coffre avant, moteur arrière, sans coffre, trop petit).
- **Essence** : consommation réglée sur la durée d'un plein, les gros véhicules consomment plus, un réservoir abîmé fuit, 32 stations de la carte avec blips, jerrican. À la pompe, la carte est insérée, le pistolet se branche sur le véhicule, les litres montent pendant que l'on attend où l'on veut, et l'on paie ce qui a vraiment été versé ; partir branché arrache le tuyau (dégâts, pompe hors service quelques minutes).
- **Véhicules électriques** : ils se rechargent seulement à une borne (le jeu n'en a pas : le script en pose 14, d'autres dans `/disdev`, avec un modèle low poly libre crédité dans [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)), câble et prix au kWh ; les véhicules à essence seulement à une pompe.
- **Kilométrage** : les véhicules possédés ont un compteur, compté par le serveur (personne ne peut le baisser), montré quelques secondes quand on prend le volant (km ou miles selon le réglage du jeu de chaque joueur) et lisible par les garages par des exports. Les kilométrages qu'esx_hud avait enregistrés sont repris une fois au premier démarrage.
- **Ceinture** : touche **B** en voiture, à toutes les places, vérifiée par le serveur et détachée en sortant. Sans ceinture, un choc violent fait passer par le pare-brise ; ceinture attachée, impossible de sortir avant de la détacher (réglable). Les autres scripts et HUD lisent `IsSeatbeltOn`.
- **Régulateur de vitesse** : **Verr. Maj** tient la vitesse actuelle tout seul, sans pédale ; on accélère pour doubler et la voiture revient à la vitesse choisie. Coupé au frein, au frein à main, au choc, en quittant la route ou avec la même touche.
- **Clignotants** : **flèches gauche / droite** pour les clignotants, **flèche du haut** pour les feux de détresse, vus par tout le monde ; un clignotant s'éteint tout seul une fois le virage pris.
- **Changement de plaque** : un garage ou un magasin de plaques appelle `ChangePlate` et les clés, le contenu du coffre, les verrous et le kilométrage suivent la nouvelle plaque.
- **Serveur autoritaire** : distance, instance, vitesse, verrou, argent et chaque prix sont vérifiés et calculés par le serveur. Le client n'est jamais cru.
- **S'entend avec vos scripts** : exports de LegacyFuel et `state.fuel` comme ox_fuel ; si un autre script d'essence tourne, notre partie essence se coupe et lui relaie les valeurs ; si un autre script de clés tourne (qb-vehiclekeys, qbx_vehiclekeys, wasabi_carlock...), nos clés se coupent.


## Installation

Deux minutes.

1. Téléchargez **`disdev_vehicles-1.1.0.zip`** dans la [dernière release](https://github.com/Skyrise-Off/disdev-vehicles/releases/latest) (pas « Source code ») et placez le dossier `disdev_vehicles` dans vos `resources/`.
2. Ajoutez `ensure disdev_vehicles` à `server.cfg`, à n'importe quelle place : le serveur démarre ox_lib et ox_target avant lui, et votre framework, votre inventaire et vos autres scripts sont suivis pendant que le serveur tourne.

C'est tout. La clé de véhicule et le cloneur de clé s'installent tout seuls (avec ou sans `disdev_core`) ; sur ESX + ox_inventory, la console vous demande une seule fois de redémarrer le serveur deux fois au tout premier démarrage (ox_inventory ne lit les nouveaux objets qu'à son démarrage). Les images sont lues dans cette ressource : rien à copier.

> **Facultatif**
> - **Un autre script d'essence** (LegacyFuel, ox_fuel, cdn-fuel…) : gardez-le si vous le préférez. Tant qu'il tourne, notre partie essence se coupe toute seule, le dit dans la console et dans `/disdev`, et nos exports LegacyFuel lui passent la main.
> - **Qbox, ou QBCore avec ox_inventory** : ox_inventory n'y lit ses objets que dans `data/items.lua` ; la console vous dit d'y coller [`install/ox_items.lua`](disdev_vehicles/install/ox_items.lua).
> - **Conseil de sécurité** : `setr sv_stateBagStrictMode true` dans `server.cfg`. Sans lui, FiveM laisse le client qui simule un véhicule écrire ses state bags, dont le niveau d'essence (`state.fuel`, partagé avec d'autres scripts). Les verrous de coffre restent sûrs dans tous les cas. La console le rappelle au démarrage.

Il faut `ox_lib`, `ox_target` et OneSync. Facultatif : `oxmysql` (propriétaire du véhicule sans disdev_core), `ox_inventory` (clés et stockage du coffre), `disdev_core`.

| | Statut |
|---|---|
| ESX Legacy | Testé en jeu |
| QBCore / Qbox | Passerelle incluse (détection `qbx_core` > `qb-core` > `es_extended`), tests hors ligne seulement |
| Sans framework | Fonctionne (pas d'essence payante, pas de double de clé) |
| ox_target | L'original et [DisDev ox_target](https://github.com/Skyrise-Off/disdev-ox-target) (API officielle seulement) ; avec le nôtre, chaque portière a sa propre invite et chaque joueur choisit la touche de chaque action |
| ox_inventory | Clés et stockage du coffre |
| qb-inventory | Essence, portières, places et se cacher dans le coffre ; clés et verrou du stockage non pris en charge (les clés se coupent) |

## Réglages

Tout marche dès le premier `ensure`. Trois niveaux, le dernier gagne :

1. les fichiers commentés [`config.lua`](disdev_vehicles/config.lua) et [`config/*.lua`](disdev_vehicles/config) (clés, vol, portières, coffre, essence, stations, kilométrage, ceinture, régulateur, clignotants) ;
2. des convars dans `server.cfg` : `setr disdev_vehicles:<Section>.<nom> <valeur>`, par exemple `setr disdev_vehicles:Fuel.tankMinutes 90` ;
3. si la ressource facultative `disdev_core` (le DisDev Admin Center, vendu séparément) tourne : la page `/disdev` > Véhicules, appliquée en direct.

Une valeur absente ou fausse reprend sa valeur d'usine.

## L'utiliser dans vos scripts

Exports, états, événements et crochets sont listés (en anglais) dans [disdev_vehicles/docs/API-COMPAT.md](disdev_vehicles/docs/API-COMPAT.md) : essence (`GetFuel`, `SetFuel`, mêmes noms que LegacyFuel et alias des scripts d'essence courants), clés (`GiveKey`, `HasKey`, `GiveDuplicateKey`, `SetVehicleLocked`...), moteur (`CanStartEngine`, `ToggleEngine` : notre règle du moteur, pour un HUD), ceinture (`IsSeatbeltOn`), régulateur et clignotants (`GetCruiseSpeed`, `GetIndicators`), kilométrage (`GetMileage`, `SetMileage`, `ProveVehicle`), changement de plaque (`ChangePlate`), coffre (`IsInTrunk`, `IsTrunkLocked`, `SetTrunkForeign`) et crochets de `server/editable.lua` et `client/editable.lua` (`HasVehicleAccess`, `CanIssueKey`, `CanRefuel`, `CanStealVehicle`...). Les images des clés : [KEY-IMAGES.md](disdev_vehicles/docs/KEY-IMAGES.md).

```lua
-- serveur : donner la clé d'un véhicule que votre script vient de créer
exports.disdev_vehicles:GiveKey(source, vehicle)

-- serveur : un HUD démarre le moteur du véhicule que le joueur conduit (notre règle du moteur vérifiée)
local ok, code = exports.disdev_vehicles:ToggleEngine(source, NetworkGetNetworkIdFromEntity(vehicle), true)

-- client : le niveau d'essence, de 0 à 100, comme LegacyFuel
local level = exports.disdev_vehicles:GetFuel(vehicle)
```

## Bon à savoir

- **Clés et garage.** Une clé est donnée quand un véhicule sort : par notre export `GiveKey`, l'événement ESX de `ESX.CreateExtendedVehicle` (esx_garage), les noms des scripts de clés courants tant qu'ils ne sont pas installés, et le premier joueur qui conduit un véhicule qui vient de sortir d'un script. Jamais une deuxième clé pour la même plaque ; une clé donnée n'est jamais reprise. esx_garage : mettez `Config.Settings.vehicleKeys = true` dans `esx_garage/config.lua` pour afficher son bouton « Donner les clés » (un double payant, 50 $ par défaut). JG Advanced Garages : `Config.VehicleKeys = "qb-vehiclekeys"`. cd_garage n'est pas détecté : si vous utilisez ses clés, mettez `Keys.enabled = false`.
- **Clé pour démarrer** (réglage `Keys.engine`, désactivé par défaut). Le moteur est gardé éteint par le jeu du conducteur quand il n'a pas la clé : un confort de roleplay, pas une barrière de sécurité (un client modifié peut démarrer sans la clé). Le verrou des portières et du coffre est décidé par le serveur.
- **Clés des véhicules sans propriétaire** (métier, location, mission) : elles n'ouvrent que le véhicule pour lequel elles ont été faites. Les clés des véhicules possédés suivent la plaque et le modèle.
- **L'option de coffre d'ox_inventory.** ox_inventory ajoute sa propre option « Ouvrir le coffre » quand `inventory:target` est activé. Nous n'affichons « Stockage » que couvercle ouvert, et le serveur refuse le stockage du coffre couvercle fermé ou verrouillé, quelle que soit l'option. Avec DisDev ox_target, l'option d'ox_inventory est cachée ; avec l'ox_target d'origine, elle reste visible mais n'ouvre jamais un coffre fermé ou verrouillé.
- **Options de portières d'ox_target.** La ressource passe le convar répliqué `ox_target:defaults` à `0` et le remet à l'arrêt. Les joueurs déjà connectés au démarrage voient les deux jusqu'à leur reconnexion.
- **Véhicules addon.** La contenance fixe le prix d'un plein. Les véhicules du jeu sont connus du serveur. Pour un addon, indiquez sa contenance dans `Fuel.tanks` ; sinon 65 L sont utilisés jusqu'à ce que deux personnages différents relèvent la même contenance.
- **Argent.** Un paiement ou un remboursement au résultat inconnu (erreur du framework) n'est jamais refait : le joueur lit qu'il est en vérification et la console demande de vérifier le solde d'abord.

## Dépôt

| Dossier | Contenu |
|---|---|
| `disdev_vehicles/` | la ressource, copiée telle quelle dans `resources/` (réglages dans `config.lua` et `config/`, données d'usine dans `shared/` et `server/data/`) |
| `disdev_vehicles/tests/` | tests Lua hors ligne, lancés par `node tools/test.mjs` (Lua 5.4) |
| `tools/` | `test.mjs` (tests hors ligne), `release.mjs` (construit le zip de la release) |
| `docs/` | check-list de release |

## Contribuer et aide

- Bug, idée : ouvrez une [issue](https://github.com/Skyrise-Off/disdev-vehicles/issues/new/choose). Voir [CONTRIBUTING.md](CONTRIBUTING.md).
- Aide pour votre serveur : [Discord DisDev](https://discord.gg/DrSNm7w7tP) (ouvrez un ticket).
- Sécurité : [SECURITY.md](SECURITY.md).

Si DisDev Vehicles vous sert, une étoile aide les autres à le trouver. Vous pouvez aussi soutenir notre travail gratuit sur [Patreon](https://www.patreon.com/disdevoff) : c'est facultatif, et la ressource reste gratuite pour tous.

## Licence

[MIT](LICENSE), par DisDev. Utilisable dans des scripts gratuits et payants ; gardez la mention de licence. Crédits et polices : [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
