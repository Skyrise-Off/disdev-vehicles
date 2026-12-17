# Release checklist

How a version of disdev_vehicles is published on GitHub. The zip of a release is built by `tools/release.mjs`, never by hand.

1. Version: `version(...)` in `disdev_vehicles/fxmanifest.lua`, the version in the header of `disdev_vehicles/config.lua`, `web/package.json`, and the `disdev_vehicles/CHANGELOG.md` entry (date, no "Unreleased"; link of the version at the bottom).
2. Checks: `node tools/test.mjs` (offline tests) and `stylua --check disdev_vehicles`.
3. Zip: `node tools/release.mjs`. It builds the trunk prompt page (`web/build`), refuses source maps and writes `dist/disdev_vehicles-<version>.zip` with one folder `disdev_vehicles/`: the resource (`fxmanifest.lua`, `config.lua`, `config/`, `bridge/`, `client/`, `server/`, `shared/`, `locales/`, `install/`, `web/build/`, `docs/`, `README.md`, `CHANGELOG.md`, `LICENSE`) and `THIRD-PARTY-NOTICES.md`. Not shipped: the tests, `web/src`, the tools.
4. Check the zip: drop the folder on a clean server, `ensure disdev_vehicles`, no error in the consoles.
5. Tag `vX.Y.Z`, GitHub release with the CHANGELOG entry, attach `dist/disdev_vehicles-<version>.zip`.
6. After the release: the link of the version in the CHANGELOG, the badges of the README, and the other DisDev repositories that mention this one.
