# Native pixel weather

The map defaults to **clear**. `WorldRenderer.set_weather(preset, seconds,
amount)` selects `clear`, `cloudy`, `light_rain`, `rain`, `snowy`, or `foggy`; the default
transition lasts five seconds. `weather_preset` selects the initial inspector
setting. Weather currently changes presentation only, with no gameplay or
network simulation attached.

Geographical worlds normally use `WorldClimateController` for the local solar
direction, clock, temperature and accumulated snow/ice. `set_weather` selects an
independent manual weather override without disabling the biome or geographical
sun. Call `renderer.set_automatic_weather()` to resume climatic weather. Each
renderer owns its controller; changing a region's review weather cannot alter
another controller. The live preview retains separate weather/season settings
for each region button.

Automatic weather combines two travelling fronts with a seasonal rain belt.
Rain peaks near the equator twice a year. At 14° latitude, the wet months
follow local summer. Afternoon showers, dawn fog, windy mid-latitudes and
cold-season storms use the same periodic coordinates on both sides of the
longitude seam. Warm, humid rain can carry thin bands of mist. Presets
remain exact when selected manually. Front changes blend over four seconds.
The new rain signal never changes soil type, sun direction or geography.

```gdscript
renderer.set_weather("light_rain", 5.0)
renderer.set_weather("snowy", 5.0)
renderer.set_weather("foggy", 8.0, 0.75)
renderer.set_weather("clear", 5.0)
```

`WorldWeather` blends from the current appearance, including when interrupted.
Its multipliers apply to the existing sun colour, energy, ambient fill and wind;
solar direction and the player's base controls remain independent. Clear uses
identity multipliers and restores the exact dry render at a fixed clock.

When the camera teleports, the destination starts with its local weather,
including snow depth and sea ice. Normal camera travel and time changes
blend weather over four seconds. A manual weather selection remains in
effect until you return to automatic weather.

**L** opens the sky controls on a geographic island. Preview a time of day,
season or weather, then choose **Back to live** to restore the earlier sky.

**Village** opens Mill Court on a clear autumn night. The two rows of places
switch between generated settlements without moving your player. Local
time, season and manual weather carry over. **Auto** follows each place's
own weather. **My island** restores the camera and sky from before the visit.

| Place | Latitude | What to look for |
| --- | --- | --- |
| Indigo Yard | 8° N | Rain in the dye yard and shelter under the roofs |
| Fruit Press | 25° N | Light on terracotta tiles beside the orchard |
| Mill Court | 45° N | Reflected lamplight on wood and stone in adjoining rooms |
| Timber Post | 61° N | A low winter sun and long shadows across the saw yard |
| Storm Watch | 76° N | Seasonal midnight sun and snow in an abandoned outpost |
| Orchard Row | 8° N | Wet market awnings beside the canopy in rain |
| Potters Gate | 27° N | Angled afternoon light on terracotta and kiln yards |
| Bread Market | 45° N | Warm kitchens, side rooms and street lamps after sunset |
| Lantern Row | 60° N | Snow in the work yards beside sheltered rooms |
| Chart Camp | 27° N | A survey tent and tripod on open ground |


The same local light drives reflections, ground, tree paint and village lamps.
See [object lighting](OBJECT_LIGHTING.md) for twilight and the room model.

## Pixel constraints

- One logical cell spans **16×16 native pixels**. Snow uses the fitted canopy
  and the painted foliage to shade each of the temperate conifers.
  Each silhouette has its own rectangular native canvas.
- `PixelPrecipitation` provides one bounded MultiMesh per precipitation kind,
  at most 8,192 GPU-animated quads each, drawn in the existing native 3D viewport.
  Rain strokes are one native pixel wide and six to fourteen pixels long, with
  three stepped head-to-tail tones and independent brightness. Drifting snow
  uses mostly single pixels, occasional two-pixel flakes and rare three-pixel
  cross-shaped clumps. Individual fall speeds and sideways flutter vary while
  closing exactly over the shared 240-second weather loop. Both share the world depth buffer
  and cast no shadows or reflected falling particles. A rain-to-snow transition
  can briefly retain both batches; inactive batches are hidden.
