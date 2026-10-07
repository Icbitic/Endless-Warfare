# Architecture

The target is an extensible multiplayer colony game. The implementation currently covers the original world prototype and networking for shared world edits. Colonists and colony simulation systems remain future work.

## Ownership and flow

```mermaid
flowchart LR
    UI[Camera / console / painting] --> Intent[GameSession command queue]
    Client[Client intentions] --> Network[ColonyNetwork / ENet]
    Network --> Intent
    Intent --> Rules[WorldCommands]
    Rules --> Data[WorldData / WorldChunkData]
    Data --> Views[WorldRenderer / cached chunk meshes]
    Data --> Navigation[WorldPathfinder cache]
    Data --> Network
    Data --> Saves[SaveService / versioned JSON]
```

| Component | Owns | Does not own |
|---|---|---|
| `Main.gd` | Startup, composition, user save/load requests | Tile rules, serialization details, procedural generation |
| `core/world/world_data.gd` | Authoritative cells and change notifications | Nodes, camera, files, console, autoloads |
| `core/world/world_chunk_data.gd` | A 32×32 packed integer terrain array and sparse layered objects | Visible plant instances |
| `core/modding/content_registry.gd` | Frozen namespaced definitions, compact handles, behavior IDs, mod fingerprints | Scene lifetime or mutable global definitions |
| `core/world/tile_catalog.gd` | Compatibility IDs and original core atlas source mapping | Mod definition ownership |
| `core/world/world_commands.gd` | Validated editing rules and atomic batches | Input or networking |
| `core/generation/` | Validated generation profiles, worker-owned archipelago, pools, soil, beach, ruin, road, farm and vegetation passes | New artwork, scene nodes or live world mutation |
| `core/simulation/game_session.gd` | World lifetime, worker generation, command order, fixed host tick | Pawn AI or jobs; these do not exist yet |
| `core/simulation/colony_network.gd` | ENet connection, protocol handshake, snapshots, authoritative deltas | Client authority over host state |
| `core/persistence/` | Versioned serialization, validation, original-format import, file replacement | Arbitrary saved scene/script instantiation |
| `core/rendering/`, `game_world/rendering/` | Immutable build inputs, worker mesh jobs, bounded view cache | Gameplay state or saving |
| `core/debug/`, `ui/console/` | Typed command parsing, bounded history, native controls and keyboard focus | Tile rules |
| `core/modding/` | Package validation, dependency order, versioned SDK, session-local callbacks and JSON state | Per-thing nodes or client simulation authority |
| `packs_manager/` | Startup configuration and deprecated scene-pack adapter | Live reload of active mod configurations |
| `core/world/world_pathfinder.gd` | Demand-built navigation regions and invalidation | Rendering or one global preallocated graph |
| `game_world/debug/` | Optional console adapters | Simulation rules |

## Data and rendering

Terrain is split into 32×32 chunks with `PackedInt32Array` storage. Missing chunks mean water and no objects. A change allocates only the affected chunk. Overlay keys use integer local coordinates and layers. Original core handles 0–13 are preserved; natural mud is handle 14 and bridge decks append handle 15. Tilled soil and young/mature crops append handles 16–18, retaining separate soil and foliage layers. Dry and wet sand append terrain handles 19–20. Mod content uses namespaced stable IDs; sorted runtime handles are remapped through a saved ID table, including when new core content shifts mod handles. Each world references its session's frozen content registry. Scene paths and atlas source IDs are presentation details. `TileCatalog.visual_layer_for()` separates artwork atlas groups from gameplay layers, so terrain can reuse the original path-atlas mud art.

`WorldCommands.place_tile()` validates bounds and layer membership, removes incompatible overlays, and batches change signals. Registry flags `supports_bridges` (terrain) and `spans_water` plus `walkable` (path) allow a bridge deck over water; ordinary paths remain subject to terrain support. Navigation reads the same flags and invalidates cached routes on deck edits. The data model is usable without a scene tree. `TerrainGenerator` coordinates geography, natural soil, coastal beaches, sparse ruins, meaningful roads, fenced farms and clustered vegetation through `core/generation/`. Passes use independent stage seeds and worker-owned scratch buffers. Profiles are validated and copied before worker startup; no pass reads autoloads or scene resources. The completed world is handed to the main thread. Natural ground is grass, mud, dry sand, wet sand and water; original artwork and tile IDs are preserved. See [terrain generation](TERRAIN_GENERATION.md) for profiles, placement rules and compatibility.

