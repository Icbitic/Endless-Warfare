# Development contract

The supported game uses Godot 4.7.2, Forward+ and the required native extension.
Build with `python3 tools/build_native.py`; use the local cluster for gameplay.
Do not add compatibility aliases, old-save readers, alternate renderers or silent
fallback implementations. Missing required native functionality is a setup error.

## Ownership

- Keep authoritative rules in `crates/server/` and `crates/terrain/`. The client owns caching and rendering in `core/` and `native/`.
- Keep GPU resource creation and scene mutation on the presentation main thread.
  Worker jobs consume immutable snapshots and publish data through their owner.
- Preserve deterministic seeds, signed coordinates, cancellation/publication
  ownership, bounded residency and shutdown lifetimes.
- Production may depend on authored resources, never development scripts,
  tests, art studies or generated build output.
- Author temperate art at 16×16 pixels per one-metre cell. Keep sprite roots
  registered in world space. Each tree has one painted image. Sun direction
  moves the cast shadow. Weather affects the exposed surfaces.

## Source and output

Keep editable pixel art in [art/](art/README.md), previews in `tools/preview/`
and profiling in `tools/benchmarks/`.
Generated output belongs in ignored `builds/`; private server data belongs in
`.cluster/`. Never place one-off scripts or dated variants in production folders.
Preserve source art, licensing and generation provenance.

When replacing an implementation, update all callers and remove the old API in
the same change. Keep a small independent test reference when it proves visual
or numerical parity; production must not import that reference.

## Validation

Run `python3 tools/check_repository.py` before the engine. Register executable
tests in `tests/suites.json`; graphical checks must use the visual suite.
`python3 tools/validate.py` runs contracts, native units, imports, headless tests
and isolated cluster integration. `--visual` adds the visual suite;
`--visual-only --visual-tests NAME` runs targeted native captures.

For renderer changes, capture the same seed, clock, camera, weather and sun before
and after. Compare native pixels and exercise direction, tint, energy, shadows,
water and zoom transitions. Describe measured differences and limits explicitly.
Do not claim fidelity from asset hashes alone or performance from a static frame.

Update the current manual alongside behavior changes. Keep historical evidence
separate from operating instructions. Follow `.editorconfig`; avoid unrelated
formatting churn in large files.


Run `python3 tools/export_art.py` after saving a family. Include its changed
exports and receipt. `python3 tools/export_art.py --check` is the build gate.
Rendering loads prepared geometry and applies live lighting and weather from
`WorldPresentationState`; use public view/readiness APIs across render owners.