- Small impact sequences use native surface coordinates. Canopy impacts use
  upward-facing fitted normals; ground splashes avoid contact-occluded ground.
  Puddle rings retain attenuated rain beneath tree cover; roofs exclude them.
  Each falling drop, three-frame landing splash and elliptical water ring share
  one deterministic world site and cycle. Rings expand and fade only within wet
  surfaces, with a quieter following wave and a brighter lower arc; their normals perturb both reflection and underlying ground pigment.
  All three effects accept the same 240-second looping presentation clock.
  Exposed ground, paths and ruin floors receive restrained dampening; stone
  darkens slightly more than meadow. Original textures and hues stay intact,
  and clear weather removes this response exactly. Light rain adds no fog veil.
- Connected puddle patches follow a continuous storage field derived from the
  existing landform heights, local hollows/crests, slope and distance to the sea.
  Accumulation decreases toward freely draining coasts. Grass, sand and floors
  share this field: categorical material boundaries cannot clip a pool. Inland
  sandy hollows can hold water; coastal sand usually remains damp. This is a
  cosmetic storage approximation, not a flow or flood simulation.
  Rain strength grows the
  same hollows rather than replacing their positions. Hard coverage follows
  world-anchored two-native-pixel clusters within each 16px cell, with no feathered
  alpha or continuous damp halo. Sparse dark wet-soil clusters and short,
  one-native-pixel pale lip marks meet two hard shallow-water steps; submerged
  ground remains visible before the deeper reflective centre. Analytic field
  gradients keep these accents narrow. Lip marks occupy the outer pixel of each
  contour cluster, with short broken groups replacing broad highlight blocks.
  Highlights follow the live sun direction, independently of zoom or local noise
  slope; reflection detail retains its native pixel grid.
  Deeper portions combine subdued reflected sky with distorted scenery; shallow portions
  retain refracted ground pigment. Scenery reflects more strongly than open sky
  to preserve clear tree silhouettes without opaque blue ground patches.
  Sky and mirrored colours are composited as
  radiance after surface lighting, avoiding the flat, dark blue-floor appearance.
  Rings and broken lip highlights draw above both kinds of reflection. Low grass
  is masked where standing water covers it. Invisible roofs shelter both puddles and splashes.
  Puddles reuse the existing bounded reflection camera. During rain, complete
  visible scenery batches also enter its reflection layer while their shore-only
  duplicates are hidden. There are no new scenery buffers or nodes; clear restores
  the shore-only batches. Rain reflections retain each sprite's authored outline
  while the existing fitted probes still provide lighting. The pass reconciles
  its actual viewport update mode on every active sync, so resuming a settled
  preview or returning to a hidden view cannot leave reflections paused.
  A periodic world field keeps puddle shapes stable during camera movement and floating-origin rebases.
  Storage uses the previously unused blue channel of the existing coarse
  terrain-relief strip, interpolated separately from categorical native paint.
  Ground and grass use the same fixed contour samples. This adds no sampler,
  viewport, geometry or per-frame CPU terrain work; roof shelter preserves the
  packed storage channel. Sand refraction retains its current sand pigment.
  This does not modify terrain types or flood simulation cells.
