# Godot editor workflow

Open `project.godot` in Godot 4.7.2. The **Local Cluster** editor plugin is enabled by default. An already-open editor may need **Project → Project Settings → Plugins → Local Cluster** enabled or a project reload after pulling the change.

## Play and iterate

1. Click **Local Play** in the top toolbar, or **Run Client** in the **Local Cluster** bottom panel.
2. The panel starts PostgreSQL, a gateway and the configured simulation hosts asynchronously. It reports each startup stage and waits until every host is ready.
3. Player 1 starts with Godot's normal debugger, breakpoints and Remote scene tree. Use the editor Stop button/F8 or close the client window to end that play session.
4. Servers remain alive. Click ordinary **Play Project / F5** to reconnect quickly while **Use local servers for Play** is enabled.
5. Click **Stop Servers** to stop the local debugger client, extra clients and backend. The database and island claims remain on disk.

**Start Servers** starts only the backend. **Project → Tools → Local Cluster** reveals the panel. To connect to a remote deployment, disable **Use local servers for Play** and use the normal client connection settings/arguments. Running unrelated scenes with F6 retains their arguments.

## Multiple players

**Add Test Client** opens Players 2–8 in separate windows. These are standalone game processes; Player 1 is the editor-debugged client. **Stop Test Clients** closes just the extra windows. Profiles `editor-player-1` through `editor-player-8` have distinct, owner-only bearer credentials in `user://identities/`, so each player receives a separate permanent island and retains it across restarts. Normal launches without a profile retain the usual local player identity.

## Settings and files

- **Hosts**: 1–32 separate simulation processes. **Workers / host**: 1–64 simulation workers per process. The default is three hosts with two workers each; actors greatly outnumber workers.
- **Port**: the local gateway, default `24567`. All local services bind loopback. **TLS** is enabled by default with the launcher's private development certificate.
- **Python**: the Python 3 executable. The plugin detects Homebrew Python even when Finder/Steam gives Godot a minimal PATH. It also accepts `PYTHON_BIN`; build scripts retain `PG_CONFIG` discovery.
- Panel settings are editor project metadata under `.godot/`, rather than gameplay settings or committed machine-specific paths.
- The editor's persistent local world is under `.cluster/editor/`, separate from the command-line launcher's `.cluster/dev/`.
- Upgrades that change the world manifest automatically discard the incompatible local save and start fresh. Compatible restarts keep their existing world.
- The service table reports process status/PIDs. Select a log source to view its last 64 KiB. **Open Logs** opens the current session folder; PostgreSQL/gateway/host logs live in the parent world directory. Engine logs have separate paths per process.

Host/worker/port/TLS changes take effect at the next start and are locked while running. Restarting immediately may briefly wait for previous host leases to expire; the launcher preserves the normal fencing rules.

## Manage the local map

The map row shows whether this editor has a saved ocean and displays its seed.
For a new map, enter a **Seed** or click **Random Seed**, then **Run Client** or
**Start Servers**. A saved map retains its seed across restarts; remove it to
choose another. **Open Map Folder** opens `.cluster/editor/`.

To start over, stop the servers and debugger client, click **Remove Map…** and
confirm. This permanently removes the editor's complete local world, including
island claims, entities and terrain changes. The next run creates a fresh map.
Player identities, development certificates and logs are retained. The CLI
world in `.cluster/dev/` and external databases are unaffected.

Removal runs in the background and holds the launcher's directory lock. A
running cluster, an unmanaged PostgreSQL instance or a path outside this
project's private `.cluster/` saves blocks deletion. Symlinked world/database
directories are rejected. The database directory is detached atomically before
cleanup, so interrupted deletion cannot leave a partially readable save. The
public `map.json` caches the launch/display seed. It is read under that same lock;
PostgreSQL still validates the full world manifest and owns all saved game state.

## Native builds

Stop servers and the debugger client, then click **Build Native**. It runs the existing pinned C++ build and native tests in a background process, with output in the Launcher log. It skips opening a second editor to import resources. New game/server processes use the new library; restart Godot to load native changes inside the editor because this extension is not reloadable.

The usual CMake/Ninja/C++/PostgreSQL development dependencies are still required. Missing executables or a failed build appear in the panel. No native rebuild runs during ordinary Play.

## Lifecycle

The Python supervisor owns the private database, gateway, hosts and extra clients. The editor sends bounded JSON commands through a private pipe and polls an atomically replaced public status file. The pipe closes on editor shutdown/crash, causing cleanup; parent-process liveness provides a fallback. Startup can be cancelled, and an unexpected service exit is reported before the remaining services stop. A directory lock prevents a competing editor or CLI launcher from overwriting/stopping an active cluster.

The editor addon and its Python tools are excluded from game exports. Runtime mod loading remains absent.

Validation covers launch argument preservation, identity isolation/permissions, Godot-to-Python startup/stop, real TLS clients, distinct island claims, competing launchers, immediate restart, startup cancellation, EOF cleanup, occupied ports and unexpected host failure. Map checks cover confirmation, disabled controls during play/removal, seed retention, locked deletion, path/symlink containment and a fresh world with no previous claims or entities. Run `python3 tools/validate.py` or the focused `python3 tools/test_editor_cluster.py` and `python3 tools/test_local_map.py`.
