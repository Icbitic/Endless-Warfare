# Pixel meadow rendering

The default grass renderer is a dedicated 3D presentation pass, viewed through
an orthographic camera at native pixel resolution. It replaces the flat grass
animation with broad three-leaf clusters, depth, travelling wind, coherent meadow
colour patches and real directional shadow receiving. Rounded, procedural shrubs
replace the original small bush sprites in this pass. The world
and its authoritative simulation remain 2D. Original asset files are unchanged.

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
| `ObjectShadowBuilder` | Independent wall/fence/plant profiles, silhouette cards, footprint boxes and shrub buffers |
| `ShrubMeshBuilder` | Shared leaf-cluster geometry with broad facets and an anchored woody centre |
| `FoliageViewport` | Own the private 3D world, camera, light, shared geometry/materials and cached GPU instances |
| `WorldRenderer` | Schedule jobs, reject stale results, enforce the cache, compose the pass with existing 2D foreground sprites |
| Spatial shaders | Bend leaves/canopies, share meadow colours and receive real shadow maps |

Workers create arrays, never scene nodes or rendering resources. Every chunk
has one grass `MultiMeshInstance3D`, one terrain mesh and up to five caster
groups. All grass shares one 36-vertex, 30-triangle leaf cluster and one material.
Shrubs have one visible `MultiMesh` per occupied chunk, sharing the same mesh and
wind deformation with their shadow pass. There is no node, callback or simulation
entity per blade, branch, fence post or crop. Original tree/dead-tree/crop sprites
remain in the foreground. The 2D fallback retains the original bush art.

The 55-degree camera's ground foreshortening is cancelled in presentation
coordinates. A cell still covers 8×8 native pixels and mouse commands still
refer to the same cell. The `SubViewport` resolution follows the visible world
pixel rectangle, with nearest filtering, no antialiasing, and no temporal
filtering. Its render grid snaps in world coordinates. Grass has three closely
related meadow colours and restrained, whole-cluster lighting. It has no
per-blade colour randomness, vertical highlight bands or gold tips. A shared
shader samples broad, seeded patches at the same map coordinates on the ground
and leaves. Colour borders use a four-pixel grid; patches continue across chunks.

The terrain shader replaces the authored grass speckles with that meadow colour
through a mask compiled from the existing atlas. Only grass pixels in canonical
terrain regions are marked, including their resting animation copies. Banks,
mud, rocks, water and overlays keep their artwork. Hiding procedural grass also
disables this replacement, restoring the original ground for atlas comparisons.
No PNG is changed and no reference artwork is imported.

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
passes. The common presentation clock loops at
16 seconds and can be frozen for reproducible captures.

Directional shadow maps intersect each leaf at its actual moving position.
Grass tips can be lit above shaded ground; moving crowns change the silhouette
cast on grass and clean floors. Wall boxes and rounded canopies are presentation
proxies for the pixel sprites. Shrubs use five overlapping leaf masses, seeded
width/orientation/colour variation, a fixed woody centre, a small toon palette
and gentle crown movement. Their visible and shadow geometry match, and shrubs
receive shadows from other nearby objects.

Fences extrude the solid rail/post texels into merged footprint boxes, excluding
the atlas's flat grass backing. Dead trees and young/ripe crops use alpha-clipped
shadow silhouettes, with crop pose selection sharing the visible sprite's wind
phase. These shadow cards face the sun's horizontal direction, so they keep
casting when the light crosses the camera plane. Wall, fence and plant layers
are evaluated independently. Objects inheriting bush art receive the spatial
shrub; custom mod sprites retain their own artwork and get a silhouette profile
by default. A mod can override the profile or explicitly disable its shadow.

Grass receives these shadows but does not cast
individual blade shadows, keeping the pass affordable and avoiding noisy
micro-shadows. A caster edit updates the shared shadow map; receiving chunks do
not require a CPU lighting rebuild.

## Controls and integration

`WorldRenderer` exposes:

- `volumetric_foliage`: default `true`; `false` selects the retained 2D atlas
  renderer for art regression and fallback use.
- `procedural_grass`: show or hide tuft instances without disabling terrain
  lighting or rebuilding geometry.
- `environmental_animation`, `wind_strength`, `sun_slope`: cosmetic wind and
  light controls. Zero wind retains the resting 3D meadow.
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
ahead of the camera. The three-chunk prefetch margin shrinks when the requested
cache budget is smaller. Invisible chunk instances are retained for reuse and
frustum culled by the 3D camera; evictions release both 2D and 3D views.

## Validation and preview

`foliage_lighting_test.gd` uses the production renderer to check wind, canopy
shadows on floors, lit tips over shaded ground, seeded rebuilds, fractional
zooms, clear roots, caster edits across chunk seams and local interaction. It
also checks unchanged world snapshots and stable mesh/node counts during wind,
and compares water, floor, road and bridge pixels directly with the 2D atlas.
The same foliage test also runs graphically against an exported PCK. The older
atlas pixel tests explicitly select the 2D fallback. The full suite
also covers camera input, fast pans, saved worlds, content/code mods, exported
packs and real ENet clients.

`object_shadow_test.gd` isolates real receivers from visible object pixels and
checks coverage for fences, dead trees, crop stages, walls, living trees, shrubs
and mod-inherited shrubs at two sun directions. It checks disabled shadows,
unchanged state during wind, exact animation loops/rebuilds and fence edits
across a chunk boundary. It runs both natively and against the exported PCK.

The 2026-10-08 revision is verified on Godot 4.7.2 Compatibility on Apple M2.
The full validation includes a 512×512 world pan at 1280×800 and 2,400 world
pixels/s, plus native and exported-pack foliage captures. These are prototype
checks; timings are recorded with each local preview's validation log.

Capture the production meadow, woodland and farms with:

```sh
/path/to/Godot --path . --resolution 1040x584 \
  --script tools/environment_preview.gd -- /tmp/foliage-preview
ffmpeg -framerate 24 -i /tmp/foliage-preview/frame-%04d.png \
  -c:v libx264 -crf 16 -pix_fmt yuv420p foliage-preview.mp4
```

This is still a terrain prototype. Its timings do not establish a colony-AI,
4096×4096 world, or many-player performance guarantee. Tree/wall caster shapes
are approximate and the original tree/crop sprites remain 2D; the grass, shrubs
and their shadow receiving use three-dimensional geometry. Rocks painted into
terrain tiles remain part of that artwork, rather than independent object casters.
