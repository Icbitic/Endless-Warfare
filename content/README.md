# Built-in content

Edit `builtin.json`, then run:

```sh
python3 tools/generate_content.py
python3 tools/build_native.py --skip-import
cargo test --locked -p ew-terrain
python3 tools/validate.py --skip-cluster --tests content_test core_test renderer_test water_test
```

The generator writes `core/world/builtin_content.gd`, `native/src/content_rules.hpp`
and `crates/terrain/src/content.rs`. Do not edit these generated files. CI and native
builds check that both match the source. Restart an open editor after rebuilding
the native extension.

Each record declares an explicit contiguous numeric handle, a namespaced ID,
a code key, a storage layer, gameplay flags and a visual profile. Existing
handles are independent of atlas source numbers. Append a record to add a
content type; reordering records does not change the compiled result.

Flags describe behavior, rather than inferring behavior from names. Presentation
profiles select an existing rendering technique and authored atlas source or
sprite rectangle, a named shadow profile, meadow density and optional connections.
`connection_group` identifies a tile's group; `connects_to` declares the groups
it joins. This supports different road types and directed bridge connections
without checks against specific content IDs in the mesh builder.

`shadow_profiles` defines reusable asset-local shadow parts and ground anchors.
Each above-ground asset must select a profile with `visual.shadow`, or explicitly
choose `none`. Solid parts, connected arms and animated silhouettes can share
one profile; the same preset can be used by several assets. Geometry compiles
once and instances join the existing chunk batches. See
[object shadow assets](../docs/OBJECT_SHADOWS.md) for dimensions and examples.

Supported rendering kinds are `atlas`, `terrain`, `sprite`, `bridge` and
`farm_row`. The current terrain palette is water, grass, mud and sand; farm rows
have three authored stages. A new visual technique or palette needs renderer
support and artwork. The compiler rejects unsupported values. Storage layers
are a separate engine contract and cannot be added by a content record alone.

## Generated settlements

The server builds terrain and selects the finish and fixture of each
settlement cell in [ew-terrain](../crates/terrain/src/decoration.rs).
For new placements, change the [site data](../crates/terrain/data)
and the Rust placement rules. Keep independent seeded random streams for
each stage. Check the playable cells and the spatial survey together.
The client renders the resulting fixtures and their light geometry.

A finish selects one of the six common materials or one of 128 regional
rows. The fixture byte can describe a furnished room, a window in an
existing wall (207), a landmark or a crop. Rice and barley use 253 and 254.
Keep these in sync with [SettlementArt](../core/world/settlement_art.gd).
A window leaves the wall's collision layer intact. Its geometry creates
the [two light openings](../docs/OBJECT_LIGHTING.md#windows-and-interior-daylight).

An incompatible content fingerprint fails the manifest check. Changes
to seeded placement also require a generator version and a decision about
[existing worlds](../docs/PERSISTENCE.md#expanding-an-existing-world).
