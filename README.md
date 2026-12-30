# Ebbwoven

Ebbwoven is a distributed island simulation. The [nautical chart](docs/TERRAIN_GENERATION.md#reading-the-chart)
spans 1,572,864 × 393,216 one-metre cells. Follow a chain of islands from
the chart down to a sheltered landing, an orchard or a ruined workshop.
[128 local building traditions](docs/TERRAIN_GENERATION.md#regional-settlements)
shape the settlements. As the sun moves, [shadows](docs/OBJECT_LIGHTING.md#windows-and-interior-daylight)
follow the outlines of the trees and the openings in each wall.

The Rust backend generates the world and runs the simulation. Each host
can manage many island and open-ocean actors. PostgreSQL stores claims,
placement epochs, construction, entity ownership and transfer recovery
state. The Godot client streams world data and uses C++17 for rendering.
See the [architecture](docs/ARCHITECTURE.md) for process boundaries.

The standalone app runs a private world for one player. Multiplayer
uses a dedicated server. The game no longer loads external mods or
embedded SQLite saves.

## Play from Finder on an Apple Silicon Mac

Open **Ebbwoven.app** from the standalone build or your Applications folder. The app starts a private world
and takes you directly to your island. Drag or use WASD to move, scroll to
zoom and press Home to return. Quit with Command-Q. The game saves accepted
changes automatically and stops its local services when you quit.

The world and player identity live in `~/Library/Application Support/Ebbwoven/`.
To back up or transfer a world, quit the app and copy the entire folder.
The editor's local world is separate.
See [building the standalone app](docs/EDITOR_WORKFLOW.md#standalone-mac-app)
to refresh the installed game after changing the project.

## Run locally in the editor

In Godot, click **Local Play** in the top toolbar. The **Local Cluster** bottom panel starts a private PostgreSQL instance, gateway and simulation hosts, waits for readiness, then runs Player 1 through the editor debugger. Stop/restart the client normally while servers keep running. **Add Test Client** opens another player with its own persistent island. **Stop Servers** shuts down the owned processes and keeps the saved world.

The panel includes host/worker counts, TLS, service status, bounded logs and **Build Native**. Python/Homebrew are detected for Finder/Steam launches. It is enabled in the project and excluded from game exports. See [editor workflow](docs/EDITOR_WORKFLOW.md) for details.

Compatible restarts resume the saved world. Before upgrading from generator 56, 57 or 58, stop the old hosts and let their leases expire. The gateway preserves claimed islands and existing domains. New settlements can appear on unclaimed, unmodified islands. See [save upgrades](docs/PERSISTENCE.md#expanding-an-existing-world) for the supported protocol versions and [walking routes](docs/TERRAIN_GENERATION.md#visiting-the-settlements) for places to explore.

Install Godot 4.7.2 or a matching newer development build, rustup, a C++17 compiler, CMake, Ninja, Python 3 and PostgreSQL tools. Set `GODOT_BIN` and `PG_CONFIG` when needed. Cargo uses the pinned Rust toolchain. Dedicated [servers](docs/SERVERS.md) build independently of Godot.

```sh
python3 tools/build_native.py
python3 tools/cluster.py --hosts 3 --workers 2 --tls --client
```

This starts a private PostgreSQL instance, a gateway, three simulation hosts and the client. TLS uses a development certificate generated under `.cluster/dev`. Ctrl-C stops the processes; the database stays on disk for the next run. No system PostgreSQL service is changed. `.cluster/`, `bin/` and `builds/` are ignored.

Running the project by itself starts a client connecting to `127.0.0.1:24567`. For a TLS development cluster pass `-- --connect 127.0.0.1:24567 --tls-ca /absolute/path/to/.cluster/dev/server.crt`, or use the launcher. Remote connections use verified TLS.

## Controls

Use WASD or the arrow keys to pan. Tap for a small adjustment or hold Shift for faster travel. Drag with the left or middle mouse button and release slowly to stop, or flick to glide. The wheel zooms toward the pointer. Trackpad scrolling and pinching follow your fingers directly. Use +/- to zoom around the center of the view and Home to return to your island or the map center.

To visit a specific place, press **Control + backtick**, enter `tp X Y`,
press **Enter**, then close the console. This moves only the camera. In a
fresh standalone world (seed 12345), try `tp 2114 821` for a spring in
the forest or `tp -576070 -36378` for the old mine. The same coordinates can
look different on other seeds and in previously occupied regions.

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

To see how the windows work, try `tp -496770 94467` in a fresh seed
12345 world. Zoom in on High Meadow Porch in Chestnut Green. Set the
local time to 07:30 and press **Play day**. Watch the two bands of
morning light on the floor by the eastern window.
At `tp -150268 -5061` in Tapa Close, compare the shaded interior of
the Open Meeting House with its outdoor gathering space.

Choose **Village** to visit Mill Court at 10 p.m. The top row compares
the same hour and weather across five regions. The second row includes
**Chart Camp** and four market towns. Try **Potters Gate** by day or
**Bread Market** after sunset. Pan or zoom to explore. **Home** returns
to the selected place. **My island** restores your camera and sky.
These read-only visits use separate server snapshots.

In a new world most habitable islands have one camp. There are also wild
islands, abandoned buildings, small workshops and a few busy trading
centres. See [regional settlements](docs/TERRAIN_GENERATION.md#regional-settlements)
for the placement rules. When you resume an upgraded world, look for
new layouts on islands outside the preserved areas.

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
python3 tools/check_native.py
```

Pushes and pull requests run repository checks and the Rust workspace tests with PostgreSQL. For the full headless Linux game and multiplayer tests choose **Actions → Correctness → Run workflow**. Run `python3 tools/test_cluster.py --tls` for claims, construction, replication, ownership migration, server and database recovery and a connected client. Add `--visual` locally for camera timings and chart captures.

Run graphics tests locally in a graphical session. Use `python3 tools/validate.py --visual-smoke` for a quick check or `python3 tools/validate.py --visual-only` for the full rendering suite.

Current gameplay is terrain viewing and authoritative construction. Generic entities with inventories exercise transfer infrastructure. Colonists, jobs, needs, production and ship gameplay remain to be built. These tests establish correctness for the exercised cases, not a production player-capacity claim.

See [architecture](docs/ARCHITECTURE.md), [servers](docs/SERVERS.md), [persistence](docs/PERSISTENCE.md), [terrain](docs/TERRAIN_GENERATION.md), and [water rendering](docs/WATER_RENDERING.md).

## Repository layout

| Directory | Responsibility |
| --- | --- |
| `core/` | Client world cache, protocol, rendering data and jobs |
| `game_world/`, `ui/` | Client scene, input and presentation ownership |
| `crates/server/`, `crates/terrain/` | Rust gateway, simulation hosts, PostgreSQL and geography |
| `native/` | C++ RenderKernel client extension |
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
