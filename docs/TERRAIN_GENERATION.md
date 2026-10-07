# Terrain generation

New maps contain a cluster of separate islands with irregular coastlines, enclosed ponds, muddy banks and wet patches, forest stands, bushes, clearings, sparse ruins and abandoned fenced farms. Natural ground is **grass, mud and water**. Each island gets its own complete noise-shaped outline; placement never slices a larger island into pieces. Rivers are disabled by default. Roads connect actual ruin entrances, and bridges cross narrow sea gaps when that connection needs them. TileSets, atlas layouts and non-shadow artwork are unchanged; [original PNGs are backed up before cast-shadow cleanup](ASSET_SHADOWS.md).

Use `newworld 256 12345` in the developer console to create a new map. Existing saves restore their stored cells and never regenerate them. Normal save and autosave settings apply to the new world.

## Ownership and stages

`TerrainGenerator` coordinates worker-owned passes in `core/generation/`:

1. `LandscapePass` uses `ArchipelagoPass` on maps of at least 128 cells. A larger central island and up to seven smaller islands have independently rotated, noise-shaped coasts. Whole-island placement checks a bounded coast-distance field, rejecting overlaps, touching shores and outlines outside the ocean margin. Nearby islands can have bridgeable sea gaps, while their coastlines remain intact. Smoothing uses a separate buffer. Pools have rotated, irregular outlines and a dry margin separating them from the sea; placement attempts cover every independently formed island. A flood fill labels all dry components and identifies the central starting island. The guaranteed outside water ring is `max(2, ceil(size * 0.05))` cells (13 on a 256-cell map). Smaller maps or `island_density = 0` use a single larger landmass. Optional streams remain available through the profile.
2. The generator materializes the land/water mask into sparse terrain arrays, preserving the original gameplay handles.
3. `SoilPass` measures a bounded distance from water and combines that influence with continuous patch/detail noise. Mud forms beside the sea and pools without changing any land/water cells. Grass remains dominant, with a four-cell grass buffer around the reserved start. `mud_density` can disable this stage. Mud stays walkable and supports overlays; a content patch disabling either flag prevents its generation.
4. `RuinsPass` stamps rotated layouts from `RuinBlueprints`. Six larger families have distinct plans: three wings around a grass courtyard, an L-shaped manor with a detached store, a farmhouse/barn compound, a workshop and loading yard, a cross-shaped chapel with a separate tower, and a gatehouse with two lodges. Wing unions remove shared exterior walls; doors and room divisions vary with the seed. Cabins, divided rooms, farmsteads, L-shaped lodges and twin sheds remain smaller fallbacks. Families are not repeated until the relevant pool is exhausted. The first site uses the starting island; later sites prefer unused substantial islands and try alternatives when the preferred island cannot fit a site. Small islands favor compact layouts. Archipelago maps of at least 192 cells attempt at least two sites when the profile permits. Placement retains dry margins, footprint separation and starting clearance. Collapsed masonry and missing floor patches form connected sections, with floor loss biased toward fallen walls. Doorways survive decay. Retained floors use 90% clean, 8% cracked and 2% heavily cracked art. Authored one-cell yard paths connect gates; each outward entrance reports its owning site.
5. `RuinPathsPass` builds a sparse network between nearby sites, preferring short links and gates facing the destination. A spanning forest avoids unnecessary cycles. `RoadRoutePlanner` compares complete endpoint-tangent curves, then uses bounded cardinal A* around obstacles when needed. Costs favor existing roads and drier ground. Visible waypoints and cubic segments round constrained routes when the clearance permits. `TrailCurve` rasterizes a continuous one-cell centerline. Routes avoid every building footprint except their chosen entrances, occupied cells, the protected start and shore edges. Junctions can branch, but two-by-two paving is rejected. A lone site gets no outdoor extension. A failed connection paints no partial road.
6. `BridgeCrossings` surveys straight horizontal/vertical spans between distinct dry islands. Both banks need dry approaches; spans contain at most twelve water cells. A small island graph finds bridge chains, including crossings via an intermediate island. The road planner must complete all land approaches and bridge sections before painting any part. Bridges retain water beneath their walkable decks, with abutments on both banks. Wide sea gaps stay open. Reused bridge spans are counted once.
7. `FarmsPass` places bounded fields beside existing ruins, after the main roads are complete. `FarmLayouts` composes orthogonal stepped, L-shaped, terraced and divided-parcel outlines independently of site selection and painting. Each occupied cell and its two-cell margin must fit on dry ground, away from the starting clearing, shorelines, other sites and roads; unused corners retain their natural ground and vegetation. The same road planner connects a real ruin entrance to an open field gate before any field or access path is painted. Gates avoid corners and have a clear outward approach. Beds adjust their lengths to the outline and leave grass aisles and a fence buffer; divided parcels have an internal gate. Parallel beds use separate tilled-soil floor overlays and young/mature crop foliage, with fallow rows and short harvested gaps. Wooden perimeter fences retain most sections, with a few connected weathered gaps; intact fences block movement. Grass aisles and the occupied plot footprint remain free of trees. Infeasible plots leave no partial roads or fences.
8. `VegetationPass` uses continuous forest/moisture fields for trees, dead trees and bushes. Wild plants avoid structural tiles, roads, bridge decks, cultivated plots and the starting clearing. Per-cell randomness keeps unchanged positions stable around occupied cells.