- Settled snow forms a continuous blanket across exposed horizontal ground
  and floors. Accumulation controls a thin coat at low values and the support
  angle on foliage and props; default 0.62 fully coats exposed ground. Spatial
  variation describes quiet depth tones, never random bare holes. Fixed
  two-native-pixel clusters, six closely spaced white-to-blue depth tones, sun-responsive drift shading
  and sparse paired shadow-and-highlight wind marks suggest depth without displacement or blur.
  In the eight flowering plant types the petal colours fade towards dry
  seed heads as snow settles or when local winter arrives. The flowering
  season shortens towards either pole. Snow can still cover a flower on a
  warm island. The petal mask uses the original pigment so that copper
  leaves stay distinct. Berries and cotton grass keep their own colours.
  The batch stores this distinction in the sign of the existing
  surface flag, independent of wind motion.
  The existing terrain relief still shades the blanket in detailed and wide
  views. Fitted crown and trunk normals are baked into the original tree meshes
  so snow caps upward surfaces while sheltered green sides and vertical bark
  remain visible. The fixed overhead lighting key contributes the authored
  foliage shelves and sheltered seams to accumulation, breaking up smooth
  proxy-shaped domes. Upper surfaces keep a connected coat; native-pixel edge
  clumps and a narrow, intermittent blue underside suggest its thickness.
  Coverage is fixed in the original sprite coordinates and independent of the
  moving sun, wind and zoom. Four close snow tones retain authored shading
  without broad blue collars around individual lobes. Settled caps have hard
  native-pixel coverage instead of pale translucent green fringes. The fragment
  computes the cap once and shares it with lighting, with one additional
  existing-atlas fetch only while snow is present. There are no new textures,
  runtime surface queries or render passes; the rain path is unchanged. Ordinary
  short grass is buried once accumulation reaches 0.25; taller accent plants
  retain snowy tops. Land and ice share the same accumulation model, with a
  slightly cooler snow tint on lower ice surfaces.
  Ground and grass use the actual broken-roof panels and rafters for shelter.
  Rain stops at the exact panel edge. Wind can blow snow under an overhang
  where the floor has collapsed. At chunk build time the native terrain kernel
  sums overlapping roof coverage once and samples a narrow and a wide cone.
  Both fit within the existing margin, so adjacent chunks agree at a breach.
  The terrain field keeps the rain mask in green, snow shelter in blue and
  eight edge directions in alpha. It needs no extra texture or sampler.
  World-anchored clusters shape a hard pixel edge with a bright cap and a cool
  lip. Intact rooms stay dry. Exposed furniture uses the same height and
  surface orientation as the room lights, so snow caps a seat and leaves
  the legs visible. Outdoor props and foliage keep their orientation masks.
  Rain darkens bridge and pier planks. The gaps drain, so no puddles
  form on top. Snow settles across the walking surface, leaving the
  fascia and supporting posts exposed even at a chunk boundary.
  Mixed shoreline quads use the water pass's final per-pixel coverage to exclude
  water from ground snow. Snow on frozen pixels is painted once by the ice pass;
  open water stays clear even inside a sand or bank quad. This prevents snow
  coverage being clipped to terrain-quad borders. Exposed horizontal beds accept snow even
  where the source atlas uses its water pigment; that palette key does not
  describe the live water footprint. Actual raised vertical bank faces remain
  exposed between the snow cap on upper land and ice or open water below.
  Orientation comes from the original bank stencil during atlas compilation,
  rather than classifying final mud or sand colours as cliffs. A reserved alpha
  byte in the existing surface mask carries this marker without changing the
  swash receiver codes or adding a texture or sampler.
  Ambient contact shade darkens accumulated snow; it no longer removes coverage
  at an ambient-visibility threshold. Only actual roof shelter blocks snow on
  ground and grass. No new geometry, sampler or per-frame CPU work is added.
  Snow builds up on the outer lip of cutaway walls. The same neighbour
  bits that join the wall painting protect edges facing other walls and
  floors. Two scales of the world snow field vary the ledge along its
  length. Window frames, glass and doors keep their bare paint.
  On sheds, wells and stalls the first sheltered row of the native
  painting marks the eave. The drift extends down the slope with snow
  depth. Goods and support posts stay dry. Raised furniture keeps a dark
  contact with the ground while low plants can disappear under the snow.
  These settings share the existing surface code in the prop atlas.
  Falling particles use scene depth plus a two-channel mask across the
  visible chunks. Roof coverage fades the particles at cutaway eaves.
  The other channel catches warm light on flakes and drops beneath outdoor
  lamps at night. Only chunks with roofs or yard light carry a mask. The
  renderer updates the composite when the visible chunk range or a mask
  changes.
  Accumulation is a cosmetic weather parameter, not a temperature, melt or physics
  simulation; switching to clear removes it. Wide views retain snow coverage
  while omitting individual falling particles.
- Snowy weather also introduces cosmetic ice. Without geographic pack ice,
  the seabed depth field favours shallow ponds and margins while deep ocean
  remains open. Freeze growth
  classifies world cell centres on the same 16-pixel cell grid as land and snow.
  A shallow shelf retains the signed freeze margin at each of its four nodes.
  The shader interpolates that margin before classifying each pixel. As the
  water freezes, the ice follows the slope of the bed. A narrow blue lip
  separates the settled snow from open water. Deep pack ice still uses the
  sixteen joined corner shapes with rounded edges.
  Coverage stays binary at native pixels, including the one-pixel pale rim.
  The four depth samples fit the existing one-cell chunk halo. Native and
  overview water share the same world-anchored cell and corner rules, closing
  exactly across floating-origin rebases. Coast artwork remains responsible
  for raised banks; the lower ice sheet does not borrow its height offset.
  No extra texture, sampler, mesh or per-frame CPU work is introduced.
  Coherent blue tones, subdued pale rims, sparse swept frost marks, weak scenery reflections
  and settled snow describe the ice. Ice pixels stop shore
  lapping, caustics, glints, distortion and rain rings; unfrozen water keeps its
  original animation. Shapes and frost remain world anchored and share the live
  lighting. Ice adds no mesh, collision or pathfinding state. This is an artistic depth-based transition, not a temperature model.
