-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- Seat layout of a model (pure, tested offline), from the seat and door bones only (no model list):
--   seat index -> bone: -1 seat_dside_f, 0 seat_pside_f, 1 seat_dside_r, 2 seat_pside_r, then the extra rows alternate
--   driver side / passenger side (3 seat_dside_r1, 4 seat_pside_r1, 5 seat_dside_r2…), as eSeatPosition of the game.
--   A rear door on a side gives the rear seats of that side; a rear door at the back of the vehicle (its hinge behind
--   every seat: vans, riot vans, buses) gives every rear seat, its own side first. Seats without bone (benches of a
--   stockade) go with the doors at the back. Turret seats are never offered.
local Seats = DisDev.module('Seats')

local REAR_DOORS = { door_dside_r = 'dside', door_pside_r = 'pside' }

---Bone name of a seat index.
---@param index integer
---@return string
function Seats.boneName(index)
    if index == -1 then
        return 'seat_dside_f'
    end
    if index == 0 then
        return 'seat_pside_f'
    end
    if index == 1 then
        return 'seat_dside_r'
    end
    if index == 2 then
        return 'seat_pside_r'
    end
    local side = (index - 3) % 2 == 0 and 'dside' or 'pside'
    return ('seat_%s_r%d'):format(side, (index - 3) // 2 + 1)
end

---Side and row (1 = first rear row) of a rear seat index.
---@param index integer >= 1
---@return 'dside'|'pside' side
---@return integer row
function Seats.sideRow(index)
    if index <= 2 then
        return index == 1 and 'dside' or 'pside', 1
    end
    return (index - 3) % 2 == 0 and 'dside' or 'pside', (index - 3) // 2 + 2
end

---Layout of a model: which rear seats each rear door gives, and whether that door is at the back.
---@param count integer seats of the model, driver included (GetVehicleModelNumberOfSeats)
---@param seatY fun(index: integer): number? local y of the seat bone, nil = no bone
---@param doorY fun(bone: string): number? local y of the hinge of a rear door, nil = no such door
---@param isTurret fun(index: integer): boolean
---@return table layout { doors = { [bone] = { atBack, seats = { index, side?, row? }[] } }, back, hasBone }
function Seats.layout(count, seatY, doorY, isTurret)
    local layout = { doors = {}, back = false, hasBone = {} }
    local rear, minY = {}, math.huge
    for index = 1, count - 2 do
        if not isTurret(index) then
            local y = seatY(index)
            local seat = { index = index }
            layout.hasBone[index] = y ~= nil
            if y then
                seat.side, seat.row = Seats.sideRow(index)
                if y < minY then
                    minY = y
                end
            end
            rear[#rear + 1] = seat
        end
    end

    for door, side in pairs(REAR_DOORS) do
        local y = doorY(door)
        if y then
            -- a side door is hinged ahead of the seats behind it; the doors at the back are behind every seat
            local atBack = y < minY
            local list = {}
            for i = 1, #rear do
                local seat = rear[i]
                if atBack or seat.side == side then
                    list[#list + 1] = seat
                end
            end
            if atBack then
                layout.back = true
                table.sort(list, function(a, b)
                    local ka = (a.side == side and 0) or (a.side and 1) or 2
                    local kb = (b.side == side and 0) or (b.side and 1) or 2
                    if ka ~= kb then
                        return ka < kb
                    end
                    return a.index < b.index
                end)
            end
            layout.doors[door] = { atBack = atBack, seats = list }
        end
    end
    return layout
end

---How a rear seat is reached in this layout: 'side' (the door of its side, the only seat there), 'list' (that door
---gives several seats), 'back' (doors at the back) or nil (not reachable from a door).
---@param layout table
---@param index integer
---@return string?
function Seats.reach(layout, index)
    if layout.back then
        for _, door in pairs(layout.doors) do
            if door.atBack then
                for _, seat in ipairs(door.seats) do
                    if seat.index == index then
                        return 'back'
                    end
                end
            end
        end
        return nil
    end
    local side = Seats.sideRow(index)
    local door = layout.doors['door_' .. side .. '_r']
    if not door then
        return nil
    end
    for _, seat in ipairs(door.seats) do
        if seat.index == index then
            return #door.seats == 1 and 'side' or 'list'
        end
    end
    return nil
end

---How each rear seat is reached, computed once per model so that canInteract reads a table before any native:
---  variant[index] = 'side' | 'list' | 'back' | 'bench' (bench = a seat without bone, reached from the back), nil when
---  no door reaches it (turret, coupe without rear door): that seat gets no option;
---  benches = the bench seats in index order (they share the back of the vehicle);
---  fromBack = at least one rear seat is reached from the back (vans, riot vans, stockade): the F line of the trunk
---  lists the seats there instead of « Monter dans le coffre ».
---@param layout table result of Seats.layout
---@return table layout the same table, completed
function Seats.summarise(layout)
    layout.variant, layout.benches = {}, {}
    for index in pairs(layout.hasBone) do
        local reach = Seats.reach(layout, index)
        if reach == 'back' and not layout.hasBone[index] then
            reach = 'bench'
            layout.benches[#layout.benches + 1] = index
        end
        layout.variant[index] = reach
        if reach == 'back' or reach == 'bench' then
            layout.fromBack = true
        end
    end
    layout.fromBack = layout.fromBack == true
    table.sort(layout.benches)
    return layout
end

---Where the player aims to get in a rear seat, in local coordinates of the vehicle (x right, y front, z up):
---  a seat with a bone: on the side of the body (driver side = left = min x) at the height and row of that seat;
---  a bench seat: along the back of the vehicle, the benches spread over its width in index order.
---@param layout table summarised layout
---@param index integer rear seat index (>= 1)
---@param seat { x: number, y: number, z: number }? local position of the seat bone (nil for a bench)
---@param min { x: number, y: number, z: number } model dimensions (GetModelDimensions)
---@param max { x: number, y: number, z: number }
---@return number? x nil when the seat has no entry point
---@return number? y
---@return number? z
function Seats.entryPoint(layout, index, seat, min, max)
    local variant = layout.variant[index]
    if not variant then
        return nil -- no door reaches this seat
    end
    if variant == 'bench' then
        local benches = layout.benches
        for k = 1, #benches do
            if benches[k] == index then
                return min.x + (max.x - min.x) * k / (#benches + 1), min.y, (min.z + max.z) / 2
            end
        end
        return nil
    end
    if not seat then
        return nil
    end
    local side = Seats.sideRow(index)
    return side == 'dside' and min.x or max.x, seat.y, seat.z
end

---Is a point (local x, y of the vehicle) in the entry area of a rear seat? On the side band of the body at the seat row
---(the original ox_target gives the point aimed at), or close to the seat itself (the DisDev ox_target gives the place
---of the option: the seat bone).
---@param area { x: number, y: number, rx: number, ry: number, sx: number?, sy: number?, reach: number? }
---@param x number
---@param y number
---@return boolean
function Seats.inEntryArea(area, x, y)
    if math.abs(x - area.x) <= area.rx and math.abs(y - area.y) <= area.ry then
        return true
    end
    if area.sx then
        local dx, dy = x - area.sx, y - area.sy
        return dx * dx + dy * dy <= area.reach * area.reach
    end
    return false
end
