const el = id => document.getElementById(id);
const query = new URLSearchParams(location.search);
const widthInput = el('width');
const WORLD_WIDTH = 786432;
const HALF_HEIGHT = WORLD_WIDTH / 8;
const viewport = el('viewport');
const ocean = () => el('scene').value === 'ocean';
const wrap = x => x - WORLD_WIDTH * Math.floor(x / WORLD_WIDTH + .5);
const clamp = (n, lo, hi) => Math.max(lo, Math.min(hi, n));
const pointers = new Map();
const CELL_PIXELS = 16;
const STREAM_WIDTH = 960;
const NATIVE_CELLS = STREAM_WIDTH / CELL_PIXELS;
// Reserve 5% on each edge to absorb a drag while the native view catches up.
// At close range keep one painted pixel per capture pixel at both sizes.
const OVERSCAN = 1.1;
function captureSize(width) {
  if (width <= NATIVE_CELLS) {
    const cells = Math.round((width <= 40 ? 40 : NATIVE_CELLS) * OVERSCAN);
    return { width: cells, frame_width: cells * CELL_PIXELS };
  }
  const margin = Math.min(OVERSCAN, worldMaximum() / width);
  return { width: width * margin, frame_width: Math.round(STREAM_WIDTH * margin / 8) * 8 };
}
const worldMinimum = () => el('scene').value === 'ocean' ? 40 : 16;
const worldMaximum = () => el('scene').value === 'ocean' ? WORLD_WIDTH : 10000;
el('climate').checked = query.get('climate') === 'on' || query.get('scene') === 'ocean';
let socket, metadata, displayed, timer, sweep, panTest;
function initialPan(key, limit) {
  const value = Number(query.get(key));
  return Number.isFinite(value) ? Math.max(-limit, Math.min(limit, value)) : 0;
}
let panX = initialPan('pan-x', 1600000), panY = initialPan('pan-y', 200000);
let sequence = 0, generation = 0, contentGeneration = 0, lastShown = 0, lastFrame = 0;
let lastFrameAt = 0;
let camera = query.get('camera') || 'island', time = 0, lastSent = 0;
const sentAt = new Map();
const firstVisibleAt = new Map();
el('roof-shadows').checked = query.get('roofs') !== 'off';
el('roof-shadows').onchange = () => change();
el('animate').checked = query.has('animate') ? query.get('animate') === 'on'
  : query.get('scene') !== 'ocean' && !matchMedia('(prefers-reduced-motion: reduce)').matches;

for (const id of ['width', 'scene', 'weather', 'azimuth', 'elevation', 'energy', 'colour', 'weather-strength', 'snow-cover', 'ice-cover', 'latitude', 'longitude', 'world-day', 'world-hour']) {
  if (query.has(id)) el(id).value = query.get(id);
}

function labels() {
  if (ocean()) {
    const origin = clamp(Math.round(-Number(el('latitude').value) * HALF_HEIGHT / 90), -HALF_HEIGHT, HALF_HEIGHT - 1);
    panX = wrap(panX);
    panY = clamp(panY, -HALF_HEIGHT - origin, HALF_HEIGHT - 1 - origin);
  }
  el('camera').value = camera;
  el('camera').disabled = el('scene').value === 'ocean';
  el('roof-shadows').disabled = el('scene').value === 'ocean';
  widthInput.min = worldMinimum();
  widthInput.max = worldMaximum();
  for (const id of ['azimuth','elevation','energy','colour']) el(id).disabled = el('climate').checked;
  el('weather-strength').disabled = el('weather').value === 'auto';
  el('snow-cover').disabled = el('weather').value !== 'snowy';
  el('ice-cover').disabled = el('weather').value !== 'snowy';
  el('azimuth-value').textContent = Number(el('azimuth').value).toFixed(0) + '°';
  el('elevation-value').textContent = Number(el('elevation').value).toFixed(1) + '°';
  el('zoom').value = Math.log(Number(widthInput.value) / worldMinimum()) / Math.log(worldMaximum() / worldMinimum());
}

function pixelFit() {
  const cells = viewport.clientWidth * devicePixelRatio / CELL_PIXELS;
  const min = Math.max(1, Math.ceil(cells / NATIVE_CELLS));
  const max = Math.floor(cells / worldMinimum());
  if (min > max) return null;
  const scale = clamp(Math.round(cells / Number(widthInput.value)), min, max);
  return { width: Number((cells / scale).toFixed(3)), pitch: scale / devicePixelRatio };
}

