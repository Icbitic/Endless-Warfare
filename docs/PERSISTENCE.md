# Persistence and recovery

The persistence layer saves the currently implemented simulation: terrain,
overlays, generation metadata, content IDs, mod manifests and scripted state,
simulation tick, pause state, island claims and camera. Presentation nodes, mesh caches,
cosmetic animation clocks and pending commands are not saved. Colonists, jobs
and inventories do not exist yet; their eventual records need explicit schemas
and stable entity IDs.

## Storage contract

The primary file is `world.ewdb` under `Settings.saven_path`. It uses SQLite WAL
with `synchronous=FULL`, `fullfsync=ON`, `checkpoint_fullfsync=ON`, foreign keys,
a bounded busy timeout and a database page limit. SQLite provides the file
locking, journal recovery and commit protocol; GDScript does not implement a
replacement lock-file or fsync protocol.

One transaction inserts a complete checkpoint and its chunk references, prunes
history and collects unreferenced blobs. Success is reported only after COMMIT.
A process killed before commit leaves the previous checkpoint; a kill after
commit leaves the new one. A save is a state snapshot, not an event journal or
a replay log.

The database's `application_id` is `0x45575356`, and `user_version` is disk schema
1. The independently versioned JSON document codec remains version 2, preserving
existing JSON imports. Network transport is independently versioned (currently protocol 8).

New open-ocean worlds use size zero, generator 19 and streaming descriptor 2.
Generator versions 15–18 remain supported. Missing historical
`vegetation_ecology` selects the original vegetation rules (0); new worlds
persist rule 1 explicitly. Captured version-15 and version-18 saves verify
exact regeneration of their original terrain, vegetation and depth.
Checkpoint metadata stores stable island claims, signed sparse edit addresses,
and an integer camera origin alongside its local position. Complete terrain,
bathymetry and feature caches are disposable. Claims validate against the
seeded atlas before replacement; duplicate players/islands and invalid centers
are rejected. The local private player credential lives outside the save in
`user://player.identity`. Finite generator-14/descriptor-1 worlds continue using
their retained generator; fully stored worlds retain their cells.

| Table | Purpose |
| --- | --- |
| `save_info` | Format and randomly generated database identity |
| `checkpoints` | Increasing checkpoint ID, UTC creation time, metadata digest, complete manifest digest and chunk count |
| `checkpoint_chunks` | Complete coordinate-to-blob mapping for each checkpoint |
| `blobs` | Content-addressed, compressed metadata/chunks with declared raw length and raw/compressed SHA-256 checksums |

Chunk codec 1 has an `EWC1` header, explicit little-endian integers, exactly 1024
terrain handles, and at most 5120 overlay records. Local coordinates and layers
are bounded; duplicate records, wrong layers and non-water padding outside a
partial map chunk are rejected. Stable namespaced IDs in checkpoint metadata
remap compact handles when definitions are appended or a new mod shifts them.
The checkpoint manifest binds the checkpoint ID, creation time, metadata digest
and ordered coordinate/blob references. SHA-256 detects damage; these digests
are not authentication against someone deliberately editing the save.

## Thread and ownership boundaries

`Main` synchronizes scripted state and captures a main-thread simulation
boundary. `SaveCapture` copies changed chunk buffers and mod state independently
of the live world. Revisions and chunk identity allow unchanged captures to be
reused. After generation, world mutations must go through `WorldData.set_cell`
or `WorldChunkData.set_cell`; direct buffer writes bypass revision tracking.

`SaveCoordinator` allows one persistence operation at a time. Duplicate manual
requests return `ERR_BUSY`; overdue autosaves run when idle without building an
unbounded queue. Compression, hashing, chunk encoding, SQLite access, backup
validation and load validation run on the worker. The frozen content registry
is shared for read-only validation. Workers never access nodes or run mod code.
Only the main thread replaces a session world. Tick and pause state are installed
before `world_replaced` observers, including multiplayer snapshot listeners, run.

Each loaded destination has an identity/checkpoint token. The writer compares
it with the current database head under `BEGIN IMMEDIATE`. A stale instance
returns `ERR_ALREADY_IN_USE` instead of overwriting newer progress. Creating a
new world retains this destination token. Loading a save adopts its token only
after successful world replacement. Blocking tool APIs require the same token
when updating an existing save; an empty token permits creation only.

## Autosave and shutdown

`autosave_interval_seconds` defaults to 300; zero disables periodic autosaving.
`save_retention` defaults to 5 and accepts 2–16 checkpoints. Autosaves are local
authority only. A retained remote snapshot remains excluded after disconnect;
an explicit manual save after disconnect remains available.