Scratch buffers, noise objects, graphs and RNGs belong to one generation request. Passes use separate seed salts and read no autoloads, scene nodes or textures. Generation runs on the session worker and hands over a completed world to rendering, persistence and networking. Changing decoration settings preserves geography; disabling mud preserves every land/water cell.

Default 256×256 maps generally contain a larger starting island, three smaller islands, several enclosed pools, two sparse ruin sites and one or two fenced fields when placement fits. Large layouts occupy 37×27, 31×25, 41×27, 35×27, 31×29 and 35×23 cells before rotation. Placement gives large footprints 72 attempts and small fallbacks 24; compact-only sites use all 96 attempts. Later sites spend half that budget on the preferred island, then try other unused islands. The central grass clearing is reserved for future gameplay; colonists are not implemented.

## Profiles

`TerrainGenerationProfile` validates and copies settings before worker startup:

| Setting | Default | Purpose |
|---|---:|---|
| `coast_roughness` | 0.55 | Coast irregularity |
| `island_density` | 1.0 | Satellite-island count multiplier, maximum 3; 0 selects one landmass |
| `river_probability` | 0.0 | Optional inland stream probability; disabled by default |
| `pond_density` | 1.0 | Pool count multiplier; 0 disables pools |
| `mud_density` | 1.0 | Wet-patch intensity; 0 disables mud, maximum 3 |
| `tree_density` | 0.28 | Maximum local tree probability, adjusted by forest habitat |
| `bush_density` | 0.035 | Base bush probability, adjusted by habitat |
| `dead_tree_ratio` | 0.07 | Base dead-tree chance, increased in dry patches |
| `forest_scale` | 56 | Forest noise scale in cells |
| `farm_density` | 1.0 | Plot count per ruin, maximum 3; 0 disables fields and their access paths |
| `ruin_density` | 1.0 | Ruin count multiplier, scaled by total land area |
| `ruin_spacing` | 44 | Separation around ruin footprints, in cells |
| `starting_clearance` | 12 | Reserved clearing radius, reduced on small maps |
| `max_ruins` | 256 | Hard site budget; 0 disables ruins |

Engine-side callers can customize generation:

```gdscript
var profile = TerrainGenerationProfile.new()
profile.tree_density = 0.12
profile.island_density = 1.0
profile.river_probability = 0.0
var error = await session.new_world(256, 12345, profile)
```

The same size, seed, profile, generator version and engine reproduce the same data. Generation accepts fresh worlds and valid profiles. These are engine-side extension points; the public v1 mod SDK does not yet register generation passes or blueprint packs.

## Saves and co-op

Generated cells use the existing save and replication schemas. Optional `world.generation` metadata records generator version 11, the profile and starting position. Versions 2–10 and saves without metadata remain readable, preserving their stored cells and original version. Historical profiles missing `mud_density`, `island_density` or `farm_density` normalize those settings to 0. Version 7 onward requires its soil setting; version 9 onward requires its island setting; version 10 onward requires its farm setting. Loading never changes an older world's terrain, roads, bridges or farms.

Original handles 0–13 and their layers are unchanged. `core:mud` remains terrain handle 14; `core:bridge` is appended as path handle 15. Farm additions append `core:tilled_soil` at floor handle 16, `core:young_crops` at foliage handle 17 and `core:ripe_crops` at foliage handle 18. Historical content tables remain readable, and mod handles remap by stable ID. The original `core:mud_road` at handle 5 remains a path. Content mods can reuse mud terrain and bridge visuals through the registry. `supports_bridges` on terrain and `spans_water` plus `walkable` on a path allow mod-defined bridge decks. Ordinary roads cannot make water walkable. Removing a bridge section invalidates navigation through that crossing.

Farm soil, crop stages and fences are ordinary saved overlays. These are abandoned landscape features: crop growth, harvest jobs, inventories and production are not implemented. The separate soil/plant layers and namespaced definitions allow future systems or code-mod behaviors to operate without changing generation or adding a node per crop.

The host generates maps and transfers the finished data. Clients do not regenerate geography. Existing snapshot/delta workflows cover islands, bridges, new worlds and late joins.

## Rendering and verification

