-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Pure rules of the vehicle keys (both sides, no native): plate and model normalised the same way everywhere, the
-- image of a key (make and kind), the factory tables. Loaded before shared/settings.lua (its defaults use them).
local KeyRules = DisDev.module('KeyRules')

-- The key of a vehicle is the key of its MAKE and KIND, like real life: vehicle_key_<make> for a car,
-- vehicle_key_<make>_moto, vehicle_key_<make>_boat, vehicle_key_<make>_air (one picture per pair of the game list,
-- docs/KEY-IMAGES.md). A vehicle without a make (no-brand service vehicles, trailers, addons) falls back to the
-- family of its class (one picture each; standard = the generic vehicle_key).
KeyRules.FAMILIES = { 'luxury', 'supercar', 'muscle', 'utility', 'classic', 'moto', 'service', 'standard' }
KeyRules.FAMILY_SET = {}
KeyRules.IMAGE = {}
for _, family in ipairs(KeyRules.FAMILIES) do
    KeyRules.FAMILY_SET[family] = true
    KeyRules.IMAGE[family] = family == 'standard' and 'vehicle_key' or ('vehicle_key_' .. family)
end

-- kind of key by class of the game (any other class = car, no suffix)
KeyRules.KIND_BY_CLASS = { [8] = 'moto', [14] = 'boat', [15] = 'air', [16] = 'air' }

-- factory table: class of the game -> family, for a vehicle WITHOUT a make only
KeyRules.CLASS_FAMILIES = {
    [4] = 'muscle',
    [5] = 'classic',
    [7] = 'supercar',
    [8] = 'moto',
    [10] = 'utility',
    [11] = 'utility',
    [13] = 'moto',
    [17] = 'service',
    [18] = 'service',
    [19] = 'service',
    [20] = 'utility',
}

-- accented letters a make may be typed with (UTF-8, both cases: string.lower leaves them as they are)
local ACCENTS = {
    ['à'] = 'a',
    ['á'] = 'a',
    ['â'] = 'a',
    ['ä'] = 'a',
    ['À'] = 'a',
    ['Á'] = 'a',
    ['Â'] = 'a',
    ['Ä'] = 'a',
    ['è'] = 'e',
    ['é'] = 'e',
    ['ê'] = 'e',
    ['ë'] = 'e',
    ['È'] = 'e',
    ['É'] = 'e',
    ['Ê'] = 'e',
    ['Ë'] = 'e',
    ['ì'] = 'i',
    ['í'] = 'i',
    ['î'] = 'i',
    ['ï'] = 'i',
    ['Ì'] = 'i',
    ['Í'] = 'i',
    ['Î'] = 'i',
    ['Ï'] = 'i',
    ['ò'] = 'o',
    ['ó'] = 'o',
    ['ô'] = 'o',
    ['ö'] = 'o',
    ['ø'] = 'o',
    ['Ò'] = 'o',
    ['Ó'] = 'o',
    ['Ô'] = 'o',
    ['Ö'] = 'o',
    ['Ø'] = 'o',
    ['ù'] = 'u',
    ['ú'] = 'u',
    ['û'] = 'u',
    ['ü'] = 'u',
    ['Ù'] = 'u',
    ['Ú'] = 'u',
    ['Û'] = 'u',
    ['Ü'] = 'u',
    ['ç'] = 'c',
    ['Ç'] = 'c',
    ['ñ'] = 'n',
    ['Ñ'] = 'n',
    ['ß'] = 'ss',
}

---A plate as the keys compare it: trimmed, upper case, letters, digits, spaces and - only, 1-16 characters.
---@param plate any
---@return string?
function KeyRules.plate(plate)
    if type(plate) ~= 'string' then
        return nil
    end
    local trimmed = plate:match('^%s*(.-)%s*$'):upper()
    if trimmed == '' or #trimmed > 16 or not trimmed:match('^[%w %-]+$') then
        return nil
    end
    return trimmed
end

---A model hash normalised (GetEntityModel and joaat may differ in sign), nil when not an integer.
---@param model any
---@return integer?
function KeyRules.model(model)
    local hash = math.tointeger(tonumber(model))
    if not hash then
        return nil
    end
    return hash & 0xFFFFFFFF
end

---Slug of a make: accents removed, lower case, letters and digits only (« Vom Feuer » = vomfeuer, « Übermacht » =
---ubermacht, « RUNE » = rune), nil when empty or longer than 32.
---@param make any
---@return string?
function KeyRules.makeKey(make)
    if type(make) ~= 'string' then
        return nil
    end
    local plain = make:gsub('\xC3[\x80-\xBF]', ACCENTS)
    local key = plain:lower():gsub('[^%a%d]', '')
    if key == '' or #key > 32 then
        return nil
    end
    return key
end

---Is this the key of this vehicle? Plate AND model (a plate is never a key alone) and, for a vehicle nobody owns, the
---opaque id of THIS entity written by the server at the remise (a clone with the same plate and model has another id).
---@param metadata any metadata of the item
---@param plate string normalised plate of the vehicle
---@param model integer normalised model of the vehicle
---@param vid string? id of the entity (vehicle nobody owns), nil for an owned vehicle
---@return boolean
function KeyRules.fits(metadata, plate, model, vid)
    if type(metadata) ~= 'table' then
        return false
    end
    if KeyRules.plate(metadata.plate) ~= plate or KeyRules.model(metadata.model) ~= model then
        return false
    end
    return vid == nil or metadata.vid == vid
end

---Kind of key of a class of the game: 'moto', 'boat', 'air', or nil for a car.
---@param class integer?
---@return string?
function KeyRules.kind(class)
    return class and KeyRules.KIND_BY_CLASS[class] or nil
end

---Image of a key (file name without .png): own image of the make set by the server, else the key of the make and
---kind (vehicle_key_<make>, _moto, _boat or _air); without a make, the family of the class, else standard.
---@param keys table settings Keys (bounded)
---@param make string? make of the game (display name), nil or '' without a make (addon, no-brand vehicle)
---@param class integer? class of the game, nil for an addon model
---@return string
function KeyRules.image(keys, make, class)
    local slug = KeyRules.makeKey(make)
    if slug then
        local kind = KeyRules.kind(class)
        return keys.makeImages[slug] or ('vehicle_key_' .. slug .. (kind and ('_' .. kind) or ''))
    end
    return KeyRules.IMAGE[class and keys.classFamilies[class] or 'standard']
end
