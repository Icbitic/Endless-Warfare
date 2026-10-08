# Modding API v1

Content mods and code mods share one startup loader. This game is still a world
prototype: definitions cover terrain, roads, floors, fences, walls and foliage.
Future colonist, recipe and inventory registries should use the same namespace,
configuration, persistence and command boundaries.

## Install and try

Copy a mod folder into **either** the checkout's `mods/` or an installed game's
`user://mods/`. On macOS, the latter is normally
`~/Library/Application Support/.endlesswarfare/mods/`. Change `enabled` to `true`
in its `info.json`, then restart. Duplicate IDs, invalid enabled mods and missing
dependencies stop startup and report the reason in the console.

Two disabled examples are provided in `examples/mods/`:

| Example | Kind | Demonstrates |
|---|---|---|
| `orchard` | Content | Terrain, a floor using core autotile art, a fern with custom SVG artwork |
| `beacon` | Code | Shared thing behavior, scheduled system, custom command, persistent charge state |

After installing both, open the console with **Ctrl + backtick**:

```text
listmods
setdef 128 128 orchard:grassland
setdef 128 128 beacon:lamp
setdef 129 128 core:land
setdef 129 128 orchard:fern
interact 128 128 5
modcmd beacon:reset "{\"position\":[128,128]}"
savegame
```

The beacon charges every five simulation ticks. Interaction and `beacon:reset`
reset its charge. Its appearance is static; its state is saved and replicated.
`listmapping` shows stable namespaced IDs and compact numeric runtime handles.
Use namespaced IDs in mods and persistent data.

## Manifest and package

V1 packages are ordinary folders. Distribute an archive and extract it before
installation; the loader does not directly mount ZIPs. No separate Godot project
or export templates are needed. Code entrypoints use GDScript; native libraries,
C# assemblies and arbitrary core-script replacement are outside this SDK version.

```json
{
  "schema_version": 2,
  "id": "orchard",
  "version": "1.0.0",
  "kind": "content",
  "content_schema": 1,
  "game_versions": ["0.3.*"],
  "enabled": true,
  "definitions": ["defs/tiles.json"],
  "dependencies": [],
  "load_after": []
}
```

Code mods additionally require `"scripting_api": 1` and
`"entry_script": "scripts/main.gd"`; they can also provide content. Content mods
cannot contain scripts, scenes, executable resources or PCKs, even undeclared
ones. Their permitted extensions are JSON, PNG, SVG, OGG, WAV, TXT and MD. This
schema consumes definitions and image assets; audio definitions are future work.

IDs contain lowercase ASCII letters, digits and underscores and start with a
letter. Definition and registration IDs are `mod_id:local_id`; `core` is reserved.
Paths are relative. Parent traversal, absolute paths and symlinks are rejected.
Hidden files and generated `.uid`/`.import` metadata are ignored. `mods/.gdignore`
keeps mod scripts out of editor import/global class registration; the loader
reads them explicitly.

Required dependencies use wildcard version patterns:

```json
"dependencies": [{"id": "beacon", "version": "1.*"}],
"load_after": ["another_mod"]
```

These are Godot wildcard matches, **not semver range expressions**. Dependencies
determine a topological order; alphabetical IDs break ties. `load_after` adds an
edge if that mod is installed. Missing/incompatible dependencies and cycles fail
before code registration. Referencing another mod's behavior or patching its
content requires declaring that dependency.

## Definitions and patches

```json
{
  "schema_version": 1,
  "tiles": [{
    "id": "orchard:fern",
    "name": "Fern",
    "layer": 5,
    "visual": {"texture": "art/fern.svg", "region": [0, 0, 8, 16]}
  }],
  "patches": [{
    "target": "core:bush",
    "changes": {"name": "Wild shrub", "blocks_movement": true}
  }]
}
```

Layers: `0` terrain, `1` path, `2` floor, `3` fence, `4` wall, `5` foliage.
Flags: `walkable`, `supports_objects`, `blocks_movement`, `supports_bridges`,
`spans_water`. `supports_bridges` belongs to terrain and `spans_water` to path
overlays. A walkable deck can span bridgeable terrain; ordinary roads still
require terrain supporting objects. The new flags default to false. Terrain defaults to
walkable/supporting objects; walls default to blocking movement. Placing terrain
that cannot support objects uses the existing water-edit clearing rule.
`behavior` attaches a registered behavior ID. A content mod may reuse a behavior
from a required code mod; saves and peers then require that code mod too.

