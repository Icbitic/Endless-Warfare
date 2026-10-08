# Original binary mod samples

Only the original `mods/TestMod` and `mods/TestModBad` packages remain here.
Their source projects are unavailable, so their binaries and metadata are kept
unchanged. `.gdignore` and export exclusions keep them out of the game.

The obsolete Godot 3 scripts, scenes, console dependencies and ad hoc tests
were removed from the checkout. Git commit `ac71624` retains that archive,
including the third-party source and licenses, if it is needed for reference.

The current game supports schema-2 content and code mods through `ModLoader`.
Scene-pack loading and activation have been removed. Rebuild original binary
mods from their source projects using Godot 4.7.2 and the current SDK; compiled
Godot 3 resources cannot be migrated here. See [the modding guide](../docs/MODDING.md).
