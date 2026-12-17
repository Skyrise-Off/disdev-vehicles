-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

---@diagnostic disable -- item entries only (not a standalone Lua file): pasted into the inventory items table
-- Objet ox_inventory des clés (entrée seule, sans "return {" ni "}"). Avec disdev_core (ESX + ox_inventory), il
-- s'installe TOUT SEUL (server/items.lua) : ce fichier ne sert qu'à une installation à la main, sans disdev_core, à
-- coller dans ox_inventory/data/items.lua. Mêmes valeurs que server/items.lua.
-- Images : rien à copier. Chaque clé porte metadata.imageurl = nui://disdev_vehicles/install/images/<image>.png (image
-- par marque et type, repli par famille puis vehicle_key), lue en premier par ox_inventory.
-- Un seul objet : la plaque, le modèle et le libellé (« Clé Pegassi Zentorno · 12ABC345 ») viennent de ses métadonnées,
-- écrites par le serveur. Clic sur la clé = verrouiller / déverrouiller le véhicule de sa plaque (ESX.RegisterUsableItem).
-- EN: ox_inventory item of the keys (entry only). With disdev_core it installs itself; without it, paste it in
-- ox_inventory/data/items.lua. Pictures come from this resource (metadata.imageurl): nothing to copy.

['vehicle_key'] = {
    label = 'Clé de véhicule',
    weight = 10,
    stack = false,
    close = true,
    description = 'Ouvre, ferme et démarre le véhicule de sa plaque.',
},

-- Cloneur de clé (vol d'un véhicule récent sans alarme, config/theft.lua). Image : install/images/key_cloner.png,
-- posée par disdev_core ; à la main : copiez-la dans ox_inventory/web/images/. Le crochet est l'objet « lockpick »
-- d'ox_inventory d'origine (rien à ajouter).
['key_cloner'] = {
    label = 'Cloneur de clé',
    weight = 250,
    stack = true,
    close = true,
    description = 'Copie le signal de la clé d’un véhicule récent. Le traceur, lui, reste actif.',
},
