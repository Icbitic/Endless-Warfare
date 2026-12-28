import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

// Deterministic input/transport harness. No browser, network or image decoder
// is replaced in the native integration tests; this covers the UI scheduler.
function harness({search = '', reducedMotion = false, devicePixelRatio = 1} = {}) {
  let now = 1000, nextTimer = 0, frameSequence = 0;
  const timers = new Map(), elements = new Map(), sockets = [];
  const regionButtons = ['8','25','45','61','77'].map(latitude=>({ dataset: { latitude } }));
  const initial = { width: '200', scene: 'island', weather: 'clear', azimuth: '0',
    elevation: '39.8', energy: '1', colour: '#ffffff', 'weather-strength': '1', 'snow-cover': '.62', 'ice-cover': '.72' };
  const element = id => {
    if (!elements.has(id)) elements.set(id, {
      value: initial[id] || '', style: {}, checked: false, textContent: '',
      clientWidth: 600, clientHeight: 375, listeners: {}, setPointerCapture() {}, focus() {},
      getBoundingClientRect: () => ({left:20,top:40,width:600,height:375}),
      classList: { add() {}, remove() {} }, addEventListener(name, callback) { this.listeners[name] = callback; },
      getContext: () => ({ putImageData(data) { element(id).pixels = data; } }),
    });
    return elements.get(id);
  };
  class Socket {
    static OPEN = 1;
    readyState = 1;
    requests = [];
    sentTimes = [];
    constructor() { sockets.push(this); }
    send(text) { this.requests.push(JSON.parse(text)); this.sentTimes.push(now); }
  }
  class PixelData {
    constructor(data, width, height) { Object.assign(this, { data, width, height }); }
  }
  const schedule = (fn, delay = 0, interval = 0) => {
    timers.set(++nextTimer, { fn, at: now + delay, interval });
    return nextTimer;
  };
  const listeners = new Map();
  const document = {
    getElementById: element, querySelectorAll: selector => selector === '[data-latitude]' ? regionButtons : [],
    hidden: false, addEventListener: (name, listener) => listeners.set(name, listener),
  };
  const context = {
    document, window: {addEventListener() {}}, devicePixelRatio, matchMedia: () => ({matches: reducedMotion}),
    location: { search, hostname: '127.0.0.1' }, URLSearchParams,
    performance: { now: () => now }, WebSocket: Socket, ImageData: PixelData,
    setTimeout: (fn, delay) => schedule(fn, delay), clearTimeout: id => timers.delete(id),
    setInterval: (fn, delay) => schedule(fn, delay, delay), clearInterval: id => timers.delete(id),
  };
  vm.runInNewContext(readFileSync(new URL('preview/world-preview.js', import.meta.url), 'utf8'), context);
  function advance(ms) {
    const end = now + ms;
    while (true) {
      const next = [...timers].filter(([, job]) => job.at <= end).sort((a, b) => a[1].at - b[1].at)[0];
      if (!next) break;
      const [id, job] = next;
      timers.delete(id);
      now = job.at;
      job.fn();
      if (job.interval) timers.set(id, { ...job, at: now + job.interval });
    }
    now = end;
  }
  const socket = sockets[0];
  socket.onopen();
  advance(0);
  return { element, socket, advance, regionButtons,
    setHidden(hidden) { document.hidden = hidden; listeners.get('visibilitychange')(); },
    deliver(request, serial = ++frameSequence, fields = {}) {
      socket.onmessage({ data: JSON.stringify({ ...request, frame_sequence: serial, request_width: request.width,
        width_cells: request.width, native_coverage_msec: 10, stage: 'coverage',
        format: 'rgba8', width: 1, height: 1, stats: { overview: {} }, weather: { preset: 'clear' }, ...fields }) });
      const rgba = new Uint8Array((fields.width || 1) * (fields.height || 1) * 4);
      rgba.set([serial, 23, 45, 255]);
      socket.onmessage({ data: rgba.buffer });
    } };
}

test('a shared camera link starts at its requested planting and bounds malformed offsets', () => {
  const start = search => harness({search}).socket.requests[0];
  const saved = start('?pan-x=14&pan-y=-6');
  assert.deepEqual([saved.pan_x, saved.pan_y], [14, -6]);
  const invalid = start('?pan-x=foo&pan-y=1e9');
  assert.deepEqual([invalid.pan_x, invalid.pan_y], [0, 200000]);
});

