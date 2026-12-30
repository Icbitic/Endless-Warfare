# Godot editor workflow

Open `project.godot` in Godot 4.7.2. The **Local Cluster** editor plugin is enabled by default. An already-open editor may need **Project → Project Settings → Plugins → Local Cluster** enabled or a project reload after pulling the change.

## Play and iterate

1. Click **Local Play** in the top toolbar, or **Run Client** in the **Local Cluster** bottom panel.
2. The panel starts PostgreSQL, a gateway and the configured simulation hosts asynchronously. It reports each startup stage and waits until every host is ready.
3. Player 1 starts with Godot's normal debugger, breakpoints and Remote scene tree. Use the editor Stop button/F8 or close the client window to end that play session.
4. Servers remain alive. Click ordinary **Play Project / F5** to reconnect quickly while **Use local servers for Play** is enabled.
5. Click **Stop Servers** to stop the local debugger client, extra clients and backend. The database and island claims remain on disk.

**Start Servers** starts only the backend. **Project → Tools → Local Cluster** reveals the panel. To connect to a remote deployment, disable **Use local servers for Play** and use the normal client connection settings/arguments. Running unrelated scenes with F6 retains their arguments.

On a geographic island, **L** opens the local sky controls. Drag the marker
to a different hour, try a season or change the weather. **Play day** runs
through a full day in 72 seconds. **Back to live** restores the previous
settings. Other players keep their own views.

Select **Village** to open Mill Court in the same renderer. Drag the
clock from night to morning to compare the two rooms, or select another
place above the view to keep the same local time at a different latitude.
**My island** restores your camera and sky. The visit never requests
terrain from the session or accepts construction edits.

**M** opens the sound controls for music, ambience and effects. The settings
are local to this player. See [audio and recording credits](AUDIO.md).

## Multiple players

**Add Test Client** opens Players 2–8 in separate windows. These are standalone game processes; Player 1 is the editor-debugged client. **Stop Test Clients** closes just the extra windows. Profiles `editor-player-1` through `editor-player-8` have distinct, owner-only bearer credentials in `user://identities/`, so each player receives a separate permanent island and retains it across restarts. Normal launches without a profile retain the usual local player identity.

## Settings and files

- **Hosts**: 1–32 separate simulation processes. **Workers / host**: 1–64 simulation workers per process. The default is three hosts with two workers each; actors greatly outnumber workers.
- **Port**: the local gateway, default `24567`. All local services bind loopback. **TLS** is enabled by default with the launcher's private development certificate.
- **Python**: the Python 3 executable. The plugin detects Homebrew Python even when Finder/Steam gives Godot a minimal PATH. It also accepts `PYTHON_BIN`; build scripts retain `PG_CONFIG` discovery.
- Panel settings are editor project metadata under `.godot/`, rather than gameplay settings or committed machine-specific paths.
- The editor's persistent local world is under `.cluster/editor/`, separate from the command-line launcher's `.cluster/dev/`.
- The [upgrades from generators 56, 57 and 58](PERSISTENCE.md#expanding-an-existing-world) preserve existing claims and domains. Other incompatible worlds stay in place. Select another map to start fresh.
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

Stop servers and the debugger client, then click **Build Native**. The build prepares the Rust service, offline fixtures and C++ RenderKernel. Restart Godot after changing the extension. Ensure Cargo, CMake, Ninja, the C++ compiler and PostgreSQL tools are available on the launcher path.

## Lifecycle

The Python supervisor owns the private database, gateway, hosts and extra clients. The editor sends bounded JSON commands through a private pipe and polls an atomically replaced public status file. The pipe closes on editor shutdown/crash, causing cleanup; parent-process liveness provides a fallback. Startup can be cancelled, and an unexpected service exit is reported before the remaining services stop. A directory lock prevents a competing editor or CLI launcher from overwriting/stopping an active cluster.

The editor addon and its Python tools are excluded from game exports. Runtime mod loading remains absent.

Validation covers launch argument preservation, identity isolation/permissions, Godot-to-Python startup/stop, real TLS clients, distinct island claims, competing launchers, immediate restart, startup cancellation, EOF cleanup, occupied ports and unexpected host failure. Map checks cover confirmation, disabled controls during play/removal, seed retention, locked deletion, path/symlink containment and a fresh world with no previous claims or entities. Run `python3 tools/validate.py` or the focused `python3 tools/test_editor_cluster.py` and `python3 tools/test_local_map.py`.

## Standalone Mac app

The local-play export runs the real client, one simulation host, a gateway and
private PostgreSQL on loopback. It uses the same server and persistence code
as the editor. The app bundles its dependencies and needs no Godot editor,
Python installation or PostgreSQL service at play time. The editor and app both preserve existing databases.
An incompatible save produces a startup error.

To build on Apple Silicon, use a prepared native checkout with the pinned
Godot C++ bindings in `builds/native/deps/godot-cpp`, CMake, Ninja, Xcode
command line tools, Homebrew PostgreSQL 17 and rustup. The tested
export used Godot 4.8 with matching macOS templates and Python 3.14. Run from
the repository root.

```sh
python3 tools/build_standalone.py
python3 tools/test_standalone.py
```

The standard build checks that saved artwork has been exported. To play a new
code build while editing a sheet, append `--published-art` to the build command.
It lists the drafts left out and verifies the published PNGs, registry and Godot
resources. Neither build writes to Aseprite files.

The release builder runs `ew-server --prepare-chart` for the default seed.
The package includes 576 compressed survey pages, one depth field and
the directory of archipelago names.
No chart files are written into the source tree. The client checks the
manifest identity, coordinates, size and checksum before using each page.
The default survey also works for saves that preserve only generator 57
or 58 settlements. Saves with generator 56 geography and other seeds fetch
missing pages from the gateway and cache them for later launches.

The test starts and quits the packaged client twice with a disposable home
directory. It checks the bundle name, complete packaged chart, scene readiness
and shutdown of all local services. The second launch checks that the
island and identity persist.
The builder writes an ad hoc signed `builds/standalone-macos/Ebbwoven.app`.
Quit the installed game before replacing it with the new app. The builder
leaves Applications and the editor's native library untouched. The release
framework is compiled separately with the matching Godot API. Only the client uses Godot. The Rust local supervisor and services are bundled with PostgreSQL.
