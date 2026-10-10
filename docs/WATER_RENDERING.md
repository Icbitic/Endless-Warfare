# Pixel water

Water uses the original coastline artwork with an animated presentation layer.
Oceans have sandy turquoise shallows, cooler blue channels, broad swells, layered
caustics and curved, broken pixel crests. Depth, seabed slope and broad
world-seeded clarity determine colour. Moving wave groups alternate with lulls;
exposed shores receive more surf than sheltered lee coasts. Enclosed ponds use
greener water, weaker ripples and stronger object reflections. Waves surge over lower
sand, then drain back to expose a damp bank and a shallow sandy fringe. Inland
sand stays dry. The compiled mask protects other ground, floors and bridges.
Original terrain PNGs are unchanged.

Grass and mud banks retain the original atlas's shaded faces, dark undersides
and rounded block corners. Four-corner tile connectivity defines their shape;
continuous distance fields never repaint or flatten those faces. Sandy shores
use the same authored tile silhouettes with a flat beach material, where waves
can wash over the sand. Natural coast detail comes from the shared elevation
field and tile selection. This remains pixel presentation, not an extruded
terrain mesh.

The surface layers draw on
[Jess::codes' layered water](https://github.com/jess-hammer/2d-pixel-water-shader-godot):
distorted caustics, separate junction highlights, independent fading and
counter-moving specular patterns. Two unchanged, MIT-licensed caustic masks
are included in `asset/water`, with attribution and the full license. The
published Godot shader uses one base water colour and does not render scene
reflections. Our depth colours, coastal fields, wave groups, sand wash and
mirrored-camera reflections are separate implementations. The earlier ripple
sheet has no runtime dependency.

## Data and streaming

`TerrainDecorationPipeline` classifies enclosed water against the complete
island's exterior-ocean mask. Each chunk carries a 1,024-byte `water_bodies`
buffer alongside authoritative elevation. Region assembly, cached decoration,
worker snapshots and `ChunkCodec` preserve it. Before slicing, the native
compositor resolves exclusive feature IDs for finished land and enclosed water
only. Open-water profiles combine with the regional seabed independently of
coarse planning IDs, which cannot cut lakes or create rectangular depth steps.
A partly loaded pond retains its
identity. Protocol version 3 requires this field; there is no old-format reader.

`WaterSurfaceBuilder` consumes an immutable snapshot on a mesh worker. Two
bounded native distance transforms calculate distance to land and water. Where
ponds occur, a third transform extends nearest-basin identity onto banks. A
17-cell halo covers the full 14-cell reach, a one-cell swash-rounding filter,
a one-cell normal stencil and the shared texture border.
`WaterSurfaceBuilder.Fields` owns two 34×34 RGBA8 buffers:

- Surface: square-root packed depth, signed shore distance, basin identity and
  seabed slope (four game units per cell at full scale).
- Coast: outward shoreline direction in two channels, local exposure and a local
  sand receiver for swash coverage.

A bounded 3x3 binomial filter rounds the swash distance field around cell corners.
It affects water optics and beach wash, never authored cliff pixels. Only the
output and its normal stencil are filtered. Both shared borders agree
between adjacent chunks. Together they use 9,248
bytes per cached chunk before GPU upload. The native helper is constructed on
the scheduling thread; its stateless transforms run on the worker. Engine
textures are created only when installing a completed mesh job.

Exposure combines outward coast direction with a three-ray upwind fan, sampled
at increasing distances up to twelve cells. It measures local shelter under the
current southwest prevailing swell; it is not global ocean fetch or dynamic
weather. Beach rays start up to three cells toward the incoming water, so the
bank cannot block its own surf. All samples fit inside the snapshot halo. A small
3x3 neighborhood identifies local sand receivers; it is never projected from
the nearest bank onto offshore water. Seabed slope comes from
the authoritative elevation gradient and is cached, avoiding extra neighboring
depth samples in the shader each frame.

Half a cell is removed from source-center distances on both sides, so shore
distance measures from the coastline. Adjacent submerged depth extends onto
banks: interpolation cannot invent a shallow shelf beside a deep cliff.
At sandy shores the rounded distance field defines the moving waterline,
including at most 0.75 native pixels of seaward drawdown. The shared sand
texture supplies exposed seabed grain. Grass and mud bank faces retain their
original pixels with water effects both enabled and disabled.
Depth uses existing game units. Cosmetic motion never changes terrain, domains,
saves or network state. Construction cannot change
coastlines, so basin identity remains valid throughout an island's life.

## Surface, waves and reflections

`water_surface.gdshaderinc`, `water_waves.gdshaderinc` and
`water_coast.gdshaderinc` are shared by the spatial pass and 2D fallback. The
wave bank owns offshore swells, the coast include transforms their arrival into
breaking and swash, and the surface include owns colour and reflected light.
One immutable 128×128 four-channel noise texture is compiled once and shared
between renderers. A world seed offsets all surface fields consistently. Broad
clarity and bottom patches vary colour across coves and shelves. Submerged
sediment uses the authoritative depth and slope at each location: gentle,
shallow seabed favours sand; steep or deeper seabed transitions to darker
substrate. Broad world-space variation changes its depth range smoothly.
No bank-material projection or shore-distance cutoff supplies bottom colour,
so opposing grass and sand banks share a consistent underwater field. Damp
grain comes from the same shared sand pattern and wetness tint used above
water. `SandSurfaceTexture` builds one immutable 256×256 RGB texture, shared by
all chunks and both render paths. Warm tonal patches, sparse jittered grains
and subtle broken ripple shoulders replace the short spot repeat. Integer
world coordinates keep grain stationary at fractional zoom and across the
floating-origin seam. Original source assets stay untouched.
A half-cell optical transition joins the thin moving beach sheet to
cached bathymetry; deep cliffs keep their real depth. RGB absorption removes
the bottom's red light
first, then its grain fades into turquoise and deeper blue. Both sides of the
painted waterline use the same optical model. Depth absorption stays continuous
to avoid coarse colour bands; pixels, grain, wave faces and highlights remain
sharply sampled at native world resolution.
Only swash coverage reads the local sand receiver. Changing a dry bank's material
cannot recolour the underwater sediment field.

Distorted caustic masks remain attached to the seabed while an independently
moving field fades patches. Two counter-moving specular fields use an overlay
blend before thresholding into sparse accents. Depth attenuates caustics.
Three unequal directional waves carry five-tone face shading, curved highlights
and integer reflection distortion. A larger moving envelope varies their shared
energy, producing stronger sets and quieter intervals. Small glints gather on
raised faces instead of covering the whole surface evenly. Pond energy,
caustics and glints are much weaker, while object reflections are stronger.

The primary twelve-second swell supplies the coastal arrival phase. Its anchor
projects onto the nearest shoreline from both water and sand. A finite-depth
dispersion approximation provides phase and group speeds: one Newton correction
of `kh` solves `omega^2 = g k tanh(kh)`. A local linear-bed travel approximation
slows the incoming crest toward shore. Energy-flux shoaling changes its height
with group speed; a height/depth breaking criterion around `H/h = 0.78` limits
the crest and generates foam. Shallow steep shores can break strongly. Deep
cliffs and enclosed ponds receive no ocean surf.

A crest's arrival freezes its launch energy for the whole swash event. The
leading sheet follows a ballistic curve: fast initial surge, constant effective
uphill deceleration, zero velocity at its highest point, then slower accelerating
backwash. Bed friction is tuned for readable game motion. Strong swash reaches
up to 28 native pixels beyond the local waterline; broad variation makes unequal
tongues along the bank. Smooth saturation bounds their reach without clipping
neighbouring tongues into a flat cap. Bank variation and brief drawdown are
bounded to 0.75
native pixels seaward of the generated coast; waves cannot expose artificial
sand headlands. Pond bank motion stays below 0.7 pixels.

The terrain mask identifies one sand material. The current sheet and the last
three crest footprints determine wetness in four pixel-art steps, preserving the
shared grain; inland sand beyond the wave's reach remains dry and stationary. There
is no dry/damp terrain boundary or saved wetness tile. Retreat leaves temporary
wet sand. Its highest wetted footprint dries in place with locally varied timing
over roughly 28–32 seconds after the crest arrives, rather than shrinking into a
parallel retreating outline. Analytic evaluation of the current and two
previous arrivals preserves stronger high-water marks through weak waves and
cycle rollovers. The history is bounded; it needs no persistent wetness buffers,
per-frame uploads or server work. The optical transition
blends back to authoritative bathymetry within four native pixels.
The advancing front has a readable broken pixel lip,
a translucent shoulder and a darker face; remaining foam moves with the bore
and the returning sheet, fragments and fades. Foam retains a subdued first tone
instead of disappearing below a coarse brightness threshold. Wave faces and
highlights use discrete levels on native world pixels; time stays continuous.

This is a physically informed local presentation model, not a mass-conserving
hydrodynamic simulation. Gravity uses game scale rather than metres. It assumes
a locally sloping seabed and infers a beach slope from nearby bathymetry; it does
not trace full wave refraction, solve currents or pressure, or model interactions
between successive swash sheets. The dispersion and breaking relationships are
described in the [US Army Corps of Engineers coastal guidance](https://www.publications.usace.army.mil/Portals/76/Publications/EngineerManuals/EM_1110-2-1420.pdf).
The fast uprush / longer backwash approach is informed by
[Hughes and Baldock's observed swash trajectories](https://agupubs.onlinelibrary.wiley.com/doi/abs/10.1029/2003JC002213);
our coefficients are artistic game settings, not field calibration.

Water closes a seamless 240-second cycle. This divides Godot's default
3,600-second shader clock rollover. Integer spatial frequencies also meet at
the 65,536-pixel floating-origin phase boundary. There are no per-chunk wave
seeds, so residency and build order cannot restart the surface animation.

`WaterReflectionPass` renders the shared 3D world through a camera mirrored
across the water plane. It includes tree/crop cards, spatial shrubs and reflected
fence, wall and bridge geometry. Terrain, water, grass and cloud bodies are
excluded. The terrain shader flips the projection, applies wave-driven integer
distortion and blends water-tinted reflected colours only over covered water.
Directional shadows reach water separately. Broad stylized sky colour follows
wave orientation, including open water away from reflected objects. This is a
cosmetic sky-light approximation, not a separately rendered sky or cloud-body
reflection.

One reflection viewport per renderer is capped at 1,024 pixels on either side.
It renders at native world resolution within that budget, then uses integer
downsampling for wider views. The pass stops when no visible chunk has water
or reflections are disabled. Meshes, materials and fields use the bounded chunk
cache. Animation adds no nodes, mesh rebuilding or server work. The 2D fallback
shares surface colour, waves and shoreline coverage, without scene reflections.

## Controls and validation

`WorldRenderer.water_effects` disables water recolouring, foam and reflections,
restoring authored pixels. `water_reflections` disables the extra object pass.
`environmental_animation = false` freezes water at rest while retaining styling.
`set_animation_time(seconds)` gives deterministic captures. Shader debug modes
all disable object reflections:

- `water_coverage_debug`: coverage, residual wetness and sandy receiver mask.
- `water_wave_debug`: stepped breaking crest, supporting shoulder and coverage.
- `water_coast_debug`: exposure, sandy bank influence and pond identity.
- `water_energy_debug`: group energy, wave height and exposure.
- `water_dynamics_debug`: run-up / 32 pixels, leading-edge velocity / 128 + 0.5,
  and depth-limited breaking strength.
- `water_bed_debug`: depth / 128, sediment suitability and packed seabed slope.

`water_test.gd` checks classification, strict wire validation, snapshot isolation,
both field borders, authoritative depth and slope, sandy banks and exposed/lee
coasts. `water_render_test.gd` measures incoming crest movement, sand coverage,
residual wetness, protected inland sand and agreement between both render paths.
It checks swash across one sand material, a strong crest's retained footprint
through subsequent weak waves and eventual evaporation, bounded seabed exposure,
a connected crest crossing the waterline, rapid decelerating uprush, slower
accelerating backwash, and strong breaking on a shallow steep coast. A controlled
constant-noise fixture isolates dynamics from changing wind energy, measures
colour continuity at the painted waterline and verifies seabed absorption
offshore. A mixed-bank check catches material cutoffs that expose square colour
patches. An opposing-bank channel checks equal-depth sediment across chunk seams
and the distance-field limit, its independence from dry bank materials, and its
response to increased depth. A stepped grass/mud fixture verifies preservation
of shaded bank faces, dark undersides and rounded convex/concave tile corners
at a chunk junction, unchanged inland ground and matching banks in both render
paths.
It checks that ponds and deep cliffs have no ocean breakers, wave groups have
lulls, water colours respond to depth, and ponds stay quieter and greener.
It also checks adjacent-frame motion, reflections, cycle continuity, allocation
bounds and stable pixels after rebuilding at several zooms and shifting origin.
`ocean_render_test.gd` checks distant-world rendering and the original artwork
with effects disabled. Run `python3 tools/validate.py --visual`.

For art review, run:

```
godot --path . --resolution 1280x720 --script tools/water_preview.gd -- builds/water-preview
```

The tool selects a generated coast and pond, then loads actual storage regions
at their world coordinates, including authoritative bathymetry. It saves a
gallery and 24 seconds of 24-fps PNG frames. Add `--still` to skip the sequence,
`--time=4.0` to choose its start, `--overview` for wider views, `--no-clouds` to
isolate water from cloud shadows, `--coverage` to inspect shoreline masks, or
`--bed` to inspect depth and sediment. `--seed=N` selects geography and
`--coast=x,y` fixes the coast focus for comparisons.
Encode with:

```
ffmpeg -framerate 24 -i builds/water-preview/frame-%04d.png -c:v libx264 -crf 18 -pix_fmt yuv420p builds/water-preview/water.mp4
```

Review motion as well as stills for scale, contrast, repetition and the balance
between detail and calm areas. Ship wakes, buoyancy, tides and fluid simulation
are not implemented; this system is client presentation.