function fitPixels() {
  const fit = pixelFit();
  if (!fit || pointers.size) return;
  stopSweep();
  stopPanTest();
  if (Number(widthInput.value) === fit.width) return;
  widthInput.value = fit.width;
  change(true);
}

function alignFrame() {
  // Keep enlarged artwork crisp. When the frame is smaller than its source
  // the browser must integrate the missing pixels, including mid-gesture.
  const matching = displayed?.scene === el('scene').value && displayed?.camera === camera;
  const scale = matching ? Math.max(1, displayed.request_width / Number(widthInput.value)) : 1;
  const width = viewport.clientWidth;
  const frame = el('frame');
  const fit = pixelFit();
  el('map-pixels').disabled = fit === null;
  // A retained frame from a closer zoom might not cover the fitted view.
  const fitted = matching && Number(widthInput.value) === fit?.width
    && displayed.request_width >= fit.width && frame.width === displayed.request_width * CELL_PIXELS;
  const cellPixels = fitted ? fit.pitch * CELL_PIXELS : width / Number(widthInput.value);
  const delta = (displayed?.pan_x || 0) - panX;
  // Position the enlarged frame in physical screen pixels. Leave the actual
  // camera continuous so small drags and zoom gestures retain their anchor.
  const screenOffset = (cells, span) => {
    const margin = Math.floor(span * (scale - 1) * devicePixelRatio / 2);
    const offset = Math.round(cells * cellPixels * devicePixelRatio);
    return clamp(offset, -margin, margin) / devicePixelRatio;
  };
  const x = matching ? screenOffset(ocean() ? wrap(delta) : delta, width) : 0;
  const y = matching ? screenOffset(displayed.pan_y - panY, viewport.clientHeight) : 0;
  // Fit the actual bitmap, including overscan. Scaling a percentage-sized
  // canvas first lets the browser round its two dimensions independently.
  frame.style.width = fitted ? `${frame.width * fit.pitch}px` : '';
  frame.style.height = fitted ? `${frame.height * fit.pitch}px` : '';
  const zoom = fitted ? 1 : scale;
  frame.style.imageRendering = !fitted && width * scale * devicePixelRatio < frame.width ? 'auto' : 'pixelated';
  frame.style.transform = x || y ? `translate(${x}px, ${y}px) scale(${zoom})` : `scale(${zoom})`;
}
window.addEventListener('resize', alignFrame);

function send() {
  timer = undefined;
  labels();
  if (socket?.readyState !== WebSocket.OPEN) return;
  lastSent = performance.now();
  advanceClock(lastSent);
  sentAt.set(++sequence, lastSent);
  for (const id of sentAt.keys()) {
    if (id < sequence - 100) { sentAt.delete(id); firstVisibleAt.delete(id); }
  }
  socket.send(JSON.stringify({
    id: sequence, view_generation: generation, content_generation: contentGeneration,
    scene: el('scene').value, camera, pan_x: panX, pan_y: panY,
    ...captureSize(Number(widthInput.value)),
    climate: el('climate').checked, latitude: Number(el('latitude').value), longitude: Number(el('longitude').value),
    world_day: Number(el('world-day').value), world_hour: Number(el('world-hour').value),
    weather: el('weather').value, weather_strength: Number(el('weather-strength').value),
    snow_cover: Number(el('snow-cover').value), ice_cover: Number(el('ice-cover').value), azimuth: Number(el('azimuth').value),
    elevation: Number(el('elevation').value), energy: Number(el('energy').value),
    colour: el('colour').value.slice(1), time, clouds: true, roofs: el('roof-shadows').checked,
    play: el('animate').checked && !el('orbit').checked && !document.hidden,
  }));
}

function queueSend(interval = 60) {
  // Leading throttle with a trailing latest request. A trailing debounce alone
  // never sent anything while a trackpad kept generating events every 16 ms.
  if (timer === undefined) timer = setTimeout(send, Math.max(0, interval - (performance.now() - lastSent)));
}

function change(sameScene = false, interval = 60) {
  generation++;
  if (!sameScene) contentGeneration++;
  labels();
  alignFrame();
  el('status').textContent = 'Updating view…';
  el('status').classList.add('loading');
  queueSend(interval);
}

