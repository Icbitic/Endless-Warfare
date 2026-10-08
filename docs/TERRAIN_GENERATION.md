# Terrain generation

New default worlds are an open ocean of distant archipelagos. Large islands, secondary islands and wilderness islets share underwater ridges and shelves, separated from other archipelagos by deep basins. Natural ground is **grass, mud, dry sand, wet sand and water**, with sheltered beaches, enclosed pools, forest stands, clearings, sparse ruins and abandoned farms. This update changes no asset artwork.

Use `newocean 12345` in the developer console. `home` returns to your island, `islands` lists nearby island IDs and ownership, and `tpisland <index>` visits a listed island. Existing saves retain their original generation rules. Normal save and autosave policy applies to new worlds.

## Geography and generation

`OceanAtlas` reconstructs local geographic recipes from a seed and signed integer addresses. A 16,384-cell index locates jittered candidates; neighbor priority thinning reserves at least 12,000 cells between archipelago centers. The index does not form coastlines. Bounded 3,800-cell feature support leaves at least 4,400 cells of open ocean between archipelagos. No global plan is allocated and exploration order cannot change neighboring geography.

Bent and sometimes branching ridges carry a hierarchy of dominant islands, smaller substantial islands, and scattered islets. Home-capable island envelopes reserve at least 128 cells between them; every separate uplift reserves at least 32 cells. Actual shores are farther apart, and no generated bridge spans these passages. Some substantial islands remain unclaimed for later players. Each recipe has a stable `archipelago-address/island-index` ID independent of its storage regions and ownership.

`OceanElevation` combines broad hash-addressed deep basins, distance-based continental shelves, variable-width island ridges, branching peninsulas, domain warping and bounded coastal detail. Signed elevation above sea level becomes land. Broad seabed elevation is bilinearly interpolated on a globally anchored 16-cell grid, while island detail is sampled in integer-relative coordinates. Queries include the interpolation halo and compact feature falloff, keeping the depth field continuous across region boundaries. Pools and shoreline cleanup reconcile their height values with the final land/water mask. Depth is world data exposed by the console and diagnostic charts; in-game water retains its original artwork, palette and existing animation. Ship draft, diving and underwater gameplay are future systems.

`OceanTerrain` materializes complete islands and applies the shared decoration passes before slicing them into storage regions. Mostly untouched islets and some larger wilderness islands skip ruins and farms. Other islands reuse the established compounds, meaningful one-cell paths and abandoned fields. A mutex-protected LRU shares immutable complete features between workers, bounded to 1,500,000 source cells. Region installation copies their cells, so gameplay edits cannot mutate the cached baseline.

Positive-size finite maps retain `OceanLayoutPlan` and `IslandContour`, including their original bounded placement and bridge rules. These implementations remain necessary for version-14 procedural saves; they are not used to generate the new open ocean.

