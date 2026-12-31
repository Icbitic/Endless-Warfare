# Performance and validation

## Runtime budgets

`WorldRenderer` schedules immutable chunk jobs and bounds visible dependencies.
`FoliageViewport` owns GPU resources and the detailed native render grid.
`LandscapeOverview` handles views that exceed detail residency or become too
small to read. Overview maps are bounded by screen coverage; they do not create
millions of simulation cells. See [architecture](ARCHITECTURE.md) and
[foliage](FOLIAGE_RENDERING.md) for ownership and scale rules.

Palette work uses the required native kernel and coalesces to the latest light
direction. Shared palette textures update existing chunks. Native receiver and
cloud caches batch repeated calculations; sun energy, tint, shadows, water and
weather remain dynamic. Simple props share atlases, batches and casters.
Batched trees and props leave their individual catalogue materials idle.
A material used on its own receives the current light, wind and weather
before its first draw, then shares subsequent updates. Shadow casters
continue to follow the directional light grid separately.
Disabled volumetric lighting allocates no FogVolume or fog material.

Lamp and hearth transport runs on a chunk job when the floor layout changes.
The two reflected light bands use existing space in the habitat field.
See [object lighting](OBJECT_LIGHTING.md) for native indoor light transport.

## Zoom coverage

The Rust gateway supplies [multiresolution pages](TERRAIN_GENERATION.md).
A single survey at 256 metres per sample supplies every world zoom level.
Its 6,144 × 1,536 grid wraps at the date line and shares a 1,536 × 384
depth field with regional maps. The client packs sparse 16-metre coastal
samples into a separate texture and uses the same contour through each
wide zoom. Mip levels integrate land coverage as islands shrink on screen.
A survey uses at most three of the five outstanding requests so interactive
traffic can still proceed.

For the default standalone world, the server prepares a compressed atlas at
build time. A single worker loads the depth field and 576 survey pages from
the local cache or package. It checks the seed, geography, generator,
protocol, address, size and digest. A missing depth field does not invalidate
the coast pages. The main thread requests only absent or damaged records
from the gateway. Changing worlds cancels the old survey before publication.
The package also contains the archipelago name directory. It is fetched
when labels come into range. The directory and its priorities are stable
across zoom levels. The client draws the names and symbols locally.

A regional page lists permanent sites over 4,096 metres. The closer page
covers 2,048 metres and includes camps. A shared, bounded cache stores the
marks from each island so an overlapping page or a change of scale can
reuse the result without generating the entire island again. At either
scale the server can skip islands whose settlement roll is below the
minimum. Previously occupied islands retain their saved rules.

The client requests up to five geographic pages at a time. A drag uses one
spare slot for the first missing page along its leading edge. A replacement
regional sheet extends up to a quarter screen in the direction of travel.
A 48 MiB memory cache bounds the raw geographic data independently of
mesh and texture budgets.
A job retains completed pages until its viewport is ready for publication.
The archive reader keeps its pages separate from the camera cache. Once the
world chart is visible, regional views reuse its depth texture.
At strides 4 and 8 the renderer keeps the sampled depth grid alongside
the coastal mask so depths beyond the mask's 256-unit range still affect
the water color.

At a fixed zoom the visible part of a detailed survey stays in world
coordinates at full strength. Only edges that run out of samples blend
into the resident map, over at most 96 screen pixels. During a zoom the
outgoing level can still fade to a wider survey when coverage drops below
84% on either axis.

At island scales the renderer can start a survey half a screen before
the edge. It projects 40 frames of motion, keeping the trailing edge at
or behind the camera centre. Chart margins are at most 384 × 192 cells.
Predicted sheets include their own guard and skip extra page alignment.
A pan trims the margin
across the direction of movement. One speculative page can download
while workers paint a completed survey. If the camera outruns an upload, a partial result can replace the
current sheet when it covers the centre and improves the visible area.
The GPU skips the atlas under opaque parts of a sheet, allowing space
for the entire edge fade.

The closest nautical sheets combine the surveyed heights with four-cell
plots of woodland and sand. A cropped RGBA8 plan stores paths, floors,
walls and roof cover separately at one texel per cell. The local sheet
uses neither a tree atlas nor the detailed terrain, furnishing and shadow
passes. Moving the map query without changing the returned edits preserves
the cache. The destination halo waits for a pause in the same cell.

