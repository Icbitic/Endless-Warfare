# Development tools

The top-level Python entry points operate the project: native build/check,
local cluster/editor services, content/protocol compilation, validation and the
world preview. Run them from the repository root.

| Directory | Purpose |
| --- | --- |
| `export_art.py`, `art/` | [Aseprite export](../art/README.md), slice registry and Godot resources |
| [`art/pipelines/`](art/pipelines/README.md) | Drawing recipes and the [shared sprite snapper](art/snapper/README.md) |
| `assets/` | Branding and optional source measurements |
| `preview/` | Production-renderer inspection scripts and maintained browser UI |
| `benchmarks/` | Repeatable generation, streaming and native weather-render measurements |
| `fixtures/` | Shared deterministic island/region inputs for tools and tests |

When you run `python3 tools/validate.py --visual-only` with Godot.app on
macOS, each GPU check runs offscreen in a temporary copy of the project
settings. It uses two worker threads and silent audio. The runner builds
a test-only AppKit extension using the local native build headers. A check
fails if its window takes focus or appears onscreen. The editor and player
use their regular settings.

`python3 tools/preview.py` owns a loopback HTTP server and a native Godot process.
It serves only the preview directory and writes diagnostics under `builds/preview/`.
Ctrl-C stops both. Use `--http-port` and `--ws-port` for another isolated instance.
`node --test tools/test_preview.mjs` (Node 18+) checks continuous camera input,
intermediate frame delivery and stale-scene rejection without a browser or server.
It also covers weather-only requests and the 10 Hz animation scheduler. With
Node 22+, `WORLD_PREVIEW_WS=ws://127.0.0.1:18781 node --test tools/test_preview.mjs`
adds real Forward+ checks for stationary weather updates, frozen/advancing
clocks, dynamic sun direction and exact clear-weather restoration. Run against
an idle preview so interactive requests cannot replace the test captures.

`python3 tools/validate.py --list` shows all registered tests. The validator writes
logs and a JSON result record under `builds/validation/`. Repository checks use
only the Python standard library and also run in CI.

`tools/preview/capture_region_style.gd` captures fixed native renderer views for
regional art review. `--native`, `--natural`, `--winter`, `--hour=`, `--regions=`
and `--place=name,latitude,longitude,seed` select the scene. `--widths=340,500,900`
captures requested logical view widths; `--latitude-crossing` centers a band
boundary. Output metadata records the actual geographic focus, clock, weather,
native scale and bounded overview residency. Generated studies belong in
`builds/` and are never production terrain inputs.
`--tree-species=acacia` (or another existing species) selects an actual seeded
tree near the land centre for close art review and records the requested
species in capture metadata. An absent species is an explicit capture error.

Retired art experiments and adaptive tree generators have no compatibility
wrappers. Keep new temporary studies outside production source and promote a
selected implementation with its callers, manual and regression checks together.

For an optional projection estimate, run `python3 tools/assets/physical_asset_scale.py
--height 20 --spread 12 --depth 10 --crown-base 10`. Heights and crown dimensions
are metres. The tool reads the world's metre/pixel calibration and actual
authoring camera elevation, and prints a projected native-grid target. Review the size
alongside the existing silhouettes at native resolution. Rectangular canvases and even-width
transparent padding remain supported. Run `python3 -m unittest
tools/test_physical_asset_scale.py` for the projection checks.
