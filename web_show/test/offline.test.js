import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readdirSync, readFileSync } from 'node:fs';

test('zonder internet: elk bestand van ShowFriend wordt bewaard', () => {
  const map = new URL('../', import.meta.url), sw = readFileSync(new URL('offline_sw.js', map), 'utf8');
  const files = [...sw.match(/const FILES = \[([\s\S]*?)\]/)[1].matchAll(/'([^']+)'/g)].map((m) => m[1]);
  for (const f of files) assert.ok(existsSync(new URL(f, map)), f + ' bestaat niet');
  for (const f of readdirSync(map)) if (/\.(js|css|html|json)$/.test(f) && f !== 'offline_sw.js' && f !== 'package.json') assert.ok(files.includes(f), f + ' ontbreekt in FILES');
  assert.match(sw, /const CACHE = 'showfriend-[^']+'/, 'tool/build_web.sh zoekt deze regel');
});