The magnified atlas shares the chart's water palette and sun. Near the
coast it interpolates the signed 16 m survey with monotone cubics to round isolated vertices without adding
land between submerged samples. Water depth uses the physical distance to
shore. Only the ink stroke uses the screen-space gradient.
Adjacent scales overlap by 4% on either side of the nominal switch point.
The next survey can load during a fade. Reversing that fade reuses both sheets
with their current contributions to the image.
Near a zoom threshold, an idle connection can request one page at a time
from the next wider level while stationary or the next finer level on
approach. This never requests speculative gameplay chunks.
The overview reports a settled view only when the requested scale covers
the screen. A wheel reversal cancels a redundant expansion.

Adjacent surveys interpolate their signed distances to sea level before
the shader strokes the shoreline. This keeps one line through the handoff.
Between 16 and 40 km the chart gradually adopts the global depth and relief
data. Beyond 40 km a landscape viewport can draw directly from the atlas.
The local graphics test `chart_zoom_test` pauses page delivery, checks the
island and the water channel, measures the ink across the south beach and
compares the returned frame with the starting frame. It also pauses just
past a page edge with a coarser chart cached, reverses an active fade, and
compares water colors during stalled drags with the completed island views.
It checks for abrupt bands in a shallow channel before local pages arrive.

The local chart reuses the same survey across zooms within each sample
spacing. `chart_zoom_test` checks the close street plan, the absence of a
duplicate district texture and the pixels after a short wheel reversal.
Intersecting jobs can finish across a continuous zoom. Cancellation invalidates
obsolete publication; worker-owned snapshots and native resources remain valid
until their task finishes. Partial coverage is reported separately from a
finished exact map.

Close views allocate one quarter or one half of the screen in each
dimension, plus space for camera motion. As the camera pulls back the
raster grows in three steps, covering about 80%, 100% and 120% of the
screen at native density. Small reversals around 1× use the spare rows of
the middle allocation. All three share one reflection sampling pitch.
Above 1.2 source pixels per logical screen pixel, the raster steps to
a stride of 1.5 and turns off multisampling. This band keeps the largest
target throughout. Shrinking the scene and mirror for a few frames around
the sampling change caused another allocation on the return trip. At a
stride of two or more the target fits the screen plus padding. The
projected shadow grid stays anchored in the world.

During streamed navigation gameplay fades directly to the nautical chart
at 200 cells across. Zooming back inside 188 cells restores the native view.
The fade takes 240 ms and respects a quick reversal. Resident meshes can
follow the first wheel step up to 240 cells while the chart takes over.
Larger jumps feather the last native crop where it ends inside the screen.
Editing and finite worlds keep their screen and chunk-budget blend.
Finite terrain samples reuse a bounded 16 MiB chunk-image cache. `landscape_transition_test`
verifies actual image composition, return handoff and live wide-view lighting.

Chunk readiness never changes the global scale blend. The landscape remains
under transparent native gaps, and newly uploaded chunks reveal locally over
160 ms after their initial receiver bindings are ready. The blend follows elapsed time. Native demand
stays active for one second at the wide endpoint. A quick reversal of the
wheel keeps the same working set. `zoom_responsiveness_test` exercises cold continuous zooms and pans without
waiting for every intermediate scale to finish.

The unresolved frontier feathers over six logical cells and includes diagonal
neighbours. The fade radius is less than half the chunk width, so only the
two nearest edges and their shared corner can affect any one pixel. The
shader fetches those neighbours only within reach of the fade. Its mask
stays on the native world grid.
Fully resident close views bypass this mask and preserve their exact pixels.
`streaming_boundary_test` checks the actual GPU edge/corner ramp, monotonic
reveal, moving delayed-upload frames, live radiance on both representations
and exact recovery. `overview_raster_test` checks signed coordinates and
`landscape_overview_test` checks the lifetime of chunk snapshots.

The detail cache retains up to 384 completed chunks independently of the
96-chunk active working budget. Ordinary close views still admit at most 72
chunks including prefetch; increasing retention does not expand requests,
shadow submissions, workers or the zoom transition. The terrain snapshot cache
retains 768 chunks while subscription demand remains capped at 160. Recently
viewed chunks and immediate shadow/reflection contributors survive ahead of
speculative chunks. An additional 512 MiB estimated per-chunk payload budget
evicts hidden entries first; it accounts for packed geometry, fields and the
three receiver textures. Shared artwork, driver overhead and required active
contributors are outside that estimate, so it is not a total GPU memory cap.