function connect() {
  socket = new WebSocket(`ws://${location.hostname}:${query.get('ws-port') || 18781}`);
  socket.binaryType = 'arraybuffer';
  socket.onopen = () => { lastShown = 0; lastFrame = 0; el('error').textContent = ''; change(); };
  socket.onmessage = event => {
    if (typeof event.data === 'string') {
      metadata = JSON.parse(event.data);
      if (metadata.error) el('error').textContent = metadata.error;
      return;
    }
    const frame = metadata;
    const usable = () => frame.content_generation === contentGeneration && frame.id >= lastShown && frame.frame_sequence > lastFrame
      && frame.scene === el('scene').value && frame.camera === camera;
    if (!usable()) return;
    if (frame.format !== 'rgba8' || event.data.byteLength !== frame.width * frame.height * 4) return;
    const canvas = el('frame');
    if (canvas.width !== frame.width || canvas.height !== frame.height) {
      canvas.width = frame.width;
      canvas.height = frame.height;
    }
    canvas.getContext('2d', { alpha: false }).putImageData(
      new ImageData(new Uint8ClampedArray(event.data), frame.width, frame.height), 0, 0);
    lastShown = frame.id;
    lastFrame = frame.frame_sequence;
    lastFrameAt = performance.now();
    // Continue from the picture actually on screen when changing the
    // camera. Loading and asynchronous readback can lag the browser clock.
    if (frame.streaming && Number.isFinite(frame.animation_time)) {
      time = frame.animation_time;
      clockTick = lastFrameAt;
    }
    displayed = frame;
    alignFrame();
    const sent = sentAt.get(frame.id);
    if (sent !== undefined && !firstVisibleAt.has(frame.id)) firstVisibleAt.set(frame.id, performance.now() - sent);
    el('browser').textContent = firstVisibleAt.has(frame.id) ? firstVisibleAt.get(frame.id).toFixed(0) + ' ms' : '—';
    el('native').textContent = frame.native_coverage_msec < 16.7 ? 'Cached' : frame.native_coverage_msec.toFixed(0) + ' ms';
    el('coverage').textContent = frame.stats.overview.regional_preview ? 'Regional view' : 'Complete';
    const solar = frame.climate?.solar;
    const azimuth = solar ? solar.azimuth.toFixed(1) : frame.azimuth;
    const elevation = solar ? solar.elevation.toFixed(1) : frame.elevation;
    el('caption').textContent = `${frame.scene} · ${Number(widthInput.value).toLocaleString()} cells · ${frame.weather.preset} · sun ${azimuth}° / ${elevation}°`;
    el('status').textContent = frame.stage === 'settled' ? 'View ready · background demand settled'
      : frame.stage === 'transition' ? 'Blending detail and landscape…' : 'Full view ready · detail refining';
    if (frame.climate?.solar) {
      const c = frame.climate, sun = c.solar;
      el('climate-status').textContent = `${c.region_name} · ${c.name} · ${c.temperature_now.toFixed(1)}°C · ${sun.latitude.toFixed(1)}° latitude · ${sun.longitude.toFixed(1)}° longitude · local solar time ${sun.solar_hour.toFixed(1)}h · zone ${sun.zone_hours >= 0 ? '+' : ''}${sun.zone_hours}`;
    } else el('climate-status').textContent = '';
    el('status').classList.remove('loading');
  };
  socket.onclose = () => {
    el('status').textContent = 'Renderer disconnected · completed image retained';
    setTimeout(connect, 2500);
  };
  socket.onerror = () => { el('error').textContent = 'Waiting for the native renderer…'; };
}

function stopSweep() {
  clearInterval(sweep);
  sweep = undefined;
  el('sweep').textContent = 'Test zoom out';
}

function stopPanTest() {
  clearInterval(panTest);
  panTest = undefined;
  el('pan-test').textContent = 'Test fast pan';
}

function resetPan() {
  stopSweep();
  stopPanTest();
  pointers.clear();
  panX = panY = 0;
}

