# Terrain generation

The runtime world is a signed ocean, not a finite map loaded into memory. The current generator is version **38**. A world manifest pins the seed, complete profile and built-in content fingerprint. The local launcher automatically discards incompatible saves; historical recipes and saves are not supported.

## Geographic hierarchy

`WorldRegionPlanner` indexes geographic regions on a 24,576-cell planning lattice. Seeded anchors jitter by up to 6,000 cells; local priority thinning keeps accepted archipelagos at least 18,000 cells apart. Each landscape has bounded 6,400-cell support, leaving at least 5,200 cells between supports. Anchor queries are cheap and reject nonintersecting sites before any elevation is built. Planning returns typed `WorldRegionPlan` descriptors without building elevation. `WorldRegions` dispatches through a small built-in provider table and retains at most 16 completed regional fields. `ArchipelagoGenerator` is the current provider; `ArchipelagoAtlas` is its island-only view for domain and home discovery. Additional region kinds belong to this same planning grid and must have bounded influence. No fishing-ground generator is implemented.

The native regional generator creates a shared signed landscape first. Four geographic families (drowned highlands, volcanic arcs, skerry labyrinths and lagoon provinces) combine with four compositions (an open inner sea, two unequal provinces, a fading frontier and irregular branching groups). Curved ridges, uneven breadth and height, shared domain warping, sinuous erosion, warped fractures, lagoon basins and explicit deep crossings shape this landscape. The rules have continuously varying parameters, orientation and unequal branches. These are stylized geographic approximations, not a tectonic or hydraulic simulation.

Sea level discovers connected island components on a globally anchored 16-tile lattice. No independent island uplift or random oval island pockets remain. Fine coastline detail also samples the same regional field. The island scale changes fracture spacing within the regional landscape; it does not compress ocean travel distances. Components with at least 6,500 coarse land tiles and a useful interior become claimable islands. Smaller or narrow landforms remain unclaimable islets. Wider flooded fractures create natural passages. A deterministic largest-first selection enforces a 96-tile water passage between substantial islands, allowing a further 48 tiles for interpolation, detail and smoothing. A conflicting substantial component is rejected whole, never clipped at chunk borders. Oversized components are also lowered below sea level before publication. Complete sampling batches are capped at 961 by 961 tiles. Substantial islands reserve conservative chunks following their actual coast, rather than their square sampling rectangle. Their reservations cannot overlap. Islets neither compete for this spacing nor reserve chunks; they may share a chunk with another landmass.

`arch.landforms` contains all rendered terrain recipes; `arch.islands` contains only substantial domain islands. Terrain `code` indexes a packed feature-identity lattice. Independent `domain_code` indexes domain islands, with zero for islets. Recipes have stable IDs, bounds, seeds, orientations and geographic roles. Islets are omitted from home candidates and inherit the island or far-ocean domain already covering their chunk. Gateways plan home candidates in bounded pages of a deterministic square spiral; PostgreSQL persists the exhausted-page cursor and unique player/island claims. New players can be placed in further archipelagos without generating intervening ocean or scanning every previous claim.

`DomainAtlas` assigns every 32×32 chunk permanently. A bounded 32-entry anchor-neighborhood cache avoids repeating seed hashes for nearby ownership lookups. Substantial coast reservations cannot overlap. Islets never seed domain ownership or the coastal envelope, including when they share a substantial island's chunk. `DomainEnvelope` builds the shared local-water envelope independently of ownership. Final substantial-island silhouettes provide a guaranteed 192-tile shore belt. Islets remain physical terrain and affect seabed samples, but create no shore belt of their own. Regional seabed samples at chunk centers are overlaid with the same finished island heights used by streamed terrain, including submerged slopes and pool bottoms. Water depths are clamped at zero over land, then smoothed with a padded 5×5 box average. Shelf waters extend the belt when `(distance_to_shore / 768)^2 + (depth / 300)^2 <= 1`. The depth is a native generation unit; it is not a nautical measurement. This soft depth-and-distance rule follows shelves without giving an arbitrarily long shallow ridge unlimited territory.