Hidden retained chunks preserve their geometry, completed reveal and receiver
textures, but suspend receiving recomputation, per-chunk uniform updates and
camera-origin adjustments. Reactivation applies the latest changed uniforms
and transform once. A daylight change of 0.4 degrees starts an update of
the internal tree receivers across at most 24 frames. A quick camera return
joins this queue, retaining the previous lighting field until the new one
is submitted. The foliage pass resolves the queue after camera visibility,
before drawing. On a jump the island that just went out of view keeps its
own light. Each returning chunk is compared with its own last submitted
sun. A difference of a degree or more refreshes that chunk in the same
draw, even if the gradual daylight budget is already full.

The live sky samples the current location five times per second. Moving one
chunk or farther, changing controls or using a fixed time at a new location
samples immediately. Clouds, water, wind and the weather blend still move
each frame. At wide zooms the scenery reflected in the water can be reused
for 50 ms, or 100 ms in distant views. Moving the reflection camera, changing
its light or adding geometry requests a new image immediately. Close views
keep full-rate reflections.

`lightloom_temporal_budget_test` compares settled and immediate lighting
and checks the work submitted on the first frame. Existing
visible-first admission and movement lookahead retain the full shadow/reflection
working set; offscreen contributors are not hidden merely because their roots
fall outside the camera. Replacing an edited chunk still starts a new reveal.
`nearby_residency_test` exercises independent budgets, memory-pressure eviction,
GPU-node reuse, reveal preservation and authoritative edits after a return.
`lightloom_receiver_cache_test` checks that dormant receivers issue no sun
updates, resume without geometry changes and match live receiving pixels.
Native rectangular packing also caches larger tropical and conifer sprites.
Three full-precision distances and two normalized 16-bit visibility weights
cost 16 bytes per painted texel, plus padding in the last row. The shader
reconstructs each probe from its fitted centroid and the fixed camera ray.
A cache row holds up to 512 pixels. The retention budget counts all three
images including up to 511 padding slots in the last row, even for hidden
chunks. The two compute passes share a temporary buffer sized to the
largest request seen so far. The worker places both upright and reflected
instances in the same cache layout.
Mixed biome tests compare the cache with direct receiving at high and low sun.

After admission, visible chunks and their immediate contributors precede the
speculative movement corridor in both mesh and terrain dependency order. The
admitted sets and their budgets stay fixed. Their mesh tasks use normal worker
priority; speculative tasks retain low priority. This keeps overview prewarming
from restricting visible builds to the engine's background worker allowance.
Within that halo, distance to the actual camera bounds determines priority.
Jumps exceeding the current view span (bounded to 32–512 cells) reset movement
prediction; ordinary continuous travel retains directional lookahead. A close
camera jump therefore warms the new surroundings rather than a long corridor.
A stationary view requests its visible chunks and one ring of neighbouring
meshes. The terrain required by their snapshots extends one more ring. A
moving camera adds a corridor extending up to four chunks ahead. A jump
drops that prediction so the old travel direction cannot fill the queue.

Two concurrent chunk jobs share the engine pool. The standalone build also
limits that pool to two workers. At the default 1,000-instance culling
threshold, Godot could queue a visibility check behind both chunk jobs and
wait for them to finish before presenting the frame. The project uses
16,384 instances as the threshold so ordinary stands can be culled directly.
This leaves the drawn set and the shadow and reflection layers unchanged.

Chunk preparation has four stages. A worker builds the tiles, places
plants, fills lighting and habitat fields, then assembles the objects
and shadows. Each stage admits one chunk at a time. Two chunks can
occupy different stages concurrently, with no nested locks or waits
in the camera loop. This avoids a Godot 4.8 race when two workers first
execute the same dynamically typed operation. `island_details_test`
starts two cold jobs on separate snapshots and compares their meshes,
grass, contact occlusion, ground fields and shadow casters.

The island uses a directional sun and paints room lighting into a terrain
field. Direct light, bounced light and window placement reuse the worker's
existing island layer masks. The native kernel handles the fourteen steps of
light transport in one call per connected floor field. Camera movement and
flame flicker reuse the result. Forward+ reserves 32 clustered elements per
view for positional lights,
reflection probes and decals. Revisit this setting before adding large numbers
of these nodes. The directional sun and the reflection camera do not use
those slots.