test('continuous 16 ms wheel-equivalent input sends intermediate requests and the final width', () => {
  const h = harness();
  for (let i = 0; i < 32; i++) {
    h.element('width').value = String(200 + i);
    h.element('width').oninput();
    h.advance(16);
  }
  assert.ok(h.socket.requests.length >= 8);
  assert.ok(h.socket.requests.length <= 11);
  h.advance(60);
  assert.equal(h.socket.requests.at(-1).width, 231 * 1.1);
});

test('an ordered intermediate camera frame remains usable during ongoing zoom', () => {
  const h = harness();
  const first = h.socket.requests[0];
  h.element('width').value = '400';
  h.element('width').oninput();
  h.deliver(first);
  assert.deepEqual([...h.element('frame').pixels.data], [1, 23, 45, 255]);
  // Until the wider image arrives the existing frame still fills the viewport.
  assert.equal(h.element('frame').style.transform, 'scale(1)');
});

test('a scene switch still rejects the old scene while live lighting stays ordered', () => {
  const h = harness();
  const first = h.socket.requests[0];
  h.element('azimuth').value = '90';
  h.element('azimuth').oninput();
  h.deliver(first);
  assert.equal(h.element('frame').pixels.data[0], 1);
  h.element('scene').value = 'ocean';
  h.element('scene').oninput();
  h.deliver(first);
  assert.equal(h.element('frame').pixels.data[0], 1);
});

test('a stale packet cannot restore an older blend frame from the same request', () => {
  const h = harness();
  const request = h.socket.requests[0];
  h.deliver(request, 2);
  h.deliver(request, 1);
  assert.equal(h.element('frame').pixels.data[0], 2);
});

test('dragging reprojects a retained image immediately and sends the latest camera offset', () => {
  const h = harness();
  h.deliver(h.socket.requests[0]);
  const area = h.element('viewport');
  area.listeners.pointerdown({ button: 0, pointerId: 1, clientX: 200, clientY: 200 });
  area.listeners.pointermove({ pointerId: 1, clientX: 140, clientY: 230 });
  // A large pan stops at the painted edge. The actual request travels in full.
  assert.equal(h.element('frame').style.transform, 'translate(-30px, 18px) scale(1.1)');
  h.advance(60);
  assert.equal(h.socket.requests.at(-1).pan_x, 20);
  assert.equal(h.socket.requests.at(-1).pan_y, -10);
  area.listeners.pointerup({pointerId:1});
  area.listeners.pointermove({ pointerId: 1, clientX: 80, clientY: 230 });
  h.advance(100);
  assert.equal(h.socket.requests.at(-1).pan_x, 20);
});

test('P fits the full native frame in physical pixels and keeps the map centre', () => {
  const h = harness({search:'?width=41&pan-x=4&pan-y=-3', devicePixelRatio:2});
  const input = h.element('viewport').listeners;
  input.keydown({key:'p', preventDefault() {}});
  h.advance(65);
  // 600 CSS pixels at 2×, with two screen pixels per painted pixel.
  assert.equal(Number(h.element('width').value), 37.5);
  const shot = h.socket.requests.at(-1);
  assert.deepEqual([shot.pan_x,shot.pan_y,shot.width,shot.frame_width], [4,-3,44,704]);
  h.deliver(shot, 2, {width:704,height:440});
  const canvas = h.element('frame');
  assert.deepEqual([canvas.style.width, canvas.style.height, canvas.style.imageRendering],
    ['704px','440px','pixelated']);
  input.keydown({key:'ArrowRight', preventDefault() {}});
  h.advance(65);
  assert.equal(Number(h.element('width').value), 37.5);
  assert.ok(h.socket.requests.at(-1).pan_x > 4);
  input.keydown({key:'+', preventDefault() {}});
  assert.equal(canvas.style.width, '');
  assert.equal(canvas.style.height, '');
});

test('pixel fit waits for a large enough bitmap and respects unavailable scales', () => {
  const h = harness({search:'?width=39'});
  const viewport = h.element('viewport');
  viewport.clientWidth = 803;
  const initial = h.socket.requests[0];
  h.deliver(initial, 1, {width:704,height:440});
  viewport.listeners.keydown({key:'p', ctrlKey:true, preventDefault() { assert.fail('reserved shortcut'); }});
  assert.equal(+h.element('width').value,39);
  h.element('map-pixels').onclick();
  assert.equal(+h.element('width').value,50.188);
  assert.equal(h.element('frame').style.width,'');
  h.advance(65);
  h.deliver(h.socket.requests.at(-1), 2, {width:1056,height:660});
  assert.equal(h.element('frame').style.width,'1056px');
  const ocean = harness({search:'?scene=ocean&width=80'});
  assert.ok(ocean.element('map-pixels').disabled);
  ocean.element('viewport').listeners.keydown({key:'p',preventDefault() {}});
  assert.equal(+ocean.element('width').value,80);
});