Circular closing with a 384-tile radius smooths each connected coastal/shelf group separately and suppresses narrow ocean incursions within it. It does not globally bridge independent groups across deep water. Enclosed waters stay island-owned even when deep. Detached shelf patches with no cardinal connection to an island footprint are discarded. The cleanup converges before ownership is published. Sheltered water can exceed the coastal/shelf target. Outlying islands can retain compact, separate coastal domains, with far-ocean domains between them and the main shelf.

`DomainPartition` assigns this envelope through native deterministic best-first growth from every reserved footprint, ordered by squared straight-line distance to actual reserved chunks. The nearest source propagates with each candidate; overlapping sample rectangles never influence ownership. Every new chunk attaches through a cardinal same-owner neighbor, guaranteeing one connected domain per island. One rule serves interior and exterior islands. All geometric work uses local chunk coordinates, including distant signed addresses. Work-buffer rectangles do not determine coastlines or territory borders.

Servers discover cold regional fields and build water partitions through `DomainPlanningService` on bounded workers. Discovery publishes recipes first and releases reserved land requests before water partitioning finishes. Already known reservations route immediately while their water plans warm in the background. Concurrent requests share an archipelago job; publication, cache eviction and callbacks run on the server thread. Queue overload returns a retryable failure. Neither field discovery nor a cold water plan blocks socket polling or host heartbeats. Gateways discover home-candidate pages through `HomePlanningService`, with coalesced jobs, bounded admission and a four-page cache. Empty geographic pages remain valid and advance claim discovery; queue overload is a separate retryable result. Completed plans use the atlas's 32-entry LRU cache and indexed water ownership reads.

Water outside the depth-guided envelope uses regular 32×32-chunk ocean domains. Archipelagos are independent. Domain identity and boundaries are independent of exploration order and physical host placement. Version 31 unifies regional discovery, shared finished geometry and terrain/domain height composition, and removes the alternate finite-world generator. Terrain artwork is unchanged.

## Height and depth

Built-in providers implement `generate(plan, world_seed, profile)`. A region can contain spatial metadata without changing terrain. Providers that change geography publish the native field buffers (`field_origin`, `field_size`, `elevation`, `field_features`, `center`, `reach`, `seed`) and optional landform recipes; `WorldEnvironmentSampler` composes only these physical fields. Adding a region kind means defining its planning selection and seed namespace, then registering its provider in `WorldRegions.PROVIDERS`. It does not require another terrain-loading or actor-ownership pipeline.

`native/src/geography.cpp` owns regional landscape construction, island discovery and the shared `OceanField` sampler. Integer lattice hashes, broad ocean basins, submarine ridges and trenches provide the deep-ocean background. Regional fields transition to that background inside their bounded support. A globally anchored 16-cell interpolation lattice makes sampling independent of request boundaries, including distant negative coordinates. Noise uses local regional coordinates to preserve precision. Elevation and terrain identity together use about 5.2 MB per field; it is generated only for intersecting/explored archipelagos, never for the intervening world.

`TerrainKernel.elevation_grid` samples the signed field. `seabed_grid` provides its water-only baseline, and `island_grid` extracts a complete landform from the same heights using terrain identity, independently of chunk ownership. `feature_grid` batches the same warped terrain identity for diagnostics; it does not own submerged water. `IslandGeometry` refines connected land, preserves usable interiors and adds enclosed pools. Its shared cache retains at most 4,000,000 height cells with their masks/topology and precomputed land-chunk footprints. Domain allocation reuses these footprints rather than rescanning every island tile. Native batches in `native/src/landscape.cpp` identify land and exterior ocean, then reconcile finished coast depths with a linear-time octile transform. An eight-cell centred survey of the original elevation gradient varies the shore profile: gentle shelves stay shallow, steep banks deepen sooner. The profile starts half a cell from land centres and meets the regional seabed at its sampling perimeter. No chunk-boundary coastline trimming remains. Finished land and enclosed water own their complete footprint. Composition starts with zero exclusive owners and resolves them from the finished exterior-ocean masks. Open-water slopes always combine with the regional seabed by their shallowest height, regardless of coarse island IDs or traversal order. This avoids ID-shaped depth steps while protecting land and whole pools. `WorldEnvironmentSampler` runs the same native `compose_island_grid` for streamed terrain, domain bathymetry and geographic charts.