Each ground cell retains 16×16 material values. On open ground, one RGBA
texel packs four consecutive values. Where a roof crosses the chunk or its
margin, the three extra channels hold rain shelter, rounded snow coverage
and edge direction. Slope, pooling and indoor lighting rows retain their
original channels in both layouts. Longer native steps along the edges of
adjacent fields are compiled once by `TerrainTransitionMasks.for_ground()`.
The shore, floor, mud and path atlases keep their own edge pixels.

A provisional survey can cover a new view while the street plan loads.
Close pages use the same signed island and pond heights as gameplay
chunks. Distant pages aggregate the server's regional survey. Small finite
islands retain a whole-island map so a fast local pan cannot leave its guard
and expose a rectangle of sea. Provisional coverage preserves authoritative
tile overrides and remains separate from simulation state. Returning to detail
restores ordinary chunk interest and rendering.

The signed height encoding preserves land/water classification through the
float-to-RGBA8 conversion, including shallow positive heights and reclaimed
land. `overview_coverage_test` compares provisional classification
with actual generated cells. `overview_architecture_test` checks building edits.
`streaming_geography_test` captures a cross-island jump with slow uploads.

Native extension resource construction is guarded for worker use. The native
build disables godot-cpp hot reload to avoid shared thread-binding lifetime
races. Worker stress and raster/reference parity checks protect these rules.

## Local streaming measurements

These local runs used an Apple M2, Godot 4.8 with Metal, two Godot
workers and release Rust services with PostgreSQL. Each result describes
one run unless stated otherwise. Display sync, other applications and latency
affect the frame times.

### Multiplayer and recovery

The test ran two gateways and three simulation hosts over
loopback TLS. After reconnecting, the client panned for 120 frames per width in
a 1,280 × 800 window as the client streamed pages in the background. The test
also reversed the zoom between 1,240 and 1,550 cells, checking coverage
on each frame before the 1,400-cell sample. Three independent runs used a
120 FPS cap with display synchronization disabled. The normal game retains
its original 60 FPS limit. The last two columns show the worst 99th
percentile of the three runs and the total number of frames above budget.

| Width in cells | Average FPS per run | Slowest p99 (ms) | Frames over 16.67 ms |
| ---: | ---: | ---: | ---: |
| 64 | 120.0 / 120.1 / 119.4 | 12.45 | 0 of 360 |
| 400 | 120.8 / 120.4 / 120.9 | 9.91 | 0 of 360 |
| 1,200 | 120.9 / 120.6 / 102.5 | 33.36 | 8 of 360 |
| 1,400 | 120.8 / 120.7 / 116.1 | 18.34 | 2 of 360 |
| 6,000 | 120.6 / 120.5 / 119.4 | 10.83 | 0 of 360 |
| 120,000 | 120.3 / 120.2 / 117.4 | 12.68 | 1 of 360 |

The three sweeps recorded 11 of 2,160 frames over budget.
The final run also measured loading separately.
A cold jump took 0.48 s for visible terrain and 0.89 s through mesh readiness.
Before reconnecting, the first map probe received 1.85 MB in encoded page
payloads. After reconnecting the camera sweep used 13.55 MB and recorded
734 page cache hits. The byte counts measure Base64 page data.
JSON envelopes, TLS, gameplay chunks and other traffic are excluded.

### Nautical chart

The seed 18 chart benchmark used one private host on an Apple M2 and a 1,600 × 1,000
window with a 1,280 × 800 canvas. The client waited for global coverage,
then timed seven routes at a 120 FPS cap, excluding 140 warmup frames per
route. A fresh connection took 29.12 s and transferred 19.30 MB
of page data. Reusing the archive took 3.67 s and 0.50 MB. The default
standalone world ships with its own prebuilt survey.

The fresh run preceded the additional zoom-in prefetch. The cached run
includes it. These are individual runs, not a measure of the speedup.

| Route | Frames | First run FPS | Cached FPS | Cached 99th percentile (ms) |
| --- | ---: | ---: | ---: | ---: |
| Fixed | 480 | 120.0 | 119.9 | 11.73 |
| Whole world | 800 | 120.0 | 119.1 | 12.59 |
| Wrap and zoom | 540 | 120.0 | 120.0 | 10.17 |
| Harbour zoom | 520 | 119.5 | 120.0 | 11.75 |
| Island sweep | 420 | 120.0 | 120.0 | 10.26 |
| Local refinement | 420 | 119.2 | 118.9 | 14.07 |
| Harbour drag | 275 | 120.1 | 116.6 | 26.85 |