test('close drags keep the fractional camera offset on the display grid', () => {
  const h = harness({search:'?width=20&animate=off', devicePixelRatio:2});
  const first = h.socket.requests[0];
  assert.equal(first.frame_width, first.width * 16);
  h.deliver(first);
  const input = h.element('viewport').listeners;
  input.pointerdown({button:0, pointerId:1, clientX:200, clientY:200});
  input.pointermove({pointerId:1, clientX:201.3, clientY:198.7});
  h.advance(40);
  const drag = h.socket.requests.at(-1);
  assert.ok(Math.abs(drag.pan_x + 1.3 / 30) < 1e-8);
  // The returned picture has moved one painted pixel on both axes.
  // At this zoom that is 1.875 CSS pixels. Keep the remainder on screen.
  h.deliver(drag, 2, {pan_x:-1/16, pan_y:1/16});
  assert.equal(h.element('frame').style.transform, 'translate(-0.5px, 0.5px) scale(2.2)');
  input.pointermove({pointerId:1, clientX:200, clientY:200});
  h.advance(40);
  const back = h.socket.requests.at(-1);
  assert.deepEqual([back.pan_x,back.pan_y], [0,0]);
  h.deliver(back, 3);
  assert.equal(h.element('frame').style.transform, 'scale(2.2)');
});

test('close captures keep a margin around the native grid through zoom changes', () => {
  for (const [scene,width] of [['island',40], ['island',40.25], ['ocean',44], ['ocean',60]]) {
    const h = harness({search:`?scene=${scene}&width=${width}`});
    const shot = h.socket.requests[0];
    assert.equal(shot.frame_width, shot.width * 16);
    assert.ok(shot.width >= width * 1.1);
  }
  const wide = harness({search:'?scene=ocean&width=120'}).socket.requests[0];
  assert.deepEqual([wide.width,wide.frame_width],[132,1056]);
});

test('a retained frame covers every edge at close and wide zoom even on a fast diagonal drag', () => {
  for (const width of [18, 40, 60, 80, 200]) {
    const h = harness({search:`?width=${width}`, devicePixelRatio: 2});
    h.deliver(h.socket.requests[0]);
    const area = h.element('viewport');
    area.listeners.pointerdown({button:0, pointerId:1, clientX:320, clientY:200});
    for (const sign of [-1,1]) {
      area.listeners.pointermove({pointerId:1, clientX:320+sign*451.3, clientY:200-sign*252.6});
      const [x,y,scale] = h.element('frame').style.transform.match(/-?[\d.]+/g).map(Number);
      assert.ok(x * sign > 0 && y * sign < 0);
      assert.ok(Math.abs(x) <= (scale-1)*area.clientWidth/2);
      assert.ok(Math.abs(y) <= (scale-1)*area.clientHeight/2);
      assert.ok(Number.isInteger(x*2) && Number.isInteger(y*2));
    }
  }
});

test('wheel, pinch and one-finger handoff keep the geographic anchor', () => {
  const h = harness({search:'?scene=ocean&width=12000&latitude=0&animate=off'});
  const input = h.element('viewport').listeners;
  const point = (x, id = 1) => ({button:0, pointerId:id, clientX:320+x, clientY:227.5});
  input.wheel({...point(150), deltaMode:1, deltaY:-2, preventDefault() {}});
  h.advance(40);
  const wheel = h.socket.requests.at(-1);
  const wheelWidth = Number(h.element('width').value);
  assert.equal(wheel.pan_x + wheelWidth / 4, 3000);
  input.pointerdown(point(0));
  input.pointerdown(point(150,2));
  input.pointermove(point(300,2));
  h.advance(40);
  const pinch = h.socket.requests.at(-1);
  assert.ok(Math.abs(pinch.pan_x - wheel.pan_x) < 0.01);
  const pinchWidth = Number(h.element('width').value);
  assert.ok(Math.abs(pinchWidth - wheelWidth / 2) < 0.01);
  assert.equal(pinch.width, pinchWidth * 1.1);
  input.pointercancel(point(300,2));
  input.pointermove(point(60));
  h.advance(40);
  assert.equal(h.socket.requests.at(-1).pan_x, pinch.pan_x - pinchWidth / 10);
});

