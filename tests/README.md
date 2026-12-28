# Test suites

`suites.json` is the authoritative registry shared by validation and CI. Every
executable test belongs to headless, visual or externally launched coverage.
Register helpers under `support/` and independent mathematical/visual oracles
under `reference/`; neither is an alternative production implementation.

```sh
python3 tools/check_repository.py
python3 tools/validate.py
python3 tools/validate.py --tests tree_asset_test overview_raster_test
python3 tools/validate.py --visual-only --visual-tests lightloom_game_test weather_render_test
```

The default suite includes generated-contract checks, native units, Godot import,
resource checks, registered headless tests and private PostgreSQL/TLS cluster
integration. `--skip-cluster` is available for targeted local iteration.
`--visual` adds native graphical checks. `--visual-only` requires a graphical
Forward+ session and skips unrelated server tests.

Logs, result records and captures belong in `builds/validation/`. Tests create
their own output directories and must not depend on previous experiment output.
Use fixed seeds/clocks/cameras for image comparisons. Headless checks verify
geometry and state; graphical checks establish actual rendered behavior.

Tests for the rejected animated adult trees, bare dead-tree card shadows and
old Pixelage shrub renderer were retired with their experiments. The active
static family and small understory remain covered by tree-asset, Lightloom,
woodland/island-detail, prop-batch and native visual regressions. Authored tile
fixtures exclude procedural habitat that their CPU reference does not model.


Run graphics tests locally with `python3 tools/validate.py --visual-smoke` for
the short selection in `suites.json` or `--visual-only` for the full suite.
Pushes and pull requests run repository and native checks. A manual run of
**Correctness** also runs the full headless Linux suite and uploads its
logs and JSON reports. Rendered captures stay on the local machine.

Baked meshes must match the source paint and topology exactly. Only vertex
positions allow a rounding difference of up to 1e-12 world units. Architecture
checks also cover typed presentation inputs, atomic map paging, stale replies,
rendered edits after terrain eviction, scheduled activity and live TLS map reads.

`overview_climate_test` compares overview habitat against the native world's
ground fields while changing latitude, climate seed and enablement without
changing chunk identities. `overview_surface_test` protects habitat receivers
and masonry masks. `regional_canopy_render_test` checks that regional ground
palette inputs change rendered pixels through the public presentation route
without rebuilding geography.