Both passes kept map coverage on every measured frame. Of 3,455 frames
per pass, 7 exceeded 16.67 ms with a fresh archive and 10 with a cached one.
The harbour drag primes the 5.2 km and 2.6 km views before crossing a page
edge at fixed zoom. Both passes held 8 m samples for all 275 frames.
The benchmark now also drags at widths of 860 m and 520 m. It fails if
a drag switches scale, loses the detailed centre or fades the entire
sheet, or if any route loses coverage.

The optional fast pan runs six widths from 210 to 860 cells in daylight.
Each route moves 20 logical pixels per rendered frame and reverses twice.
The JSON includes actual window size, page traffic, coverage and frame
times. Check the reported size because the desktop can limit window height.

A paired M2 run used a 3420 × 1928 Metal window, a 1280 × 800 canvas,
two Godot workers and a 120 FPS limit. This comparison used the default
world clock, a warm global atlas and the same seed 18 harbour for both
passes. Each 252-frame pan followed the fast route. The widths below are
in traversal order. Frame times include the draw.

| Cells across | Before FPS | After FPS | Before p95 ms | After p95 ms |
| ---: | ---: | ---: | ---: | ---: |
| 520 | 78.4 | 93.0 | 21.05 | 13.67 |
| 860 | 61.5 | 93.1 | 24.89 | 17.19 |
| 360 | 74.2 | 84.2 | 20.82 | 18.51 |
| 290 | 16.2 | 83.0 | 116.98 | 14.87 |
| 210 | 50.1 | 107.1 | 39.71 | 10.42 |
| 130 | 53.4 | 57.6 | 32.65 | 41.77 |

At 290 cells the count above 16.67 ms fell from 251 to 7. The final
130-cell route is a close-up control. It uses native terrain and its
slowest frames got longer. The preceding 210-cell route now uses the map
and no longer primes the same set of native chunks. The daytime benchmark
also exercises 248 cells and reports misses separately from throughput.

### Local island views

The seven [history locations](TERRAIN_GENERATION.md) use real seed 12345
terrain at a width of 60 cells. The uncapped benchmark draws to a
1,600 × 1,000 viewport in clear weather at 14:00, with a fixed sun.
Timing starts after initial loading and readback. The camera pans in a
figure eight. This includes building any further meshes the pan brings
into range. The client reads the terrain locally, without network traffic.

| Location | Stationary FPS | Moving FPS | Moving 99th percentile (ms) |
| --- | ---: | ---: | ---: |
| Mine | 223.9 | 212.9 | 9.66 |
| Orchard | 182.6 | 167.6 | 13.87 |
| Storm | 235.9 | 222.4 | 9.31 |
| Caldera | 218.0 | 200.7 | 10.05 |
| Sanctuary | 148.0 | 141.7 | 15.01 |
| Wild | 211.5 | 198.7 | 9.67 |
| Port | 189.9 | 143.6 | 48.18 |

In total 8 of 3,360 frames exceeded 16.67 ms. The slowest
measured frame took 103.90 ms at the port. A longer repeat of the port,
sanctuary and orchard routes used 1,440 stationary and 1,440 moving frames
per location. Every frame at the port finished within budget on that run.
The longest frame was 103.94 ms with the camera stationary at the orchard.
Moving p99 times were 7.53, 14.75 and 9.16 ms respectively. The average
rates leave headroom for 60 FPS, with occasional stalls during these tests.

To investigate those stalls, a further run timed the update and draw
steps separately for 1,720 frames per view and camera mode. The longest
frame was 245 ms at the stationary orchard. The mesh count stayed at 20
and 229 ms elapsed inside the forced draw. The native viewport reported
6.6 ms of GPU time. That measurement covers one viewport and can lag the
current frame. It does not explain the full delay. The history benchmark
now reports `meshes_built` for each sample to distinguish stationary
stalls from frames that include new geometry.

At 07:30 in rain the camera moved past four buildings with windows at a
width of 42 cells. The moving averages ranged from 250 to 292 FPS. All
1,920 stationary and moving frames finished within 16.67 ms.

### Daylight in the packaged scenes

