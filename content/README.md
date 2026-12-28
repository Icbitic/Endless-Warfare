# Built-in content

Edit `builtin.json`, then run:

```sh
python3 tools/generate_content.py
python3 tools/build_native.py --skip-import
python3 tools/validate.py --skip-cluster --tests content_test generation_plan_test core_test renderer_test water_test
```

The compiler writes `core/world/builtin_content.gd` and
`native/src/content_rules.hpp`. Do not edit these generated files. CI and native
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

For a new generation system, extend `GenerationStage`, set its unique ID and
predecessor IDs in its constructor, implement `generate(run)`, and register the
stage in `TerrainDecorationPipeline`. Results and timing require no coordinator
edits. The run owns the complete island's world, depth field, scratch context and
completed reports. Keep stage seeds independent through `context.stage_seed`.
Stages run on workers and must not access live sessions, nodes or GPU resources.

Content changes intentionally have no old-save migration. Presentation metadata
affects the content fingerprint; only semantic rules affect geographic and
decoration cache identity. This separates rendering changes from generation.