Existing maps now display separate pixel animation frames for water, living foliage, grass blades and crop tips. Animation belongs to the chunk renderer and changes no generated cells, saves or network state. Banks, soil, roots and trunks remain anchored; natural blades beneath structural overlays stay at rest. TileSet layouts and non-shadow artwork remain unchanged; [original assets are backed up before cast-shadow cleanup](ASSET_SHADOWS.md). See [environment animation](ENVIRONMENT_ANIMATION.md) for the asset build, phase behavior, mod inheritance and capture tool.

Grass, mud and water use a half-cell-offset display grid covering all 81 material corner combinations. Existing mud and shore pixels combine in a runtime atlas, preserving the authored banks. Missing diagonal mud shapes reuse authored corner quarters. Runtime row and road copies remove only the flat grass backing; foreground pixels and all source files stay unchanged. Dirt/stone approaches visually connect across material changes and bridge abutments. Bridges use the original three horizontal sections and three vertical sections. Horizontal supports extend one cell beneath the deck; clipped neighboring halves keep them visible across chunk boundaries without draw-order dependence. Farm rows choose authored left, middle, right and isolated sections; crop connectivity reads the soil row beneath, so missing plants do not create false bed ends. Both crops and connected fences use chunk halos, and crop/fence edits invalidate neighboring meshes. Gameplay paths remain one cell wide. A per-quad atlas clamp prevents adjacent texture art from leaking at fractional zoom.

`generation_test.gd` verifies repeatability, decoration isolation, small/odd dimensions, ocean margins, protected start space, separate islands, enclosed pools, accessible sparse ruins, connected collapse sections, floor wear, shaped farms, complete plot access, vegetation exclusion, unchanged geography and older metadata. Road fixtures cover all gate orientations, useful distances, no wilderness dead ends, three-site networks, pond detours, unbridgeable gaps and bridge chains. All eleven ruin families remain accessible in all four rotations across three room variants. Farm fixtures check every outline at small and large dimensions with gates on each side, bed and parcel access within the footprint, and natural water in unused corners. Core tests cover bridge placement, water/deck navigation, removal invalidation, fence gates and crop/soil layering, and save round trips. Mod tests cover custom bridge/water rules, farm visual inheritance and historical ID remapping. Real ENet tests compare the entire generated archipelago and verify a client bridge repair through authoritative deltas and late-join snapshots.

`terrain_render_test.gd` compares the production renderer with a complete CPU image for all material corners, road transitions, all crop-row sections/stages, soil beneath missing plants, connected fences, both bridge orientations, support halves across chunk seams, edited corners and integer/fractional zoom/pan. Only exact texel boundaries permit independently drawn layers to choose either adjacent authored texel; the CPU reference composes those permitted choices. This also covers transparent glyph edges exposing terrain or soil underneath. Only authored translucent fence shadows allow a one-byte CPU/GPU blend difference. Opaque interiors and unrelated atlas pixels still fail.

`TerrainGenerator.report` exposes island labels/bounds, independently stamped coast count, site layouts/bounds, farm shapes/occupied footprints/gates/access/rows/counts, soil counts, road endpoints, unique bridge spans, routing search cells and stage timings. Road cell counts exclude authored paths already inside footprints. These diagnostics are not saved gameplay state. The graphical preview tool captures four whole maps, ruins, muddy banks, road destinations, bridge details and fenced-farm galleries with the production renderer. Controlled contact sheets (`ruin-layouts.png`, `farm-layouts.png`) show every larger ruin family and field outline even when the four map seeds don't select them all:

```sh
/path/to/Godot --path . --script tools/terrain_preview.gd -- /tmp/terrain-previews
```

Recent Godot 4.7.2 checks on Apple M2 generated default 256×256 archipelagos in 333–416 ms, including shaped farm placement. The 512×512 seed-12345 benchmark generated its world in 1088 ms, using 110 terrain chunks (450,560 bytes of terrain payload, excluding objects and engine/container memory). Native panning at 2400 world pixels/s recorded zero missing visible chunks, 0.406 ms renderer CPU time and 18.458 ms total frame time at the 95th percentile. These are development measurements; they do not measure colony AI or guarantee maximum-size world performance.

Generation examines the finite map, so scratch storage and work grow with area. Independent islands are capped at eight, with 64 placement attempts per satellite; pools at 48; ruins at 256 with 96 attempts per site; farms at 128 with 64 placement attempts per plot and at most 72 access-path cells. Farm routing has its own shared search budget matching the road planner. Road graph candidates use four nearby sites within 384 cells and four gate pairs per link. Bridge chains have at most eight spans and three alternatives. Connections have at most 768 steps, A* regions at most 262,144 cells, and total routing search area at most 6,291,456 cells per generation request. Exhausted or infeasible links remain unpainted. The 4096-cell dimension guard is an input limit, not a measured performance guarantee. Navigation scheduling, world paging and colony simulation remain future work.