Close waits for world replacement and any active persistence operation, stops
simulation advancement, then captures and saves the latest local world. A failed
final save keeps the game and world alive. The dialog offers retry, keep playing,
or an explicit quit without saving. Keyboard and native window close requests
use this same path. Closing during an earlier save cannot silently discard the
newer in-memory state.

## Recovery and migration

Load opens a consistent read transaction, checks SQLite integrity, enforces
allocation limits, checks compressed bytes before decompression, verifies raw
digests and the complete manifest, then validates the decoded world and mod
state. No live world or camera changes until all validation succeeds.

If a checkpoint is damaged, loading can try older retained complete checkpoints.
It never mixes good chunks from different checkpoints. Recovery is reported in
the console and result metadata, and periodic autosaving is disabled until an
explicit manual save. Unsupported schemas, missing content/mods, incompatible
content schemas, procedural generator versions and changed code-mod hashes are compatibility failures: they
never trigger silent rollback to an older checkpoint or backup.

After commit, the worker reserves the writer slot, uses SQLite's backup API to
copy committed state to a unique temporary database, converts it to a standalone
rollback-journal database, validates it, then atomically publishes
`world.ewdb.bak`. It never copies an active WAL file as an ordinary file. A failed
backup refresh preserves the previous backup and reports a warning separately
from the successful primary commit. An interrupted temporary backup is ignored and cleaned after a later verified backup is published, while holding the writer slot.

A physically damaged/missing primary can load the independent backup. The
original is preserved and writing to that destination is blocked. Continue with
`saveas user://recovered-colony`, which requires a new destination and switches
the current session to it. Change `saven_path` in `settings.json` if this should
also become the startup default. The same command can continue a fresh world
after a failed startup load without hiding the unreadable original.

Without a database, the loader reads `world.json`, its checked fallback `.bak`,
or the known original `saven.ews` map/camera schema. The first successful save
creates the database; legacy files remain byte-for-byte intact. Saves never
instantiate serialized scene paths or engine objects. Breaking schema changes
require an explicit version/migration, with fixtures from the previous format.

## Limits and release validation

- New procedural oceans keep only demanded baseline regions in memory. Checkpoints store the exact-version descriptor, generation-rule hash, claims and bounded sparse edits, including tombstones. Loading validates compatibility before replacement, regenerates regions on demand and reapplies edits. Cosmetic names and artwork can change; changed generation rules require migration or a retained implementation. Open-ocean coordinates are signed; general entity paging is not implemented. Old fully materialized saves retain their original chunks.
- Finite maps have at most 4096 cells per side; open-ocean addresses support
  ±1 billion cells per axis. Checkpoint decoded size is at most 256 MiB,
  metadata at most 20 MiB, and database pages at most 2 GiB. Mod state retains
  its existing 16 MiB budget and per-record limits. Blob extraction is bounded
  inside SQL before native buffers are allocated. SQLite reuses freed pages;
  pruning does not promise an immediate physical file shrink.
- Full-world first capture and changed mod-state capture still cost main-thread
  time. The benchmark measures a 512×512 generated terrain world, not maximum
  world size, maximum mod state or future colony AI.
- The pinned MIT Godot-SQLite v4.9 binaries cover macOS universal, Windows x86_64
  and Linux x86_64 (glibc >= 2.35). Web/mobile persistence is not packaged.
- macOS source, PCK and the actual release application are tested here. Windows,
  Linux, long-duration soak, real power loss and diverse storage hardware still
  require release testing on those systems. Durability assumes a filesystem and
  device that honor SQLite synchronization; use a local writable filesystem.
  Do not put an active WAL database on a network share or in a live cloud-sync
  directory. Local backups do not protect against loss of the entire device.
- A running database can have `-wal` and `-shm` sidecars. Export/copy the verified
  standalone `.bak`, or close the game cleanly before copying the primary.

Run `python3 tools/validate.py --godot /path/to/Godot --visual --export`.
Persistence checks cover round trips, incremental capture/storage, bounded
history, mod-state/ID remapping, failed transaction rollback, checksum recovery,
future-version rejection, backup publication failure, immutable worker state,
failed-close decisions and close during an active save. Terrain streaming tests also verify procedural JSON/SQLite round trips, edits restored after eviction, exact geographic seams, compatibility rejection and saved state for unloaded scripted objects. Real child processes
are SIGKILLed after chunk insertion, before commit, after commit and before
backup. Two writers start with the same token; exactly one succeeds. The
benchmark verifies that the main thread continues processing while saving and
loading. The validator also runs the suite against the native macOS release
application using a test-only entry scene and isolated user-data directory (release templates ignore `--script`); a PCK-only test stages the required native libraries beside it.

SQLite references: [WAL](https://www.sqlite.org/wal.html),
[synchronization](https://www.sqlite.org/pragma.html#pragma_synchronous),
[backup API](https://www.sqlite.org/backup.html).