`"visual": {"base": "core:clean_floor"}` reuses the original core art and autotiling in the
same layer. Terrain definitions can use `"visual": {"base": "core:mud"}` for
natural mud with grass/water corner transitions. `core:sand` and `core:wet_sand` provide dry/damp beach ground on layer 0; same-layer visual inheritance includes all five-material corner transitions and defaults to no meadow blades. Both core sands are walkable and support objects. Visual inheritance still leaves gameplay flags under the mod definition's control. `core:mud` is terrain (layer 0);
`core:mud_road` remains a legacy path (layer 1). Gameplay layers are independent
of the atlas group containing the original artwork. A path definition can use
`"visual": {"base": "core:bridge"}` with `"spans_water": true` and
`"walkable": true` to reuse original bridge caps, decks and horizontal supports.
Custom water can opt into `"supports_bridges": true` without enabling ordinary
object placement. Bridge decks are saved and replicated as normal path cells.
Fields provide `core:tilled_soil` (floor layer 2), `core:young_crops` and `core:ripe_crops` (foliage layer 5). Same-layer visual inheritance retains the authored row caps and soil-based crop connectivity, including mixed core/mod beds. Core wooden fences block movement; a custom fence should specify `"blocks_movement": true` if it needs that rule, since visual inheritance does not inherit gameplay flags. Generated crop stages remain landscape content; growth and harvesting can later use registered behaviors and host simulation state. Definitions inheriting living tree, bush or crop art receive the built-in visual wind; inherited core terrain can show water ripples and grass motion. This playback changes no mod state or host simulation. See [environment animation](ENVIRONMENT_ANIMATION.md) for the rendering boundary.

Custom PNG/SVG regions use `[x, y, width, height]`. Ground regions
must be 8×8; foliage may be up to 64×64, anchored at the cell's bottom. Custom
connectivity masks, animation registration and dynamic materials are future additions.

Optional presentation profiles are data-only and also patchable:

```json
"rendering": {"grass_density": 0.9}
```

`grass_density` is a finite number from 0 to 1 on terrain definitions. It
controls procedural tufts and inherits the core land default when omitted.
Fences, walls and plants accept `shadow_height` from 0 to 24 native pixels and
`shadow_shape` of `none`, `box`, `canopy`, `bush`, `footprint` or `sprite`, for example:

```json
"rendering": {"shadow_height": 10, "shadow_shape": "canopy"}
```

The `canopy` profile combines a swaying rounded crown with a fixed grounded
trunk, keeping its shadow connected to the foot. Both heights scale with
`shadow_height`; the trunk reuses the chunk's box batch.

These profiles feed the [3D foliage presentation pass](FOLIAGE_RENDERING.md),
not collision or simulation. Unspecified fields retain the renderer's visual
inheritance defaults; missing profiles preserve older definition fingerprints.

`footprint` extrudes merged solid atlas texels, suitable for fence rails/posts;
`sprite` casts an alpha-clipped silhouette, suitable for branches and crop tips.
Custom plant sprites get a bounded silhouette profile by default. Definitions
inheriting `core:bush` use the spatial shrub renderer; assigning custom sprite
artwork preserves that artwork. `shadow_shape: "none"` or a zero `shadow_height`
disables casting without removing the visible object. These are presentation
settings, with no extra simulation entities or network messages.

Patches change names, visuals, behaviors and flags, never identity or layer.
Missing targets fail; later patches win in load order. One frozen registry owns
the resulting definitions. Core handles 0–18 remain reserved; mod handles are
assigned by sorted namespaced IDs. Appending core content can shift mod handles;
saves remap by namespaced ID, including older tables that omit newer core IDs.
Rendering compiles images into one shelf-packed atlas on
the main thread. Workers read immutable metadata and chunk copies, producing
the atlas meshes and volumetric foliage buffers within the bounded view cache.

## Code SDK

An entry script extends `ModEntrypoint`:

```gdscript
extends ModEntrypoint

func register(api: ModRegistration) -> void:
    api.register_behavior("lamp", "scripts/lamp.gd", 5)
    api.register_system("clock", "scripts/clock.gd", 20)
    api.register_command("reset", "scripts/reset.gd")
```

