/*
 * disdev-vehicles - DisDev Studio
 * Support, updates and other scripts: https://discord.gg/DrSNm7w7tP
 * Released under the MIT License. See LICENSE.
 */

// Builds the zip of a GitHub release: dist/disdev_vehicles-<version>.zip, with one folder `disdev_vehicles/` ready to
// drop in `resources/`. Steps:
//   0. refuses a working copy with uncommitted changes in disdev_vehicles/ (a test config must never ship)
//   1. builds the trunk prompt page (node web/build.mjs: a plain copy of web/src, no dependency)
//   2. checks that web/build/index.html exists and that no source map is shipped
//   3. writes the zip (no dependency: deflate of node:zlib)
//
// Usage:
//   node tools/release.mjs [--no-build] [--allow-dirty]
// Exit code 1 when a step fails. Release checklist: docs/RELEASE.md.

import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { join, relative, sep } from 'node:path';
import { deflateRawSync } from 'node:zlib';

const root = join(import.meta.dirname, '..');
const res = join(root, 'disdev_vehicles');
const web = join(res, 'web');

// What goes in the zip, relative to disdev_vehicles/ (folders are taken whole). Not shipped: tests, web/src, web build tools.
const SHIPPED = [
  'fxmanifest.lua',
  'config.lua',
  'README.md',
  'CHANGELOG.md',
  'LICENSE',
  'bridge',
  'client',
  'config',
  'server',
  'shared',
  'locales',
  'install',
  'stream',
  'docs',
  'web/build',
];

function fail(msg) {
  console.error(`release: ${msg}`);
  process.exit(1);
}

function run(cmd, args, cwd) {
  const r = spawnSync(cmd, args, { cwd, stdio: 'inherit', shell: process.platform === 'win32' });
  if (r.status !== 0) fail(`${cmd} ${args.join(' ')} failed`);
}

function walk(path, out) {
  if (statSync(path).isDirectory()) {
    for (const name of readdirSync(path).sort()) walk(join(path, name), out);
  } else {
    out.push(path);
  }
  return out;
}

// CRC-32 (zip), table built once.
const CRC = new Uint32Array(256).map((_, n) => {
  let c = n;
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  return c >>> 0;
});
function crc32(buf) {
  let c = 0xffffffff;
  for (const b of buf) c = CRC[(c ^ b) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

/** Minimal zip writer (deflate, no zip64: the resource is a few MB). */
function zip(entries) {
  const parts = [];
  const central = [];
  let offset = 0;
  // fixed date (1 Jan 2026): the same sources give the same zip
  const time = 0;
  const date = ((2026 - 1980) << 9) | (1 << 5) | 1;
  for (const { name, data } of entries) {
    const nameBuf = Buffer.from(name, 'utf8');
    const packed = deflateRawSync(data, { level: 9 });
    const crc = crc32(data);
    const local = Buffer.alloc(30);
    local.writeUInt32LE(0x04034b50, 0);
    local.writeUInt16LE(20, 4);
    local.writeUInt16LE(0x0800, 6); // UTF-8 names
    local.writeUInt16LE(8, 8);
    local.writeUInt16LE(time, 10);
    local.writeUInt16LE(date, 12);
    local.writeUInt32LE(crc, 14);
    local.writeUInt32LE(packed.length, 18);
    local.writeUInt32LE(data.length, 22);
    local.writeUInt16LE(nameBuf.length, 26);
    parts.push(local, nameBuf, packed);
    const head = Buffer.alloc(46);
    head.writeUInt32LE(0x02014b50, 0);
    head.writeUInt16LE(20, 4);
    head.writeUInt16LE(20, 6);
    head.writeUInt16LE(0x0800, 8);
    head.writeUInt16LE(8, 10);
    head.writeUInt16LE(time, 12);
    head.writeUInt16LE(date, 14);
    head.writeUInt32LE(crc, 16);
    head.writeUInt32LE(packed.length, 20);
    head.writeUInt32LE(data.length, 24);
    head.writeUInt16LE(nameBuf.length, 28);
    head.writeUInt32LE(offset, 42);
    central.push(head, nameBuf);
    offset += 30 + nameBuf.length + packed.length;
  }
  const centralBuf = Buffer.concat(central);
  const end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50, 0);
  end.writeUInt16LE(entries.length, 8);
  end.writeUInt16LE(entries.length, 10);
  end.writeUInt32LE(centralBuf.length, 12);
  end.writeUInt32LE(offset, 16);
  return Buffer.concat([...parts, centralBuf, end]);
}

// 0. clean working copy (web/build is git-ignored, so it does not count)
if (!process.argv.includes('--allow-dirty')) {
  const st = spawnSync('git', ['status', '--porcelain', '--', 'disdev_vehicles'], { cwd: root, encoding: 'utf8' });
  if (st.status !== 0) fail('git status failed');
  if (st.stdout.trim()) fail(`uncommitted changes in disdev_vehicles/ (commit or stash them first):\n${st.stdout}`);
}

// 1. build the page
if (!process.argv.includes('--no-build')) {
  run('node', ['build.mjs'], web);
}

// 2. checks
if (!existsSync(join(web, 'build', 'index.html'))) fail('x');
const version = (readFileSync(join(res, 'fxmanifest.lua'), 'utf8').match(/^version\('([^']+)'\)/m) || [])[1];
if (!version) fail('no version in fxmanifest.lua');
const files = [];
for (const item of SHIPPED) {
  const path = join(res, item);
  if (!existsSync(path)) fail(`missing ${item}`);
  walk(path, files);
}
if (files.some((f) => f.endsWith('.map'))) fail('a source map is in web/build: build without source maps');

// 3. zip (the notices of the repository go inside the resource: the zip ships the font and the libraries)
const entries = files.map((f) => ({ name: 'disdev_vehicles/' + relative(res, f).split(sep).join('/'), data: readFileSync(f) }));
entries.push({ name: 'disdev_vehicles/THIRD-PARTY-NOTICES.md', data: readFileSync(join(root, 'THIRD-PARTY-NOTICES.md')) });
mkdirSync(join(root, 'dist'), { recursive: true });
const out = join(root, 'dist', `disdev_vehicles-${version}.zip`);
writeFileSync(out, zip(entries));
console.log(`release: ${relative(root, out)} (${entries.length} files, page included)`);
