-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Tiny JSON for the offline tests (locales, payloads). Never loaded by the game.
---------------------------------------------------------------- tiny JSON (enough for locales and payloads)
local json = {}
local function encodeValue(v, out)
    local t = type(v)
    if t == 'nil' then
        out[#out + 1] = 'null'
    elseif t == 'boolean' or t == 'number' then
        out[#out + 1] = tostring(v)
    elseif t == 'string' then
        out[#out + 1] = '"'
            .. v:gsub('[%c"\\]', function(c)
                return ({ ['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n' })[c] or ('\\u%04x'):format(c:byte())
            end)
            .. '"'
    elseif t == 'table' then
        if next(v) == nil or v[1] ~= nil then
            out[#out + 1] = '['
            for i = 1, #v do
                if i > 1 then
                    out[#out + 1] = ','
                end
                encodeValue(v[i], out)
            end
            out[#out + 1] = ']'
        else
            local keys = {}
            for k in pairs(v) do
                keys[#keys + 1] = tostring(k)
            end
            table.sort(keys)
            out[#out + 1] = '{'
            for i, k in ipairs(keys) do
                if i > 1 then
                    out[#out + 1] = ','
                end
                encodeValue(k, out)
                out[#out + 1] = ':'
                encodeValue(v[k] == nil and v[tonumber(k)] or v[k], out)
            end
            out[#out + 1] = '}'
        end
    end
end
function json.encode(v)
    local out = {}
    encodeValue(v, out)
    return table.concat(out)
end

function json.decode(s)
    local pos = 1
    local function ws()
        pos = s:find('[^%s]', pos) or #s + 1
    end
    local value
    local function str()
        local out = {}
        pos = pos + 1
        while true do
            local c = s:sub(pos, pos)
            if c == '"' then
                pos = pos + 1
                return table.concat(out)
            elseif c == '\\' then
                local n = s:sub(pos + 1, pos + 1)
                if n == 'u' then
                    out[#out + 1] = utf8.char(tonumber(s:sub(pos + 2, pos + 5), 16))
                    pos = pos + 6
                else
                    out[#out + 1] = ({ n = '\n', t = '\t', r = '\r', b = '\b', f = '\f' })[n] or n
                    pos = pos + 2
                end
            else
                out[#out + 1] = c
                pos = pos + 1
            end
        end
    end
    function value()
        ws()
        local c = s:sub(pos, pos)
        if c == '{' then
            local obj = {}
            pos = pos + 1
            ws()
            if s:sub(pos, pos) == '}' then
                pos = pos + 1
                return obj
            end
            while true do
                ws()
                local k = str()
                ws()
                pos = pos + 1 -- :
                obj[k] = value()
                ws()
                local d = s:sub(pos, pos)
                pos = pos + 1
                if d == '}' then
                    return obj
                end
            end
        elseif c == '[' then
            local arr = {}
            pos = pos + 1
            ws()
            if s:sub(pos, pos) == ']' then
                pos = pos + 1
                return arr
            end
            while true do
                arr[#arr + 1] = value()
                ws()
                local d = s:sub(pos, pos)
                pos = pos + 1
                if d == ']' then
                    return arr
                end
            end
        elseif c == '"' then
            return str()
        elseif s:sub(pos, pos + 3) == 'true' then
            pos = pos + 4
            return true
        elseif s:sub(pos, pos + 4) == 'false' then
            pos = pos + 5
            return false
        elseif s:sub(pos, pos + 3) == 'null' then
            pos = pos + 4
            return nil
        end
        local num = s:match('^-?%d+%.?%d*[eE]?[-+]?%d*', pos)
        pos = pos + #num
        return math.tointeger(tonumber(num)) or tonumber(num)
    end
    return value()
end
_G.json = json