test('a drag wraps over the short longitude arc and cannot overscroll the poles', () => {
  const h = harness({search:'?scene=ocean&width=600&pan-x=393210&latitude=0'});
  h.deliver(h.socket.requests[0]);
  const input = h.element('viewport').listeners;
  input.pointerdown({button:0,pointerId:1,clientX:200,clientY:210});
  input.pointermove({pointerId:1,clientX:180,clientY:210});
  assert.equal(h.element('frame').style.transform,'translate(-20px, 0px) scale(1.1)');
  h.advance(40);
  assert.equal(h.socket.requests.at(-1).pan_x,-393202);
  input.pointermove({pointerId:1,clientX:180,clientY:-200000});
  h.advance(40);
  assert.equal(h.socket.requests.at(-1).pan_y,98303);
  input.pointermove({pointerId:1,clientX:180,clientY:-199998});
  h.advance(40);
  assert.equal(h.socket.requests.at(-1).pan_y,98301);
  input.lostpointercapture({pointerId:1});
  input.keydown({key:'Home', preventDefault() {}});
  h.advance(60);
  const reset = h.socket.requests.at(-1);
  assert.deepEqual([reset.width,reset.pan_x,reset.pan_y],[786432,0,0]);
});

test('fast pan streams intermediate positions and finishes with the final request', () => {
  const h = harness();
  h.element('pan-test').onclick();
  h.advance(2400);
  assert.ok(h.socket.requests.length > 25);
  assert.equal(h.socket.requests.at(-1).pan_x, 145);
  assert.equal(h.element('pan-test').textContent, 'Test fast pan');
});

test('weather-only changes request a fresh frame without moving the camera', () => {
  const h = harness({search: '?animate=off'});
  const first = h.socket.requests[0];
  h.element('weather').value = 'light_rain';
  h.element('weather').oninput();
  h.advance(60);
  const rainy = h.socket.requests.at(-1);
  assert.equal(rainy.weather, 'light_rain');
  for (const key of ['scene', 'camera', 'width', 'pan_x', 'pan_y', 'time']) assert.equal(rainy[key], first[key]);
  assert.ok(rainy.id > first.id);
});

test('visible island animation follows wall time and waits for an outstanding frame', () => {
  const h = harness();
  assert.equal(h.element('animate').checked, true);
  h.advance(900);
  assert.equal(h.socket.requests.length, 1);
  h.deliver(h.socket.requests[0]);
  h.advance(100);
  assert.equal(h.socket.requests.length, 2);
  const start = h.socket.sentTimes[0];
  assert.ok(h.socket.sentTimes[1] - start < 950);
  assert.ok(Math.abs(h.socket.requests[1].time - (h.socket.sentTimes[1] - start) / 1000) < 1e-10);
  h.setHidden(true);
  h.deliver(h.socket.requests[1]);
  h.advance(3000);
  assert.equal(h.socket.requests.length, 3);
  assert.equal(h.socket.requests[2].play, false);
  h.setHidden(false);
  h.advance(100);
  assert.equal(h.socket.requests.length, 4);
  assert.equal(h.socket.requests[3].play, true);
  assert.ok(Math.abs(h.socket.requests[3].time - (h.socket.sentTimes[3] - start - 3000) / 1000) < 1e-10);
});

test('reduced motion starts paused and an explicit playback setting takes precedence', () => {
  assert.equal(harness({reducedMotion:true}).element('animate').checked, false);
  assert.equal(harness({search:'?animate=on',reducedMotion:true}).element('animate').checked, true);
  assert.equal(harness({search:'?animate=off'}).element('animate').checked, false);
  assert.equal(harness({search:'?scene=ocean'}).element('animate').checked, false);
});

test('continuous preview accepts several frames for one camera request and pauses when hidden', () => {
  const h = harness();
  const first = h.socket.requests[0];
  assert.equal(first.play, true);
  assert.equal(first.frame_width, 1056);
  h.deliver(first, 1, { streaming: true, animation_time: 4.0 });
  h.advance(200);
  h.deliver(first, 2, { streaming: true, animation_time: 4.15 });
  h.advance(200);
  assert.equal(h.socket.requests.length, 1);
  assert.equal(h.element('frame').pixels.data[0], 2);
  h.setHidden(true);
  h.advance(100);
  assert.equal(h.socket.requests.at(-1).play, false);
  assert.ok(Math.abs(h.socket.requests.at(-1).time - 4.35) < 1e-10);
});

