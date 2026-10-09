# Terrain generation

The runtime world is a signed ocean, not a finite map loaded into memory. The current generator is version **28**. A world manifest pins the seed, complete profile and built-in content fingerprint. The local launcher automatically discards incompatible saves; historical recipes and saves are not supported.

## Geographic hierarchy

`OceanAtlas` indexes possible archipelagos on a 24,576-cell planning lattice. Seeded anchors jitter by up to 6,000 cells; local priority thinning keeps accepted archipelagos at least 18,000 cells apart. Each has bounded 6,400-cell support, leaving at least 5,200 cells between archipelago supports. Archipelagos contain six to nine unequal local groups, each with several substantial home islands, 26–34 medium island attempts and 26–36 smaller island attempts. Sixteen to twenty-eight outlier attempts add detached coasts. Collision rejection can reduce these counts. The default island scale is 0.5; travel distances remain independent of this setting.

Group centers follow a bent backbone with unequal lateral branches. Random span, curvature, twist, branch breadth, side bias and orientation produce broad clusters, crooked chains, open crescents and separated lobes without a catalogue of fixed silhouettes. Each local group has asymmetric pockets and its own axes and orientation. Larger medium islands give the groups visual weight; small islets remain plentiful. A temporary 512-cell spatial index limits placement collision checks to nearby recipes and is discarded before publication. Whole-chunk footprint reservations and minimum water gaps are checked together.

Recipes have stable IDs, bounds, seeds, orientations and geographic roles. Small islands are unclaimed. Gateways plan home candidates in bounded pages of a deterministic square spiral; PostgreSQL persists the exhausted-page cursor and unique player/island claims. New players can be placed in further archipelagos without generating intervening ocean or scanning every previous claim.

`DomainAtlas` assigns every 32×32 chunk permanently. Complete island bounding footprints cannot overlap, so a chunk never contains two islands. `DomainEnvelope` builds the shared local-water envelope independently of ownership. Final land silhouettes provide a guaranteed 192-tile shore belt. Regional seabed samples at chunk centers are overlaid with the same finished island heights used by streamed terrain, including submerged slopes and pool bottoms. Water depths are clamped at zero over land, then smoothed with a padded 5×5 box average. Shelf waters extend the belt when `(distance_to_shore / 768)^2 + (depth / 300)^2 <= 1`. The depth is a native generation unit; it is not a nautical measurement. This soft depth-and-distance rule follows shelves without giving an arbitrarily long shallow ridge unlimited territory.

Circular closing with a 384-tile radius smooths each connected coastal/shelf group separately and suppresses narrow ocean incursions within it. It does not globally bridge independent groups across deep water. Enclosed waters stay island-owned even when deep. Detached shelf patches with no cardinal connection to an island footprint are discarded. The cleanup converges before ownership is published. Sheltered water can exceed the coastal/shelf target. Outlying islands can retain compact, separate coastal domains, with far-ocean domains between them and the main shelf.

`DomainPartition` assigns this envelope through native deterministic best-first growth from every reserved footprint, ordered by squared straight-line proximity. Every new chunk attaches through a cardinal same-owner neighbor, guaranteeing one connected domain per island. One rule serves interior and exterior islands. All geometric work uses local chunk coordinates, including distant signed addresses. Work-buffer rectangles do not determine coastlines or territory borders.

Servers build cold archipelago plans through `DomainPlanningService` on bounded workers. Reserved island footprints route immediately from their recipes while their water plans warm in the background. Concurrent requests share an archipelago job; publication, cache eviction and callbacks run on the server thread. Queue overload returns a retryable failure. No cold plan blocks socket polling or host heartbeats. Completed plans use the atlas's 32-entry LRU cache and indexed water ownership reads.

Water outside the depth-guided envelope uses regular 32×32-chunk ocean domains. Archipelagos are independent. Domain identity and boundaries are independent of exploration order and physical host placement. Version 28 pins the expanded atlas and its depth-guided partitions. Terrain artwork is unchanged.

## Height and depth

`TerrainKernel` in `native/src/terrain.cpp` owns the expensive height and domain samplers. Shelf support comes from each archipelago recipe, so changing atlas extent also changes its bathymetry. Integer lattice hashes, domain warping, broad ocean basins, submarine ridges, troughs and archipelago platforms form the seabed. A globally anchored 16-cell interpolation grid keeps samples identical across generation boundaries, including distant negative coordinates. Noise objects and buffers belong to each request.