`RuinBlueprints` and `FarmLayouts` compose cell-space plans independently of terrain placement, damage and rendering. Ruin wings share one exterior outline and explicit room doors; connected collapse masks preserve entrances. Farm plans expose the occupied footprint, orthogonal fence outline, gates and beds. Placement validates the occupied shape and its dry margin, while planting reserves grass aisles and parcel access. These plans produce ordinary world overlays; there is no scene node per room, fence or crop and no new save or network entity type.

`WorldRenderer` derives a desired chunk rectangle from the camera and viewport and adds a three-chunk prefetch margin, reduced to fit smaller cache budgets. It copies each requested chunk and its eight neighbors on the main thread, then sends that immutable snapshot to `WorkerThreadPool`. At most four build jobs run concurrently. `TerrainBlendAtlas` compiles all five-material corner combinations into an immutable lookup; ground meshes and grass receiver masks share it. Original grass/mud/water variants retain their atlas regions, while separate sand art adds coast transitions. Jobs generate ground/foreground vertex arrays, 3D terrain arrays, seeded grass instance buffers and caster groups. No scene nodes or rendering resources are accessed from the workers.

The default view uses `FoliageViewport`, a private 3D world rendered at native pixel resolution. Original tree/crop artwork projects from vertical receiving cards at its original pixel positions, including clipped chunk shares and translucent pixels. Broad leaf clusters are batched per chunk through `MultiMesh`; wind and local interaction deform them on the GPU. A shared world-space palette unifies the ground and leaves, while a runtime atlas mask removes only the old terrain grass speckles. `ObjectShadowBuilder` considers wall, fence and plant layers independently: walls use box proxies, tree canopies sway above fixed grounded trunk casters, fences extrude merged rail/post footprints, and dead trees/crops use alpha-clipped silhouette cards. Tree trunks reuse the box batch and keep contact with bare ground and raised floors; they add no per-tree nodes or painted shadows. Procedural shrubs use the same shared leaf-cluster geometry for their visible shape and cast shadow, receiving light and shadows at their actual height. Custom mod sprites retain their art and have configurable shadow profiles. The authoritative world stays 2D. All geometry and masks are presentation data rebuilt from snapshots, and cache eviction releases both rendering passes. The original 2D atlas renderer remains available for art regression and fallback. See [foliage rendering](FOLIAGE_RENDERING.md).

`CloudLayer` streams a few shadow-only sky fields independently of terrain chunks. Seeded instances use three composed cloud families, with one shared mesh and GPU buffer per family and a common material. Loose bands and clear space give broad crowns, curved banks and broken wisps room to read. A vertex shader handles stepped drift, slight speed variation, crosswind meandering, coherent shape changes and periodic wrapping. Bounds include offscreen clouds whose shadows enter the camera view. These volumes cast through the same directional shadow map as other objects, shading terrain, leaves, shrubs and sprite cards at their receiving height. Cloud bodies remain invisible. Sky fields and their cosmetic clock are presentation state, with no world entities, save migration or network updates.

Atlas connectivity is compiled into lookup tables once. Grass/mud/water use a display grid offset by half a cell, sampling four terrain cell centers for all 81 material configurations. `MudTerrainAtlas` combines existing mud and shore pixels in the runtime atlas, preserving water and bank outlines. Missing diagonal mud shapes reuse authored corner quarters. `TileVisuals` makes road backing transparent in runtime copies so paths blend with the underlying ground while retaining the authored foreground. Shared display tiles read the same halo and variant seed and are clipped to chunk bounds. Dirt and stone approaches share road connectivity. Bridges use original horizontal/vertical cap and deck sprites. Horizontal supports extend one cell beneath the deck; workers clip them to chunk bounds and include the neighboring half, preserving them across seams. Other layers retain cell-aligned art. Each quad supplies its texture bounds through `CUSTOM0`; the shared atlas shader clamps sampling to edge pixel centers, preventing neighboring art from bleeding during fractional zoom. The active source atlas has only baked cast-shadow pixels removed, with original backups and every other texel preserved; see [asset cleanup](ASSET_SHADOWS.md). Tree cards use the same atlas, with depth testing in the default view and row/Y ordering in the 2D fallback. Future moving pawns need a presenter integrated with this pass for depth occlusion; ordinary 2D pawn nodes would sit above the composed viewport.

