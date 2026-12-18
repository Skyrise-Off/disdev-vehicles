/*
 * disdev-vehicles - DisDev Studio
 * Support, updates and other scripts: https://discord.gg/DrSNm7w7tP
 * Released under the MIT License. See LICENSE.
 */

// Runs the offline Lua tests of the resource (never loaded by the game): `node tools/test.mjs [path/to/lua]`.
// Needs Lua 5.4 (the LUA environment variable or the first argument can give its path). Exit code 0 = all pass.
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

const res = join(import.meta.dirname, '..', 'disdev_vehicles');
const lua = process.argv[2] || process.env.LUA || 'lua';
const out = join(res, 'tests', 'out');
mkdirSync(out, { recursive: true });

const version = spawnSync(lua, ['-v'], { encoding: 'utf8' });
if (version.error || !/Lua 5\.4/.test(`${version.stdout}${version.stderr}`)) {
  console.error(`Lua 5.4 is required (tried "${lua}"). Give its path as an argument or in LUA.`);
  process.exit(1);
}

// core_schema checks the optional /disdev page against the code of disdev_core and is skipped when it is absent.
const suites = ['trunk', 'keys', 'engine', 'fuel', 'client', 'bridge', 'items', 'mileage', 'plate_change', 'seatbelt', 'drive', 'locks', 'core_schema'];
let failed = 0;
for (const suite of suites) {
  const report = join(out, `${suite}.txt`);
  const r = spawnSync(lua, [`tests/lua/${suite}.lua`, report], { cwd: res, encoding: 'utf8' });
  if (existsSync(report)) {
    for (const line of readFileSync(report, 'utf8').split(/\r?\n/)) {
      if (line && !line.startsWith('[OK] ')) console.log(`    ${line}`);
    }
  } else {
    console.log(`    (no report: Lua error at load)\n${r.stderr}`);
  }
  if (r.status === 0) console.log(`[OK] ${suite}`);
  else {
    console.log(`[FAIL] ${suite}`);
    failed++;
  }
}
console.log(failed === 0 ? '\nTESTS: OK' : `\nTESTS: ${failed} failure(s)`);
process.exit(failed === 0 ? 0 : 1);
