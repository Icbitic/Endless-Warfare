# Endless Warfare

A Godot **4.7.2** terrain/world prototype, migrated from the original Godot 3 project. The existing terrain, plants, editing tools, camera, and console are retained. The architecture now supports a shared, host-authoritative world as a foundation for a future multiplayer colony game.

**There are no colonists, jobs, needs, inventories, combat, or colony AI implemented.** This refactor does not add those gameplay features.

## Run

Open `project.godot` in Godot 4.7.2 and press **F5**. The Compatibility renderer is used for the pixel artwork and the 3D foliage pass. Generation runs on a worker thread; nearby chunk geometry is built on the worker pool and uploaded within a per-frame budget. Recently visited chunks remain cached, and grass is batched into shared `MultiMesh` tufts.

The app uses the same pixel-art tower, gold flag and island emblem at every icon size, with native macOS/Windows icon bundles and a matching boot splash. See [icon artwork and rebuilding](asset/branding/README.md).

- Move: physical WASD / arrow keys, with gentle acceleration and quick braking. Hold **Shift** to move faster; **Home** returns to your home island.
- Pan: **left-click and drag** with a mouse or trackpad; middle-button drag also works. Release while moving for a short, smooth glide; grab again to stop it. No keyboard modifier is needed.
- Zoom: mouse wheel, vertical two-finger scrolling, or trackpad pinch. Zoom follows the pointer, with a 1–6× range; **+ / −** also zoom around the screen center. Sideways scroll drift is ignored, and Shift does not switch scrolling into panning.
- macOS: **⌘W / ⌘Q** save and close, **⌘S** saves, **⌃⌘F** toggles fullscreen. **F11** also toggles fullscreen; Windows/Linux use **Ctrl** for save/close.
- Console: **Ctrl + backtick**. Escape closes it.
- Console commands: `help`, `commands`, `worldstats`.
- Paint: `pent 0`, `pend`, then left-click; `penu` stops painting. Clicks paint on release; dragging pans without changing tiles.
- Tile IDs: `listmapping`. For example, `sett 128 128 0` places land; `setpa 128 128 2` places dirt road on land.
- Save/load: `savegame`, `loadgame`.
- New ocean: `newocean 12345` replaces the current world; change the seed for another layout. `newworld 256 12345` still creates a finite local map.

New worlds are an open fantasy ocean with widely separated archipelagos, shared underwater shelves, unequal large islands and smaller wilderness islets. Elevation generates the coastlines; water keeps its original artwork, palette and existing animation. Terrain and meshes stream independently, and distant regions unload while edits persist. Each player receives one substantial home island; small islands remain unclaimed. Ships and cargo routes remain future work.

New groupings contain several irregular clusters with dozens of islands each, plus sparse outliers. Seed 12345 has 233 islands in five local clusters. The island envelope multiplier defaults to 0.35, with branching coastlines, deep bays and tapered peninsulas. Sea distances stay wide. Current worlds persist their complete generation profile; historical save and generator versions are unsupported.


Mud concentrates in connected pool banks, sheltered inlets and occasional inland damp pockets. Ordinary home-island samples contain about 5–10% mud; small islands have narrower wet banks, while rare marsh islands retain wetter ground. Vegetation follows the same soil moisture and distance from water. Exposed coastal mud stays predominantly open; ordinary trees avoid wet muddy margins, bushes favor firmer banks, and sheltered pool edges support more growth than the coast. Grassland retains woodland and clearings. This uses the existing artwork.

`home` returns to your island. `islands` lists nearby islands with their claim status; `tpisland <index>` visits a listed island. `depth <x> <y>` reports the elevation of loaded terrain, and `worldstats` reports residency and the camera's absolute coordinates. Travel uses an integer floating origin, so distant locations retain pixel precision. The supported address range is ±1 billion cells on each axis, generated on demand; it is effectively unbounded for play, not a preallocated map.

Set `map_size: 0` and `world_seed` in `settings.json` for a new open ocean (the default). Positive sizes create finite maps. Existing saves keep their own dimensions, seed and generation rules; use `newocean` to see the new geography.

Movement speed stays consistent on screen as you zoom. Mouse and trackpad drags account for Retina scaling and window resizing. Drag inertia uses recent movement, slows smoothly and stops at map edges; holding still before release avoids a fling. Keyboard movement, zoom and focused UI stop the glide immediately. Native trackpad scroll momentum controls zoom without an added camera fling. The terrain composite keeps its pixel grid aligned throughout zoom, including odd-sized render textures. Command/Control/Option chords and focused UI fields never trigger world controls. Switching to another window clears held movement, drags and inertia. Closing through a shortcut follows the same autosave policy as the window's close button, including the safeguards for corrupt startup saves and retained multiplayer snapshots. Control-click keeps macOS secondary-click behavior.

