# Multiple physical servers

Build with Rust and Cargo on macOS or Linux. The server binary has no Godot runtime or rendering dependency. PostgreSQL must be reachable from each process. Start the gateway first, then hosts using the same world, secret, database and build. Give each host a unique ID and reachable advertised address.

```sh
cargo build --locked --release -j2 -p ew-server
builds/cargo/release/ew-server --server-config /private/gateway.json
# In another shell
builds/cargo/release/ew-server --server-config /private/host-a.json
```

## Gateway configuration

```json
{
  "role": "control", "world": "ocean", "seed": 12345,
  "port": 24567, "bind": "0.0.0.0",
  "dsn": "host=db.example dbname=ebbwoven user=ebbwoven password=...",
  "database_ca": "/private/db-ca.crt",
  "secret": "a shared random secret of at least 32 characters",
  "tls_certificate": "/private/gateway-chain.crt",
  "tls_key": "/private/gateway.key", "tls_ca": "/private/cluster-ca.crt"
}
```

## Host configuration

```json
{
  "role": "host", "id": "host-a", "world": "ocean",
  "port": 24568, "bind": "0.0.0.0", "advertise": "host-a.example", "tls_name": "host-a.example",
  "workers": 8, "database_workers": 2, "generation_workers": 2,
  "dsn": "host=db.example dbname=ebbwoven user=ebbwoven password=...",
  "database_ca": "/private/db-ca.crt",
  "secret": "the same cluster secret",
  "tls_certificate": "/private/host-a-chain.crt", "tls_key": "/private/host-a.key", "tls_ca": "/private/cluster-ca.crt"
}
```

Remote listeners need a certificate and private key. Gateways verify the host certificate using `tls_ca` and the advertised name or `tls_name`. For a remote PostgreSQL endpoint, supply `database_ca` separately from the DSN. Keep all secrets and key files outside the checkout. Local development can use loopback without TLS.

Each service has bounded Tokio execution (`workers`), database access (`database_workers`) and blocking generation (`generation_workers`). The defaults are 2, 2 and 1. Allow for one additional database lease connection. Chart work shares the generation budget. Two generation workers let one request split a large survey when there is spare capacity. Each process accepts up to 256 connections. A client has up to 192 chunk subscriptions and 24 pending requests. Frames use a four-byte big-endian length followed by UTF-8 JSON.

The optional `terrain_cache` setting selects a writable directory for immutable terrain. It defaults to `terrain-cache` beside the server configuration. Use local storage private to the service account. A gateway and host on the same machine can share that directory. The game continues with in-memory generation if storage is unavailable. The admin metrics include a cumulative `generation.disk_hits` count per process.

For a disposable local cluster, build the client and server with `python3 tools/build_native.py` and launch `python3 tools/cluster.py --hosts 3 --workers 2 --tls --client`. The editor and CLI supervisors manage local PostgreSQL. Dedicated deployments manage PostgreSQL independently. See [the TLS test](../tools/test_cluster.py) for administration, migration, reconnect and transfer recovery examples.
