# Archived prototype code

These are inactive implementations retained from the original Godot 3 project and the transitional Godot 4 port. `.gdignore` excludes this directory from Godot import, and export presets exclude it from builds. Paths inside archived scenes are historical references; these scenes are not supported game entry points.

Active replacements:

- `core/world/`: chunk data, tile IDs, commands and navigation replace the global cell controller, database and mutable scene-backed maps.
- `core/rendering/` and `game_world/rendering/`: asynchronous cached meshes replace per-cell TileMap updates and per-plant nodes.
- `ui/console/` and `core/debug/`: native Godot 4 controls and Callables replace the QuentinCaffeino command framework. Its licenses are retained beside its source.
- `core/persistence/`: validated versioned data saves replace persisted scene instances.
- `Logger.gd`, `Settings.gd`, `packs_manager/`: native logging, validated settings and versioned mod manifests replace the prototype services.
- `tests/`: executable headless, rendered and network checks replace the old ad hoc test scenes.

The bundled Godot 3 `TestMod` PCK has no source project in this repository. Its compiled resources cannot be upgraded here; rebuild it from its source with Godot 4.7.2. `TestModBad` is the original invalid-metadata sample. See `mods/README.md` for the new manifest format.
