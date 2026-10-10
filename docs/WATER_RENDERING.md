# Pixel water

Water uses the original coastline artwork with an animated presentation layer.
Oceans have sandy turquoise shallows, cooler blue channels, broad swells, layered
caustics and curved, broken pixel crests. Depth, nearby bank material and broad
world-seeded clarity determine colour. Moving wave groups alternate with lulls;
exposed shores receive more surf than sheltered lee coasts. Enclosed ponds use
greener water, weaker ripples and stronger object reflections. Waves cover low
sand, then retreat to expose a damp bank. Dry sand, floors and bridges are
protected by the compiled material mask. Original terrain PNGs are unchanged.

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
worker snapshots and `ChunkCodec` preserve it. A partly loaded pond retains its
identity. Protocol version 3 requires this field; there is no old-format reader.

`WaterSurfaceBuilder` consumes an immutable snapshot on a mesh worker. Two
bounded native distance transforms calculate distance to land and water. Where
ponds occur, a third transform extends nearest-basin identity onto banks. A
16-cell halo covers the full 14-cell reach. `WaterSurfaceBuilder.Fields` owns
two 34×34 RGBA8 buffers:

- Surface: square-root packed depth, signed shore distance, basin identity and
  seabed slope (four game units per cell at full scale).
- Coast: outward shoreline direction in two channels, local exposure and sandy
  bank influence.

Both shared borders agree between adjacent chunks. Together they use 9,248
bytes per cached chunk before GPU upload. The native helper is constructed on
the scheduling thread; its stateless transforms run on the worker. Engine
textures are created only when installing a completed mesh job.

Exposure combines outward coast direction with a three-ray upwind fan, sampled
at increasing distances up to twelve cells. It measures local shelter under the
current southwest prevailing swell; it is not global ocean fetch or dynamic
weather. All samples fit inside the existing snapshot halo. A small neighborhood
at the nearest bank determines sandy seabed influence. Seabed slope comes from
the authoritative elevation gradient and is cached, avoiding extra neighboring
depth samples in the shader each frame.

Half a cell is removed from source-center distances on both sides, so shore
distance measures from the coastline. Adjacent submerged depth extends onto
banks: interpolation cannot invent a shallow shelf beside a deep cliff.
Authored dual-grid pixels define the receded coastline; the moving water mask
extends over low sand. Depth uses existing game units. Cosmetic motion never
changes terrain, domains, saves or network state. Construction cannot change
coastlines, so basin identity remains valid throughout an island's life.

## Surface, waves and reflections

`water_surface.gdshaderinc` and `water_waves.gdshaderinc` are shared by the spatial
pass and 2D fallback. The wave include owns motion; the surface include owns
colour, caustics and reflected light. One immutable 128×128 four-channel noise
texture is compiled once and shared between renderers. A world seed offsets all
surface fields consistently. Broad clarity and bottom patches vary colour
across coves and shelves; nearby sandy banks warm clear shallows. Depth absorbs
this bottom colour and transitions through turquoise and blue to deeper water.

Distorted caustic masks remain attached to the seabed while an independently
moving field fades patches. Two counter-moving specular fields use an overlay
blend before thresholding into sparse accents. Depth attenuates caustics.
Three unequal directional waves carry five-tone face shading, curved highlights
and integer reflection distortion. A larger moving envelope varies their shared
energy, producing stronger sets and quieter intervals. Small glints gather on
raised faces instead of covering the whole surface evenly. Pond energy,
caustics and glints are much weaker, while object reflections are stronger.

Coastal waves approach on an eight-second rhythm with world-space arrival
offsets along the nearest shoreline. The same approaching front drives the
breaking crest, translucent shoulder and sand coverage. Shore distance bends
fronts around the coast; broad variation breaks rigid contour tracing. Exposure
and the moving wave group control crest strength and continuity. Seabed slope
narrows the incoming front and reduces run-up on steeper banks. Depth fades
breaking between 7 and 18 game units and suppresses run-up into deep water.
Deep cliffs and ponds do not receive ocean surf rings.

Ocean run-up reaches up to 8.5 native pixels on gentle, exposed beaches; pond
motion is capped at 0.7 pixels. Water retreats more slowly than it advances.
A delayed envelope leaves wet sand behind. Sand grain remains visible beneath
the shallow sheet, which receives the same caustics, glints, shadows and object
reflections as the water. Colour and highlights use discrete intensity levels
on native world pixels; animation time stays continuous. Pixel art does not
require limiting playback to eight frames per second.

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

- `water_coverage_debug`: coverage, residual wetness and low-sand receiver mask.
- `water_wave_debug`: stepped breaking crest, supporting shoulder and coverage.
- `water_coast_debug`: exposure, sandy bank influence and pond identity.
- `water_energy_debug`: group energy, wave height and exposure.

`water_test.gd` checks classification, strict wire validation, snapshot isolation,
both field borders, authoritative depth and slope, sandy banks and exposed/lee
coasts. `water_render_test.gd` measures incoming crest movement, sand coverage,
residual wetness, dry-sand protection and agreement between both render paths.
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
isolate water from cloud shadows, or `--coverage` to inspect shoreline masks.
Encode with:

```
ffmpeg -framerate 24 -i builds/water-preview/frame-%04d.png -c:v libx264 -crf 18 -pix_fmt yuv420p builds/water-preview/water.mp4
```

Review motion as well as stills for scale, contrast, repetition and the balance
between detail and calm areas. Ship wakes, buoyancy, tides and fluid simulation
are not implemented; this system is client presentation.
