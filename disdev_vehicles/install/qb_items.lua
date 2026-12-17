-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

---@diagnostic disable -- item entries only (not a standalone Lua file): pasted into qb-core/shared/items.lua
-- Objet qb-inventory des clés (entrée seule) : à coller dans qb-core/shared/items.lua (QBCore.Shared.Items).
-- Image : install/images/vehicle_key.png -> qb-inventory/html/images/ (qb-inventory n'affiche pas d'image par
-- métadonnée : toutes les clés ont la même image ; la plaque est dans le libellé). Clés DisDev avec qb-inventory :
-- phase de portage (en attendant, les clés se coupent seules sans ox_inventory).
-- EN: qb-inventory item of the keys (entry only): paste it in qb-core/shared/items.lua.

['vehicle_key'] = {
    name = 'vehicle_key',
    label = 'Clé de véhicule',
    weight = 10,
    type = 'item',
    image = 'vehicle_key.png',
    unique = true,
    useable = true,
    shouldClose = true,
    description = 'Ouvre, ferme et démarre le véhicule de sa plaque.',
},

-- Cloneur de clé (vol d'un véhicule récent sans alarme) ; le crochet est l'objet « lockpick » de qb-core.
-- Image : install/images/key_cloner.png -> qb-inventory/html/images/
['key_cloner'] = {
    name = 'key_cloner',
    label = 'Cloneur de clé',
    weight = 250,
    type = 'item',
    image = 'key_cloner.png',
    unique = false,
    useable = false,
    shouldClose = true,
    description = 'Copie le signal de la clé d’un véhicule récent. Le traceur, lui, reste actif.',
},
