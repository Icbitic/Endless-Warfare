// Native production-renderer audit. Requires python3 tools/preview.py.
import assert from 'node:assert/strict';
import { mkdirSync, writeFileSync, unlinkSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';

const out = resolve(process.argv[2] || 'builds/world-band-20261023/biomes');
mkdirSync(out, { recursive: true });
const socket = new WebSocket(process.env.WORLD_PREVIEW_WS || 'ws://127.0.0.1:18781');
socket.binaryType = 'arraybuffer';
await new Promise((yes, no) => {
  socket.addEventListener('open', yes, { once: true });
  socket.addEventListener('error', no, { once: true });
});
let serial = 0;
const results = [];
const regions = [['equatorial', 8, 0], ['subtropical', 25, -40],
  ['temperate', 45, 0], ['cold', 61, 0], ['polar', 77, 0]];

function capture(extra) {
  const id = `biome-audit-${++serial}`;
  const began = performance.now();
  return new Promise((yes, no) => {
    let metadata;
    const timer = setTimeout(() => { cleanup(); no(new Error(`No settled native frame for ${id}`)); }, 60000);
    function cleanup() { clearTimeout(timer); socket.removeEventListener('message', receive); }
    function receive(event) {
      if (typeof event.data === 'string') { metadata = JSON.parse(event.data); return; }
      if (metadata?.id !== id || metadata.stage !== 'settled') return;
      cleanup();
      yes({ ...metadata, round_trip_msec: performance.now() - began, pixels: Buffer.from(event.data) });
    }
    socket.addEventListener('message', receive);
    socket.send(JSON.stringify({ scene: 'island', camera: 'woodland', width: 80,
      climate: true, world_day: 24, world_hour: 12, time: 0, clouds: true,
      weather_strength: 1, snow_cover: .62, ice_cover: .72, ...extra, id }));
  });
}

function save(name, frame) {
  const raw = resolve(out, `${name}.rgba`), png = resolve(out, `${name}.png`);
  writeFileSync(raw, frame.pixels);
  const saved = spawnSync('python3', ['-c',
    'from PIL import Image;import sys;from pathlib import Path;Image.frombytes("RGBA",(int(sys.argv[1]),int(sys.argv[2])),Path(sys.argv[3]).read_bytes()).save(sys.argv[4])',
    String(frame.width), String(frame.height), raw, png], { encoding: 'utf8' });
  assert.equal(saved.status, 0, saved.stderr);
  unlinkSync(raw);
  const { pixels, ...metadata } = frame;
  const result = { name, ...metadata, sha256: createHash('sha256').update(pixels).digest('hex') };
  results.push(result);
  writeFileSync(resolve(out, 'render-audit.json'), JSON.stringify({ checks: results.length, failures: 0, frames: results }, null, 2));
  console.log(`${name}: ${frame.renderer}, ${frame.weather.preset}, ${frame.native_coverage_msec.toFixed(0)} ms coverage`);
}

try {
  for (const [region, latitude, longitude] of regions) {
    const place = { latitude, longitude, world_hour: 12-longitude/15 };
    let clear, builds;
    for (const weather of ['clear', 'cloudy', 'light_rain', 'rain', 'snowy', 'foggy']) {
      const frame = await capture({ ...place, weather });
      assert.equal(frame.weather.preset, weather, `${region} keeps its manual weather`);
      assert.equal(frame.climate.region_name.toLowerCase().startsWith(region.split('-')[0]), true);
      assert.equal(frame.renderer, 'forward_plus');
      assert.equal(frame.coverage_complete, true);
      assert.equal(frame.automatic_weather, false);
      assert.equal(frame.weather.rain_instances > 0, ['light_rain','rain'].includes(weather));
      assert.equal(frame.weather.snow_instances > 0, weather === 'snowy');
      if (!clear) { clear = frame; builds = frame.stats.built; }
      else assert.notDeepEqual(frame.pixels, clear.pixels, `${region}/${weather} changes rendered pixels`);
      if (builds !== undefined) assert.equal(frame.stats.built, builds, 'weather does not rebuild terrain or trees');
      save(`${region}-${weather}`, frame);
    }
    // A geographical clock update must not silently re-enable auto weather.
    const retained = await capture({ ...place, weather: 'rain', world_day: 48 });
    assert.equal(retained.weather.preset, 'rain');
    const automatic = await capture({ ...place, weather: 'auto' });
    assert.equal(automatic.climate.region, regions.findIndex(r => r[0] === region));
    assert.equal(automatic.automatic_weather, true);
    save(`${region}-auto`, automatic);
  }
  const polarSea = await capture({ scene: 'ocean', latitude: 84, longitude: 0, width: 3000, weather: 'auto' });
  assert.ok(polarSea.climate.sea_ice > .1, 'polar ocean develops persistent sea ice');
  save('polar-sea', polarSea);
  assert.ok(!/SCRIPT ERROR:|^ERROR:/m.test(readFileSync('builds/preview/native.log','utf8')), 'native renderer log is free of errors');
  console.log(`BIOME_RENDER_AUDIT: PASS; ${results.length} saved native frames; five regions and independent weather`);
} finally {
  socket.close();
}