test('biome buttons retain independent weather and leave manual weather enabled with geographic sun', () => {
  const h = harness();
  h.regionButtons[0].onclick();
  h.element('weather').value = 'rain';
  h.element('weather').oninput();
  assert.equal(h.element('weather').disabled, undefined);
  assert.equal(h.element('azimuth').disabled, true);
  h.regionButtons[3].onclick();
  assert.equal(h.element('weather').value, 'auto');
  h.element('weather').value = 'snowy';
  h.element('snow-cover').value = '.84';
  h.element('weather').oninput();
  h.regionButtons[0].onclick();
  assert.equal(h.element('weather').value, 'rain');
  h.regionButtons[3].onclick();
  assert.equal(h.element('weather').value, 'snowy');
  assert.equal(h.element('snow-cover').value, '.84');
  h.regionButtons[4].onclick();
  assert.equal(h.element('scene').value, 'island');
  assert.equal(h.element('latitude').value, 77);
});

// Optional real Forward+ integration against tools/preview.py. It exercises
// the production transport and its draw fence, not mocked weather metadata.
async function nativeCamera(t) {
  const socket = new WebSocket(process.env.WORLD_PREVIEW_WS);
  socket.binaryType = 'arraybuffer';
  t.after(() => socket.close());
  await new Promise((resolve, reject) => {
    socket.addEventListener('open', resolve, { once: true });
    socket.addEventListener('error', reject, { once: true });
  });
  let serial = 0;
  return function capture(weather, extra = {}, frameCount = 1) {
    return new Promise((resolve, reject) => {
      let metadata;
      const id = `preview-test-${++serial}`;
      const timeout = setTimeout(() => { cleanup(); reject(new Error(`No settled frame for ${id}`)); }, 20000);
      function cleanup() { clearTimeout(timeout); socket.removeEventListener('message', receive); }
      function receive(event) {
        if (typeof event.data === 'string') { metadata = JSON.parse(event.data); return; }
        if (metadata?.id !== id || metadata.stage !== 'settled') return;
        if (frameCount > 1 && metadata.streaming) { frameCount--; return; }
        cleanup();
        resolve({ ...metadata, pixels: Buffer.from(event.data) });
      }
      socket.addEventListener('message', receive);
      socket.send(JSON.stringify({ scene: 'island', camera: 'ruins', width: 80, azimuth: 45,
        elevation: 32, time: 0, clouds: true, ...extra, weather, id }));
    });
  };
}

test('an idle preview tab leaves continuous playback available to the active camera', {
  skip: !process.env.WORLD_PREVIEW_WS, timeout: 60000,
}, async t => {
  const first = await nativeCamera(t);
  const second = await nativeCamera(t);
  const view = { width: 44, frame_width: 704, play: true };
  const motion = await first('clear', view, 3);
  assert.equal(motion.streaming, true);
  assert.ok(motion.animation_time > 0);
  const still = await second('clear', { ...view, play: false, pan_x: 2 });
  assert.equal(still.streaming, false);
  assert.equal(still.pan_x, 2);
  const resumed = await first('clear', view, 3);
  assert.equal(resumed.streaming, true);
  assert.ok(resumed.frame_sequence > still.frame_sequence);
});

test('live fractional pans retain the original pixels at native capture scale', {
  skip: !process.env.WORLD_PREVIEW_WS, timeout: 60000,
}, async t => {
  const capture = await nativeCamera(t);
  for (const width of [44,66]) {
    const view = { width, frame_width: width * 16, clouds: false };
    const first = await capture('clear', view);
    const drag = await capture('clear', { ...view, pan_x: .025, pan_y: -.025 });
    assert.deepEqual([drag.pan_x, drag.pan_y], [0,0]);
    assert.ok(first.pixels.equals(drag.pixels), 'subpixel motion does not blend neighbouring art pixels');
    const next = await capture('clear', { ...view, pan_x: .04, pan_y: -.04 });
    assert.deepEqual([next.pan_x, next.pan_y], [1/16,-1/16]);
    assert.ok(!first.pixels.equals(next.pixels));
  }
});

test('the live world map crosses the date line and returns home on one chart', {
  skip: !process.env.WORLD_PREVIEW_WS, timeout: 60000,
}, async t => {
  const capture = await nativeCamera(t);
  const map = { scene: 'ocean', camera: 'island', climate: true, latitude: 0, longitude: 0,
    width: 786432, world_day: 24, world_hour: 12, frame_width: 960 };
  const full = await capture('auto', map);
  assert.ok(full.actual_bathymetry && full.coverage_complete);
  const east = await capture('auto', { ...map, pan_x: 393215 });
  const west = await capture('auto', { ...map, pan_x: -393216 });
  const home = await capture('auto', map);
  for (const frame of [east, west, home]) {
    assert.equal(frame.stats.overview.builds, full.stats.overview.builds);
  }
  assert.ok(!full.pixels.equals(east.pixels));
  assert.ok(home.pixels.equals(full.pixels));
});