- Geographic pack ice can cover deep ocean. Its broad sheets use a gently
  displaced, two-scale field sampled at the same shared cell nodes. Every
  wavelength divides the 65,536-native-pixel world phase, including the
  displacement; crossing zero or a floating-origin wrap cannot cut a floe.
  The former 24-cell field did not close at that phase. Fully frozen or open
  pack conditions bypass noise evaluation. Continental views use the same
  field with area-scale edge filtering. The ocean background matches finished
  map fields in ice, snow and sunlight, including their transition to planetary
  lighting; it no longer switches to a different ice pattern at the map edge.
- Foggy weather uses a cheap 2D haze layer with six stepped coverage bands.
  Sampling is quantized to the world pixel grid before display. Its slow,
  elongated banks and detached thin wisps use domain-warped periodic fields,
  with restrained thickness shading and truly clear gaps. This reuses the same
  four field evaluations rather than adding an overlay pass or noise texture.
  Both stretched axes close over the same world phase, including across
  floating-origin rebases. There is no
  blur, bloom, temporal reprojection, depth fog or volumetric light shaft.
- Precipitation geometry fades at very wide scales and is disabled in the landscape
  overview. Weather lighting and haze continue. This does not change artwork
  resolution. There are no CPU updates per particle.

Rain, snow, impacts, fog and clouds accept the existing explicit presentation clock
through `set_animation_time()`. Frozen clocks therefore produce identical
frames. Lighting and effect colours follow the live sun, including at night.

## Clouds and performance

Clouds remain seeded closed 3D shadow casters. Four shared families provide
piled cumulus, broken banks, wind-stretched heads and asymmetric clusters.
Their unequal lobe volumes are combined into a softly joined envelope. A
welded tetrahedral extraction preserves concave bays without radial bridges,
intersecting puff shells or tiny gaps between separately moving pieces. The
wind-stretched family's tail is a connected shelf rather than two thin prongs.
Four bounded source meshes are built and cached once; weather pool changes
reuse those shapes. A near-zero distance snap prevents numerical sliver faces.

Clouds use a separate shadow mask. A single batch for each family projects
the moving casters onto the ground. The filter follows the apparent solar
disc. Its long axis follows the cast shadow and stretches as the sun drops.
The directional shadow map for trees and buildings stays independent. A
cloud can darken a patch of sand without moving the silhouette of a trunk.

The cached pose and the vertex path use the same clock and wind. The renderer
builds all 64 cloud roots at the default spacing once per seed. Each weather
change updates the list of visible instances in each field. The pose rows and
meshes stay in place even if the camera crosses several fronts in a second.
The shader still controls the exact silhouette at the coverage threshold.

## Weather execution costs

Surface weather keeps its original samples and coverage. The renderer avoids
work that cannot affect a finished pixel:

- Terrain skips pooling-field and puddle evaluation on ineligible faces.
- The centre of a pack ice patch can settle all four corners at once. Cubic
  interpolation and the two displacement scales bound the threshold change
  to less than 0.09 across a half-cell. At a possible edge the renderer
  evaluates all four corners. Shallow water can freeze on its own, even in
  a patch of open sea. The depth checks, rounded rims and chunk halos are
  the same in the detailed view and the map.
- Opaque snow on ice bypasses submerged pigment and clear-ice frost. Buried
  short grass exits before terrain, contact lighting and snow-colour work.
  Shelter, exposed banks, tall plants and cast shadows retain their treatment.
- Overview snow skips ground-pigment work on wholly open water.
  Inactive precipitation skips view-state work;
  stationary batches retain their amount, fade and transform without redundant
  engine updates. The overview retains unchanged light and camera uniforms;
  changed sun direction, tint, energy, weather and view inputs still publish immediately.

These shortcuts add no texture, viewport, geometry or GPU cache allocation.
They do not reduce particle density, original artwork resolution, dynamic light
updates or reflection refresh frequency. Use the native weather benchmark in
[performance](PERFORMANCE.md) to measure rendering separately from image
readback, browser transport and terrain loading.

## References and review