New worlds form a large ocean with distant archipelagos, uneven major islands, smaller islets, branching coastlines, enclosed pools, sandy beaches, muddy banks, woodland and sparse ruins. Rivers are disabled by default. Larger ruins include courtyard compounds, L-shaped manors, farm compounds, workshops, chapels and gatehouses, with distinct wings, yards and outbuildings. Floors are mostly clean and collapse damage forms connected sections. One-cell roads connect actual ruin entrances with natural bends; short bridges cross suitable sea gaps and provide walkable decks. Abandoned fields use stepped, L-shaped, terraced and divided-parcel outlines, with beds fitted to the fences, grass aisles, open gates and complete access paths. Intact fences block movement; crop growth and harvesting are not implemented. A lone ruin has no roads wandering into empty land beyond its farm access. Natural mud is terrain handle 14, bridges append handle 15, and farm soil/crops append handles 16–18; dry and wet sand append terrain handles 19–20. Beaches have irregular stretches, wider sheltered inlets, damp water edges and sparse vegetation. Pools retain their muddy banks. Only the current save and generation formats are supported. TileSet layouts, atlas coordinates and existing tile IDs are preserved. See [terrain generation](docs/TERRAIN_GENERATION.md) for profiles, persistence versions and rendered previews.

Grass uses a dedicated 3D pixel-art pass with broad three-leaf clusters, calm meadow patches, travelling gusts and real shadows received at each moving leaf's height. Ground and grass share a palette, replacing the old grass speckles at runtime while preserving banks, rocks and overlays. Mud uses broken sediment strokes, scattered clods and occasional stones; subtle relief shading follows the sun, with no large dark patches. Bushes use rounded leaf clusters with earthy colours, faceted shading and gentle sway; visible leaf surfaces receive shadows and a shared interior hull casts them without zoom flashing. Walls, fences, living and dead trees, and both crop stages cast dynamic shadows onto grass and floors. Invisible cloud volumes cast moving pixel shadows through the same directional light, across terrain and vegetation. Puffy clusters, curved banks and broken wisps have tapered tails, varied spacing and gentle drift. Default cloud bodies span about 192 cells at an altitude of 256 cells, with proportional sunny gaps. Ocean data now includes shallow coasts, shelf breaks, submarine ridges and deep basins; water artwork and animation stay original. Original tree/crop sprites sit on receiving cards at their original pixel positions. A native-resolution orthographic viewport retains the existing cell grid and pixel edges. Water, shorelines and crop tips retain their animation. Roots and trunks stay fixed; playback adds no per-blade or per-cloud nodes, mesh rebuilds or simulation updates. Baked cast shadows are removed from the active atlas and tree/bush strips; byte-identical originals are backed up. Every non-shadow texel stays unchanged, and existing worlds use the new rendering automatically. See [asset cleanup](docs/ASSET_SHADOWS.md) for backups and rebuilding. See [foliage rendering](docs/FOLIAGE_RENDERING.md) for architecture, controls, mod profiles, interaction and verification.

## Co-op foundation

Both processes must run this same project/version. The current interface is the developer console:

```text
# Host
host 24567

# Client on the same machine
join 127.0.0.1 24567

# Client on another reachable machine
join <host-address> 24567
```

The transport uses UDP. A remote host must be reachable on the selected port; NAT traversal, matchmaking, accounts, and relay services are not implemented. This is a trusted co-op development interface, with up to eight remote clients.

The host validates and applies edits on a 20 Hz tick. Clients send intentions and receive authoritative cell changes. Late joiners receive stored chunks for older worlds, or a procedural descriptor and sparse edit journal for new oceans, plus changes made during transfer. Procedural terrain is generated locally from identical recipes; host authority still controls gameplay edits. `pauseworld true` / `pauseworld false` are host-only. `disconnect` leaves the session and retains a local snapshot. Automatic host migration is not implemented.

Home claims use persistent identities rather than temporary ENet peer numbers. Reconnecting restores the same island and edits. The host assigns unused substantial islands and rejects built-in editing and interaction commands inside another player's home envelope. Unclaimed islands remain shared wilderness. The local private co-op credential lives in `user://player.identity`, separate from world saves; external account authentication can replace this provider later. Different local game instances share this credential, so a second test player needs a separate Godot user-data directory.

A retained client snapshot is excluded from saving on exit, so leaving a co-op game does not overwrite your local world. After disconnecting, `savegame` explicitly saves that snapshot to the configured save directory.

## Saves and mods

Saves live under Godot's custom `.endlesswarfare` user-data directory, in the configured `saven_path` (`user://test_saven` by default). On macOS this is normally `~/Library/Application Support/.endlesswarfare/test_saven/`.

