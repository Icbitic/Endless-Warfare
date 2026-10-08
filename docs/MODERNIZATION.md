# Godot 4.7.2 modernization audit

The supported entry point is `Main.tscn`. This audit covers active project implementations. Retired prototype sources, the third-party console and their licenses were removed from the checkout and remain recoverable from Git commit `ac71624`. Only original binary mod samples remain in `legacy/`, excluded from import and exports. The existing terrain art and stable tile IDs are retained. No colonist gameplay has been added.

| Area | Active implementation |
|---|---|
| Rendering | Worker-built chunk arrays, a private native-resolution 3D foliage pass, instanced grass/shrubs, real directional shadows, original sprite receiving cards and invisible cloud casters. Four concurrent jobs, adaptive prefetch of up to four chunks, 96-chunk cache and soft 2 ms upload budget. The original 2D atlas pass remains available for regression/fallback. |
| Thread ownership | Main-thread snapshots with copied terrain and overlays; workers only build value arrays. Epoch/version checks reject stale results. Pending jobs are joined on teardown. |
| Camera | Physical WASD plus arrows, accepted-event input separated from UI/desktop shortcuts, preserved short taps, frame-rate-independent acceleration/braking and drag inertia, zoom-independent screen speed, cursor-anchored wheel/trackpad-scroll/pinch zoom, direct mouse/trackpad click-drag panning, click/drag classification, stable render-grid alignment during zoom/glide, Retina/stretch conversion, world bounds and focus cancellation. |
| World generation | Seeded `FastNoiseLite`, validated profiles, independent landscape/ruin/vegetation passes and packed worker-owned buffers. Direct chunk materialization avoids repeated validated writes during bulk generation. Original grass/water artwork and tile IDs are retained. |
| World state | Sparse 32×32 packed terrain chunks and typed overlay dictionaries. Rules, batches, revision signals and stable IDs are independent of scene nodes. |
| Navigation | Bounded, cached `AStarGrid2D` regions, invalidation from world edits. The original global navigation graph has been removed. |
| Multiplayer | ENet host authority, versioned handshake, fixed tick, bounded command queue, validation/rate limits and chunk snapshots with late-join deltas. |
| Saves | Background SQLite checkpoints, FULL synchronization, bounded recovery history, checksums, verified backup and stale-writer protection. Versioned JSON/network codecs and original-save imports remain compatible. See `PERSISTENCE.md`. |
| Console | Native Godot 4 controls, `Callable` registry, typed/default arguments, quote-aware parsing, deterministic completion, 100-command history and 500-line output bounds. No third-party compatibility framework remains active. |
| Settings/logging | Validated whitelisted settings and typed log levels with bounded records; native Godot log-file rotation. |
| Mods | One schema-2 folder loader for content/code mods, namespaced definitions, dependency ordering, frozen configuration, versioned SDK and persisted/replicated mod state. The scene-pack adapter has been removed. |
| Project/export | Godot 4 scenes, resources, input events and desktop export presets. Automated resource, data, camera, renderer, service, rendered and real-process network checks. |

## Measurements on this Mac

Apple M2, installed Godot `4.7.2.stable.steam.ed1daf0bf`, 512×512 world, seed 12345. These are development measurements, not an FPS promise or a large-colony simulation benchmark.

The same 480-frame scripted sweep in `tests/streaming_benchmark.gd` measured:

| Headless main-thread measurement | Before mesh rewrite | After modernization |
|---|---:|---:|
| Renderer CPU p50 | 16.216 ms | 0.146 ms |
| Renderer CPU p95 | 24.996 ms | 0.285 ms |
| Renderer CPU max | 31.216 ms | 1.225 ms |
| Scene node count at end | 2,525 | 216 |

These timings include synchronous renderer scheduling, cache work and mesh installation. They exclude worker CPU time and GPU rendering. Node counts include the whole scene, including the console. The old path accumulated views faster than it released them during this sweep.

A separate native rendered stress test (`tests/streaming_stress.gd`) ran for eight seconds at **2,400 world pixels/s**, with a 60 FPS cap and forced rendering even when the window was occluded:

- 481 sampled frames; **0 frames missing visible chunks**.
- Renderer CPU p95 **0.356 ms**, maximum **0.485 ms**.
- Frame interval p95 **17.506 ms** (includes engine, scheduling, rendering and the frame cap).
- Cache remained at **96 chunks**, with **214 total scene nodes**.

The original migration's packed-buffer generator created this 512×512 test world in roughly **0.33 seconds**, allocating 168 terrain chunks with 688,128 bytes of terrain payload. This historical measurement predates the staged geography, connectivity, ruin and vegetation generator. The current implementation runs a fresh benchmark in `core_test.gd`; its scope and profiles are documented in [terrain generation](TERRAIN_GENERATION.md). Container, plant, cache and engine memory are additional.

## Deliberate choices and remaining limits

The Compatibility renderer supports the current 3D pixel grass, orthographic viewport and directional shadow maps on Apple M2. The migration measurements above precede that foliage overhaul; current checks and timings are in [foliage rendering](FOLIAGE_RENDERING.md). See [Godot's renderer guide](https://docs.godotengine.org/en/stable/tutorials/rendering/renderers.html) for backend capabilities.

The original atlas metadata is compiled once into lookup tables. Land/water are rendered from four terrain samples on a display grid offset by half a cell, covering every corner configuration without unsupported grass-icon fallbacks. Shared tiles are clipped to chunk bounds. A shader clamps each quad to its atlas region to prevent texture bleed while zooming or panning. TileSet resources and non-shadow artwork stay unchanged; [baked cast-shadow cleanup](ASSET_SHADOWS.md) preserves original PNG backups. The old per-cell renderer has been removed. Flat wall-shadow quads are built only for the current batched 2D fallback; the spatial renderer builds real shadow casters and no discarded flat shadow geometry.

Godot 3 PCK binaries in `legacy/mods/` cannot be upgraded without the absent source projects. The current game accepts schema-2 mod folders, including raw mod files bundled into an exported game PCK. Restart after removing/changing installed content. Code mods are trusted GDScript. Multiplayer validates matching mod fingerprints and replicates authoritative mod state; peers install matching files independently.

Open-ocean worlds now support signed addresses up to ±1 billion cells per axis, lazy elevation-based archipelagos, integer floating-origin rendering and persistent player home claims. Positive-size maps remain limited to 4096 cells per side for compatibility. Workers generate nearby terrain, unload distant baselines and retain sparse edits; older fully stored worlds remain resident. Changed buffers and journals are captured on the main thread; serialization, compression and database operations run on a worker. Network snapshot construction remains synchronous. Navigation is regional and requires loaded terrain. Pawn/foliage interleaving, large-population AI, simulation interest policies, general entity paging, hierarchical navigation, ships, internet account authentication and host migration need separate implementations and measurements. See [the architecture guide](ARCHITECTURE.md).

## Reproduce

```sh
python3 tools/validate.py --godot /path/to/Godot --visual
/path/to/Godot --headless --path . --script tests/streaming_benchmark.gd
```

The validator retains logs in its printed temporary directory and fails on either a nonzero process exit or Godot script/resource errors. Tests disable normal autosaving and use separate temporary save directories.

The final validation run passed resource loading, core data, camera, services, renderer, smoke, native visual/stress, and separate ENet host/client/late-join checks. A desktop PCK export was also loaded in a separate process: world generation and rendering settled, and both `legacy/` and `tests/` were confirmed absent. A PCK is a content pack; executable exports still require matching export templates.