The hidden Metal harness loaded the standalone resource pack and native
framework, then connected to two local simulation hosts. At six locations
the images at 07:30, 13:15, 16:30 and 21:00 matched the development
client's 24 PNGs byte for byte. A moving test used **Play day** while
panning and zooming between 29 and 43 cells. With a 90 FPS limit, the
six averages ranged from 88.7 to 90.0 FPS. Coverage was complete for
2,520 frames. Of these, 41 exceeded 16.67 ms and the longest took 49 ms.

### Travel between settlements

A separate live client visited one hall per tradition on seed 12345.
Four sessions of 32 jumps each used two local simulation hosts, a
1,280 × 800 view, a 29-cell span and a 100 FPS cap. Times start when
the console moves the camera. Visible detail requires terrain and meshes
for the whole view, a fully faded overview and a ready native output.
The renderer can still be working on neighbouring chunks at that point.

| Milestone | Median | 95th percentile | Slowest |
| --- | ---: | ---: | ---: |
| Visible terrain received | 207 ms | 360 ms | 505 ms |
| First mesh installed | 292 ms | 467 ms | 592 ms |
| Visible detail ready | 561 ms | 872 ms | 1,031 ms |
| Renderer idle | 626 ms | 1,108 ms | 1,708 ms |

During these jumps, 76 of 8,649 frames exceeded 16.67 ms. The longest
frame took 195 ms. An earlier pass capturing four lighting conditions
at each stop measured up to 3.02 s to idle. That pass did not time
visible detail separately.

### Run the benchmarks

For the repeatable streaming and rendering tests, start with an empty output directory
for the chart and repeat the same command for the cached run.

```sh
python3 tools/test_cluster.py --tls --visual --fps 120
python3 tools/benchmark_chart.py --output builds/chart
python3 tools/benchmark_chart.py --output builds/fast-pan --fast-pan --resolution 3420x2138
python3 tools/macos_render.py histories builds/histories 240 60 clear 14.0
```

## Reproduce measurements

```sh
python3 tools/build_native.py
python3 tools/validate.py
python3 tools/validate.py --visual-only --visual-tests island_render_optimization_test lightloom_temporal_budget_test landscape_overview_test zoom_shadow_stability_test
python3 tools/preview.py
```

Headless CPU benchmarks live under `tools/benchmarks/`. Use the pinned engine
with `--headless --path . --script res://tools/benchmarks/benchmark_streaming.gd`
for chunk/water/foliage timings. Captures and machine-readable reports belong
under ignored `builds/`, never beside production source or authored artwork.

Measure cold and cached geography separately; report first visible coverage and
exact settlement independently. Record resolution, zoom width, camera, weather,
sun motion, backend and hardware. Native viewport FPS, 99th-percentile frame
time and browser image-delivery latency are different metrics. The loopback
preview streams native captures and does not itself establish game FPS.
During a drag the browser moves the last frame immediately and sends camera
requests at bounded intervals. At widths up to 60 cells, the preview captures
44 or 66 cells at 16 pixels per cell. Wider views keep the same 5% margin
on each edge until the capture reaches the world bounds. The browser clips
translation to the painted area and aligns it to physical screen pixels.
The camera keeps the full fractional movement and the cursor's zoom anchor.

In the preview, select **Pixel fit** or press **P** with the map focused.
This fits a whole number of screen pixels to each painted pixel while
keeping the camera centre. The canvas uses the full frame size, including
the drag margin, even in the narrow one-column layout. Fitting is available
when the screen can show at least the minimum view width and at most 60
cells at a whole scale. Scroll or pinch to return to free zoom.

The loopback transport sends RGBA8 pixels directly. Only one outgoing frame
can wait on the reader. Frame serials reject stale updates within a request.
Tabs share a single native viewport. A connected idle tab leaves playback
running at the 60 FPS target. A new request from that tab takes the camera
after the current view has delivered a settled frame. During a drag the
server finishes the frame in progress, then takes the latest camera position
from the same tab. Intermediate requests never queue up.
GPU readback and image transport remain extra preview costs, separate from
native game frame time. Active requests force a draw after 16 ms without a
completed frame, keeping minimized previews responsive when unchanged renderer
uniforms no longer trigger automatic redraws. Idle previews remain suspended.
The browser latency label retains the first complete-coverage image arrival
for each request; later refinement frames do not overwrite it with background
settlement time. The viewpoint selector can exercise nearby cache reuse while
leaving sun, weather and zoom controls live.
The fast-pan button exercises continuous streaming requests.

