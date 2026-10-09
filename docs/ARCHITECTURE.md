# Runtime architecture

`Bootstrap` selects a presentation client or a headless server from `--server-config`. Gateways accept player intentions and route them to simulation hosts. Every host loads the same C++ extension and pinned world manifest. Local development uses independent processes and the same serialized socket protocol used across physical machines.

```mermaid
flowchart LR
    C[Godot clients] -->|Verified TLS| G[Gateway processes]
    G -->|Domain RPCs over TLS| H1[Simulation host A]
    G -->|Domain RPCs over TLS| H2[Simulation host B]
    H1 --> W1[C++ worker pool: private actors]
    H2 --> W2[C++ worker pool: private actors]
    G --> P[(PostgreSQL)]
    W1 -->|Asynchronous transactions| P
    W2 -->|Asynchronous transactions| P
    H1 --> T1[Bounded terrain workers]
    H2 --> T2[Bounded terrain workers]
```

## Geographic generation

`WorldRegionPlanner` performs cheap, coordinate-addressed placement on the shared planning grid. Typed descriptors contain kind, address, ID, seed, center and bounded influence. `WorldRegions` dispatches descriptors to built-in regional providers; currently `ArchipelagoGenerator` is the only provider. Future ocean activities can occupy planning cells without becoming simulation actors. `ArchipelagoAtlas` provides the island-only view used by ownership and home discovery.

`IslandGeometry` caches finished land, pools, heights, topology and land-chunk footprints. `WorldEnvironmentSampler` composes these with the regional seabed through one native height-composition rule, shared by streaming, domain planning and charts. `OceanTerrain` decorates complete islands and slices results into storage regions. The alternate finite-world layout/generator has been removed; development captures select actual production islands.

Three process-local `GenerationCache` instances bound regional fields, finished geometry and decorated terrain independently. Concurrent same-key requests share one build. Data-only baselines remain read-only; mutable contexts and worlds receive separate buffers. SQL edits and actor state are never stored in generation caches. The server's terrain queue also limits coalesced callers, refreshes LRU on reads and completes queued callbacks during shutdown.

## Ownership

Land and water share a global 32×32 chunk grid with signed integer coordinates. `DomainAtlas` reconstructs ownership from a seed and settings, independently of exploration order.

Native regional elevation creates drowned highlands, volcanic arcs, skerry labyrinths and lagoon provinces. Unequal ridges, flooded valleys and open basins compose inner seas, paired island realms, fading frontiers and branching groups. Sea level discovers islands in this shared signed field. Substantial habitable islands reserve whole chunks around their actual coasts. Deterministic complete-component selection provides generous water passages, so their conservative reservations cannot overlap. Square sampling buffers may overlap. Tiny unclaimable islets remain terrain only: they may share chunks, never reserve ownership or seed a shore belt, and inherit the domain already covering their chunk. Packed per-point terrain identities keep composition separate from domain ownership; coastlines are never trimmed at chunk boundaries. `IslandGeometry` owns the shared finished coast and height baseline, including connected-land cleanup, pools and submerged slopes. Streamed terrain decorates that baseline; domain allocation samples it without creating terrain cells or decoration. `DomainEnvelope` combines these finished heights with the regional seabed at chunk centers. Land contributes zero water depth. A padded 5×5 average removes small bathymetric noise without request-boundary seams.

Every substantial island footprint and a 192-tile belt around its final land is retained. Additional shelf water is eligible when `(shore_distance / 768)^2 + (smoothed_depth / 300)^2 <= 1`, in tile and native depth units. Exact bounded Euclidean shore distances are computed in C++. This single continuous score gives shallow shelves more reach while preventing a distant submarine ridge from extending ownership indefinitely. Circular closing at twice the coastal-belt scale operates separately on each connected coastal/shelf component, suppressing narrow inlets without manufacturing bridges between independent groups. Enclosed waters are filled regardless of depth. Only components cardinally connected to an island footprint survive. Closing and filling are add-only and converge on the finite planning grid.

`DomainPartition` delegates territory growth to the C++ kernel, starting from complete reserved footprints. A priority queue orders growth by squared straight-line distance to actual reserved chunks and stable island/cell ties. A chunk attaches through a cardinal neighbor of the same owner, so each island has exactly one connected domain. Connectivity applies to an island domain, not to the archipelago as a whole: an outlying island can have a detached coastal domain separated from the main shelf by regular ocean domains. The same rule applies across the archipelago. Rectangular work buffers do not define ownership; no convex hull, old-owner protection or flood-parent restoration constrains the exterior. The envelope can follow shelves or form broad bays. It has no enclosed far-ocean holes.

