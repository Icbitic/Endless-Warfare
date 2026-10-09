# Terrain generation

The runtime world is a signed ocean, not a finite map loaded into memory. The current generator is version **25**. A world manifest pins the seed, complete profile and built-in content fingerprint. The local launcher automatically discards incompatible saves; historical recipes and saves are not supported.

## Geographic hierarchy

`OceanAtlas` indexes possible archipelagos on a 16,384-cell planning lattice. Seeded anchors jitter within their cells; local priority thinning keeps accepted archipelagos at least 12,000 cells apart. Each has bounded 3,800-cell support. An archipelago contains three to five unequal local groups, with substantial home islands, medium islands, many small islets and sparse outliers. Placement uses asymmetric pockets and free branching offsets rather than uniform rings or equally spaced chains. Default island scale is 0.35; travel distances are independent of island scale.

Recipes have stable IDs, bounds, seeds, orientations and geographic roles. Small islands are unclaimed. Gateways plan home candidates in bounded pages of a deterministic square spiral; PostgreSQL persists the exhausted-page cursor and unique player/island claims. New players can be placed in further archipelagos without generating intervening ocean or scanning every previous claim.

`DomainAtlas` assigns every 32×32 chunk permanently. Complete island bounding footprints cannot overlap, so a chunk never contains two islands. `DomainPartition` first grows connected island territories within each archipelago's convex planning hull. `DomainEnvelope` refines only its exposed domains, retaining every interior domain unchanged and preserving the original owner of every surviving chunk. It samples native land silhouettes only for exposed islands, targets a roughly 192-tile coastal belt, closes narrow exterior inlets with circular six-chunk morphology, and fills enclosed water. Retained chunks keep their original flood-parent routes to their island, guaranteeing connected territories without internal ocean holes. Restoration converges monotonically within the original planning hull. Sheltered water and protected interior territories may exceed the coastal target. Sparse outlying coastal lobes may remain separate, with broad exterior water between them.

Water outside the concave coastal envelope uses regular 32×32-chunk ocean domains. Archipelagos are independent; no world-wide hull joins distant clusters. These operational boundaries do not change the generated land. Domain identity and boundaries are independent of exploration order and physical host placement. Version 25 pins the refined partition.

## Height and depth

`TerrainKernel` in `native/src/terrain.cpp` owns the expensive batch samplers. Integer lattice hashes, domain warping, broad ocean basins, submarine ridges, troughs and archipelago platforms form the seabed. A globally anchored 16-cell interpolation grid keeps samples identical across generation boundaries, including distant negative coordinates. Noise objects and buffers belong to each request.

Island batches add unequal connected ridge skeletons, taper, curvature, branches and curved inlets. Signed height above sea level produces the initial land mask. `IslandTerrainGenerator` finishes connected useful land and enclosed pools. `IslandCoastDepth` reconciles heights with the final coastline using a linear-time octile distance transform, producing shallow shore water and bounded pool depths. Feature edges blend back into the regional seabed.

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

`generation_test`, `ocean_generation_test`, `infinite_ocean_test`, `bathymetry_test`, `soil_test`, `vegetation_test`, `beaches_test` and `domain_test` cover deterministic recipes, useful land, islands/pools, depth and decoration seams, habitat, domain separation and signed distant addresses. `tools/test_cluster.py` tests streamed authoritative terrain and production-client travel/reconnection. `ocean_render_test` checks visible coverage, floating-origin pixels and original water colours.

Run `python3 tools/validate.py --visual` for the current complete suite. Diagnostic tools include `tools/ocean_atlas_preview.gd`, `tools/ocean_preview.gd`, `tools/bathymetry_preview.gd`, `tools/soil_preview.gd`, `tools/vegetation_preview.gd` and `tools/beach_preview.gd`. They explicitly materialize local fixtures and use the production renderer; they do not create player saves or another simulation authority.

`python3 tools/domain_partition_preview.py --seed 12345` exports an 80,000×50,000-tile simulation partition chart and an 8,192×8,192-tile starting-archipelago detail to `builds/domain-map/`. It requires NumPy, Pillow and Matplotlib. Godot samples the production `DomainAtlas.domain_for_chunk` for every chunk around each archipelago; the Python renderer composes these with the regular far-ocean blocks. `--reuse` redraws a matching existing export. The images identify geographic domains, independently of claims, active actors and physical hosts. Land silhouettes use native elevation before the landscape finishing passes; borders represent actual domain ownership. This read-only tool starts no servers and writes no player saves.