`native/src/terrain.cpp` owns bounded sampling batches, shore distances and connected territory growth. Height and coastal-depth batches are capped at 1,048,576 cells; land connectivity and exterior-ocean scans also serve handcrafted test buffers up to 4096×4096. Scratch buffers and noise objects belong to each request. These batches have no duplicate GDScript implementations. `IslandTerrainGenerator`, domain allocation and the authoring sampler share finished geometry; decoration runs only when terrain is requested.

Depth is in game world units, not calibrated metres. It is available through `depth X Y` and diagnostic previews. The [water presentation](WATER_RENDERING.md) uses depth for seabed absorption, wave shoaling and breaking while retaining the original coastline artwork. Enclosed water carries pond identity through cached and streamed chunks. Ship draft, diving and underwater gameplay are not implemented.

## Cache and worker ownership

`GenerationCache` provides bounded LRU retention and coalesces simultaneous misses by key. The first caller builds inline on its worker; other callers share that completion. Builders never run under the cache mutex. Clearing a cache advances its publication epoch, preventing earlier in-flight work from repopulating it; existing waiters still finish. Oversized results are delivered without retention. Failures are not retained. There are no scene nodes or mutable world objects in these caches.

Regional recipe containers and finished geometry containers are recursively read-only. Their packed buffers are read-only by contract inside the generation layer. `IslandGeometry.generate` duplicates writable buffers into a fresh decoration context. `OceanTerrain` retains at most 1,500,000 decorated height cells and reconstructs caller-owned `WorldData`/`WorldChunkData` from data-only snapshots, explicitly duplicating writable packed buffers. A caller's edits cannot corrupt another request's baseline. Cache limits count retained samples/fields, not total process RSS; active requests and atlas references also retain their working data.

Geometry keys include every input that changes finishing, while decoration-only settings do not invalidate geometry. Stage seed namespaces remain independent. Cache residency, thread scheduling and query order cannot change the generated world. Provider registration is built-in code; there is no mod or compatibility registry.

## Landscape and decoration

The native elevation sampler uses bounded monotone Hermite curves over the
regional 16-tile lattice. Shared tangents remove the abrupt slope changes of
straight interpolation, giving shore contours smoother coves and headlands.
The coarse interpolation stays within its four enclosing heights and preserves
lattice samples exactly, so curving a submerged channel cannot invent an island.
The sampler retains only one patch of four horizontal cubic coefficients and
reuses it during dense scans. Region queries include the two-sample stencil
margin. The curved field is sampled before land masking and coastal-depth
finishing, so streamed terrain, domain bathymetry and charts receive the same
coast.

Fine coastal detail resamples this field at a bounded curved coordinate, moving
elevation and terrain identity together. This lets headlands cross coarse
identity aprons without cutting their outward bends into straight grid edges.
Two scales of detail prevent a broad bend from cancelling the original contour
into a long flat run. The displacement is at most twelve tiles per axis. Only
patches neighboring a sea-level crossing participate; analytic cubic derivatives set a distance-based
fade between 10 and 22 cells from the coast. An absolute height cutoff would
freeze steep banks into straight lines, so steep and gentle coasts use the same
horizontal rule. The same warp continues below water.
Substantial islands reserve a 32-tile apron around each coarse positive sample,
covering interpolation, warp and smoothing. Recipes add 64 tiles of sampling
padding, leaving at least a full chunk of natural border water. Landscape
finishing never cuts coasts to a proportional rectangular margin. Global
coordinates remain integers; only local offsets use floats, retaining tile
precision at distant signed addresses.