Water outside the envelope uses regular 32×32-chunk ocean blocks. Archipelagos are planned independently. Domains never merge or split during a world's lifetime.

Partitions use local coordinates for distant-world precision. They are built lazily and cached alongside at most 32 archipelago recipes with LRU eviction; subsequent water ownership reads are indexed lookups. `DomainPlanningService` discovers cold regional fields and then plans water ownership on a bounded worker pool in gateways and hosts. It publishes reservations first, so land requests can proceed while the water plan warms. Concurrent requests share one job per archipelago; only the server thread publishes completed plans and resumes requests. The queue allows at most 256 pending preparations and 64 archipelagos, with explicit retry responses on overload. Home claims use a separate bounded `HomePlanningService` with coalesced page jobs and a four-page cache. Network polling and host leases continue while geography runs. Eviction discards the cache, not geography or durable actor state.

Chunk→domain is permanent geography. Domain→host is operational. PostgreSQL stores a host's renewable lease separately from each materialized domain's host/boot identity and epoch. Heartbeats update one host row, so a blocked island cannot hold up lease renewal by locking other islands' rows. Unexplored domains need no actor, database row or terrain allocation.

## Actors and CPU

`native/src/runtime.*` provides bounded mailboxes and a configurable simulation worker pool. Each actor owns its state, mailbox, completions, tick and version. Its mutex and scheduled/waiting flags prevent concurrent execution. An actor can run on different threads on successive turns, always serially; many more actors than cores can coexist.

Ticks run at 20 Hz with bounded catch-up. A separate small I/O pool owns independent libpq connections; waiting on storage does not occupy a simulation worker. Heartbeats have queue priority. Ticks checkpoint independently of commands. Unused actors stop ticking after 30 seconds and can be evicted after 60 seconds, then reconstruct from durable state. Current ticks do not yet contain colony gameplay systems.

No node exists per simulated entity. Godot scenes/render resources/input stay in the client. Server GDScript handles bootstrap, bounded network ingress, authentication, routing and terrain cache coordination. C++ handles scheduling, command rules, transactions, transfers and regional geography/depth sampling. Decoration passes still run as isolated GDScript worker jobs.

All host generation services share `GenerationBudget`. Admission uses a FIFO service turn queue and a common cap reduced to CPU cores remaining after simulation workers, with a minimum of one for progress. Domain discovery, water planning and terrain cannot each multiply that allowance. Completions publish before admission, allowing newly ready terrain requests to compete before another background partition starts. WorkerThreadPool tasks use low priority; their completion and callbacks belong to the main thread. Native simulation, database I/O and generation retain separate queues because their latency and concurrency requirements differ.

Metrics expose fixed-size log2 microsecond histograms for actor work, queue age, native request latency, database work and tick delay, plus worker counts, resident edit/entity counts, activation counts, shared generation capacity/peak/queue age and cache packed-buffer bytes. Packed-buffer counts exclude dictionary/node/allocator overhead and are not total RSS. Metrics do not allocate a history entry for each event.

Shutdown closes network ingress, resolves pending service callbacks, waits for generation tasks, drains admitted native operations while both executors remain alive, flushes final ticks and then joins threads. SQL failure and ownership fencing leave committed actor state unchanged; periodic tick checkpoints remain recoverable separately from player command acknowledgements.

## Commands and replication

A private random bearer credential identifies a player; the database stores its hash and a unique permanent home claim. Home planning expands through bounded geographic pages; the exhausted-page cursor is shared durably by gateways. Clients submit intentions with stable command IDs. Clients cannot select their player identity, admin status, domain epoch or authoritative ground tile. The gateway derives the domain; the host supplies terrain to native rules.

Commands decode into typed C++ variants and prepare a `ChangeSet` without copying or mutating the committed `DomainState`. Activation loads typed state once. A small metadata/receipt query validates the lease and current version before each command; external transfers or recovery invalidate stale resident versions. A fenced, version-checked transaction writes only changed tile/entity records, the receipt, tick/version and outbox together. The actor applies its prepared changes only after durable commit. No whole-domain JSON is written or returned per command. Retries of `(world, player, command ID)` return the original result. Reconnection resubmits outstanding intentions with the same IDs.

Tile edits have a `(world, domain, chunk_x, chunk_y)` index. Chunk reads query only those records, using one repeatable-read snapshot for metadata and edits. Admin inspection is a cursor page of at most 1,024 edits and eight entities, additionally capped below 512 KiB including JSON escaping. `next_edit_cursor` and `next_entity_cursor` are passed back as `edit_cursor` and `entity_cursor`; absence means that collection is exhausted. Pages are individually consistent; a traversal is not a frozen multi-page snapshot while the island changes. Status uses separate host/domain/transfer cursors and bounded batches. Full activation state is passed by native pointer between I/O and actor workers, never serialized onto host RPC links.

