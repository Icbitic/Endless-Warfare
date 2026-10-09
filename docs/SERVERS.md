# Multiple physical servers

Build the native extension against installed Godot 4.7.2 on each target platform with `tools/build_native.py`. The macOS ARM64 build packages and signs a native framework with libpq dependencies and their license notices; exported apps do not require Homebrew. Linux builds require their platform libpq runtime. A macOS ARM64 build is not a Linux executable. Local processes simulate machines using actual TCP/TLS connections and serialization.

Run gateways and simulation hosts sharing a world ID, PostgreSQL service, cluster secret and trusted TLS identities. Hosts need unique IDs and reachable advertised endpoints. Several gateways can share the world; domain-version polling resynchronizes their subscribers. A public load balancer/account service is outside the repository.

```sh
godot --headless --path /path/to/project -- --server-config /private/gateway.json
godot --headless --path /path/to/project -- --server-config /private/host-a.json
```

Example gateway configuration:

```json
{
  "role": "control", "world": "ocean", "seed": 12345,
  "port": 24567, "bind": "0.0.0.0",
  "dsn": "host=db.example dbname=endless user=endless password=... sslmode=verify-full sslrootcert=/private/db-ca.crt",
  "secret": "a shared random secret of at least 32 characters",
  "tls_certificate": "/private/gateway-chain.crt",
  "tls_key": "/private/gateway.key", "tls_ca": "/private/cluster-ca.crt"
}
```

Example host configuration:

```json
{
  "role": "host", "id": "host-a", "world": "ocean",
  "port": 24568, "bind": "0.0.0.0", "advertise": "host-a.example", "tls_name": "host-a.example",
  "workers": 8, "database_workers": 2, "generation_workers": 2,
  "dsn": "the same verified PostgreSQL service DSN",
  "secret": "the same cluster secret",
  "tls_certificate": "/private/host-a-chain.crt", "tls_key": "/private/host-a.key", "tls_ca": "/private/cluster-ca.crt",
  "control": {"address": "gateway.example", "port": 24567, "tls": true, "tls_name": "gateway.example"}
}
```

Remote listeners/host links require TLS and verify hostnames. Cleartext is only allowed on loopback. Keep configs/keys owner-only. Clients never receive database/admin secrets.

`workers` is simulation concurrency, not island count. Every island runs serially. Budget simulation, generation, I/O and PostgreSQL together. All terrain/domain/home jobs share one generation cap, reduced to available CPU cores after simulation concurrency with a minimum of one for progress; services do not each allocate that many concurrent tasks. Initial placement chooses the live host with the fewest domains. Administrators can migrate whole domains; automatic load estimation/rebalancing is not implemented.

Admin framing is the same JSON/TLS protocol, authenticated with the cluster secret. `tools/test_cluster.py` contains a Python `Peer` client. Operations: `status`, `metrics`, `ensure`, `snapshot`, `migrate`, `spawn_entity`, `transfer_entity`. Entities currently exercise infrastructure, not player ships/colonists.

`status` reports cursor pages of live hosts, placements, epochs and transfers. `snapshot` returns bounded edit/entity pages; see [persistence](PERSISTENCE.md) for the read guarantees. `metrics` reports per-host worker counts, resident actors/records, storage/actor queue age and latency histograms, generation admission/wait time and cache packed-buffer bytes. Metrics are bounded to a host page too: pass `host_cursor`; the result envelope’s `next_host_cursor` selects the next page (empty means exhausted). Readiness logs use `CLUSTER_READY`. Duplicate live host IDs are rejected; restarting an expired host gets a fresh boot identity.

Initial bounds: 256 connections/process, 192 subscriptions/client, 1 MiB/frame, 8 MiB queued output/connection, 256 mailbox entries/actor 4,096 resident actors/host and 4,096 admitted native requests (with reserved heartbeat capacity). These bound work/memory. Player capacity still needs profiling with actual gameplay and network conditions.