### Background checks on macOS

With `GODOT_BIN` pointing to the executable in the Apple Silicon Godot.app,
the web preview, visual suite and destination benchmark run off the desktop.
The preview uses a private temporary file to signal that the HTTP server
is still running. Ctrl-C closes the renderer. These two commands benchmark
weather and zoom on the same hidden Metal surface.

```sh
python3 tools/macos_render.py weather builds/weather-background 360 5 60,200,800 clear,cloudy,light_rain,rain,snowy,foggy
python3 tools/macos_render.py zoom builds/zoom-background
```

These use two worker threads and the dummy audio driver. A missing result,
a visible window or a focus change fails the check. Keep the live mode for
an interactive display where automatic draws can be observed.

### Native weather rendering

Use the pinned graphical engine to benchmark the production weather renderer:

```sh
godot --path . --minimized --resolution 960x600 --script res://tools/benchmarks/benchmark_weather.gd -- builds/weather-benchmark 360 5 60,200,800 clear,cloudy,light_rain,rain,snowy,foggy
```

The offscreen output is fixed at 1600×1000. Every view settles, warms for 60
frames, then measures at least the requested frame count and seconds. Sunlight,
cloud shadows, puddle reflections and live weather animation remain enabled.
It disables VSync, the frame cap and automatic drawing, forcing one native draw
per sample. Timed samples exclude browser transport, image readback, server
simulation and chunk loading. These are renderer throughput measurements, not
display refresh or end-to-end gameplay guarantees.

Reports include mean/median/p99 frame times, throughput, draw calls, viewport
sizes, weather instance counts and render CPU timings. Per-viewport GPU timings
are null when the backend supplies no nonzero measurements; they must not be
interpreted as zero GPU cost. Optional developer ablations isolate surface
weather, reflection and particle costs. A supplied source snapshot can select
reference shaders in the same process for paired, reversed-order comparisons;
production does not carry the retired implementation or depend on snapshots.

### Camera motion

Each cell spans eight world units and 16 painted pixels. For the island
renderer, measure the width of a cell in **physical** window pixels and
divide by 16 to get the magnification. At 1280 pixels across, widths of
80 and 40 cells give 1× and 2×. Scaling the window can change that ratio.

A stretched window can place physical 1× between the two largest native
targets. Only those windows get an intermediate crop sized to that scale.
For 1440×900 the stretch is 9/8 and the crop is 1536×960 instead of
1600×1024. The mirror keeps the same sampling interval. The camera still
moves on its original grid. In an unscaled 1280×800 window a sweep from
80 to 137 visible cells now changes the target dimensions once. The
island reflection test checks both cases and the reverse sweep.

The island compositor uses the same physical pixel scale on both axes.
It rounds the absolute camera position in display pixels, so changing the
local origin on a distant island leaves the image in place. Crops and
directly positioned previews keep their fractional offsets. At integer
magnification a one-pixel pan should translate the entire image by one
display pixel, including where a crop changes. The camera renderer test
checks a frozen scene, a stretched viewport and a distant origin. The shoreline test covers reflected trees on clear water.
Measure wind and moving light separately from translation.

Measure the 1280×800 production renderer in rain on equatorial island 99.
Use a graphical driver. Both modes write per-frame intervals and summary
statistics to `zoom.json` in the chosen output directory.

```sh
godot --path . --minimized --resolution 960x600 --script res://tools/benchmarks/benchmark_zoom.gd -- builds/zoom-live live
godot --path . --minimized --resolution 960x600 --script res://tools/benchmarks/benchmark_zoom.gd -- builds/zoom-forced forced
```

The live run waits for the end of each automatic draw. A window server can
still pace these frames even with VSync disabled. The forced run submits one
offscreen draw per process frame to measure throughput. Neither run includes
browser transport, disk writes, texture readbacks or network simulation in
the measured interval. Compare the same mode, device and viewport size.

The three paths repeat a dense forest zoom (206–234 cells),
zoom to the map and back (88–376), and pan through the forest at 40 cells.
Check the 95th and 99th percentiles alongside average FPS. Each sample records
the raster stride, target resizes, map blend weight and renderer CPU time.

### Destination loading

