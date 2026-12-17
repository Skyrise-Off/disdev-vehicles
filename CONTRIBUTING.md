# Contributing to disdev-vehicles

Thank you for helping. DisDev Vehicles is a free MIT resource. The most useful contributions are **bug reports with the console output**, **compatibility fixes** (another garage, key, fuel or inventory script) and **in-game checks on QBCore and Qbox**, which have not been played yet.

## Before you start

- Ask or discuss on the [DisDev Discord](https://discord.gg/DrSNm7w7tP) (ticket) or in an [issue](https://github.com/Skyrise-Off/disdev-vehicles/issues/new/choose).
- **Nothing of Rockstar in the repository**: no game file, no extracted asset, no copied game script. Model names, bone names and coordinates are facts and are welcome.
- No code from other vehicle, key or fuel scripts (LegacyFuel, ox_fuel, qb-vehiclekeys...): facts only (names of exports and events), in your own words.

## Code

- Lua 5.4, formatted with StyLua (`disdev_vehicles/stylua.toml`). English names and comments.
- The DisDev credits header (resource name, Discord link, MIT notice) at the top of every code file.
- Calls to a framework only in `disdev_vehicles/bridge/`. No `require`: every file is declared in `fxmanifest.lua` and registers itself in the `DisDev` table.
- The server never trusts the client: check distance, instance, state and ownership on the server, rate limit what a player can trigger.
- Keep the client idle at rest: no per-frame loop outside an action (target: 0.00 ms in the resource monitor).
- Texts seen by players go in `disdev_vehicles/locales/*.json`, never in the code.

## Tests

Offline tests (Lua 5.4 needed, the game is not loaded):

```bash
node tools/test.mjs [path/to/lua]
```

Add a test for every rule you change. Say in your pull request what you tested **in game** (framework, inventory, ox_target version) and what you did not.

## Pull requests

Small and focused, with what you changed and why. By contributing you agree that your contribution is released under the MIT License.

This project follows the [Code of Conduct](CODE_OF_CONDUCT.md).
