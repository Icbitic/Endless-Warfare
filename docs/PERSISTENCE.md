# Authoritative persistence

[PostgreSQL schema](../crates/server/src/schema.sql) · [Rust storage code](../crates/server/src/db/mod.rs)

Terrain baselines and chart caches are disposable. PostgreSQL stores the manifest, player claims, placement epochs, activity, sparse tile edits, command receipts, inventory entities, transfers and outbox.

* **Startup** checks storage architecture and the complete world manifest. The gateway serializes schema initialization. An incompatible server rejects startup. The development supervisor may reset its own incompatible private database. A bind failure is never a format change.
* **Claims** serialize allocation per world and recheck identity under lock. The player ID and island assignment are unique within the world.
* **Ownership** associates a domain with a host ID, a random process boot ID and an epoch. Migration advances the epoch. Writes lock the domain and check the lease against database time. A restarted process receives a new boot ID.
* **Commands** commit the receipt, state changes, domain version and outbox entry together. A replay returns the durable receipt. Clock checkpoints cannot overwrite newer construction.
* **Transfers** reserve destination capacity and freeze the entity in a prepared transaction. Completion locks the transfer and both domains in deterministic order. Ownership, activation and completion change atomically. Recovery retries prepared intents after a crash.
* **Replication** uses outbox events and periodic revision reconciliation. Gateways retain the most recent 1,024 delivered messages for cross-gateway catch-up. The client accepts only contiguous revisions within one ownership epoch. An older gap requires a snapshot. Summary reads use a repeatable snapshot and bounded pages. Discard a partial response if the version changes between pages.

Database connections use a bounded pool with a dedicated heartbeat connection. Keep synchronous commits, fsync and full page writes enabled. Use a separate disposable database for integration tests. `python3 tools/check_native.py` creates one locally. `python3 tools/test_cluster.py --tls` exercises durable recovery with real processes.
