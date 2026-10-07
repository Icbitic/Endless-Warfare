# Environment animation

The default grass system has been replaced by a dedicated 3D pixel-art pass.
See [volumetric foliage](FOLIAGE_RENDERING.md) for tufts, shared wind, real
height-aware shadow receiving, streaming and interaction. This page documents
the original sprite strips retained for water, tree/crop receiving cards and the
optional 2D fallback. Small grass frame strips are used by that fallback. The
active art has [backed-up baked cast shadows removed](ASSET_SHADOWS.md); the
default renderer uses directional shadow maps and procedural 3D grass.

The default pass also uses rounded spatial shrubs with real lighting and matching
wind-driven shadows. Bush sprite strips remain available in the 2D fallback,
with their baked shadow speck removed. Fence, dead-tree and crop shadows are generated from their
profiles. Invisible cloud volumes use that same directional shadow map to shade
terrain and vegetation; see [foliage rendering](FOLIAGE_RENDERING.md) for sky
streaming, controls and current coverage.

Water ripples, a wet shoreline shimmer, living tree/bush crowns, small wild
grass blades and young/ripe crop tips move in native pixel steps. TileSets and
non-shadow artwork are unchanged; original PNGs are backed up before cleanup.
Separate eight-frame strips are in
`asset/animations/`. Banks, rocks, structures, soil, trunks, roots and
internal object shading retain their art and positions. Dead trees remain still.

## Artwork

Water has eight transparent 64×64 patches arranged in a 4×2 sheet. Three muted
teal colors blend gently over existing water texels. Every patch has an empty
three-pixel border so independently phased patches cannot cut a ripple. A
four-state wet-edge highlight stays on water beside a bank. Neither effect
displaces shorelines or paints over land, bridge decks or foreground art.

Tree/bush drawings retain their native 8×16 / 8×8 scale, with one transparent
column of padding on each side. Crowns lean one pixel through rest, tip, crown
and recovery poses. Crop tips use the same treatment for all four authored row
sections; soil remains a separate static layer. Row connectivity still reads
the soil beneath missing plants. Wild grass compilation recognizes small blade
components and moves only tips into empty grass pixels. Roots, pebbles, muddy
edges and banks stay fixed; blades without room to bend stay still. Grass under
structural overlays stays at rest, preserving bed caps and translucent shadows.

The pose plan is `asset/animations/foliage-poses.json`. Rebuild the foliage strips
and normalize the preserved generated water source with:

```sh
/path/to/Godot --headless --path . --script tools/export_environment_art.gd
/path/to/Godot --headless --path . --import
```

The builder writes only sibling animation PNGs. Provenance and the exact
image-generation prompt are in [the asset notes](../asset/animations/README.md).

## Rendering boundary

`EnvironmentAnimationAtlas` appends strips to the immutable runtime atlas once
per content configuration. `TileVisuals.animation_region()` separates canonical
static rectangles from playback rectangles. IDs, connectivity and mod visual
inheritance retain their mappings. Custom mod artwork remains static;
definitions inheriting supported built-in art receive its animation. If a mod
atlas has no space under the existing 4096-pixel height budget, foliage/grass
retain their original static art. Water still animates.

The 2D fallback has two meshes per chunk. Workers read frozen values, and foliage
overhangs are clipped into each chunk from the same neighboring snapshot. Custom
attributes carry complete atlas bounds, the original world-space sprite origin,
frame stride and animation kind. Clipped halves use identical bounds and origins
so camera motion, cache reloads and edits do not restart or split a pose.

The shared shader uses Godot's [CanvasItem custom attributes and GPU
time](https://docs.godotengine.org/en/stable/tutorials/shaders/shader_reference/canvas_item_shader.html)
to select frames without mesh rebuilds or per-plant callbacks. Nearest filtering,
discrete poses and texel-center sampling retain hard pixel edges at fractional
zoom. Wind phases vary in world space; rest poses are held longer than leaning
poses. Water loops every two seconds, trees/grass every 16/3 seconds, and crop
tips every four seconds. These sprite loops close together after sixteen seconds.
The default foliage pass selects crown/crop poses from its shared 3D wind field.
Cloud drift uses the unwrapped clock and continues across the foliage loop.

Set `WorldRenderer.environmental_animation = false` to restore rest appearance.
`set_animation_time(seconds)` fixes the presentation clock for captures/tests;
`set_animation_time()` returns to GPU playback. These controls belong to
rendering. Motion changes no cells, revisions, save schemas, generation versions,
mod state or network traffic. Existing saved worlds display motion on load;
a new world is not required. Co-op clients can have different cosmetic phases
without changing authoritative state. The public mod SDK has no custom
animation-registration API yet.

Exports include the pose JSON and imported native textures. The generated water
source and development tools are excluded from shipped packs.

## Verification and preview

`terrain_render_test.gd` freezes motion and compares rest appearance with the
independent CPU reference at integer/fractional zoom and pan.
`environment_animation_test.gd` checks native poses, fixed bases/soil, safe
water/grass pixels, chunk seams, phase after rebuilding, unchanged world
snapshots, and stable mesh/node counts during playback. Both run with
`tools/validate.py --visual --export`, alongside fast pans, exported packs and
real ENet processes.

On 2026-10-04, Godot 4.7.2 Compatibility on Apple M2 passed the full suite with
animation enabled. The 512×512 fast-pan test at 1280×800 and 2400 world pixels/s
recorded zero missing visible chunks, 0.414 ms renderer CPU time and 16.757 ms
total frame time at the 95th percentile. Animation checks retained identical
mesh objects, node counts and world snapshots throughout playback. These
measurements cover this terrain prototype, without colony simulation.

Capture sixteen seconds of woodland/water and fields from generated seed 99:

```sh
/path/to/Godot --path . --resolution 1040x584 \
  --script tools/environment_preview.gd -- /tmp/environment-preview
ffmpeg -framerate 24 -i /tmp/environment-preview/frame-%04d.png \
  -c:v libx264 -crf 16 -pix_fmt yuv420p environment-preview.mp4
```

The tool uses the production renderer at a fixed 24 Hz presentation clock. It
does not edit or save the generated preview world.
