# Pixel water

Water uses the original coastline artwork with an animated presentation layer.
Oceans have turquoise shallows, blue depths, broad swells, layered caustics and
shore-following foam. Absorption changes color gently instead of drawing hard
depth contours.
Enclosed ponds use greener water, small ripples, a quiet bank and stronger
reflections. Wet sand receives a narrow advancing wash; dry sand, floors and
bridge artwork are protected by the compiled material mask.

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
distance transforms calculate distance to land and water. A 16-cell halo covers
the full 14-cell reach. The 34×34 RGBA8 output holds square-root packed depth,
signed shore distance, basin identity and water coverage. Its one-cell border
agrees between adjacent chunks. Each field uses 4,624 bytes before GPU upload.
The native helper is constructed on the scheduling thread; its stateless
transforms run on the worker. Engine textures are created when installing a job.

Shore distance approximates the cell coast. Authored dual-grid pixels still
define the visible shoreline. Depth uses existing game units. Cosmetic motion
never modifies terrain, domains, saves or network state. Construction cannot
change coastlines, so basin identity remains valid throughout an island's life.

## Waves and reflections

`water_surface.gdshaderinc` is shared by the spatial pass and 2D fallback.
One immutable 128×128 four-channel noise texture is compiled once and shared
between renderers. Distorted caustic masks and junction highlights follow one
flow; another moving field fades patches. Two independent, stretched specular
fields travel in opposite directions and form sparse light ribbons. Depth
attenuates caustics, leaving deep water quiet. Low-contrast swells animate the
body color without creating large flat terraces. Pond caustics are fainter,
waves smaller and reflections stronger.

Shore-distance phase moves narrow, broken foam fronts toward curved banks and
bays. The wet-sand wash stays within a few native pixels of water. Both distance
and texture sampling use the native world pixel grid. Time is continuous;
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

`water_test.gd` checks basin classification, snapshot isolation, strict wire
validation, depth precision and both chunk borders. `water_render_test.gd`
checks adjacent-frame motion, ocean/pond differences, actual reflections, the
long animation cycle, allocation bounds and stable pixels after rebuilding at
several zooms. `ocean_render_test.gd`
checks floating-origin and distant-world rendering. Atlas tests explicitly
disable water effects. Run `python3 tools/validate.py --visual`; captures go to
`builds/validation`.

For an art review on production-generated coastlines and ponds, run
`godot --path . --resolution 1280x720 --script tools/water_preview.gd -- builds/water-preview`.
This saves a gallery, individual stills and eight seconds of 24-fps PNG frames.
Add `--still` after the output directory to skip the frame sequence. Encode the
frames with `ffmpeg -framerate 24 -i builds/water-preview/frame-%04d.png -c:v libx264 -crf 18 -pix_fmt yuv420p builds/water-preview/water.mp4`.
Visual tests establish stability and isolation; the captured stills and animation
are also reviewed for scale, contrast, repetition and the balance of detail.

Water is client presentation. Ship wakes, buoyancy, tides and fluid simulation
are not implemented.