A wide camera paused on a destination for 120 ms requests one authoritative
terrain chunk and its eight neighbours. This data-only demand does not allocate
detail meshes or native viewports, and moving to another chunk cancels it.
Detailed demand takes over on zoom-in. Interest identity and revision are both
checked so switching the two demand sources cannot suppress a request.

Each overview worker receives its own dictionary of loaded chunks. Successive
jobs share read-only snapshots while the chunk instance and revision match.
A replacement at the same coordinates gets a fresh snapshot even if it has
the same revision. Unloaded chunks drop out on the next snapshot, and
binding a new world clears the cache. Older jobs retain their original data.
`landscape_overview_test` covers these transitions.

Habitat inputs, tree-count integrals, authored ground-mask packing and island
materialization run in the native kernel. Decoration queries reuse the same
worker-owned terrain, occupancy and tree fields. Light-independent height and
leaf-volume samples are computed together in native batches, retaining double
precision until the original Vector2/Vector4 conversion; lighting remains live.
Close-neighbour shadow compilation queries occupied rows in the original
y/x/layer order. Sprite preparation walks sparse roots in the original row
order. Completely open ocean skips shore decoration scans only when the full
data halo contains neither land nor freshwater. None of these paths changes
the authored pixels, root positions, geometry or light-dependent calculations.
`habitat_native_test` compares the original independent algorithm, signed remote
addresses, finite edges and every packed native ground pixel. The test covers visual habitat paint applied after terrain delivery.

Categorical ground materials, shoreline clearances and ruin/path proximity are
batched over each job's immutable halo. Sparse trail footprints evaluate the
original GDScript vector arithmetic only near their segments, preserving its
exact rounding before material and decoration thresholds. Repeated material
queries become direct grid lookups. `habitat_native_test` compares these inputs,
the outer-halo fallbacks, direct placement eligibility and all packed ground
pixels with the independent original algorithm.
The native mesh buffer batches the four-corner terrain stencil, atlas variant
and clipped-quad construction. It joins homogeneous interiors into rectangles.
Boundaries and clipped cells retain their individual quads. The material
samples the artwork in world coordinates so the pattern continues across
those rectangles. `terrain_mesh_native_test` checks the stencil against an
independent script loop at finite, signed and distant coordinates.
`terrain_render_test` compares the rendered results at fractional zooms.

Measure the real cold travel path with a fresh output directory:

```sh
python3 tools/benchmark_destination.py --output builds/destination-cold
python3 tools/benchmark_destination.py --output builds/destination-pause --pause-ms 1500
python3 tools/benchmark_destination.py --output builds/destination-no-prefetch --pause-ms 1500 --no-prefetch
```

The benchmark launches private PostgreSQL, a gateway, a simulation host and the
production Forward+ client. It selects an island destination in another region
in a separate process, then zooms out, moves there and zooms in. Reports separate
visible terrain arrival, native presentation readiness and all background work
settling. Native readiness includes the active prefetch chunks' receiver fades;
it is stricter than the time the first detailed objects become visible. No
browser transport is included. A new directory is required for each cold run.
With `--reference /absolute/path/detail.png`, the benchmark also measures the
first pixel-identical visible frame independently of off-screen completion.
The reference must use the same target, viewport, sun and animation settings.

The validator writes a result record and log for every check under
`builds/validation/`. It reports all failures rather than stopping after the
first outdated fixture. Pushes and pull requests check repository boundaries,
generated contracts and the Rust workspace against PostgreSQL. Manual runs of
**Correctness** also test headless Godot and a private multiplayer cluster.
Run graphics tests and frame-time benchmarks locally on the target hardware.

Historical timings and dated before/after galleries were archived during the
codebase consolidation. They are evidence for their original configurations,
rather than current performance promises. Rerun the maintained benchmarks after
changing renderer, generation, lighting or residency behavior.


## Static asset preparation

`python3 tools/export_art.py` updates native PNGs and prepares the binary mesh
resource when its inputs change. The game loads meshes, materials and CPU
batch arrays, then uploads them and handles lighting at runtime. Builds run
`python3 tools/export_art.py --check` to compare source and output fingerprints.
`baked_catalog_test` compares loaded surfaces with freshly prepared geometry
and checks material ownership between renderers.

Strategic map pages are independent of detailed terrain demand. Edits overlay
immutable server pages. Page caches have independent bounds.
Server revision checks avoid retransmitting unchanged map windows. Measure map
snapshot freshness separately from initial geographic coverage.
