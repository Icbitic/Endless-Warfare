# Pixel water

Water uses the original coastline artwork with an animated presentation layer.
Oceans have turquoise shallows, blue depths, broad swells, layered caustics and
curved, broken pixel crests. Depth, caustics and highlights use restrained discrete
colour steps on the native world-pixel grid.
Enclosed ponds use greener water, small ripples, a quiet bank and stronger
reflections. Waves cover the lower sand with a translucent water surface, then
retreat to expose damp sand. Dry sand, floors and bridge artwork are protected
by the compiled material mask.

The surface layers follow
[Jess::codes' layered water](https://github.com/jess-hammer/2d-pixel-water-shader-godot):
distorted caustics, separate junction highlights, independent fading and
counter-moving specular patterns. Two unchanged, MIT-licensed caustic masks
from that project are included in `asset/water`, with attribution and its full
license. Our shader integrates them with streamed depth, basin identity, sand
wash and spatial reflections. Existing terrain PNGs are unchanged. The earlier
ripple sheet is preserved but has no runtime dependency.

## Data and streaming

`TerrainDecorationPipeline` classifies enclosed water against the complete
island's exterior-ocean mask. Each chunk carries a 1,024-byte `water_bodies`
buffer alongside authoritative elevation. Region assembly, cached decoration,
worker snapshots and `ChunkCodec` preserve it. A partly loaded pond retains its
identity. Protocol version 3 requires this field; there is no old-format reader.

`WaterSurfaceBuilder` consumes the snapshot on a mesh worker. Two bounded native
distance transforms calculate distance to land and water. Where ponds occur,
one additional transform extends nearest-basin identity onto neighboring banks.
A 16-cell halo covers the full 14-cell reach. The 34×34 RGBA8 output holds square-root packed depth,
signed shore distance, basin identity and water coverage. Its one-cell border
agrees between adjacent chunks. Each field uses 4,624 bytes before GPU upload.
The native helper is constructed on the scheduling thread; its stateless
transforms run on the worker. Engine textures are created when installing a job.

Half a cell is removed from source-center distances on both sides, so shore
distance measures from the coast rather than doubling its slope at the bank.
Authored dual-grid pixels define the receded coastline; the moving water mask
can extend over wet sand. Depth uses existing game units. Cosmetic motion
never modifies terrain, domains, saves or network state. Construction cannot
change coastlines, so basin identity remains valid throughout an island's life.

## Waves and reflections

`water_surface.gdshaderinc` and `water_waves.gdshaderinc` are shared by the spatial
pass and 2D fallback. The wave include owns motion; the surface include owns
depth colour, caustics and reflected colour.
One immutable 128×128 four-channel noise texture is compiled once and shared
between renderers. Distorted caustic masks and junction highlights follow one
flow; another moving field fades patches. Two independent, stretched specular
fields travel in opposite directions and form sparse light ribbons. Depth
attenuates caustics, leaving deep water quiet. Two unequal directional swells
drive stepped body shading, sparse curved highlights and integer reflection
distortion. Small glints gather on their raised faces. Pond caustics are fainter,
waves smaller and reflections stronger.

Each six-second coastal wave approaches from 36 native pixels offshore,
slows toward the shore, spreads over low sand and retreats more slowly. The
same continuous front drives its breaking crest, translucent shoulder and sand
coverage. Shore distance bends fronts around the coast, with a second broad
bend preventing rigid contour tracing. Depth fades breaking between 8 and 18
game units; deep cliffs and enclosed ponds do not receive surf rings. Long
gaps break the cream crest into deliberate strokes above a three-tone aqua
shoulder. Breakers dissolve on retreat rather than moving back offshore.

A thirty-second envelope varies wave reach across successive arrivals, with
broad spatial variation in phase and strength. Ocean run-up reaches up to
7.5 native pixels; pond motion is capped at one. A delayed envelope leaves
wet sand after the water withdraws. Sand grain remains visible beneath the
shallow sheet, which receives the same caustics, glints, shadows and object
reflections as the rest of the surface. Caustic masks,
their fading, swell brightness and highlights use discrete intensity levels.
Both distance and texture sampling use the native world pixel grid. Time is continuous;
pixel art does not require limiting playback to eight frames per second.
Water has its own seamless 240-second cycle, while foliage retains its existing
clock. This divides Godot's default 3,600-second shader clock rollover, so it
does not cause a jump during long sessions. Unequal integer UV frequencies
avoid conspicuous short repeats and meet at the floating-origin phase boundary.

`WaterReflectionPass` renders the shared 3D world through a camera mirrored
across the water plane. Layers include tree/crop cards, spatial shrubs and
reflected fence, wall and bridge geometry. Terrain, water, grass and cloud
bodies are excluded, preventing recursion and noisy grass mirrors. The terrain
shader flips the projection, applies a small integer ripple offset and blends
water-tinted reflected colors only over water. Directional shadows reach water
separately. Glints suggest sky light; there is no separately reflected sky.

One reflection viewport per renderer is capped at 1,024 pixels on either side.
It renders at native world resolution within that budget, then uses integer
downsampling for wider views. The pass stops when no visible chunk has water or
reflections are disabled. Chunk meshes and materials use the bounded cache.
Animation adds no nodes, mesh rebuilding or server work. The default spatial
renderer supports reflections. The 2D fallback shares depth, waves and foam.

## Controls and validation

`WorldRenderer.water_effects` disables water recoloring, foam and reflections,
restoring authored pixels. `water_reflections` disables only the extra pass.
`environmental_animation = false` freezes water at rest while retaining styling.
`set_animation_time(seconds)` gives deterministic captures.
The `water_coverage_debug` shader parameter displays water coverage in red,
residual wetness in green and the low-sand receiver mask in blue.
`water_wave_debug` displays breaking-crest strength in red, the supporting
shoulder in green and water coverage in blue. Both disable reflection blending.

`water_test.gd` checks basin classification, snapshot isolation, strict wire
validation, depth precision and both chunk borders. `water_render_test.gd`
checks actual beach coverage advancing and receding, trailing wet sand, binary
pixel edges, dry-sand protection and identical masks in both render paths.
It measures rendered crest movement toward the coast, checks that ponds and
steep deep-water coasts have no breakers, and compares incoming wave pixels
across chunk seams in both render paths.
It also checks adjacent-frame motion, ocean/pond differences, actual reflections,
the long animation cycle, allocation bounds and stable pixels after rebuilding at
several zooms. `ocean_render_test.gd`
checks floating-origin and distant-world rendering. Atlas tests explicitly
disable water effects. Run `python3 tools/validate.py --visual`; captures go to
`builds/validation`.

For an art review on production-generated coastlines and ponds, run
`godot --path . --resolution 1280x720 --script tools/water_preview.gd -- builds/water-preview`.
This saves a gallery, individual stills and twelve seconds of 24-fps PNG frames.
Add `--still` after the output directory to skip the frame sequence,
`--time=1.5` to choose a starting time, or `--coverage` to inspect shore masks. Encode the
frames with `ffmpeg -framerate 24 -i builds/water-preview/frame-%04d.png -c:v libx264 -crf 18 -pix_fmt yuv420p builds/water-preview/water.mp4`.
Visual tests establish stability and isolation; the captured stills and animation
are also reviewed for scale, contrast, repetition and the balance of detail.

Water is client presentation. Ship wakes, buoyancy, tides and fluid simulation
are not implemented.