for (const button of document.querySelectorAll('[data-width]')) {
  button.onclick = () => {
    stopSweep();
    resetPan();
    const nextCamera = button.dataset.camera || 'island';
    const same = el('scene').value === button.dataset.scene && camera === nextCamera;
    if (!ocean() && button.dataset.scene === 'ocean') {
      el('climate').checked = true;
      el('weather').value = 'auto';
    }
    el('scene').value = button.dataset.scene;
    widthInput.value = button.dataset.width;
    camera = nextCamera;
    change(same);
  };
}
for (const id of ['width', 'scene', 'weather', 'azimuth', 'elevation', 'energy', 'colour', 'weather-strength', 'snow-cover', 'ice-cover', 'latitude', 'longitude', 'world-day', 'world-hour']) {
  el(id).oninput = () => {
    if (id === 'width' || id === 'scene') stopSweep();
    if (id === 'scene') {
      resetPan();
      if (ocean()) {
        widthInput.value = Math.max(1500, Number(widthInput.value));
        el('climate').checked = true;
        el('weather').value = 'auto';
      } else widthInput.value = Math.min(worldMaximum(), Number(widthInput.value));
    }
    change(id !== 'scene');
  };
}
widthInput.onchange = () => {
  const width = Number(widthInput.value);
  const valid = clamp(width, worldMinimum(), worldMaximum());
  if (valid !== width) {
    widthInput.value = valid;
    change(true);
  }
};
el('camera').oninput = () => {
  stopSweep();
  resetPan();
  const same = camera === el('camera').value;
  camera = el('camera').value;
  change(same);
};
el('zoom').oninput = () => {
  stopSweep();
  widthInput.value = (worldMinimum() * (worldMaximum() / worldMinimum()) ** Number(el('zoom').value)).toFixed(2);
  change(true);
};
// Transform the retained frame immediately. Keep the same geographic point
// under the cursor (or moving two-finger midpoint) until a new frame arrives.
function navigate(factor, from, to = from) {
  if (!Number.isFinite(factor) || factor <= 0) return;
  stopSweep();
  stopPanTest();
  const width = Number(widthInput.value);
  const next = factor === 1 ? width : Number(clamp(width * factor, worldMinimum(), worldMaximum()).toFixed(2));
  if (width === next && from.x === to.x && from.y === to.y) return;
  panX += (from.x * width - to.x * next) / viewport.clientWidth;
  panY += (from.y * width - to.y * next) / viewport.clientWidth;
  widthInput.value = next;
  change(true, 1000 / 30);
}
function localPoint(event) {
  const rect = viewport.getBoundingClientRect();
  return { x: event.clientX - rect.left - rect.width / 2, y: event.clientY - rect.top - rect.height / 2 };
}
viewport.addEventListener('wheel', event => {
  event.preventDefault();
  if (pointers.size) return;
  const unit = event.deltaMode === 1 ? 32 : event.deltaMode === 2 ? viewport.clientHeight : 1;
  const delta = event.deltaY * unit * (event.ctrlKey ? .008 : .0015);
  navigate(Math.exp(clamp(delta, -.55, .55)), localPoint(event));
}, { passive: false });
viewport.addEventListener('dblclick', event => {
  if (event.button === 0) navigate(event.shiftKey ? 2 : .5, localPoint(event));
});
function home() {
  resetPan();
  if (ocean()) {
    el('latitude').value = 0;
    el('longitude').value = 0;
  }
  widthInput.value = ocean() ? WORLD_WIDTH : 200;
  change(true);
}
const center = {x:0, y:0};
el('map-home').onclick = home;
el('map-pixels').onclick = fitPixels;
el('map-in').onclick = () => navigate(.5, center);
el('map-out').onclick = () => navigate(2, center);
viewport.addEventListener('keydown', event => {
  if (event.ctrlKey || event.metaKey || event.altKey || pointers.size) return;
  const direction = {ArrowLeft:[-1,0], ArrowRight:[1,0], ArrowUp:[0,-1], ArrowDown:[0,1]}[event.key];
  if (direction) {
    const distance = viewport.clientWidth * (event.shiftKey ? .25 : .06);
    navigate(1, {x:direction[0]*distance, y:direction[1]*distance}, center);
  } else if (event.key === '+' || event.key === '=') navigate(1 / 1.3, center);
  else if (event.key === '-') navigate(1.3, center);
  else if (!event.shiftKey && event.key.toLowerCase() === 'p' && !event.repeat) fitPixels();
  else if (event.key === 'Home') home();
  else return;
  event.preventDefault();
});
el('sweep').onclick = () => {
  if (sweep !== undefined) { stopSweep(); return; }
  const same = el('scene').value === 'island' && camera === 'island';
  resetPan();
  el('scene').value = 'island';
  camera = 'island';
  widthInput.value = 60;
  change(same);
  const began = performance.now();
  el('sweep').textContent = 'Stop zoom test';
  sweep = setInterval(() => {
    const t = Math.min(1, (performance.now() - began) / 5000);
    widthInput.value = (60 * (1000 / 60) ** t).toFixed(2);
    change(true);
    if (t === 1) stopSweep();
  }, 80);
};
function gesture() {
  const [a, b] = pointers.values();
  if (!b) return { ...a, distance:1 };
  return { x:(a.x+b.x)/2, y:(a.y+b.y)/2, distance:Math.max(1, Math.hypot(a.x-b.x, a.y-b.y)) };
}
viewport.addEventListener('pointerdown', event => {
  if ((event.button !== 0 && event.button !== 1) || pointers.size >= 2) return;
  stopPanTest();
  stopSweep();
  viewport.focus({preventScroll:true});
  viewport.setPointerCapture(event.pointerId);
  pointers.set(event.pointerId, localPoint(event));
});
viewport.addEventListener('pointermove', event => {
  if (!pointers.has(event.pointerId)) return;
  const before = gesture();
  pointers.set(event.pointerId, localPoint(event));
  const after = gesture();
  navigate(before.distance / after.distance, before, after);
});
for (const event of ['pointerup', 'pointercancel', 'lostpointercapture']) {
  viewport.addEventListener(event, e => pointers.delete(e.pointerId));
}
window.addEventListener('blur', () => pointers.clear());
el('pan-test').onclick = () => {
  if (panTest !== undefined) { stopPanTest(); return; }
  stopSweep();
  const same = el('scene').value === 'island' && camera === 'island';
  el('scene').value = 'island';
  camera = 'island';
  widthInput.value = 60;
  panX = -125;
  panY = -10;
  change(same);
  const began = performance.now();
  el('pan-test').textContent = 'Stop pan test';
  panTest = setInterval(() => {
    const t = Math.min(1, (performance.now() - began) / 2200);
    panX = -125 + 270 * t;
    change(true);
    if (t === 1) stopPanTest();
  }, 60);
};
const playbackInterval = 1000 / 24;
let clockTick = performance.now(), orbitRemainder = 0;
let clockVisible = !document.hidden;
function advanceClock(now) {
  const elapsed = (now - clockTick) / 1000;
  clockTick = now;
  if (!clockVisible) return;
  if (el('animate').checked) time += elapsed;
  if (el('orbit').checked) {
    orbitRemainder += 4 * elapsed;
    const degrees = Math.floor(orbitRemainder);
    orbitRemainder -= degrees;
    if (degrees) el('azimuth').value = (Number(el('azimuth').value) + degrees) % 360;
  }
}
document.addEventListener('visibilitychange', () => {
  advanceClock(performance.now());
  clockVisible = !document.hidden;
  // Visibility can change before the first playback frame even arrives.
  if (el('animate').checked && !el('orbit').checked) change(true, 0);
});
el('animate').onchange = () => change(true);
el('orbit').onchange = () => change(true);
setInterval(() => {
  const now = performance.now();
  advanceClock(now);
  if (document.hidden) return;
  if (displayed?.streaming && displayed.view_generation === generation && now - lastFrameAt < 1000) return;
  // Let an outstanding capture arrive first, including while chunks load.
  // Camera and control input can still supersede it immediately.
  if ((el('animate').checked || el('orbit').checked) && lastShown === sequence) queueSend(playbackInterval);
}, playbackInterval);
labels();
connect();