| Base class | Callbacks | Role |
|---|---|---|
| `ModThingBehavior` | `created`, `removed`, `tick`, `interact` | One behavior processes batches of matching instances |
| `ModSystem` | `world_ready`, `tick`, `shutdown` | A session-local system runs at its registered interval |
| `ModCommand` | `validate`, `execute` | A namespaced command uses host queue and peer rate limits |

Callbacks receive `ModContext`, providing definition lookup, cell reads, bounds
checks, host-only tile placement, command requests, owner-scoped system state,
per-thing state and deterministic RNG seeds. See `core/modding/mod_context.gd`
for signatures and the beacon scripts for complete examples. Instance records
contain `position: Vector2i`, `layer: int`, `definition: String` and `behavior`.
Treat callback records as values.

Store persistent state with `set_state()` and `set_thing_state()`, not behavior
fields or nodes. One behavior is shared by its instances; callback object fields
are transient. Objects are recreated on world replacement. Removed things lose
their state. Scripted terrain is unsupported in v1 to avoid state records for
every terrain cell. No per-thing Node is allocated by the SDK.

Host callbacks run against the 20 Hz clock at their registered intervals, in
deterministic mod/registration order. Clients consume replicated state and never
run authoritative mod ticks. Commands are validated both on receipt and execution
because targets can change while queued. The transport supplies actor identity;
mods must validate any additional permissions they need.

**Code mods are trusted, unrestricted GDScript, not sandboxed plugins.** The
context is an architectural facade, not an OS security boundary. Scripts can
access Godot outside it, but using private nodes/globals reduces compatibility.
Script errors and blocking callbacks are not isolated or preempted. Keep callbacks
bounded. Restart to change the active mod set.

## Saves and multiplayer

Save schema 2 stores stable content IDs, the ordered mod profile and mod state.
Loading remaps numeric handles and validates the document before replacing the
live world. Version-1 and original-format saves remain readable with new mods.
Missing required mods/definitions and changed layers are rejected. Content
updates may change artwork/flags while preserving IDs and schema on fully stored
worlds. Procedural oceans also lock the generation-affecting core rules to avoid
regenerating a different baseline. Code mods must
retain their exact payload hash and SDK version for existing saves; automatic
code-state migration awaits a future migration API. Renaming IDs breaks saves.
Failed loads preserve files and disable startup autosave.

Network protocol 8 requires the exact ordered profile and resulting registry
fingerprint before world transfer. Hashes include manifests, definitions,
assets and code; root `README.md` and generated/hidden metadata are excluded.
Mismatches receive a readable rejection and keep their local world. The game
does not download or execute the host's files: install matching trusted mods on
every peer yourself.

Snapshots stream stored chunks or a procedural descriptor and edit journal,
followed by state records. Procedural clients generate their own identical
baseline; gameplay edits remain host-authoritative. Reliable authoritative state deltas
are coalesced by key and buffered during transfer. New worlds, loaded saves and
late joins include mod state. Existing co-op authority rules still apply.

## Limits and verification

Packages: 2,048 files, 64 MiB, eight directory levels. The whole set is capped at
256 mods and 256 MiB. Images: at most 1,024×1,024;
shared atlas: 2,048×4,096. Definitions: 4,096. Intervals: 1–12,000 ticks. A state
value/command: 64 KiB JSON, depth 16, integers within ±(2^53−1). State: 65,536
records per scope and 16 MiB total. These guards are not large-colony performance
guarantees. Mod callbacks and package validation run synchronously. Interactive
saves capture changed buffers at a main-thread boundary and serialize/write on
a worker; see [persistence](PERSISTENCE.md).

`tests/mods_test.gd` loads both external-folder examples and verifies custom art,
navigation, callbacks, commands, state cleanup, save remapping and invalid mods.
`tests/network_mod_peer.gd` checks content, state, custom commands, late joins
and mismatches in separate ENet processes. Run `tools/validate.py`; `--visual`
also checks rendered fast pans; `--export` checks both mod types against an
exported PCK. The enabled `addons/mod_export` editor plugin includes ignored mod
folders as raw files, preserving script/asset hashes and paths in builds.

Schema-1 scene-pack manifests are unsupported and rejected by the startup
loader. Their loading/activation adapter has been removed. Convert source packs
to the schema-2 content/code SDK. Original Godot-3 binary samples remain in
`legacy/mods/` and still require their missing source projects.
