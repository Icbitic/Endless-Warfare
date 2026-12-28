# Endless Warfare

An online island simulation foundation in Godot 4.7.2 and C++17. A vast ocean contains distant archipelagos shaped by shared elevation: drowned highlands, volcanic arcs, skerry labyrinths and lagoon provinces, with inner seas, deep crossings and branching island groups. Beaches, pools, woodland, meadow habitats and sparse ruins decorate their islands. Clients render a bounded working set with the existing pixel artwork, dynamic foliage and shadows.

Dedicated hosts own simulation. Multiple host processes are part of the normal runtime; each can own many fixed island and far-ocean actors. PostgreSQL owns claims, placement epochs, construction, entity ownership and transfer recovery. External mods, embedded SQLite saves, standalone co-op and compatibility layers have been removed.

## Play from Finder on an Apple Silicon Mac

Open **Endless Warfare.app** in Applications. The app starts a private world
and takes you directly to your island. Drag or use WASD to move, scroll to
zoom and press Home to return. Quit with Command-Q. The game saves accepted
changes automatically and stops its local services when you quit.

The app keeps its own world and player identity in
`~/Library/Application Support/Endless Warfare/`. To back up a world, quit
the app and copy that entire folder. The editor's local world is separate.
See [building the standalone app](docs/EDITOR_WORKFLOW.md#standalone-mac-app)
to refresh the installed game after changing the project.

## Run locally in the editor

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

Use WASD or the arrow keys to pan. Tap for a small adjustment or hold Shift for faster travel. Drag with the left or middle mouse button and release slowly to stop, or flick to glide. The wheel zooms toward the pointer. Trackpad scrolling and pinching follow your fingers directly. Use +/- to zoom around the center of the view and Home to return to your island or the map center.

Five full wheel steps in one direction double or halve the size of the
artwork until you reach a zoom limit. Each cell has 16×16 painted pixels.
At the default 1280×800 window size, the starting view shows 80 cells
across. Moving five steps closer shows 40 cells across, with each painted pixel
covering a 2×2 square on screen.

After a pinch or window resize, press **P** to bring the centre of the
view to the nearest whole-pixel scale that shows the full artwork detail.
At 1280×800 you can reach 3× (48 pixels per cell). In a 1920×1080
window, zoom all the way in and press **P** for 4× (64 pixels per cell).
The next scroll or pinch zooms freely again.

Press **L** on a geographic island to preview local daylight, seasons and
weather. Drag the time marker, or select **Play day** to see a day in 72
seconds. The coloured strip follows the sun at your latitude. **L**, **Esc**
or **Back to live** restores the previous clock and weather. This changes
only your view.

Choose **Village** to visit Mill Court at 10 p.m. The top row compares
the same hour and weather across five regions. The second row includes
**Chart Camp** and four market towns. Try **Potters Gate** by day or
**Bread Market** after sunset. Pan or zoom to explore. **Home** returns
to the selected place. **My island** restores your camera and sky.
These visits are read-only and work on older saves.

In a new world most habitable islands have one camp. There are also wild
islands, abandoned buildings, small workshops and a few busy trading
centres. See [regional settlements](docs/TERRAIN_GENERATION.md#regional-settlements)
for the placement rules and how existing worlds keep their layout.

Press **M** to open the sound controls. Adjust Music, Ambience and Effects
independently, or choose **Mute all**. Press **Esc** to close the panel.
The mix fades when you switch away from the game. Audio preferences live
in `sound.cfg` beside the game’s local data and stay separate from the world.
See [Audio](docs/AUDIO.md) for the instrumental score and recording credits.

Command-W / Command-Q close, Control-Command-F or F11 toggle fullscreen. Command-S explains that the server automatically saves accepted changes.

Control-backtick opens the console; `help` lists commands. Useful commands: `join ADDRESS PORT`, `home`, `islands`, `tpisland INDEX`, `depth X Y`, `worldstats`, `listmapping`, `pent ID`, `pend`, `penu`, and `setc X Y LAYER ID`. The host validates construction and restricts it to your claimed island domain. Coastline editing is disabled because geography defines ownership.

## Validation

```sh
python3 tools/validate.py
python3 tools/check_native.py --sanitizer thread
```

Tests cover native rules, concurrent actor scheduling, 100,000-edit incremental persistence, SQL rollback, terminated database sessions, repeated mailbox overload, late replies, sanitizer workloads, randomized geography, shared generation budgets, domain separation, controls and resources. Cluster tests use client sockets, three simulation processes and PostgreSQL to exercise claims, command deduplication, authorization, TLS, migration, stale-owner fencing, cross-host inventory transfers, prepared-transfer recovery, killed hosts, a restarted gateway and database crash/recovery through lease expiry.

Pushes and pull requests run repository checks and the native sanitizer matrix. For the full headless Linux game and multiplayer tests, choose **Actions → Correctness → Run workflow** on GitHub.

Run graphics tests locally in a graphical session. Use `python3 tools/validate.py --visual-smoke` for a quick check or `python3 tools/validate.py --visual-only` for the full rendering suite.

Current gameplay is terrain viewing and authoritative construction. Generic entities with inventories exercise transfer infrastructure. Colonists, jobs, needs, production and ship gameplay remain to be built. These tests establish correctness for the exercised cases, not a production player-capacity claim.

See [architecture](docs/ARCHITECTURE.md), [servers](docs/SERVERS.md), [persistence](docs/PERSISTENCE.md), [terrain](docs/TERRAIN_GENERATION.md), and [water rendering](docs/WATER_RENDERING.md).

## Repository layout

| Directory | Responsibility |
| --- | --- |
| `core/` | Shared world, generation, protocol and rendering data/jobs |
| `game_world/`, `ui/` | Client scene, input and presentation ownership |
| `server/`, `native/` | Authoritative services and required C++ kernels |
| `content/`, `protocol/`, `asset/` | Authored definitions, wire contracts and runtime artwork |
| `tests/` | Registered headless/visual tests, fixtures and independent references |
| [art/](art/README.md), `tools/export_art.py` | Editable Aseprite families, local catalogue and native export |
| `tools/preview/`, `tools/benchmarks/` | Visual inspection and profiling |
| `docs/` | Current architecture, operating instructions and rendering contracts |
| `builds/`, `bin/`, `.godot/`, `.cluster/` | Ignored generated output, binaries, cache and private local state |

The game uses Forward+. Open [the art catalogue](art/catalogue.html) locally to browse sprites by family and stable ID.

For the maintained native world preview, run `python3 tools/preview.py` and open
the printed loopback URL. It exposes camera, zoom, lighting and weather controls
through the actual production renderer. Ctrl-C stops its owned server and engine.
On the world map, drag to pan and scroll or pinch to zoom around the pointer
or gesture center. Double-click to zoom in and Shift-double-click to zoom out.
With the map focused, use the arrow keys to pan, + and − to zoom, and Home
to return to the entire world band.

See [contributing](CONTRIBUTING.md), [documentation index](docs/README.md),
[tooling](tools/README.md) and [test suites](tests/README.md).


Save artwork in its [Aseprite family](art/README.md) and run `python3 tools/export_art.py`.
The exporter keeps native pixels, updates dependent resources and records the
files validation checks. Runtime lighting remains dynamic. Strategic maps receive
server edits independently of detailed chunk residency. Current protocol/storage
versions reject older clients and stores without compatibility layers.