Accepted islands and islets retain their nearshore depth field. Beyond a
32-tile apron, unsupported submerged peaks gradually acquire additional depth,
reaching at least 64 depth units at 96 tiles from retained land samples. A
quadrature combination preserves underwater relief without leaving almost
exposed phantom islands where candidate landforms were rejected. The correction
fades out below 128 depth units, leaving the deep-ocean background unchanged.

`coast_profile_grid` then weathers the finished island's signed relief on both
sides of the waterline. The nearest six cells retain one quarter of the regional
height; the profile smoothly rejoins the interior and offshore relief by fourteen
cells. Moderate slopes become low banks while sufficiently abrupt headlands
remain steep. Signs, island outlines and interior elevations are preserved.
Both beaches and rendered grass/mud banks survey this same finished field.

The island pipeline uses independent stage seeds and a strict `TerrainGenerationProfile`:

- Landscape refinement preserves usable connected interiors and adds enclosed pools. Recipe padding keeps land away from sampling edges without clipping it.
- Soil uses slope, habitat and water proximity to place restrained wet banks and muddy pockets. Mud is a natural ground material, separate from paths.
- Beaches use one `SAND` ground material. `ShoreProfile` surveys the shared finished elevation/depth up to six cells offshore: beaches need a small waterline drop, shallow nearshore water and a gentle shelf. Rendering uses the same rule for low grass/mud banks, so a shallow shelf below a raised headland cannot create a beach. A broad field selects substantial stretches; a separate width field and habitat shelter vary their breadth between three and six cells. Geometry adjusts breadth after admission rather than multiplying several rejection scores. Native distance to raised/protected headlands tapers widths before rasterization. The native `shore_band` then unions bounded, coast-attached discs. Overlap closes narrow grass interruptions, and ends taper into arcs without clipping coastal pixels and stranding sand behind a cliff. A minimum seed radius suppresses tiny strands. Pools retain an unsanded buffer, and the starting clearing remains protected. Materials never change the island's land/water mask. Wetness belongs to the water renderer, not a second terrain ID.
- Vegetation uses broad forest patches and habitat eligibility. Grass, exposed beaches, wet banks and interior mud have different tree/bush densities; structure footprints and the starting clearing remain clear.
- Sparse ruins use several room/courtyard families, mostly clean floors, damaged edges and purposeful entrances. Farms use bounded parcels, crop rows, fences, gates and access.
- One-cell paths connect destinations on the same connected landmass through bounded routing, detouring around pools. Separate islands are rejected before path search; generation never places bridges or partial approach roads. Bridge assets and manual placement remain available for future use. Infeasible links remain unpainted; paths are not random decorative scribbles.

`TerrainGenerationContext`, `TerrainHabitat` and the decoration passes remain isolated GDScript worker code. The C++ kernel handles seabed/island heights, height-to-land masking, scan-order-independent eight-neighbor smoothing, connected-land height finishing, topology and coast-depth batches. Pool RNG and decoration remain isolated GDScript stages. Tests and previews use `tools/fixtures/island_fixture.gd` to select complete production islands. Small handcrafted buffers remain useful for isolated road, farm and renderer tests; they contain no alternate world-generation rules. Terrain meshes, foliage and shadows are presentation only.

## Dynamic loading

`TerrainService` coalesces requests by 512×512 generation region, shares a host-wide `GenerationBudget` with domain and home planning and caches at most eight generated regions per host. Admission is capped at 256 waiting callers, including callers coalesced onto the same region. Cache hits refresh recency; shutdown resolves pending callers and releases retained regions. Each request owns its mutable generator state. Baseline chunks are disposable; SQL stores sparse authoritative edits separately. A chunk snapshot queries the chunk-indexed committed edits and overlays them on the regenerated baseline.

Clients request at most eight chunks concurrently and retain at most 160. Mesh prefetch and network interest use the same footprint plus a neighbour halo. Snapshot arrival invalidates only affected chunk meshes; it does not rebuild the entire generation region. Travel unsubscribes and evicts the old working set. Terrain residency does not determine simulation ownership or require allocating the ocean between destinations.

