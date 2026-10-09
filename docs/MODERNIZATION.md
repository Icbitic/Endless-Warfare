# Current implementation

Godot 4.7.2 handles presentation/headless bootstrap. C++17 handles actors, transactional commands, PostgreSQL, transfers and expensive depth/uplift loops. Multiple host processes and serialized network transport are normal runtime components.

Existing artwork, grass, pixel shadows, clouds, beaches and macOS controls are retained. Terrain details run on background workers. Clients receive authoritative chunks rather than generating/saving a world.

Removed: external content/code mods, mod editor/export plugin, example mods, mod persistence/network state, embedded SQLite extension, local save/recovery coordinator, standalone ENet authority and duplicate GDScript elevation math. The old mud-path compatibility ID was removed; fence/wall names and numeric IDs are clean and pinned by the new manifest.

There is no old-save reader or offline authority. Finite generation remains an active authoring/testing utility used inside island decoration and artwork previews.

See ARCHITECTURE.md, SERVERS.md and PERSISTENCE.md for boundaries and current limits.
