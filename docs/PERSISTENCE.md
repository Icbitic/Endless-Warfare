# Authoritative persistence

PostgreSQL is the only authoritative store. Terrain baselines are deterministic and disposable. Actors persist construction, generic entities and ticks. Clients keep their private identity credential and do not save the world.

`native/src/schema.hpp` defines the current schema. Each I/O worker owns a libpq connection and uses parameterized SQL with statement, lock and idle-transaction timeouts. Acknowledged writes use `synchronous_commit=on`; development PostgreSQL enables fsync and full-page writes.

| State | Durable invariant |
|---|---|
| World | One pinned manifest per world ID. |
| Claims | One claim per player; no island assigned twice; home planning cursor survives gateway restarts. |
| Placement | One host boot identity and increasing epoch per domain. |
| Construction | Deduplication result, state/version and outbox commit together. |
| Entity | One global ownership row per entity ID. |
| Transfer | Freeze/preparation commit together; removal/activation/ownership/completion commit together. |
| Tick | Never decreases; checkpoints cannot overwrite terrain/entity changes. |

Reads and writes validate live host registration, lease, boot and epoch. Changes compare versions under a row lock; bounded retries reload state. Migration fences old workers even when their sockets remain open.

Prepared transfers survive either host's failure. Gateways make both domains available and retry completion. Opposing transfers lock domains in deterministic order. Reusing a transfer ID with different contents fails. Transfer history stays available for recovery and audit.

Outbox delivery can repeat. Presentation uses domain versions and chunk snapshots, so event transport is not described as exactly once. Version polling also covers missed notifications and multiple gateways. Gateways periodically prune delivered outbox rows; command deduplication and transfer history remain durable.

## Operations

The launcher stores its private database and secrets in an ignored owner-only `.cluster/` directory, binds PostgreSQL to loopback with SCRAM authentication, and never changes a system service. Compatible restarts resume the world. On an explicit world-manifest mismatch, it stops the gateway, atomically discards the saved data in its exclusively owned private database, and starts a fresh world for the current build. Other startup failures do not trigger a reset. This development policy is shared by the command-line and editor launchers; external dedicated deployments remain strict and are not automatically erased.

For deployment configure a PostgreSQL service DSN with verified TLS (`sslmode=verify-full`, `sslrootcert`), backup/WAL retention and tested restores. The local launcher does not provide database high availability, external account recovery or public service deployment.

Schema creation is idempotent for this current build. Manifest compatibility is strict. There are no migrations/readers for old SQLite/JSON saves, mod state or old generation versions.
