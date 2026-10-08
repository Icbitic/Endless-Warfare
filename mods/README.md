# Installed mods

Put schema-2 mod folders here for a source checkout, or in `user://mods/` for an
installed game. Each folder has `info.json` with `kind: "content"` or
`kind: "code"`. Set `enabled: true`, then restart. `listmods` lists the active set.

See [the modding guide](../docs/MODDING.md) for manifests, definitions, patches,
the SDK, saves and multiplayer matching. Disabled examples are in
`examples/mods/orchard` and `examples/mods/beacon`.

Code mods are trusted GDScript. All peers must independently install matching
files. Schema-1 scene packs are unsupported; their adapter has been removed.
Godot-3 binaries remain in `legacy/mods/` and require source to migrate.