`world.ewdb` is a versioned SQLite database with atomic checkpoints, compressed chunks, SHA-256 integrity checks, five retained checkpoints and an independently verified `.bak` database. Procedural ocean saves store the versioned baseline recipe and sparse edits instead of disposable terrain chunks. Current fully stored scenarios save their cells. Interactive saves and loads run on a worker. Autosaving defaults to every five minutes; final saving completes before quit, and a failure keeps the game open. Competing game instances cannot silently overwrite newer progress. Only current `world.ewdb` checkpoints and verified database backups load; historical JSON/prototype saves and migrations are removed. See [persistence and recovery](docs/PERSISTENCE.md) for the format, limits and recovery commands.

`saveas user://my-colony-copy` saves into a new directory and uses it for the current session. It is also the safe continuation path after recovering a damaged database. Change `saven_path` in `settings.json` to make that directory the startup default.

Mods have two tiers: **content mods** add or patch definitions and artwork; **code mods** add GDScript behaviors, scheduled systems and validated commands through a versioned SDK. Both use namespaced IDs, dependency ordering and a frozen session registry. Saves persist stable IDs and scripted state; multiplayer checks mod fingerprints before world transfer and replicates authoritative mod state. See [the modding guide](docs/MODDING.md) and disabled `orchard` / `beacon` examples in `examples/mods/`. Install folders in `mods/` or `user://mods/`, enable them in `info.json`, then restart. Code mods must be trusted.

## Validate

Python 3 and the Godot 4.7.2 executable are required; no Python packages are needed.

```sh
python3 tools/validate.py --godot /path/to/Godot
# Also run a real rendered window and capture the game/console:
python3 tools/validate.py --godot /path/to/Godot --visual --export
```

Checks include streamed terrain generation/eviction, seam consistency, edit persistence, remote commands into unloaded regions, procedural ENet late joins, clean resource loading, original asset backup hashes and exact shadow-only pixel cleanup, deterministic generation, ocean margins, chunk boundaries, batched notifications, invalid commands/saves, navigation cache invalidation, console behavior, rendering unload/reload, save round trips, worker snapshot isolation, stale-result rejection, bounded caching, real Godot 4 PCK loading, content/code mod examples, stable-ID remapping, scripted state, and real ENet host/client/late-join/mismatched-mod processes. Camera checks cover modifier/focus isolation, short taps, movement at 30/60/144 FPS, cursor-anchored wheel/pinch zoom, continuous trackpad scrolling, direct mouse/trackpad dragging, click/drag separation, and bounds throughout the zoom range. Desktop checks run actual close/autosave callbacks in separate processes, including quitting during an active save. Persistence tests also kill real writers around commit boundaries, race competing processes, inject write/backup failures, validate recovery and measure background saves on a 512×512 world. `--visual` also checks controls in a native window, consecutive zoom frames across odd/even render sizes, native shore pixels, all 625 terrain-material corner combinations, sand shadow receivers, structures across chunk seams, fractional zoom/pan, animated frames with fixed bases and unchanged world/mesh/node counts, and an consecutive bush zoom frames, realistic-scale cloud casting, and an eight-second fast-pan stress test at 2,400 world pixels/s. Logs and terrain/animation pixel captures are retained in the printed temporary directory. Game/console captures are `/tmp/endless-warfare-game.png` and `/tmp/endless-warfare-console.png`.

Godot 4.7.2 export presets and pinned SQLite native libraries are included for macOS universal, Windows x86_64, and Linux x86_64. The macOS preset uses built-in ad-hoc signing for local development. `--export` also runs the persistence suite in the actual macOS release application when validating on a Mac. Executable exports require the matching export templates. Tests, development scripts, documentation, and the mod examples are excluded. Obsolete prototype sources, binary mod samples, historical terrain branches, save importers and the scene-pack mod adapter have been removed; the old source archive is recoverable from Git commit `ac71624`.

See [the modernization audit and performance results](docs/MODERNIZATION.md) for the completed upgrade, and [the architecture guide](docs/ARCHITECTURE.md) for ownership, extension points, and measured limits.

Generate bird's-eye previews with `Godot --path . --script tools/ocean_atlas_preview.gd -- builds/ocean/birds-eye 12345 --birds-eye`. This produces labeled ocean, archipelago and local-cluster charts with scale bars, six-seed grouping and silhouette galleries, and a whole-island view using the real renderer and existing artwork. Charts query only local recipes and elevation; they do not load the intervening ocean into a live world.

Compare historical and current vegetation on the same island with `Godot --path . --script tools/vegetation_preview.gd -- builds/vegetation`. It captures coastal and inland scenes with fixed lighting through the production renderer.