test('two live tabs each receive their own settled camera and weather', {
  skip: !process.env.WORLD_PREVIEW_WS, timeout: 45000,
}, async t => {
  const [left, right] = await Promise.all([nativeCamera(t), nativeCamera(t)]);
  // Both tabs start playback with the same local request ID. A tab that
  // publishes early coverage still needs its settled frame before handoff.
  const [forest, coast] = await Promise.all([
    left('clear', { camera: 'woodland', play: true }),
    right('snowy', { camera: 'beach', snow_cover: 0.62, play: true }),
  ]);
  assert.equal(forest.camera, 'woodland');
  assert.equal(coast.camera, 'beach');
  assert.ok(coast.weather.snow_instances > 0);
  assert.notDeepEqual(forest.pixels, coast.pixels);
});

test('native stationary weather publishes current rain, lighting and dry restoration', {
  skip: !process.env.WORLD_PREVIEW_WS, timeout: 90000,
}, async t => {
  const capture = await nativeCamera(t);
  const clear = await capture('clear');
  const cloudy = await capture('cloudy');
  assert.notDeepEqual(cloudy.pixels, clear.pixels, 'clouds relight a stationary view');
  const rain = await capture('light_rain');
  assert.ok(rain.weather.rain_instances > 0, 'rain is visible immediately');
  assert.notDeepEqual(rain.pixels, cloudy.pixels);
  const poolView = { camera: 'woodland', width: 60 };
  const pools = await capture('rain', poolView);
  const poolsRepeated = await capture('rain', poolView);
  assert.deepEqual(poolsRepeated.pixels, pools.pixels, 'a settled pause does not freeze or erase the reflection pass');
  const mattePools = await capture('rain', { ...poolView, reflections: false });
  assert.notDeepEqual(pools.pixels, mattePools.pixels, 'the initial rain frame already contains actual reflected scenery');
  const restoredPools = await capture('rain', poolView);
  assert.deepEqual(restoredPools.pixels, pools.pixels, 'toggling reflections restores the same complete rain frame');
  await capture('rain', { ...poolView, pan_x: 2 });
  assert.deepEqual((await capture('rain', poolView)).pixels, pools.pixels, 'moving away and back preserves the reflected image');
  const fog = await capture('foggy');
  assert.equal(fog.weather.rain_instances, 0, 'fog does not retain stale raindrops');
  const snow = await capture('snowy');
  assert.ok(snow.weather.snow_instances > 0, 'snow appears without moving the camera');
  assert.equal(snow.weather.rain_instances, 0, 'snow removes rain');
  const bareSnow = await capture('snowy', { snow_cover: 0 });
  assert.notDeepEqual(bareSnow.pixels, snow.pixels, 'snow cover is independent of falling particles');
  const thawedPond = await capture('snowy', { camera: 'pond', width: 40, snow_cover: 0, ice_cover: 0 });
  const frozenPond = await capture('snowy', { camera: 'pond', width: 40, snow_cover: 0, ice_cover: .9 });
  assert.notDeepEqual(frozenPond.pixels, thawedPond.pixels, 'ice cover changes water independently of snow cover');
  assert.ok(Math.abs(frozenPond.weather.values.ice - .9) < .00001);
  const dry = await capture('clear');
  assert.deepEqual(dry.pixels, clear.pixels, 'clear restores the current dry frame exactly');
  assert.equal(dry.weather.snow_instances, 0, 'clear removes snowfall');
  assert.ok(dry.presentation_frame > clear.presentation_frame);
  const rain0 = await capture('light_rain');
  const rain1 = await capture('light_rain', { time: .25 });
  assert.notDeepEqual(rain0.pixels, rain1.pixels, 'stationary animation actually advances');
  const rewind = await capture('light_rain');
  assert.deepEqual(rewind.pixels, rain0.pixels, 'frozen weather remains deterministic');
  const rotated = await capture('light_rain', { azimuth: 135 });
  assert.notDeepEqual(rotated.pixels, rain0.pixels, 'weather retains dynamic sun direction');
  await capture('clear');
});