Island batches add unequal connected ridge skeletons, taper, curvature, branches and curved inlets. Signed height above sea level produces the initial land mask. `IslandGeometry` finishes connected useful land and enclosed pools. Native batches in `native/src/landscape.cpp` identify connected land and exterior ocean, then reconcile heights with the final coastline using a linear-time octile distance transform. This produces shallow shore water and bounded pool depths. Scratch buffers belong to each request. Height and coastal-depth batches are capped at 1,048,576 cells; land connectivity and exterior-ocean scans also serve finite authoring maps up to 4096×4096. These batches have no duplicate GDScript implementations. Feature edges blend back into the regional seabed. `IslandTerrainGenerator`, domain allocation and the authoring height sampler share this baseline; decoration runs only when terrain is requested.

Depth is in game world units, not calibrated metres. It is available through `depth X Y` and diagnostic previews. The ocean keeps the original water artwork, palette and animation; depth does not recolor it. Ship draft, diving and underwater gameplay are not implemented.

## Landscape and decoration

The island pipeline uses independent stage seeds and a strict `TerrainGenerationProfile`:

- Landscape refinement keeps land away from feature edges, preserves usable connected interiors and adds enclosed pools.
- Soil uses slope, habitat and water proximity to place restrained wet banks and muddy pockets. Mud is a natural ground material, separate from paths.
- Beaches flood-fill ocean-connected water and paint attached coastal stretches with wet sand at the water and dry sand inland. Pools retain an unsanded buffer. Materials do not change island geometry.
- Vegetation uses broad forest patches and habitat eligibility. Grass, exposed beaches, wet banks and interior mud have different tree/bush densities; structure footprints and the starting clearing remain clear.
- Sparse ruins use several room/courtyard families, mostly clean floors, damaged edges and purposeful entrances. Farms use bounded parcels, crop rows, fences, gates and access.
- One-cell paths connect destinations through bounded routing. Bridges cross eligible local gaps. Infeasible links remain unpainted; paths are not random decorative scribbles.

`TerrainContext`, `HabitatField` and the decoration passes remain isolated GDScript worker code. The C++ kernel handles seabed and island-height loops. Finite terrain utilities exist for authored fixtures and previews; they are not another playable authority mode. Terrain meshes, foliage and shadows are presentation only.

## Dynamic loading

`TerrainService` coalesces requests by 512×512 generation region, runs a configurable one-to-eight worker budget and caches at most eight generated regions per host. Each request owns its mutable generator state. Baseline chunks are disposable; SQL stores sparse authoritative edits separately. A chunk snapshot overlays its domain's committed edits on the regenerated baseline.

Clients request at most eight chunks concurrently and retain at most 160. Mesh prefetch and network interest use the same footprint plus a neighbour halo. Snapshot arrival invalidates only affected chunk meshes; it does not rebuild the entire generation region. Travel unsubscribes and evicts the old working set. Terrain residency does not determine simulation ownership or require allocating the ocean between destinations.

## Validation and previews

`generation_test`, `ocean_generation_test`, `infinite_ocean_test`, `bathymetry_test`, `soil_test`, `vegetation_test`, `beaches_test`, `domain_test` and `domain_planning_test` cover deterministic recipes, useful land, islands/pools, finished depth and decoration seams, habitat, separate coastal groups, bounded asynchronous planning and signed distant addresses. `tools/test_cluster.py` tests responsive cold planning, streamed authoritative terrain and production-client travel/reconnection. `ocean_render_test` checks visible coverage, floating-origin pixels and original water colours.

Run `python3 tools/validate.py --visual` for the current complete suite. Diagnostic tools include `tools/ocean_atlas_preview.gd`, `tools/ocean_preview.gd`, `tools/bathymetry_preview.gd`, `tools/soil_preview.gd`, `tools/vegetation_preview.gd` and `tools/beach_preview.gd`. They explicitly materialize local fixtures and use the production renderer; they do not create player saves or another simulation authority.

`python3 tools/domain_partition_preview.py --seed 12345` exports an 80,000×50,000-tile simulation partition chart, an automatically sized starting-archipelago detail and a depth/domain comparison and an archipelago shape gallery to `builds/domain-map/`. It requires NumPy, Pillow and Matplotlib. Godot samples the production `DomainAtlas.domain_for_chunk` for every chunk around each archipelago; the Python renderer composes these with the regular far-ocean blocks. The bathymetry panel uses the same smoothed finished heights as the envelope. `--reuse` redraws a matching existing export. `--compare PATH` adds full-map and three-region comparisons against an earlier export with the same seed and island layout. Godot script errors fail the export even if its process exits successfully. The images identify geographic domains, independently of claims, active actors and physical hosts. Land silhouettes include the final coast and pools; borders represent actual domain ownership. This read-only tool starts no servers and writes no player saves.

`tools/ocean_atlas_preview.gd -- PATH SEED --gallery-only` renders six finished archipelago shapes without starting a world or servers. It requires a native renderer and exports `archipelago-gallery.png` plus `gallery.json`, including actual land area and recipe radius statistics. Panels fit each archipelago independently and label their world dimensions.
