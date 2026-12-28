# Authoritative persistence

PostgreSQL is the only authoritative store. Terrain baselines are deterministic and disposable. Actors persist construction, generic entities and ticks. Clients keep their private identity credential and do not save the world.

`native/src/schema.hpp` defines the current schema. Domain metadata/ticks are scalar rows. `tile_edits` stores sparse layered cells with chunk and cursor indexes; `entities` stores one bounded component record with its owner. Only changed records are written. `commands` receipts and `outbox` changes share the same commit as those records. Resident simulation state uses typed C++ maps and command variants, rather than a mutable whole-domain JSON document.

Each I/O worker owns a libpq connection and uses parameterized SQL with statement, lock and idle-transaction timeouts. Acknowledged writes use `synchronous_commit=on`; development PostgreSQL enables fsync and full-page writes.

| State | Durable invariant |
|---|---|
| World | One pinned manifest per world ID. |
| Claims | One claim per player; no island assigned twice; home planning cursor survives gateway restarts. |
| Placement | One host boot identity and increasing epoch per domain. |
| Construction | Deduplication result, state/version and outbox commit together. |
| Entity | One global ownership row per entity ID. |
| Transfer | Freeze/preparation commit together; removal/activation/ownership/completion commit together. |
| Tick | Never decreases; checkpoints cannot overwrite terrain/entity changes. |

Reads and writes validate the live host lease, boot and domain epoch. There is one renewable lease per host; heartbeats update only that host row and never lock every assigned island. Changes compare versions under a domain row lock; bounded conflict retries reload typed state only when its version changed. A prepared change set never mutates committed memory before SQL succeeds. Control/mutation transactions use read committed isolation and explicit locks. Activation and chunk/inspection pages use repeatable-read snapshots. Migration fences old workers even when their sockets remain open.

Prepared transfers survive either host's failure. Gateways make both domains available and retry completion. Opposing transfers lock domains in deterministic order. Reusing a transfer ID with different contents fails. Transfer history stays available for recovery and audit.

Outbox delivery can repeat. Presentation uses domain versions and chunk snapshots, so event transport is not described as exactly once. Version polling also covers missed notifications and multiple gateways. Gateways periodically prune delivered outbox rows; command deduplication and transfer history remain durable.

## Operations

The launcher stores its private database and secrets in an ignored owner-only `.cluster/` directory, binds PostgreSQL to loopback with SCRAM authentication, and never changes a system service. Compatible restarts resume the world. On an explicit manifest or storage architecture mismatch, it stops the gateway, atomically discards the saved data in its exclusively owned private database, and starts a fresh world for the current build. Other startup failures do not trigger a reset. This development policy is shared by the command-line and editor launchers; external dedicated deployments remain strict and are not automatically erased.

The editor's **Local Cluster → Remove Map…** explicitly deletes its stopped private
world after confirmation. Removal acquires the launcher's lock, refuses active
PostgreSQL and symlink/out-of-project targets, then detaches the database
directory before cleanup. Identities, certificates and logs survive. A new seed
can be selected for the next map. See [editor workflow](EDITOR_WORKFLOW.md).

For deployment configure a PostgreSQL service DSN with verified TLS (`sslmode=verify-full`, `sslrootcert`), backup/WAL retention and tested restores. The local launcher does not provide database high availability, external account recovery or public service deployment.

Schema creation is idempotent for this current build. `storage_version` rejects a different architecture before gameplay queries. Manifest compatibility is strict. There are no migrations/readers for old SQLite/JSON saves, mod state or old generation versions.

## Bounded reads and verification

Host command replies contain only a receipt and version/tick metadata. Chunk reads select edits through the chunk index. Admin snapshots page through at most 1,024 edits/eight entities and enforce a 512 KiB serialized-byte budget, including escaped inventory strings; cursors are exclusive. Status has independent host/domain/transfer cursors. Reading a page does not load an entire domain into an actor.

`tools/check_native.py` provisions a temporary PostgreSQL and tests 100,000 edits, 2,000 entities, constant-size command replies, lost-acknowledgement replay, injected transactional rollback, terminated sessions, repeated mailbox overload, cache-version reconciliation and shutdown draining. Address, undefined-behavior and thread sanitizers exercise the same workload. `tools/test_cluster.py` adds real TLS, multi-host failures, production-client reconnection and PostgreSQL crash/restart. During that outage hosts fail closed, prior commits survive, failed commands remain absent, and retry/replay after recovery increments the version exactly once. PostgreSQL shutdown and disconnected-session errors use retryable `unavailable` responses. These validate the exercised persistence guarantees; backup availability and production throughput require deployment-specific testing.


Map snapshots use the `edits_map` spatial index and bounded exclusive cursors.
Each page reads one repeatable-read transaction; the affected-domain revision
token must stay equal across the traversal before the client publishes it.
Ordinary map refreshes do not activate simulation domains or generate server
terrain. Client map snapshots survive detailed chunk eviction.

Domain metadata also persists the next logical `wake_tick`. Checkpoints compare
resident and stored versions before writing this scheduling state; external
changes trigger fresh activation. Content-driven activity counts reconstruct
from durable entities/edits. Storage architecture 4 and protocol 5 are required;
older stores and clients are rejected without migration or compatibility paths.

Host activity scans page through 128 owned domains using the placement index;
partial entity/content-capability indexes avoid full state activation for discovery.
Gateways similarly reassign active/due orphaned domains after their host lease
expires. `clock_at` stores database checkpoint time so an overdue scheduled wake
can resume promptly after restart. No player request is required for discovery.
