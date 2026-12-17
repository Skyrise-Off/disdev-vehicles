-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Animations of the game (names checked in docs/gta-data/animDictsCompact.json). A dictionary that does
-- not load in K.ANIM_TIMEOUT gives false: the caller takes the fallback or skips the gesture (never an error).
-- Dictionaries are freed after use (entry, exit, key gesture). No pose inside: the passenger is invisible.
local Anims = DisDev.module('TrunkAnims')
local K = DisDev.module('K')

local loaded = {} ---@type table<string, boolean>

---@param dict string
---@return boolean
function Anims.load(dict)
    if loaded[dict] and HasAnimDictLoaded(dict) then
        return true
    end
    local ok = pcall(lib.requestAnimDict, dict, K.ANIM_TIMEOUT)
    loaded[dict] = ok and HasAnimDictLoaded(dict) or nil
    if not loaded[dict] then
        DisDev.debug('dictionary %s not loaded: fallback', dict)
    end
    return loaded[dict] == true
end

---Plays an animation once (flag 0, or 48 = upper body) and waits at most maxMs (or its length when shorter).
---@param ped integer
---@param anim { dict: string, clip: string }
---@param maxMs integer
---@param flag? integer
---@return boolean played
function Anims.once(ped, anim, maxMs, flag)
    if not Anims.load(anim.dict) then
        return false
    end
    TaskPlayAnim(ped, anim.dict, anim.clip, 8.0, -8.0, -1, flag or 0, 0.0, false, false, false)
    local length = math.floor((GetAnimDuration(anim.dict, anim.clip) or 0.0) * 1000)
    local waitMs = length > 0 and math.min(length, maxMs) or maxMs
    Wait(waitMs)
    Anims.unload(anim.dict)
    return true
end

---Frees a dictionary.
---@param dict string
function Anims.unload(dict)
    if loaded[dict] then
        RemoveAnimDict(dict)
        loaded[dict] = nil
    end
end

---Frees the dictionaries (resource stop).
function Anims.release()
    for dict in pairs(loaded) do
        RemoveAnimDict(dict)
    end
    loaded = {}
end
