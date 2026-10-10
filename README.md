# Endless Warfare

An online island simulation foundation in Godot 4.7.2 and C++17. A vast ocean contains distant archipelagos shaped by shared elevation: drowned highlands, volcanic arcs, skerry labyrinths and lagoon provinces, with inner seas, deep crossings and branching island groups. Beaches, pools, vegetation, farms and sparse ruins decorate their islands. Clients render a bounded working set with the existing pixel artwork, dynamic foliage and shadows.

Dedicated hosts own simulation. Multiple host processes are part of the normal runtime; each can own many fixed island and far-ocean actors. PostgreSQL owns claims, placement epochs, construction, entity ownership and transfer recovery. External mods, embedded SQLite saves, standalone co-op and compatibility layers have been removed.

## Run locally

In Godot, click **Local Play** in the top toolbar. The **Local Cluster** bottom panel starts a private PostgreSQL instance, gateway and simulation hosts, waits for readiness, then runs Player 1 through the editor debugger. Stop/restart the client normally while servers keep running. **Add Test Client** opens another player with its own persistent island. **Stop Servers** shuts down the owned processes and keeps the saved world.

The panel includes host/worker counts, TLS, service status, bounded logs and **Build Native**. Python/Homebrew are detected for Finder/Steam launches. It is enabled in the project and excluded from game exports. See [editor workflow](docs/EDITOR_WORKFLOW.md) for details.

Local upgrades automatically discard saves whose world manifest or storage architecture differs from the current build. Compatible restarts resume the saved world.

Install Godot 4.7.2, a C++17 compiler, CMake, Ninja, Python 3, PostgreSQL development tools and nlohmann-json. The scripts discover Homebrew PostgreSQL on macOS and bundle its client libraries into a relocatable native framework. Set `GODOT_BIN` and `PG_CONFIG` when needed.

```sh
python3 tools/build_native.py
python3 tools/cluster.py --hosts 3 --workers 2 --tls --client
```

This starts a private PostgreSQL instance, a gateway, three simulation hosts and the client. TLS uses a development certificate generated under `.cluster/dev`. Ctrl-C stops the processes; the database stays on disk for the next run. No system PostgreSQL service is changed. `.cluster/`, `bin/` and `builds/` are ignored.

Running the project by itself starts a client connecting to `127.0.0.1:24567`. For a TLS development cluster pass `-- --connect 127.0.0.1:24567 --tls-ca /absolute/path/to/.cluster/dev/server.crt`, or use the launcher. Remote connections use verified TLS.

## Controls

WASD/arrows move the camera. Drag directly to pan with inertia; scroll or pinch to zoom. Command-W / Command-Q close, Control-Command-F or F11 toggle fullscreen. Command-S explains that the server automatically saves accepted changes.

Control-backtick opens the console; `help` lists commands. Useful commands: `join ADDRESS PORT`, `home`, `islands`, `tpisland INDEX`, `depth X Y`, `worldstats`, `listmapping`, `pent ID`, `pend`, `penu`, and `setc X Y LAYER ID`. The host validates construction and restricts it to your claimed island domain. Coastline editing is disabled because geography defines ownership.

## Validation

```sh
python3 tools/validate.py
python3 tools/validate.py --visual
python3 tools/check_native.py --sanitizer thread
```

Tests cover native rules, concurrent actor scheduling, 100,000-edit incremental persistence, SQL rollback, terminated database sessions, repeated mailbox overload, late replies, sanitizer workloads, randomized geography, shared generation budgets, domain separation, controls and resources. Cluster tests use client sockets, three simulation processes and PostgreSQL to exercise claims, command deduplication, authorization, TLS, migration, stale-owner fencing, cross-host inventory transfers, prepared-transfer recovery, killed hosts, a restarted gateway and database crash/recovery through lease expiry. CI runs both the native sanitizer matrix and the full headless Godot validator. Visual checks require a graphical session.

Current gameplay is terrain viewing and authoritative construction. Generic entities with inventories exercise transfer infrastructure. Colonists, jobs, needs, production and ship gameplay remain to be built. These tests establish correctness for the exercised cases, not a production player-capacity claim.

See [architecture](docs/ARCHITECTURE.md), [servers](docs/SERVERS.md), [persistence](docs/PERSISTENCE.md), [terrain](docs/TERRAIN_GENERATION.md), and [water rendering](docs/WATER_RENDERING.md).