el('climate').onchange = () => change();
el('world-band').onclick = () => {
  resetPan(); el('scene').value='ocean'; widthInput.value=WORLD_WIDTH; el('weather').value='auto'; el('latitude').value=0; el('longitude').value=0; el('climate').checked=true; change();
};
const regionalSettings = new Map();
const regionalFields = ['weather','weather-strength','snow-cover','ice-cover','world-day','world-hour'];
let activeRegion = query.get('latitude') || '45';
for (const button of document.querySelectorAll('[data-latitude]')) button.onclick = () => {
  regionalSettings.set(activeRegion,Object.fromEntries(regionalFields.map(id=>[id,el(id).value])));
  resetPan(); const lat=Number(button.dataset.latitude); el('scene').value='island';
  widthInput.value=80; camera='woodland'; el('latitude').value=lat; el('longitude').value=lat===25?-40:0; el('climate').checked=true;
  activeRegion=String(lat);
  const saved=regionalSettings.get(activeRegion);
  if (saved) for (const id of regionalFields) el(id).value=saved[id];
  else { el('weather').value='auto'; el('world-day').value=24; el('world-hour').value=lat===25?14.7:12; }
  change();
};
el('polar-sea').onclick=()=>{
  resetPan(); el('scene').value='ocean'; widthInput.value=3000; el('latitude').value=84;
  el('longitude').value=0; el('climate').checked=true; el('weather').value='auto';
  el('world-day').value=24; change();
};
for (const [id,step] of [['west',-30],['east',30]]) el(id).onclick = () => {
  resetPan(); el('longitude').value=((Number(el('longitude').value)+step+540)%360)-180; change();
};