Completed jobs are joined before their arrays are read. World epochs and chunk versions reject results made obsolete by edits or world replacement. Mesh creation/upload runs on the main thread with a soft 2 ms budget checked between jobs. Individual uploads can exceed that budget. Recently visited meshes stay in an LRU cache of 96 chunks; hidden views are evicted first. The camera's minimum zoom and prefetch margin keep normal active views below that limit; if a future configuration requires more than 96 active chunks, active coverage takes priority over eviction. View lifetime never mutates or persists world data.

`WorldCamera` accepts movement presses only after desktop shortcuts and GUI controls have processed them; releases are observed earlier so a UI focus change cannot leave a held key behind. Dedicated physical-key actions preserve WASD across keyboard layouts. Command/Control/Alt chords, focused UI and window focus loss cancel movement and drags. The console also emits its open state to the composition root, which gates camera input and restores keyboard focus on close.

Camera velocity uses exact exponential integration with quick braking and a viewport-pixel speed independent of zoom. There is no second native Camera2D smoothing pass. Plain left-button mouse/trackpad drags apply viewport-relative deltas directly after a six-pixel click threshold; middle-button drags pan immediately. A completed primary click emits a world position, which the composition root routes to the editor. Painting therefore happens on release and never at a drag's starting cell. UI-consumed presses cannot start a drag, and button release, focus loss or shortcut modifiers cancel it. Beginning a drag stops pending zoom easing.

macOS pan gestures use their vertical native scroll deltas for zoom, retaining the operating system's momentum; horizontal drift and zero-delta events do not move the view or change its zoom anchor. Shift never switches scroll modes. Wheel/pinch zoom is multiplicative and interpolated; each zoom step compensates position to preserve the world point beneath the pointer. The 3D render texture is drawn from an integer world-space top-left origin, so odd/even viewport size changes cannot introduce a half-texel offset through centered-sprite snapping. Explicit bounds apply to the final view at every zoom, including worlds smaller than the viewport. Camera input and motion are presentation state and never enter the simulation or network protocol.

`ui/desktop_shortcuts.gd` routes configurable window/save actions before text editing and world input. Primary shortcuts use Godot's Command-on-macOS/Control-elsewhere remapping and exact modifier matching. `Main` owns the idempotent close/autosave callback shared with native window notifications, the existing host/save policy, and fullscreen transitions that restore the previous window mode. Ctrl+backtick remains the console shortcut, preserving macOS Command+backtick window switching and native text-editing shortcuts.

`EnvironmentAnimationAtlas` appends separate native foliage and fallback grass poses to the runtime atlas once per content configuration. Each foreground quad carries complete frame bounds in `CUSTOM0` and world-space origins, frame stride and kind in `CUSTOM1`; the shader selects sprite frames on the GPU using the shared 3D wind field. Water samples a second transparent ripple atlas only on authored water pixels. Foliage overhangs are clipped into adjacent chunks from the same snapshot, retaining phase across edits and cache reloads. Trunks, roots and soil stay fixed; canopy shadows move on the grass and terrain. Playback adds no per-plant nodes, simulation updates, mesh rebuilds or network messages; existing worlds receive the visual motion without a schema migration. See [environment animation](ENVIRONMENT_ANIMATION.md) for retained sprite art and [foliage rendering](FOLIAGE_RENDERING.md) for the default grass system.

## Multiplayer and future simulation

The host owns a 20 Hz tick and a bounded command queue (256 pending, at most 32 processed per tick). At most four catch-up ticks run per physics frame. In the present prototype, ticks order world edits and provide a future simulation entry point; they do not run colony gameplay.

Clients submit `place_tile`, `interact` and registered namespaced mod-command intentions. The server identifies the sender from the transport, checks the protocol handshake, limits each peer to 30 submitted commands per second, rejects repeated sequence numbers, validates payloads, and applies rules on the host. Only the host can pause the clock. Clients apply authoritative cell records and do not run host simulation ticks.

