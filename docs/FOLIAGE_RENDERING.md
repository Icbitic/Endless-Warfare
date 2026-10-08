# Pixel meadow rendering

The default grass renderer is a dedicated 3D presentation pass, viewed through
an orthographic camera at native pixel resolution. It replaces the flat grass
animation with broad three-leaf clusters, depth, travelling wind, coherent meadow
colour patches and real directional shadow receiving. Rounded, procedural shrubs
replace the original small bush sprites in this pass. Invisible cloud volumes
cast moving pixel shadows through the same sun and shadow map as other objects.
Original tree and crop artwork sits on vertical receiving cards, so clouds can
shade those objects as well as the terrain, grass and shrubs. The world
and its authoritative simulation remain 2D. Baked cast-shadow texels are removed
from the active atlas and tree/bush strips; every other pixel is unchanged.
Byte-identical originals are backed up; see [the asset cleanup](ASSET_SHADOWS.md).

The visual references are Dylearn's [3D pixel grass walkthrough](https://www.youtube.com/watch?v=OxsuWDtjuGw)
and [demo source](https://github.com/DylearnDev/Dylearn-3D-Pixel-Art-Grass-Demo),
alongside t3ssel8r's [grass V2](https://www.youtube.com/watch?v=thUXblUXKeU)
and [wind study](https://www.youtube.com/watch?v=JMhDEPIJths).
The leaf silhouettes and shared ground/grass colours follow Dylearn's approach.
World-space gusts and staggered stepped animation follow both references.
This implementation uses its own procedural geometry
and shaders; it does not import the demos' artwork.

## Boundaries

| Component | Responsibility |
|---|---|
| `TileVisuals` | Compile frozen tile definitions, rendering profiles, root masks and a runtime grass surface mask |
| `ChunkMeshJob` | Build terrain/foreground arrays and foliage buffers from an immutable world snapshot |
| `FoliageChunkBuilder` | Seeded tuft distribution, clear roots, 3D ground coordinates and caster instance buffers |
| `ObjectShadowBuilder` | Independent wall/fence/plant profiles, grounded tree trunks, silhouette cards, footprint boxes and shrub buffers |
| `ShrubMeshBuilder` | Shared leaf-cluster geometry with broad facets and an anchored woody centre |
| `CloudMeshBuilder` | Three composed cloud families with broad crowns, scalloped edges and tapering tails |
| `CloudLayer` | Seeded shadow-only sky fields, GPU drift and offscreen caster coverage |
| `FoliageViewport` | Own the private 3D world, camera, light, shared geometry/materials and cached GPU instances |
| `WorldRenderer` | Schedule jobs, reject stale results, enforce the cache and compose the native pixel pass |
| Spatial shaders | Bend leaves/canopies, share meadow colours and receive real shadow maps |

Workers create arrays, never scene nodes or rendering resources. Every chunk
has one grass `MultiMeshInstance3D`, one terrain mesh and up to five caster
groups. All grass shares one 36-vertex, 30-triangle leaf cluster and one material.
Shrubs have one visible `MultiMesh` per occupied chunk, sharing the same mesh and
wind deformation with their shadow pass. There is no node, callback or simulation
entity per blade, branch, fence post, crop or cloud. Original tree/dead-tree/crop
sprites project to their original pixel positions from vertical 3D cards; their
UVs, wind poses and clipped chunk shares retain the original artwork. The 2D
fallback retains the original bush art and foreground sprites.

The 55-degree camera's ground foreshortening is cancelled in presentation
coordinates. A cell still covers 8×8 native pixels and mouse commands still
refer to the same cell. The `SubViewport` resolution follows the visible world
pixel rectangle, with nearest filtering, no antialiasing, and no temporal
filtering. Its render grid snaps in world coordinates, and the display sprite
uses that rectangle's integer top-left origin. Centered-sprite snapping would
otherwise shift odd-sized render textures by half a texel during zoom. Grass has three closely
related meadow colours and restrained, whole-cluster lighting. It has no
per-blade colour randomness, vertical highlight bands or gold tips. A shared
shader samples broad, seeded patches at the same map coordinates on the ground
and leaves. Colour borders use a four-pixel grid; patches continue across chunks.

The terrain shader replaces the authored grass speckles with that meadow colour
through the red channel of a packed terrain mask compiled from the existing
atlas. Only grass pixels in canonical terrain regions are marked, including
their animation copies. Banks, rocks, water and overlays keep their artwork. Hiding procedural grass also
disables this replacement, restoring the original ground for atlas comparisons.
Meadow mask compilation changes no PNG and imports no reference artwork.

The mask's green channel marks only the flat interior colour of natural mud.
`mud_surface.gdshaderinc` adds broken sediment strokes, asymmetric clods and
occasional stones in a restrained earth palette. Broad noise controls the
spacing of marks, never large dark blobs. Pixel relief normals respond to the
actual sun through the terrain light function; tree, fence and cloud geometry
still cast their real shadow maps onto the same surface. The small clods use
normal shading, not extra shadow-casting geometry. The 2D fallback shares the
surface field and uses the configured sun direction for its relief shading.
Canonical region masks protect road/farm art and custom mod sprites even when
they share the mud colour; `visual.base: core:mud` inherits the treatment.
Sampling uses quantized absolute native pixels, seeded at world binding, with
wrapped lattice corners at the bounded presentation phase. Detail survives
chunk eviction, fractional zoom and floating-origin rebasing without per-frame
CPU work, extra nodes or save/network state. `mud_detail_enabled = false`
restores authored mud for exact atlas comparisons. Existing worlds receive the
new rendering automatically; no regeneration is needed.

Terrain layers use small depth offsets;
fully transparent overlay pixels discard, and partial alpha retains the
authored compositing. The terrain shader compensates Compatibility's sRGB
round-trip approximation so dark bridge details retain their original colours.

## Wind, roots and shadows

Tuft positions and patches depend only on world seed and absolute map position.
Two candidate clusters per cell use jittered, alternating diagonals. Wider leaves
and fewer clusters replace the previous nine candidates of thin crossed ribbons.
Jittered roots sample the actual half-cell shore artwork: water, banks and
pebbles do not grow blades. Paths, floors, fences and walls clear their cells.
Blades can lean a short distance over an edge, while their roots stay fixed.
Neighbouring chunks share the same masks and phase, so eviction, edits and
reloads do not move or restart the meadow.

Two travelling gust fields and local flutter bend the three-dimensional leaves
in X/Z and reduce their apparent height. Updates are staggered at 12 Hz, then
rasterized at native resolution. Tree caster geometry moves in the same wind
field as its sprite crown; shrub geometry drives both its visible and shadow
passes. Foliage and water share a 16-second loop. Clouds use the unwrapped
presentation clock so their drift continues across that boundary. The clock can
be frozen for reproducible captures.

Directional shadow maps intersect each leaf at its actual moving position.
Grass tips can be lit above shaded ground; moving crowns change the silhouette
cast on grass and clean floors. Wall boxes and rounded canopies are presentation
proxies for the pixel sprites. Shrubs use five overlapping leaf masses, seeded
width/orientation/colour variation, a fixed woody centre, a small toon palette
and gentle crown movement. A separate continuous faceted hull sits inside those visible leaf masses, sharing
instance scale, orientation, wind and clock. Nearly coincident leaf/caster facets
previously produced self-shadow flashing as the shadow map changed during zoom;
the interior hull removes that overlap while preserving real shadows cast onto
other surfaces. Visible leaves still receive shadows from other objects.

Each tree canopy has a two-pixel-wide grounded trunk caster that reaches into
the crown. It shares the existing box batch and remains fixed during wind;
only the canopy sways. Its foot overlaps the ground slightly, so the directional
shadow map produces contact on bare soil and raised floors and joins the trunk
shadow to the canopy shadow. Grass receives this geometry at its actual leaf
height. This adds no painted shadow or per-tree scene node. Content profiles
using `canopy` get the same trunk, scaled with their configured shadow height.

Fences extrude the solid rail/post texels into merged footprint boxes, excluding
the atlas's flat grass backing. Dead trees and young/ripe crops use alpha-clipped
shadow silhouettes, with crop pose selection sharing the visible sprite's wind
phase. These shadow cards face the sun's horizontal direction, so they keep
casting when the light crosses the camera plane. Wall, fence and plant layers
are evaluated independently. Objects inheriting bush art receive the spatial
shrub; custom mod sprites retain their own artwork and get a silhouette profile
by default. A mod can override the profile or explicitly disable its shadow.

Static silhouette cards stand at their lowest opaque row. `TileVisuals` caches
that row alongside the immutable footprint data, using the same alpha cutoff
as the shadow shader. Workers subtract transparent bottom margins from both
the vertical placement and map-space foot, with a slight overlap into the
receiving surface. Dead trees, including mod definitions inheriting their art,
therefore retain real shadow contact on mud, grass and raised floors without changing the art,
adding a painted contact patch or creating another caster/node.

Grass receives these shadows but does not cast
individual blade shadows, keeping the pass affordable and avoiding noisy
micro-shadows. A caster edit updates the shared shadow map; receiving chunks do
not require a CPU lighting rebuild.

## Cloud shadows

Cloud bodies are never drawn. Three composed silhouettes provide puffy cumulus,
curved cloud banks and broken wisps. Each has eight unequal rounded masses and
576 triangles, with broad crowns, smaller edge scallops and tapering upwind tails.
Seeded size, orientation and spacing vary the composition. `SHADOWS_ONLY`
geometry passes through the existing directional shadow
map; there is no fullscreen darkening overlay or receiver noise mask. Grass and
shrubs receive the shadow at their actual height, while terrain and sprite cards
use the same light and pixel palette. Shadow edges follow the native render grid.

Field spacing and periodic extent scale with the cloud bodies. At the default
1536-pixel body size (192 cells), each field spans 32,768 native pixels and has
64 potential instances, spread
along loosely curved bands with generous clear space. Three family batches share
their meshes, instance buffers and one material across nearby fields. Coverage
selects which instances cast; GPU vertex motion wraps them between adjoining
fields. Clouds drift at 12 Hz with slightly different speeds, slow crosswind
meandering and coherent breathing and shear. Tails face upwind. There is no
per-vertex noise or small-scale flicker. Streaming includes offscreen cloud bodies
whose shadows can enter the view, using the current sun slope, altitude and size.
The default native-pixel altitude is 2048 (256 cells), and drift is 16 native
pixels per second (2 cells/second). Nominal cloud size is comparable to a home
island, with broad sunny gaps between shadows. The light near-depth range extends
to elevated cloud geometry; the ground camera retains its native-pixel alignment.
Required sky bounds translate toward the sun by altitude rather than padding
symmetrically, keeping the number of field nodes bounded. Integer origin modulo
the scaled period keeps shadows identical across floating-origin rebases, even
for non-power-of-two cloud sizes.

Sky fields stream independently of terrain chunks; camera movement only adds or
removes a few field nodes when their required bounds change. Playback does not
update CPU transforms, allocate nodes or rebuild terrain.

The retained 2D fallback has no cloud shadows. Disabling `foliage_lighting` also
hides cloud casters. This cosmetic layer introduces no weather simulation,
save data, mod state or network synchronization.

## Controls and integration

`WorldRenderer` exposes:

- `volumetric_foliage`: default `true`; `false` selects the retained 2D atlas
  renderer for art regression and fallback use.
- `procedural_grass`: show or hide tuft instances without disabling terrain
  lighting or rebuilding geometry.
- `environmental_animation`, `wind_strength`, `sun_slope`: cosmetic wind and
  light controls. Zero wind retains the resting 3D meadow.
- `cloud_shadows`: enable the moving cloud casters; default `true`.
- `cloud_coverage`: fraction of potential cloud instances, from 0 to 1;
  default 0.42. This is not an overcast percentage of the screen.
- `cloud_scale`, `cloud_height`: size and native-pixel altitude controls;
  defaults 1536 and 2048. Width varies by family and seeded instance scale. The
  layer converts altitude to presentation coordinates.
- `cloud_speed`, `cloud_direction`: native pixels per second and a normalized
  map-space direction; defaults 16 and `(1, 0.35)`. Zero speed freezes cloud
  position and shape; the animation toggle freezes clouds as well as foliage.
- `set_animation_time(seconds)`: freeze the clock; omit the argument to return
  to GPU time.
- `set_foliage_interactors(Array[Vector4])`: at most 16 local presentation
  influences, each containing map-local pixel X/Y, radius and strength. A pawn
  presenter can bend nearby leaves without changing cells or creating grass
  entities. This is an integration hook; no colonists are implemented here.

Content mods may supply validated `rendering.grass_density`, `shadow_height`
and `shadow_shape`; see [the content schema](MODDING.md). Missing fields retain
inherited defaults. The geometry and materials are session-local views. They
change no world revision, save schema, generation version, simulation tick,
mod state or network traffic. Existing saved worlds display the new meadow.

The cache remains bounded at 96 chunks by default. Up to four worker jobs build
ahead of the camera. The prefetch margin of up to four chunks shrinks when the requested
cache budget is smaller. Invisible chunk instances are retained for reuse and
frustum culled by the 3D camera; evictions release both 2D and 3D views.

## Validation and preview

`foliage_lighting_test.gd` uses the production renderer to check wind, canopy
shadows on floors, lit tips over shaded ground, seeded rebuilds, fractional
zooms, clear roots, caster edits across chunk seams and local interaction. It
also checks unchanged world snapshots and stable mesh/node counts during wind,
and compares water, floor, road, bridge and tree pixels directly with the 2D atlas.
The cleaned tree artwork now has binary alpha, so all tested tree texels must
match the 2D atlas exactly, including bases and chunk seams.
The same foliage test also runs graphically against an exported PCK. The older
atlas pixel tests explicitly select the 2D fallback. The full suite
also covers camera input, fast pans, saved worlds, content/code mods, exported
packs and real ENet clients.

`object_shadow_test.gd` isolates real receivers from visible object pixels and
checks coverage for fences, dead trees, crop stages, walls, living trees, shrubs
and mod-inherited shrubs and trees at three sun directions. It checks disabled shadows,
unchanged state during wind, exact animation loops/rebuilds and fence edits
across a chunk boundary. Receiver-pixel flood fills verify the connection from
tree feet to canopy shadows on floors and bare ground, including during wind;
meadow captures verify contact and shaded leaves at their receiving height.
It runs both natively and against the exported PCK.

`dead_tree_shadow_test.gd` reproduces the former transparent-margin gap and
checks receiver-pixel connectivity from foot to branches on floors, grass and
mud at a chunk junction, at three sun directions and a mod-defined height.
It verifies disabled profiles/shadow maps, stable contact during wind,
unchanged world/node/mesh state and exact fractional-zoom rebuilds. Native and
exported-pack runs capture closeups for visual review.

`shrub_zoom_test.gd` sweeps 72 fractional zoom levels at a fixed world position
and clock with three sun directions, shadows off/on, and wind. It detects changes
inside bush crowns separately from legitimate moving shadow edges, including in
the exported PCK.

`cloud_scale_test.gd` checks production-size clouds, their elevated shadow depth
range, moving ground shadows, field bounds and shared buffers at several scales,
exact rebasing pixels, and unchanged terrain/build state.

`cloud_render_test.gd` uses a compact diagnostic sky to check actual shadow-map casting, including exact removal
of cloud effects when the sun's shadow map is disabled. It measures shadows on
water, mud, floors, roads, bridges, grass, trees, shrubs and both crop stages
over a sampled field of drift, including long sunny intervals;
checks lit leaves above shaded ground; and verifies fixed-time captures, seeds,
camera pan, fractional zoom, sun direction, altitude, toggles and rebuilds.
Playback preserves the world snapshot, mesh-build count and node count. This
test also runs against the exported PCK.

`mud_render_test.gd` checks confinement to natural mud, untouched water/banks and
overlay/custom-mod artwork, inherited mud, seeded restoration, directional
relief, and real object/cloud shadow reception. It compares chunked detail with
an unpartitioned quad at four zooms, checks exact rebuilds and 2D/3D agreement,
and runs natively and from an exported PCK. Capture the same production coast
before and after the surface treatment with:

```sh
/path/to/Godot --path . --resolution 1480x1000 \
  --script tools/mud_preview.gd -- /tmp/mud-preview
```

The 2026-10-08 revision is verified on Godot 4.7.2 Compatibility on Apple M2.
The full validation includes a 512×512 world pan at 1280×800 and 2,400 world
pixels/s, plus native and exported-pack foliage captures. These are prototype
checks; timings are recorded with each local preview's validation log.
With clouds enabled, the latest run retained 96 cached chunks with zero missing
visible frames, 17.336 ms total frame time and 0.868 ms renderer CPU time at the
95th percentile. Its largest renderer update was 1.119 ms; the upload budget is
soft, so one mesh upload can exceed it.

The 2026-10-09 mud revision passed the same fast-pan check with zero missing
visible frames, 96 cached chunks, 17.067 ms frame time and 1.003 ms renderer CPU
time at the 95th percentile (1.627 ms largest renderer update). Native and
exported-pack mud checks also passed, and ocean travel rebasing changed zero
image pixels at a fixed presentation clock.

Capture the production meadow, woodland and farms with:

```sh
/path/to/Godot --path . --resolution 1040x584 \
  --script tools/environment_preview.gd -- /tmp/foliage-preview
ffmpeg -framerate 24 -i /tmp/foliage-preview/frame-%04d.png \
  -c:v libx264 -crf 16 -pix_fmt yuv420p foliage-preview.mp4
```

Optional preview arguments after the output directory select the starting clock
and a common zoom, for example `-- /tmp/cloud-preview 96 2`. This captures a
16-second excerpt of the production cloud phase rather than an animation loop.

This is still a terrain prototype. Its timings do not establish a colony-AI,
4096×4096 world, or many-player performance guarantee. Tree/wall caster shapes
are approximate and tree/crop artwork remains planar; the grass, shrubs, clouds
and shadow receiving use three-dimensional geometry. Rocks painted into
terrain tiles remain part of that artwork, rather than independent object casters.
