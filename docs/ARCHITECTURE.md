# Runtime architecture

```text
Godot client (GDScript and C++ RenderKernel)
     │ framed TCP / TLS
Rust gateway ──────────────── PostgreSQL
     │                           │
     ├─ Rust simulation host A ──┤
     ├─ Rust simulation host B ──┤
     └─ Rust simulation host C ──┘
```

The two server roles run the same [ew-server binary](../crates/server/src/main.rs).
The [terrain library](../crates/terrain/src/lib.rs) has no engine dependencies.
The only client extension is [RenderKernel](../native/render.gdextension).
The Finder build runs a private gateway and one host using the same binary, database schema and wire protocol.

## Request paths

* A player connects to a gateway. The gateway finds the permanent home or proposes candidates and commits a claim. The player can observe islands owned by other players.
* A local chunk request resolves a signed chunk address to a domain. The gateway looks up its host and epoch. The host takes a fenced snapshot of the version and local edits, applies them to immutable Rust terrain and returns a compressed chunk. Reading terrain does not activate an actor.
* A command follows the same route. The host checks the command and ground, then submits it to the domain actor. The client displays committed state. A command ID is stable across transport retries.
* Chart requests go straight to the gateway's terrain service. [Map pages](TERRAIN_GENERATION.md) carry geographic measurements. A separate spatial summary supplies mutable construction, including edits to evicted chunks.
* Domain events advance subscriptions. Gaps, epoch changes and missed messages cause revalidation. Gateways periodically reconcile revisions against PostgreSQL independently of event delivery.

## Scheduling and failure

[Actors](../crates/server/src/actors.rs) use one serial consumer per active domain. A host admits up to 4,096 actors, 128 queued messages per actor and 2,048 outstanding messages overall. Active actors advance in 50 ms ticks. Waiting for SQL yields the Tokio worker. Idle actors checkpoint and retire after 60 seconds. A scan resumes active and scheduled work after restart.

Blocking [terrain jobs](../crates/server/src/generation.rs) run under a semaphore with bounded admission. Chunks, chart pages and elevation sampling share the same generation worker limit. At most two chart jobs can enter the pool at once. Each survey splits its rows only when it can immediately reserve another worker. The page cache holds 256 compressed responses. Database pools have a separate lease connection. PostgreSQL holds the durable ownership epoch, instance identity and expiry. An expired instance cannot commit new state. See [persistence](PERSISTENCE.md) for migration and transfer recovery.

## Client boundaries

GDScript owns networking, camera interest, bounded residency, weather, UI and publication. Render workers consume immutable data. C++ unpacks contiguous numeric fields, prepares terrain meshes, lighting, shadows, occlusion and GPU buffers. The client retains authored art, shaders, cosmetic details and habitat shading. It never chooses terrain or resolves simulation ownership. The offline fixture executable is excluded from game exports.

[Server operation](SERVERS.md) · [Editor](EDITOR_WORKFLOW.md) · [Performance](PERFORMANCE.md)
