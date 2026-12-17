// DisDev Vehicles (disdev_vehicles) - DisDev Studio, MIT License - https://discord.gg/DrSNm7w7tP
// Build of the trunk prompt: a static page (no framework, no dependency) copied from web/src to web/build, the
// folder read by the game (ui_page). Comments of the CSS and JS are kept: the resource is free and open source.
import { cpSync, existsSync, mkdirSync, rmSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const src = join(here, 'src');
const out = join(here, 'build');

if (existsSync(out)) rmSync(out, { recursive: true, force: true });
mkdirSync(out, { recursive: true });
cpSync(src, out, { recursive: true });
process.stdout.write('web/build ready\n');
