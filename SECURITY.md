# Security policy

disdev_vehicles is a FiveM resource that talks to its clients through server callbacks and events: the server checks every value it receives (distance, instance, ownership, lock state, money) and computes every price itself. It has no web request and no telemetry; its only database use is reading vehicle owners (through your framework or oxmysql).

## Reporting a problem

Please report privately, not in a public issue, anything such as:

- a way for a player to open a locked vehicle or trunk, get a key, get or lose fuel or money, or see or change the state of another player's vehicle without the rules of the resource;
- a way to crash or lag the server or other clients;
- a script or a file in this repository that runs something unexpected;
- personal data that should not be published.

Report it through [GitHub private vulnerability reporting](https://github.com/Skyrise-Off/disdev-vehicles/security/advisories/new) or a ticket on the [DisDev Discord](https://discord.gg/DrSNm7w7tP) (#open-a-ticket). We answer within a few days and publish a fix as soon as the problem is confirmed.

A feature that does not work on your server is not a security issue: open a normal [issue](https://github.com/Skyrise-Off/disdev-vehicles/issues/new/choose).

Known limit, documented in the README: without `setr sv_stateBagStrictMode true`, FiveM lets the client that simulates a vehicle write its state bags, so the fuel level can be written by that client. We recommend the strict mode.

## Supported versions

Only the latest release and the `main` branch are maintained.