## Validation and previews

`generation_cache_test`, `world_regions_test`, `terrain_service_test`, `generation_test`, `geography_test`, `islet_test`, `infinite_ocean_test`, `bathymetry_test`, `soil_test`, `vegetation_test`, `beaches_test`, `water_test`, `domain_test`, `domain_planning_test` and `home_planning_test` cover deterministic recipes, useful land, islands/pools, finished depth and decoration seams, habitat, separate coastal groups, bounded asynchronous planning and signed distant addresses. `tools/test_cluster.py` tests responsive cold planning, streamed authoritative terrain and production-client travel/reconnection. `ocean_render_test` checks visible coverage, floating-origin pixels and restored authored water when effects are disabled. `water_render_test` covers waves, reflections, sand wash and precise rebasing at a shoreline.

Run `python3 tools/validate.py --visual` for the current complete suite. Diagnostic tools include `tools/ocean_atlas_preview.gd`, `tools/bathymetry_preview.gd`, `tools/soil_preview.gd`, `tools/vegetation_preview.gd` and `tools/beach_preview.gd`. They explicitly materialize local fixtures and use the production renderer; they do not create player saves or another simulation authority.

`python3 tools/domain_partition_preview.py --seed 12345` exports an 80,000×50,000-tile simulation partition chart, an automatically sized starting-archipelago detail and a depth/domain comparison and an archipelago shape gallery to `builds/domain-map/`. It requires NumPy, Pillow and Matplotlib. Godot samples the production `DomainAtlas.domain_for_chunk` for every chunk around each archipelago; the Python renderer composes these with the regular far-ocean blocks. The bathymetry panel uses the same smoothed finished heights as the envelope. `--reuse` redraws a matching existing export. `--compare PATH` adds full-map and three-region comparisons against an earlier export with the same seed and island layout. Godot script errors fail the export even if its process exits successfully. The images identify geographic domains, independently of claims, active actors and physical hosts. Land silhouettes include the final coast and pools; borders represent actual domain ownership. This read-only tool starts no servers and writes no player saves.

`tools/ocean_atlas_preview.gd -- PATH SEED --gallery-only` renders six finished archipelago shapes without starting a world or servers. It requires a native renderer and exports `archipelago-gallery.png` plus `gallery.json`, including actual land area and recipe radius statistics. Panels fit each archipelago independently and label their world dimensions.

`python3 tools/geography_preview.py` exports a six-region gallery of finished production terrain and bathymetry to `builds/geography/`. It needs NumPy, Pillow and Matplotlib. Use `--seeds 5 8 7 12345 22 42` to select regions or `--render-only` to redraw an existing export. `--compare builds/domain-map-expanded` can compare a retained older diagnostic export; it is not save compatibility. The chart uses diagnostic depth colours; the game layers water effects over its original artwork.

`tools/benchmark_generation.gd` measures cold regional discovery, one finished island, four repeated geometry requests, one streamed region and a whole-archipelago domain partition in a fresh process. It exports checksums and timings to `builds/generation-benchmark.json`. Run Godot headless with `--script tools/benchmark_generation.gd -- 12345`; optional second argument selects the output path. Compare the same seed/profile/build environment and checksums before interpreting timing differences.

In the generator 31 native-finishing comparison, the new batches preserved exact outputs. For seed 12345, the measured full partition changed from 17,009 ms to 3,229–3,279 ms and one cold island from 82 ms to 13.7–13.8 ms; archipelago, finished geometry, decorated region and partition checksums all matched. Generator 32 subsequently changes beach materials, so decorated-region checksums differ. These are local M2 workload measurements, not server capacity estimates. Re-run the benchmark without other CPU-heavy validation for a controlled comparison. See [performance evidence](PERFORMANCE.md) for controlled samples and checksums. Shared-budget metrics separately report queue wait and generation duration, and cache stats report retained packed-buffer bytes.