Snapshots capture data independently of rendering. Protocol 2 checks mod profile and registry fingerprints before world transfer. The server sends at most two chunks per peer per frame, followed by batches of at most 32 mod-state records (256 KiB per batch). Reliable ordered deltas received during snapshot transfer are buffered and applied after validation. A new world or loaded save triggers a fresh snapshot for connected peers. The application is cooperative: authenticated factions, per-player ownership, and permissions beyond host-only pause/save/load are not implemented.

When adding colonists later, introduce stable data IDs and explicit state records inside the session, not saveable pawn nodes. Add commands at `GameSession`, rules in a separate simulation system, schema migrations in persistence, and explicit replication messages. Rendered pawns should remain disposable representations of their state. Jobs, path request scheduling, needs, inventories, and work reservations should each have defined ownership before they are implemented.

## Persistence

`SaveService` serializes a versioned envelope containing world size/seed, chunk records, camera state, tick, pause state, stable content IDs, the mod profile and JSON mod state. Version 2 reads earlier version-1 saves and remaps mod handles. Missing definitions and changed code-mod hashes reject loading before replacement. It validates numeric ranges, duplicate coordinates, tile/layer IDs, and camera fields before returning a replacement world. A malformed save leaves the running world untouched. Files are written to `.tmp`, the last successful file is retained as `.bak`, and a same-filesystem rename replaces the save.

`LegacySaveImporter` recognizes only the original map data and camera fields. It never loads a scene path from save data. Scene-tree order, plant-node names, and the prototype's `Persist` group no longer define saved state. Breaking schema changes require an explicit version and migration; breaking networking changes require a protocol version update. Additive optional metadata remains compatible with older saves and readers.

Optional `world.generation` metadata stores the generator version, validated profile and central clearing position. Numeric types are normalized on decode. Older saves may omit this field. Terrain, ruins, farm soil/crops/fences and vegetation remain ordinary saved cells and overlay records, so loading does not rerun generation and networking transfers the finished data.

Session state records whether the current world came from a remote host. This flag survives disconnect and prevents automatic saving over the client's local world. Creating or loading a local world resets it; explicitly saving after disconnect remains available.

## Mod extension boundary

`ModLoader` stages package discovery and dependency validation before code registration. `ModConfiguration` is committed only after definitions, behaviors, SDK registrations and artwork validate. `GameSession` creates a fresh `ModRuntime` per world; behavior instances batch scripted things and systems run at registered intervals. `ModContext` offers stable IDs, authority-checked mutations and serializable state without depending on scene paths. The API is a compatibility boundary, not a security sandbox: code mods remain trusted GDScript. Content patches can alter fields while preserving definition identity/layer. See [MODDING.md](MODDING.md) for the public SDK and limits.

## Current limits

- The generator still computes the complete finite world. Rendering streams visible chunks; **world data is not paged to disk**. JSON serialization, validation, and snapshot construction are synchronous.
- The supported dimension guard is 4096 cells. This is an input bound, not a measured real-time performance guarantee at 4096×4096.
- Generation timing is measured by the 512×512 core benchmark and the multi-seed generation test, including geography, connectivity, ruins and vegetation. The earlier 0.33-second migration measurement used the retired generator. These tests do not measure colony AI or establish a 4096×4096 frame-rate guarantee. See `TERRAIN_GENERATION.md` and `MODERNIZATION.md` for scope and separate rendering checks.
- Navigation searches build a padded rectangular region, cache at most four regions, and reject searches above 262,144 cells with `ERR_OUT_OF_MEMORY`. A valid detour outside the search rectangle may be missed. Add hierarchical routing and a per-tick request budget before large numbers of moving agents.
- Networking was tested with separate local Godot processes, including late joining and host-only pause rejection. Internet latency, packet-loss behavior, many simultaneous peers, authentication, NAT traversal, and host migration have not been validated. Local tests cover matching mod profiles, mod state/commands, late joining and divergent-mod rejection.
- Godot 3 PCKs cannot be migrated without their source projects. Those samples and the retired console framework are archived under `legacy/`, outside import/export. The new command registry, console and real Godot 4 pack loading are covered by `services_test.gd`.
- No colonists or colony gameplay were added. The old prototype scenes/scripts are retained for reference; `Main.tscn` is the supported entry point.

