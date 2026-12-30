# Authoritative persistence

[PostgreSQL schema](../crates/server/src/schema.sql) · [Rust storage code](../crates/server/src/db/mod.rs)

Terrain baselines and chart caches are disposable. PostgreSQL stores the manifest, player claims, placement epochs, activity, sparse tile edits, command receipts, inventory entities, transfers and outbox.

* **Startup** checks storage architecture and the complete world manifest. The gateway serializes schema initialization. An incompatible server rejects startup. The development supervisor leaves incompatible data in place. A bind failure is never a format change.
* **Claims** serialize allocation per world and recheck identity under lock. The player ID and island assignment are unique within the world.
* **Ownership** associates a domain with a host ID, a random process boot ID and an epoch. Migration advances the epoch. Writes lock the domain and check the lease against database time. A restarted process receives a new boot ID.
* **Commands** commit the receipt, state changes, domain version and outbox entry together. A replay returns the durable receipt. Clock checkpoints cannot overwrite newer construction.
* **Transfers** reserve destination capacity and freeze the entity in a prepared transaction. Completion locks the transfer and both domains in deterministic order. Ownership, activation and completion change atomically. Recovery retries prepared intents after a crash.
* **Replication** uses outbox events and periodic revision reconciliation. Gateways retain the most recent 1,024 delivered messages for cross-gateway catch-up. The client accepts only contiguous revisions within one ownership epoch. An older gap requires a snapshot. Summary reads use a repeatable snapshot and bounded pages. Discard a partial response if the version changes between pages.

## Expanding an existing world

Upgrade the gateway and hosts together. Stop the old simulation hosts and
allow their leases to expire before starting the new gateway. The control
gateway can upgrade generator 56 with protocol 8, generator 57 with
protocol 8 or 9, generator 58 with protocol 10, or generator 59 with
protocol 11. The seed, architecture,
content and profile must match.
It locks the host table and refuses the transition while an old host can
still commit.

One transaction pins existing claims and persisted island domains to their
original generator in `original_islands`, then sets the manifest to
generator 60 and protocol 11. An upgrade from 56 also reserves its older
ocean sectors and rewinds the search for free homes. A world upgraded
twice retains its earlier reservations. Later claims use the new baseline.
Restarting reads the same reservations. Unclaimed, unmodified areas can
change. Players keep their identities. Generations 58 and 59 keep their
original streets, doorways and farms on reserved islands. The second
street and smaller market gardens only appear on new terrain. Their new chart labels use
the surviving districts in the saved layout. The earlier wall and furnishing
cells in seven shared building plans are stored with their layouts. The
terrain tests replay all 252 original variants and compare their complete
tile data with the shipped baseline.

Every process reconstructs the same world from the seed and that snapshot.
The welcome message carries `survey_keys` for the 576 coast pages in row-major
order from (−24, −6) through (23, 5), then the basin and names directory.
Each coast key hashes the contributing elevation fields in sampling order.
Changing a reservation can affect several fields. Any page whose inputs
stay the same can be reused, including across the date line. The original
whole-world `geography` key still validates older archives when the entire
set of generation 56 reservations matches.
With the same seed and chart version, worlds preserving only generator
57, 58 or 59 settlements can reuse the default survey. Generation 60
keeps survey version 59, so saves with earlier coastlines can also reuse
their own matching chart files. Bump `ew_terrain::SURVEY_VERSION` and
`MapPages.SURVEY_VERSION` together when changing the archived basin,
region names or 256 m survey. The gateway still
serves settlement and local terrain data for the actual save. Old clients
must reconnect with the current protocol. If a different manifest fails
validation, keep the database intact for the matching build.

Database connections use a bounded pool with a dedicated heartbeat connection. Keep synchronous commits, fsync and full page writes enabled. Use a separate disposable database for integration tests. `python3 tools/check_native.py` creates one locally. `python3 tools/test_cluster.py --tls` exercises durable recovery with real processes.
