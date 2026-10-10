# Pixel water

Water uses the original coastline artwork with an animated presentation layer.
Oceans have depth bands, broad swells, shallow caustics and shore-following foam.
Enclosed ponds use greener water, small ripples, a quiet bank and stronger
reflections. Wet sand receives a narrow advancing wash; dry sand, floors and
bridge artwork are protected by the compiled material mask.

The original implementation takes inspiration from
[Jess::codes' layered water](https://github.com/jess-hammer/2d-pixel-water-shader-godot).
No shader or artwork from that project is included. Existing PNGs are unchanged.
The earlier ripple sheet is preserved but has no runtime dependency.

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
One seamless 128×128 two-channel noise texture is compiled at startup. Depth
selects a restrained palette; coherent phases, connected caustic contours and
broken crests leave quiet areas. Shore-distance phase moves foam toward curved
banks and bays. The wet-sand wash stays within a few native pixels of water.
Animation advances at eight poses per second on the world pixel grid and closes
after sixteen seconds. Frequencies wrap at the floating-origin phase boundary.

`WaterReflectionPass` renders the shared 3D world through a camera mirrored
across the water plane. Layers include tree/crop cards, spatial shrubs and
reflected fence, wall and bridge geometry. Terrain, water, grass and cloud
bodies are excluded, preventing recursion and noisy grass mirrors. The terrain
shader flips the projection, applies a small integer ripple offset and blends
muted reflected colors only over water. Directional shadows reach water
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
checks ocean/pond motion, actual reflections, the exact loop, allocation bounds
and stable pixels after rebuilding at several zooms. `ocean_render_test.gd`
checks floating-origin and distant-world rendering. Atlas tests explicitly
disable water effects. Run `python3 tools/validate.py --visual`; captures go to
`builds/validation`.

Water is client presentation. Ship wakes, buoyancy, tides and fluid simulation
are not implemented.
