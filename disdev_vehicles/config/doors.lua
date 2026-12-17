-- DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License
-- Support, updates and other scripts: https://discord.gg/DrSNm7w7tP

-- DOORS AND SEATS. The original ox_target options (doors, bonnet, trunk) are switched off automatically
-- (convar ox_target:defaults 0): these replace them, at the door you aim at ("Open" or "Close" depending on its state).

Config.Doors = {
    enabled = true, -- open and close doors, bonnet and trunk by aiming at them
    cargo = true, -- vans open their two rear doors in one gesture
}

Config.Seats = {
    choose = true, -- "Get in" for every free seat, at the place where you get in for that seat (door, side, back)
    noShuffle = true, -- a passenger never slides to the driver seat by himself
}