Terrain uses bounded compressed chunk snapshots with size/digest checks and object decoding disabled. The client rejects older epochs/versions, keeps at most 160 chunks and requests at most eight concurrently. It refreshes changed chunks while retaining the previous view. Traveling discards presentation caches.

Committed changes create transactional outbox records. Hosts relay them to a gateway and acknowledge afterwards; duplicates are harmless. Gateways also poll subscribed domain versions, so another gateway or a recovered event link can resynchronize from durable state without a process-local event bus. Reconnected clients receive fresh snapshots.

## Transfers and failures

Entities have globally unique IDs, one domain and an inventory. Preparation freezes the source and records an immutable payload in one transaction. Completion locks source/destination in a fixed order, updates the entity’s single ownership/data row, advances both domain versions and marks completion atomically. Repeating a transfer ID cannot create a second owner. Gateways recover prepared transfers once both domains are available.

Whole-domain migration changes host/boot and increments epoch in one transaction. Subsequent reads/writes validate the domain's epoch and boot against the live host lease. The target reconstructs state on demand; the old worker cannot commit after reassignment. There is no split-domain protocol or shared mutable actor state.

Leases use PostgreSQL time: two-second heartbeats and eight-second expiry. A dead host's domains can be reassigned after expiry. Accepted construction and transfers survive process failure because acknowledgements follow synchronous commits. A gateway failure drops connections; clients reconnect with the same claims and reload views.

## Source boundaries

- `native/`: C++ extension, actor runtime, transactions, native terrain batches.
- `server/server.gd`: bootstrap and explicit service lifetime ownership.
- `server/transport.gd`: peer authentication, links, rate limits and socket polling.
- `server/requests.gd`: native callbacks, deadlines and cancellation.
- `server/gateway.gd`: intentions, claims, subscription routing and administration.
- `server/host_requests.gd`: ownership/terrain validation and native dispatch.
- `server/maintenance.gd`: leases, outbox, transfer recovery and version resync.
- `server/*_service.gd`, `generation_budget.gd`: asynchronous generation admission/publication.
- `core/network/`: framing, verified TLS, client connection, chunk codec.
- `core/world/`: immutable built-in catalog, domain plan, terrain data, client interest.
- `core/generation/`: deterministic recipes and decoration passes.
- `core/rendering/`, `game_world/rendering/`: disposable meshes, foliage, shadows, clouds.
- `core/simulation/game_session.gd`: client facade only.

`protocol/contracts.json` generates checked-in GDScript/C++ versions, limits, command field validation and error retry policy through `tools/generate_protocol.py`. Native `Failure` uses stable codes, including `fenced`, `conflict`, `busy`, `timeout`, `unavailable`, `forbidden` and `build_mismatch`. Routing never interprets English error strings. Built-in IDs/native layers are checked and generated together at build time. The manifest pins protocol, architecture, seed, profile, generator and content fingerprint. A schema version registry rejects incompatible storage before any gameplay query. The local launcher discards its owned incompatible save and starts fresh; unrelated connection/bind failures do not authorize erasure. Remote operators provision a fresh world/database for a new architecture. There are no mod APIs, old-save readers or local authority fallback.

## Correctness gates and measured scope

`python3 tools/validate.py` runs the protocol drift check, native tests, resource import, preservation/controls, randomized terrain batches/region reservations, late-reply expiration, editor launcher/supervisor, save replacement and TLS multi-process recovery, including an actual PostgreSQL crash/restart. `python3 tools/check_native.py --sanitizer address` (also `undefined`, `thread`) builds the standalone core and provisions a temporary private PostgreSQL with synchronous durability. It never resets the development database. Native stress repeatedly fills one island's bounded mailbox behind a real row lock while another island must complete work; accepted commands must all persist and complete exactly once. `.github/workflows/native.yml` runs the standalone core against PostgreSQL 17 in four sanitizer configurations and the full headless validator against pinned Godot 4.7.2. Rendered pixel checks remain an optional local graphical run.

The native workload includes 16 actors on two workers with eight concurrent producers, a 100,000-edit/2,000-entity island, bounded inspection including worst-case escaped inventory strings, deduplication after a lost acknowledgement, injected SQL rollback, external version changes, epoch fencing and draining accepted requests during shutdown. This is a tested foundation for gameplay systems, not a claim about unimplemented colonist AI or thousands of simultaneous players. Load-test real gameplay before setting production capacity.