## Verification

`tools/validate.py` checks both process exit status and Godot's error output; a script error can otherwise occur with a zero engine exit code. Tests use unique temporary save directories and never overwrite the user's normal save.

- `check_resources.gd`: load every supported script, scene, and resource outside ignored/template folders.
- `core_test.gd`: deterministic generation, lazy chunk allocation, bounds and batch behavior, malformed snapshots, navigation invalidation/budgets, command authority, legacy import, and a 512×512 generation measurement.
- `generation_test.gd`: profile isolation, small/odd dimensions, guaranteed ocean margins at maximum roughness, protected clearings, separate islands, enclosed pools, purposeful road networks, bounded bridge chains, eleven accessible ruin families across room variants and rotations, connected collapse sections, concave and divided farms with reachable gates and beds, clustered vegetation, terrain/art constraints and generation metadata compatibility.
- `camera_test.gd`: physical WASD/arrows, short taps, eased motion at 30/60/144 FPS, consistent speed across zooms, modifier/UI/window focus isolation, pointer-anchored wheel/pinch zoom, monotonic trackpad scroll with horizontal drift, direct dragging, click classification and bounds at overview/fractional/detail zoom; headless and native-window runs.
- `camera_render_test.gd`: consecutive zoom-in/out frames compare the 3D terrain composite with the authored 2D atlas; verifies odd/even texture sizes retain the same world pixel grid.
- `desktop_controls_test.gd`: primary close/save, fullscreen routing, shortcut repeats, native text selection, painting isolation, production close/autosave and retained remote-world policy in separate processes; an optional isolated native input probe.
- `services_test.gd`: quoted command parsing, typed/default arguments, invalid inputs, bounded UI history/output, native console toggling, disabled/incompatible/legacy packs and a real generated Godot 4 PCK.
- `mods_test.gd`: external content/code examples, custom atlas art, behavior and system scheduling, commands, state cleanup, stable-ID remapping, save compatibility and invalid packages.
- `network_mod_peer.gd`: separate ENet processes verify custom definitions/state/commands, late joins and mod-mismatch rejection.
- `renderer_test.gd`: independent worker snapshots, all shore lookup shapes, clipped/shared border UVs, stale-result rejection after edits/world replacement, cache reuse/eviction and offscreen changes.
- `terrain_render_test.gd`: native pixel captures for all 81 grass/mud/water configurations, original mud pixels, bank preservation, missing diagonal art, chunk seams, floors and crop rows across boundaries, fence connectivity, edited crop stages and gates, edits, map bounds and integer/fractional zoom and pan. Exact texel-boundary interpolation rounding may select the adjacent reference pixel; atlas bleed in uniform regions fails the test.
- `environment_animation_test.gd`: native poses, anchored bases and soil, safe water/grass pixels, chunk seams, phase after rebuilds, exact rest restoration, and unchanged world/mesh/node counts during playback.
- `foliage_lighting_test.gd`: production 3D grass, clear roots, wind/interaction without simulation changes, shadow-only floor patches, lit tips over shaded ground, cross-chunk caster edits, stable fractional zoom/rebuilds, and exact original water/floor/path/bridge pixels.
- `object_shadow_test.gd`: real receiver coverage for walls, fences, living/dead trees, crops and core/mod shrubs and trees at three sun directions; connected tree shadows and stable foot contact during wind, height-aware meadow receiving, shadow disabling, shrub wind/rebuild stability, and fence edits across chunk boundaries, natively and in the exported PCK.
- `cloud_render_test.gd`: hidden cloud volumes using the actual directional shadow map across terrain and vegetation, height-aware leaves, world-space pan/zoom, sun/altitude projection, seed/rebuild stability and unchanged simulation/node/build counts; native and exported PCK runs.
- `streaming_benchmark.gd`: reproducible 480-frame main-thread renderer CPU comparison.
- `streaming_stress.gd`: rendered fast pans at 2400 world pixels/s, checking missing chunks and cache bounds.
- `smoke_test.gd`: production composition, threaded generation, console, camera, edits, visible chunk reload, offscreen edits, save round trips/backups, corrupt-load preservation, and optional rendered captures.
- `network_peer.gd`: real ENet host, editing client, and later joining client.