References informing the composition are [Le Guin's Earthsea map](https://www.ursulakleguin.com/maps-of-earthsea) for a fantasy sea with varied islands and broad empty reaches, and [NASA's Mergui Archipelago imagery](https://science.nasa.gov/earth/earth-observatory/mergui-archipelago-79831/) for branching coasts and smaller island clusters. These are design references; no reference artwork is copied into the assets.

`TerrainGenerator` coordinates worker-owned passes in `core/generation/`:

1. `OceanTerrain` derives each open-ocean island from elevation, then `LandscapePass.complete` smooths coast pixels and adds enclosed pools. A flood fill retains one connected landmass per stable island ID. Only substantial islands reserve a starting clearing. Each feature has water padding without clipping its shoreline. On positive-size maps, `LandscapePass` retains the older bounded generators and their outside water ring. Small maps and explicit `ocean_density = 0` retain the compact generator for fixtures and local maps.
2. The generator materializes the land/water mask into sparse terrain arrays, preserving the original gameplay handles.
3. `SoilPass` measures a bounded distance from water and combines that influence with continuous patch/detail noise. Mud forms beside the sea and pools without changing any land/water cells. Grass remains dominant, with a four-cell grass buffer around the reserved start. `mud_density` can disable this stage. Mud stays walkable and supports overlays; a content patch disabling either flag prevents its generation.
4. `BeachesPass` flood-fills only ocean-connected water and measures a six-cell inland band. Broad seeded noise chooses coastal stretches, with variable widths and wider sheltered inlets. Widths propagate inland from the nearest coast so sand stays attached to its beach. Wet sand follows the water; lighter dry sand lies inland. Enclosed pools keep a two-cell unsanded buffer. Beach painting changes materials without changing any land/water geometry, and keeps the reserved start clear. A mod disabling sand walkability or object support disables this stage.
5. `RuinsPass` stamps rotated layouts from `RuinBlueprints`. Six larger families have distinct plans: three wings around a grass courtyard, an L-shaped manor with a detached store, a farmhouse/barn compound, a workshop and loading yard, a cross-shaped chapel with a separate tower, and a gatehouse with two lodges. Wing unions remove shared exterior walls; doors and room divisions vary with the seed. Cabins, divided rooms, farmsteads, L-shaped lodges and twin sheds remain smaller fallbacks. Families are not repeated until the relevant pool is exhausted. The first site uses the starting island; later sites prefer unused substantial islands and try alternatives when the preferred island cannot fit a site. Small islands favor compact layouts. Archipelago maps of at least 192 cells attempt at least two sites when the profile permits. Placement retains dry margins, footprint separation and starting clearance. Collapsed masonry and missing floor patches form connected sections, with floor loss biased toward fallen walls. Doorways survive decay. Retained floors use 90% clean, 8% cracked and 2% heavily cracked art. Authored one-cell yard paths connect gates; each outward entrance reports its owning site.
6. `RuinPathsPass` builds a sparse network between nearby sites, preferring short links and gates facing the destination. A spanning forest avoids unnecessary cycles. `RoadRoutePlanner` compares complete endpoint-tangent curves, then uses bounded cardinal A* around obstacles when needed. Costs favor existing roads and drier ground. Visible waypoints and cubic segments round constrained routes when the clearance permits. `TrailCurve` rasterizes a continuous one-cell centerline. Routes avoid every building footprint except their chosen entrances, occupied cells, the protected start and shore edges. Junctions can branch, but two-by-two paving is rejected. A lone site gets no outdoor extension. A failed connection paints no partial road.
7. `BridgeCrossings` surveys straight horizontal/vertical spans between distinct dry islands. Both banks need dry approaches; spans contain at most twelve water cells. A small island graph finds bridge chains, including crossings via an intermediate island. The road planner must complete all land approaches and bridge sections before painting any part. Bridges retain water beneath their walkable decks, with abutments on both banks. Wide sea gaps stay open. Reused bridge spans are counted once.
8. `FarmsPass` places bounded fields beside existing ruins, after the main roads are complete. `FarmLayouts` composes orthogonal stepped, L-shaped, terraced and divided-parcel outlines independently of site selection and painting. Each occupied cell and its two-cell margin must fit on fertile grass/mud ground, away from the starting clearing, shorelines, other sites and roads; unused corners retain their natural ground and vegetation. The same road planner connects a real ruin entrance to an open field gate before any field or access path is painted. Gates avoid corners and have a clear outward approach. Beds adjust their lengths to the outline and leave grass aisles and a fence buffer; divided parcels have an internal gate. Parallel beds use separate tilled-soil floor overlays and young/mature crop foliage, with fallow rows and short harvested gaps. Wooden perimeter fences retain most sections, with a few connected weathered gaps; intact fences block movement. Grass aisles and the occupied plot footprint remain free of trees. Infeasible plots leave no partial roads or fences.
9. `VegetationPass` uses continuous forest/moisture fields for trees, dead trees and bushes. Wild plants avoid structural tiles, roads, bridge decks, cultivated plots and the starting clearing. Wet sand has no wild plants; dry sand has only sparse trees and bushes. Per-cell randomness keeps unchanged positions stable around occupied cells.

Scratch buffers, noise objects, graphs and RNGs belong to one generation request. Passes use separate seed salts and read no autoloads, scene nodes or textures. Generation runs on the session worker and hands over a completed world to rendering, persistence and networking. Changing decoration settings preserves geography; disabling mud or beaches preserves every land/water cell.

## Dynamic terrain lifetime

`GameSession.new_world(0, seed)` uses open-ocean procedural storage. Positive-size oceans of at least 1024 cells keep finite procedural storage. Startup generates one region containing a useful island interior. `TerrainStream` requests 512×512 storage regions around the camera, prefetches nearby regions, and generates at most two jobs concurrently. Each job owns scratch data and reads only a frozen registry and copied profile. Main-thread installation checks a world epoch and discards obsolete work after replacement or fast travel.

Geography is independent of storage regions. A requested region generates intersecting complete island recipes and copies only the cells within its bounds. Adjacent regions agree on coastlines, pools, soil, structures and vegetation. Open-ocean chunks also carry disposable packed elevation buffers, including ocean-only regions. The renderer waits for terrain and its neighbor halo before building autotiles. Unknown terrain is explicitly unavailable to navigation and commands; it is never accepted as known empty water.

Absolute addresses remain integral, with a supported range of ±1,000,000,000 cells on each axis. Camera motion rebases the local presentation after 4,096 pixels. Both 2D meshes and the orthographic 3D foliage/shadow pass subtract that integer origin before converting to floating point. GPU cosmetic phases use a bounded periodic coordinate domain; they do not affect geography or simulation. Saved camera state includes the integer origin. Traveling far allocates only local regions, with no intervening ocean or single global navigation grid.

The default LRU target is 12 resident regions, protecting the camera's prefetched area and explicit simulation pins. Up to 12 distinct command/simulation regions can be pinned. A gameplay command targeting unloaded terrain pins its area, waits for generation and applies on an authoritative tick; it times out after 30 seconds if terrain cannot become ready. Rendering has its own independent mesh cache.

Generated baseline chunks are disposable. A bounded, sparse edit journal records changed cell/layer addresses and removal tombstones independently of resident data. Edits are reapplied when a region returns and captured with the procedural descriptor in saves. Unchanged exploration does not dirty terrain. Stateful scripted objects retain their definition in that journal; unloading suspends their callbacks without deleting state or replaying creation on return. Future colonies need an explicit simulation-interest policy; keeping terrain loaded is not a substitute for offscreen colony simulation.

Dynamic generation and unloading apply to terrain and presentation meshes. Home claims are persistent; ships, colonists, jobs and offscreen colony simulation remain future systems.

## Profiles

`TerrainGenerationProfile` validates and copies settings before worker startup:

| Setting | Default | Purpose |
|---|---:|---|
| `coast_roughness` | 0.55 | Coast irregularity |
| `island_density` | 1.0 | Local islet count multiplier, maximum 3; 0 removes islets from ocean groups |
| `ocean_density` | 1.0 | Archipelago count multiplier, maximum 2; 0 selects the compact generator |
| `river_probability` | 0.0 | Optional inland stream probability; disabled by default |
| `pond_density` | 1.0 | Pool count multiplier; 0 disables pools |
| `mud_density` | 1.0 | Wet-patch intensity; 0 disables mud, maximum 3 |
| `beach_density` | 1.0 | Coastal stretch coverage; 0 disables beaches, maximum 3 |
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
var error = await session.new_world(0, 12345, profile)
```

The same size, seed, profile, generator version and engine reproduce the same data. Generation accepts fresh worlds and valid profiles. These are engine-side extension points; the public v1 mod SDK does not yet register generation passes or blueprint packs.

## Saves and co-op

Generator version **15**, streaming descriptor **2**, and `world.size = 0` identify open-ocean worlds. Document codec 2 and SQLite schema 1 remain unchanged. Metadata stores the generation recipe, sparse edits and `world.claims`; baseline terrain and depth buffers are regenerated. Finite version-14 worlds keep descriptor 1 and the retained finite generator. Unsupported future versions and generation-affecting content changes fail explicitly instead of regenerating a different world.

`IslandClaims` belongs to world state, separate from the atlas. The authority assigns each persistent player one unused substantial island; islets are never automatically claimed. Records contain a hashed player ID, stable island ID and exact center. Decode validates uniqueness, canonical recipe IDs, eligibility and coordinates before replacing the live world. Returning identities reuse their existing claim. `PlayerIdentity` keeps the local private co-op credential outside saves; online account verification and a player-facing island-selection interface remain future work. Built-in editing and interaction commands cannot modify another player's reserved island envelope. Unclaimed land is shared.

Fully materialized saves keep their original chunks and are never regenerated. Optional `geography` records preserve bounded-map archipelago/group/island membership; they have no ownership semantics. Historical generation versions 2–12 and saves without metadata remain readable. Missing historical additive settings normalize to zero. The terrain journal validates addresses, duplicate records, layer membership and stable-ID remapping before a live world is replaced.

Protocol 4 transfers stored chunks or the procedural descriptor and journal, plus persistent claims and scripted state. The handshake binds a private co-op credential to a persistent identity rather than a transient peer number; duplicate active identities are rejected. Claims update on existing clients and in joining snapshots. Procedural clients reconstruct local baselines, while gameplay edits remain host-authoritative. This requires the same engine, generator version and compatible mod profile on every peer.

Original handles 0–13 and their layers are unchanged. `core:mud` remains terrain handle 14; `core:bridge` is appended as path handle 15. Farm additions append `core:tilled_soil` at floor handle 16, `core:young_crops` at foliage handle 17 and `core:ripe_crops` at foliage handle 18. `core:sand` and `core:wet_sand` append terrain handles 19 and 20. Historical content tables remain readable, and mod handles remap by stable ID. The original `core:mud_road` at handle 5 remains a path. Content mods can reuse mud, dry/wet sand and bridge visuals through the registry. `supports_bridges` on terrain and `spans_water` plus `walkable` on a path allow mod-defined bridge decks. Ordinary roads cannot make water walkable. Removing a bridge section invalidates navigation through that crossing.

Farm soil, crop stages and fences are ordinary saved overlays. These are abandoned landscape features: crop growth, harvest jobs, inventories and production are not implemented. The separate soil/plant layers and namespaced definitions allow future systems or code-mod behaviors to operate without changing generation or adding a node per crop.

The host applies gameplay changes. Fully stored worlds transfer finished chunks; procedural worlds transfer the descriptor and edits and reproduce local baselines. Both paths buffer changes made during snapshots and support late joins.

## Rendering and verification

Existing maps now display separate pixel animation frames for water, living foliage, grass blades and crop tips. Animation belongs to the chunk renderer and changes no generated cells, saves or network state. Banks, soil, roots and trunks remain anchored; natural blades beneath structural overlays stay at rest. TileSet layouts and non-shadow artwork remain unchanged; [original assets are backed up before cast-shadow cleanup](ASSET_SHADOWS.md). See [environment animation](ENVIRONMENT_ANIMATION.md) for the asset build, phase behavior, mod inheritance and capture tool.

The half-cell-offset display grid covers all **625** corner combinations of the five materials. `TerrainBlendAtlas` compiles an immutable material-key lookup once, reusing all 81 original grass/mud/water regions and their variants exactly. Sand combinations preserve the authored sea silhouette while replacing the grassy bank with a flat damp edge. Identical pixel regions share atlas space. Chunk meshes and foliage masks read the same lookup, including mod definitions inheriting sand. Sand spawns no meadow blades and receives the same pixel shadows as other ground. The separate `asset/terrain/beach-sand.png` sheet is reproducibly built from quiet palette patterns in `beach-sand.json` with `tools/build_beach_art.gd`; existing images are never overwritten. Existing mud and shore pixels combine in a runtime atlas, preserving the authored banks. Missing diagonal mud shapes reuse authored corner quarters. Runtime row and road copies remove only the flat grass backing; foreground pixels and all source files stay unchanged. Dirt/stone approaches visually connect across material changes and bridge abutments. Bridges use the original three horizontal sections and three vertical sections. Horizontal supports extend one cell beneath the deck; clipped neighboring halves keep them visible across chunk boundaries without draw-order dependence. Farm rows choose authored left, middle, right and isolated sections; crop connectivity reads the soil row beneath, so missing plants do not create false bed ends. Both crops and connected fences use chunk halos, and crop/fence edits invalidate neighboring meshes. Gameplay paths remain one cell wide. A per-quad atlas clamp prevents adjacent texture art from leaking at fractional zoom.

`generation_test.gd` verifies repeatability, decoration isolation, small/odd dimensions, ocean margins, protected start space, separate islands, enclosed pools, accessible sparse ruins, connected collapse sections, floor wear, shaped farms, complete plot access, vegetation exclusion, unchanged geography and older metadata. Road fixtures cover all gate orientations, useful distances, no wilderness dead ends, three-site networks, pond detours, unbridgeable gaps and bridge chains. All eleven ruin families remain accessible in all four rotations across three room variants. Farm fixtures check every outline at small and large dimensions with gates on each side, bed and parcel access within the footprint, and natural water in unused corners. Core tests cover bridge placement, water/deck navigation, removal invalidation, fence gates and crop/soil layering, and save round trips. Mod tests cover custom bridge/water rules, farm visual inheritance and historical ID remapping. Real ENet tests compare the entire generated archipelago and verify a client bridge repair through authoritative deltas and late-join snapshots.

`terrain_render_test.gd` compares the production renderer with a complete CPU image for all material corners, road transitions, all crop-row sections/stages, soil beneath missing plants, connected fences, both bridge orientations, support halves across chunk seams, edited corners and integer/fractional zoom/pan. Only exact texel boundaries permit independently drawn layers to choose either adjacent authored texel; the CPU reference composes those permitted choices. This also covers transparent glyph edges exposing terrain or soil underneath. Only authored translucent fence shadows allow a one-byte CPU/GPU blend difference. Opaque interiors and unrelated atlas pixels still fail.

`beaches_test.gd` checks ocean-only placement, pool buffers, stable land/water geometry, sparse vegetation, mod inheritance and flags, all material combinations, exact original atlas preservation and pre-beach save tables. `beach_render_test.gd` compares all 625 rendered corners against an unpartitioned CPU image at integer/fractional zoom, edits a four-chunk junction, and verifies object/cloud shadows on both sands without simulation changes. It also runs against the exported PCK.

`TerrainGenerator.report` exposes island labels/bounds, independently stamped coast count, site layouts/bounds, farm shapes/occupied footprints/gates/access/rows/counts, soil/beach counts, road endpoints, unique bridge spans, routing search cells and stage timings. Road cell counts exclude authored paths already inside footprints. These diagnostics are not saved gameplay state. The graphical preview tool captures four whole maps, ruins, muddy banks, road destinations, bridge details and fenced-farm galleries with the production renderer. Controlled contact sheets (`ruin-layouts.png`, `farm-layouts.png`) show every larger ruin family and field outline even when the four map seeds don't select them all:

```sh
/path/to/Godot --path . --script tools/terrain_preview.gd -- /tmp/terrain-previews
```

Generate open-ocean bathymetry charts, a complete decorated island and streamed in-game closeups with:

```sh
/path/to/Godot --path . --resolution 1024x768 --script tools/ocean_atlas_preview.gd -- /tmp/ocean-previews 12345
```

Charts sample the production elevation field; the decorated island includes the final pools, beaches and structures. Closeups use the production terrain streamer and renderer. `--closeups` skips the broad charts. The older `ocean_preview.gd` tool remains available for finite maps. Generation and rendering benchmarks do not establish a future colony simulation frame-rate guarantee.

Capture four current beach closeups with `Godot --path . --script tools/beach_preview.gd -- /tmp/beach-previews`.

Procedural requests examine only intersecting features. Open-ocean archipelagos attempt 5–7 primary uplifts, an optional secondary branch and 12–22 islets; rejected placements leave sea passages. Finite plans retain their old caps of 32 archipelagos and four major groups each. Pools, ruins, farms and routing retain bounded budgets: four nearby road candidates within 384 cells, four gate pairs per link, at most 768 route steps, 262,144 A* cells and 6,291,456 total searched cells per feature. Infeasible links remain unpainted. The sparse journal allows 262,144 distinct cell/layer edits; gameplay batches preflight capacity. Claims cap at 4,096 persistent players; the present ENet transport permits eight remote peers. These are explicit implementation limits, not colony-performance guarantees.

`infinite_ocean_test.gd` checks five seeds, geographic spacing/hierarchy, connected useful land, signed distant coordinates, exact regeneration, depth and decoration seams, claims, JSON/SQLite round trips and legacy compatibility. `network_infinite_peer.gd` runs separate host, client, returning client and late-join processes, checking persistent homes, ownership rejection, live claim replication and edits into host-unloaded terrain. `ocean_render_test.gd` checks full visible coverage, stable pixels across rebasing, far negative-coordinate travel, eviction and edited return visits in a real rendered window. Deep-ocean pixels must match the original water artwork in both the 3D presentation and 2D fallback. `packed_ocean_check.gd` verifies procedural generation, home claims and sparse edit saves against an exported PCK.