The rain and snow additions adapt the treatments described by Mushreb's
[rain devlog](https://www.bilibili.com/video/BV1s6rDBpEvo/) and
[snow devlog](https://www.bilibili.com/video/BV18DYt6mE24/). The snow description
specifies falling particles and ground accumulation. The rain revision follows
the user-supplied final-effect screenshot and full subtitle transcript: long thin
strokes, landing splashes, broad reflective pools, moving rims, and ripple-driven
reflection/refraction. It adapts the mechanism to the existing native renderer;
it is not a frame-matched reproduction. Ground refraction samples the original
terrain atlas instead of reading a composited screen texture. Character
footsteps and audio described in the transcript are outside this visual pass.
No reference code or assets are copied.

The selected rain reference is
[t3ssel8r's Pixel Art Rain Shader](https://www.youtube.com/shorts/ony4o3E0J20):
combine crisp strokes, exposed-surface impacts and water rings.
[Elthen's effects](https://elthen.itch.io/2d-pixel-art-weather-and-ambient-effects-pack)
provide a further reference for restrained small effects and drifting fog shapes.
These are visual references; their assets and code are not included.

Run `python3 tools/preview.py` and open
`http://127.0.0.1:18780/index.html?ws-port=18781&scene=island&camera=ruins&width=80&weather=cloudy&animate=on`.
The maintained preview uses `tools/preview/world.gd` and the production renderer.
It waits for the renderer to process the requested inputs and for the fresh
native texture to be composed before publishing a frame. Stationary weather,
clock and sun changes therefore cannot publish an old render as settled.
Select **Rain** or **Snowy**, adjust **Weather strength**, and use **Snow accumulation**
to compare bare surfaces with settled snow. **Ice cover** controls freezing
independently of snow coverage; snowy defaults to 0.72. URL parameters are
`weather=rain|snowy`, `weather-strength=0..1`, `snow-cover=0..1`, and
`ice-cover=0..1`. The game can also set the typed `weather_ice` presentation
parameter directly, independently of the selected weather preset.
The **Animate weather** control requests 10 frames per second; it does not cap
native game FPS. Frames use lossless RGBA transport on loopback, independently
of server simulation and the game UI.

Run `tests/weather_state_test.gd` and `tests/weather_shelter_test.gd` headlessly,
then `tests/weather_render_test.gd` and `tests/weather_surface_render_test.gd`
with the native Forward+ renderer. They cover transitions, clock repeatability,
exact clear restoration, dynamic sunlight, cloud pool reuse, unchanged game
state, exact 240-second rain and snowfall loops, fog gaps, stationary precipitation, original cell/art dimensions and
disabled volumetrics, reflected scenery in puddles, exposed snow, dry roof
shelter, unchanged packed terrain channels across chunk boundaries, broad meadow
puddles, whole inland tree reflections without new geometry, animated surface
optics, hard clustered contour coverage, stable hollows that grow with rain
strength, reflected scenery on inland sand, and exact restoration of the dry
reflection path. `tests/island_ground_test.gd` checks that hollows, slopes and
coastal drainage control storage, repainting grass as sand leaves it unchanged,
and neighboring chunks share identical samples. `tests/habitat_native_test.gd`
still checks every pre-existing packed material and slope byte against its
independent reference; only the newly occupied storage channel is excluded.
`tests/water_ice_render_test.gd` covers visible pond ice, stable frozen pixels,
continued deep-water animation, floating-origin phase closure, crisp native
coverage, all sixteen connected corner masks, matching chunk-edge samples, final mixed-sand shoreline composition that excludes ground snow from
open water while retaining snow on the bank, weak object reflections, snow on ice, live sun
colour and direction, exact thaw restoration and unchanged simulation state.
It also compares polar pack coverage across signed world phases and native
versus overview depth encodings. `tests/ice_overview_render_test.gd` compares
the production map field and its ocean background at three scales, two solar
directions and open, partial and full ice cover.
With the preview running and idle, use
`WORLD_PREVIEW_WS=ws://127.0.0.1:18781 node --test tools/test_preview.mjs`
to exercise real stationary weather publication, clock rewind, sun changes,
snowfall, snow-cover and ice-cover controls, plus actual reflected pixels on the
first rain request, repeatability after settled pauses and camera returns, and
reflection-toggle restoration.

The snow probe in `weather_surface_render_test.gd` also checks complete ground
coverage at the default accumulation, coherent light dusting, exact pigment and
coverage closure across the floating-origin phase, and sun-responsive depth
tones. Its rendered contact-field regression verifies that ambient occlusion
still shades snow while keeping its coverage, alongside roof shelter and
shoreline-water exclusion checks. `water_ice_render_test.gd` independently checks
that the original exposed vertical bank pixels remain visible beneath the snow
cap while horizontal exposed beds accept snow.
