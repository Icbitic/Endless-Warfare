# Pixel water and island edges

## Terrain edges

A cell spans eight world units and sixteen native art pixels on each axis.
Terrain uses rounded corners. Bank geometry, ground material and water reach
are separate choices.

| Ground | Gentle edge | Steep edge |
| --- | --- | --- |
| Grass | Dry grass above a narrow exposed earth rim | Original shaded face and dark underside; dry upper ground |
| Mud | Dry upper soil above a narrow damp rim | Original shaded soil bank; dry upper ground |
| Sand | Beach, exposed grain and retained dampness | Never generated or compiled |

`ShoreProfile` surveys the shared elevation field during beach generation and
mesh compilation. Gentle grass/mud banks need a small waterline drop, shallow
nearshore water and a gentle seabed gradient. Three alongshore surveys average
small variations. Missing elevation selects the original raised bank; sand is
always gentle. Beach suitability uses these geometry limits before shelter and
coherent width fields choose stretches. A shallow shelf below a raised headland
cannot create a flat beach.

The fourteen mixed shore tiles in `asset/Tiles.png` carry their rounded grassy
caps, inward elbows and warm cliff shading directly. Their native-pixel artwork
comes from `art/terrain/banks.aseprite`. Preserve the original water key.
Pixels beyond the warm earth lip use the ordinary atlas water key, receiving the
same animated material as the neighbouring ocean or pond instead of a tinted
static strip. A narrow, neutral earth foot keeps the gentle-bank and sand
footprints aligned with the wave's reach. The forward-facing raised ledge has
two earth pixels and one foot pixel; its elbows meet the same slimmer ledge
without a separate dark band projecting into the water. Atlas coordinates and unrelated
sprite pixels are unchanged.
`TerrainBlendAtlas` compiles 1,296 material/profile combinations. Raised faces
reuse the original shading. Gentle profiles lower the face in whole pixels;
mixed profiles taper end caps. `TerrainTransitionMasks` reads one reusable border
family from the painted mud/grass tiles in `asset/Tiles.png`. It separates backing,
fill and accent pixels from material textures and palettes, retaining every
authored variant and assembling missing opposite-corner shapes from painted
quarters. `TerrainOverlayAtlas` uses that family to compose mud and clip it to the
authored shores. Mud retains its original pixels, accents and variant weights;
identical results share atlas storage. `TerrainBlendAtlas` uses the same family's
fill coverage for sand and three-material joins, with sand's own texture and
palette. Categorical coverage includes painted accents and removes detached
flecks and enclosed holes, keeping each material connected to a tile corner.
The final composition repeats that check at three-material intersections;
connected border jitter and the original mud/grass artwork stay intact.
A new material can reuse the family without artwork for each material
pair. Compilation happens once; workers select immutable rectangles. There is
no per-frame mask painting, coordinate jitter or source PNG modification.

The atlas mask carries grass, soil and sand in RGB. A green value of 1 marks
mud fill and 1/3 marks its painted accents. Both take the habitat colour.
Only the fill takes sediment relief. The alpha byte distinguishes upper ground
(0), an exposed vertical face (1), gentle earth (85), gentle mud (170) and sand
(255). This keeps the wash off grass, raised faces, floors, farms and bridges.

The low earth and mud profiles taper from four native texels to one where
they meet a bluff. Their green byte stores the fraction of the way inland in
sixteenths. The distance starts at the water pixels in the original rounded
tile. The tide uses the same coordinates as the profile, so a curve
or a one-cell point always has an inner step above the wash. These banks
receive neither grass tufts nor mud relief.

Fences use the [native fence artwork](../asset/structures/README.md), with capped
posts, two shaded rails and transparent openings baked into the atlas. The
production renderer samples those pixels directly, without a wood recolouring shader.

## Jess water

The water material ports
[Jess Hammer's original pixel water](https://github.com/jess-hammer/2d-pixel-water-shader-godot)
at revision `91f3f4a7ddc38a75d279db461af58a8c829e3e66`:

- Original caustic and highlight masks, shaded by sunlight, weather and depth.
- Scrolling noise distortion and fade, opposing-noise white glints.
- Original rounded shoreline drawings, ten poses and relative pose holds.
- Stepped white foam calculated from the shoreline texture's grey height.

The MIT-licensed assets are unchanged in `asset/water`; attribution and the
license ship beside them. `WaterVisuals` packs caustic/highlight alpha into RG of
one shared 350×350 RGBA8 texture. BA holds all sixteen shore corner cases and ten
poses, plus the maximum wetted footprint. A separate 512×512 RGBA8 texture packs
the four source noise inputs. Both textures are immutable and shared.
The production terrain material uses thirteen custom samplers, including the
atlas, terrain mask and reflection texture. The original ten remain packed as
before; contact shade, native meadow coordinates and island habitats each add
one documented sampler. The allocation check enumerates all thirteen names so
an unexpected texture still fails. There is no separate canvas water material.
`TerrainPatternAtlas` packs the 72×72 seabed masks, object colour ramps and
256×256 meadow/sand pigment images into disjoint rectangles of one 256×640
nearest-sampled texture. All regions retain every source byte, keeping the
original water and pigment allocation within ten samplers. Pigment regions
explicitly preserve source-colour conversion while categorical masks stay
unmodified data.

`water_patterns.gdshaderinc`, `water_tide.gdshaderinc`,
`water_seabed.gdshaderinc` and `water_surface.gdshaderinc` are shared by the
production terrain material. Jess's sixteen-pixel shore drawings map to our
sixteen native art pixels per cell. Ocean poses loop every 2.5 seconds and move
through native pixels within one cell. Small timing/frequency adjustments close
the 240-second clock and 65,536-pixel floating-origin phase exactly.
The beach lip offsets the source drawings inward so their transparent margin
does not prevent waves from reaching the actual sand receiver.

The turquoise shelf grades into blue offshore water. Submerged plants and
stones use the same depth-dependent shelf and pond colours as the water
surface. A shelf stone or rush can break the waterline independent of
which plant could live under it. Their footprints and the submerged beds
require open water in all eight neighbouring cells of the same basin.
Freshwater lily pads grow in small groups in the shallows, up to 1.65
world units deep. Each pad needs pond water on all four sides. Pads sit
at the surface in a fixed pose. Only the water and its light change around
them. The shore pass omits pads and submerged plants from its mirror.
In rain the full batch draws into
the mirror, so its vertex shader applies the same waterline rule. Reed tops
and raised stones still reflect in both conditions.

On land a short companion follows the bank within one cell of the taller
shoot. Both roots stay within four cells of fresh water, with different
plant families for tropical banks, open fens and polar wetlands. Low
patches with sparse growth expose connected shelves of silt.
A small puddle can collect on the second row of bare soil. This leaves
the grass between patches clear and keeps the waterline easy to follow.

Moving light samples the red and green channels continuously, on receivers
fixed to the world pixel grid. The shore uses integer fetches of blue and
alpha from the same texture, retaining every step of the authored foam.
The horizontal sun vector bends toward the vertical at the water surface
using a relative index of 0.75. The resulting offset follows seabed depth
up to 32 world units. Low sun, twilight, rain and snow soften the light
on the bottom. Reflected sky glints remain on top.

Swell reaches different
sections of a bay at different times. Broken crests form in shoaling water,
roll through the shallows and dissolve at the wetted bank. Pools have a
muted green-grey body, reduced surface marks, a fixed rounded shoreline and no
breaking foam or shore wash. Subtle shimmer and object reflections keep them
alive. Ocean wash covers up to three of the four native pixels on a full-width rim.
Receding ocean poses leave their recurrent high-water footprint damp. Wetness
uses four palette steps on the same sand material; there is no separate wet-sand
terrain. Grain stays fixed in world space. Because waves recur every 2.5 seconds,
this fringe remains damp rather than drying between poses; there is no persistent
wetness simulation. Pool rims retain a static narrow damp band.

`water_cell_pixels` carries the current screen size of one logical cell to both
surface passes. Between twelve and four screen pixels per cell, caustic ink and
white glints lose contrast smoothly, leaving a quieter sea at island scale.
Close views retain native detail. Shore foam, wetted coverage and the seabed
stay registered to the sixteen-pixel grid at every zoom.

The former procedural swell, dispersion and ballistic swash shaders are removed.
This is animated pixel artwork, not a fluid or tide solver. Jess's C# character
trail system is not imported. Ship wakes and buoyancy remain unimplemented.

## Consistent seabed tiles

`SeabedTiles` selects substrate from broad bathymetry and water-body identity.
A thirteen-cell, water-only weighted filter samples an eight-cell lattice before
interpolation. Fixed depth thresholds select ocean sand below 13 game units,
silt below 34, then stone. Ponds use silt or stone at 2.5 units. Random material
variation is removed: a flat depth field produces one consistent substrate.
Short streaks and isolated depth spikes cannot produce bright material flecks.

Land samples never flatten underwater depth. Actual same-basin water extends
onto bank corners through a bounded nearest-water search. All stencils fit the
17-cell mesh snapshot halo. The lattice aligns to the 32-cell chunks, including
negative and distant coordinates, so borders agree without world-float precision
loss. This changes presentation materials, not authoritative elevation.

Each four-corner combination addresses one of 81 rounded eight-pixel tiles in a
shared 72×72 atlas. Nearest-sampled R contains the material ID; B/A hold a neighbour
ID and one of two painted transition weights. `PixelTerrainEdge` supplies small
clustered teeth for these procedural seabed joins; dry land transitions use the
authored mud/grass masks instead. There are no continuous depth-colour contour rings.
`SandSurfaceTexture` supplies stationary grain to dry and submerged sand, with a
quieter version for other substrates. Ocean silt/stone colours stay close to the
blue water body; shallow sand is visible without overpowering the source style.

## Streaming and reflections

Finite authoring maps continue their surrounding sea through one view-fitted
`NativeOceanBackdrop` mesh in the existing terrain viewport. It draws only
outside the finite data rectangle, sharing the full-water atlas tile, native
offshore fields, optical shader, ice, reflections and directional shadows.
Contained views disable it; infinite streamed worlds use their regular chunks.
The mesh is reused through camera/world changes and creates no terrain cells,
chunk jobs or additional viewport. Chunk reveal masks treat sea outside finite
bounds as complete, so cloud shadows cannot end at an unloaded map boundary.
Material duplication follows ordinary chunk installation to preserve uniform
types and the water palette's colour space.

The Rust landscape pass classifies enclosed water against the complete
island's exterior-ocean mask. Each chunk carries 1,024 water-body bytes beside
elevation. Region assembly, caches, snapshots and `ChunkCodec` preserve this
identity, so partially loaded or large pools cannot acquire ocean rectangles.
The current protocol requires it; there is no old-format reader.

`WaterSurfaceBuilder` passes immutable chunk buffers to one native batch for
shore distances, bank profiles, normals, depth and seabed tile keys.
Two shared-border 34×34 RGBA8 fields carry depth, shore distance, basin identity,
shore normal and nearby sand. The two unused channels remain zero; removed
physical-wave exposure and slope loops no longer execute. A 33×33 R8
seabed-key field adds 1,089
bytes, for 10,337 cached field bytes per chunk. The worker-only 1,156-byte profile
buffer is discarded with the job. Animation creates no textures, meshes, nodes
or network messages, and cannot change terrain, domain ownership or saves.

`WaterReflectionPass` mirrors the camera in the shared 3D world. Trees, crops,
shrubs, fences, walls and manual bridges appear. Terrain, water, grass and
cloud bodies stay outside the mirror. The reflection uses each plant’s
stationary pose. Rain, foam and waves animate independently. Ripples refract
the material below a puddle while the reflected image stays registered.
The reflection viewport has a 1,280-pixel limit per side and follows the
main camera and zoom margin. Live views reuse frames between light, geometry
and camera changes. Hidden views and disabled reflections stop drawing.

Direct sun glints and caustics are separate from diffuse water colour.
A cast shadow blocks those highlights at the same pixel boundary as on land.
The bed receives a visible shadow in shallow water. Its contribution falls
with depth, leaving sky light and the reflected scene visible offshore.
Snow, ice and dry banks retain their solid-surface response.

The shoreline pass measures each uniformly scaled tree's reflected reach
in world units. A fixed 32-unit margin covers the root offset, smoothing,
wave wash and refraction. The renderer keeps the full batch for rain pools
and retains uncertain transforms in the shoreline pass.

Small springs and their connecting channels can lie entirely on land
cells. The chunk worker uses their native paint bounds to activate the
mirror, including where a spring crosses a chunk boundary. Nearby roots
use the nearer of the tile shoreline and the spring bounds for reflection
and grass clearance. This leaves depth, basin and coast data untouched.

## Validation and art review

The water test measures open water on both sides of the clock wrap. It
excludes moving foam and bridge reflections, checks for active light and
bounds the largest per-channel change between adjacent frames.

`seabed_test` checks all tile combinations, rounded silhouettes, material joins,
noise rejection and actual varying-depth borders at signed/distant coordinates.
`water_test` checks basin identity, depth fields and immutable snapshots.
`finite_ocean_render_test` compares finite background sea against a larger
world of ordinary native water chunks under clear/cloudy, tinted side light,
disabled optics, snow/ice and rain. It also checks a cloud crossing the data
boundary, fractional pan/zoom, reveal continuity, mesh reuse and unchanged
world snapshots.
`water_render_test` checks exact source texture packing, sampler budget, animated
shore poses, sand coverage and dampness, fixed pool banks with no foam,
protected raised faces/grass, reflections, clock closure, chunk
rebuilds, fractional zoom and floating-origin shifts. Shore/beach tests protect
the shared elevation survey and original terrain silhouettes.

Run `python3 tools/validate.py --visual`. A production-generated gallery and
motion capture use actual regions and bathymetry:

```
godot --path . --resolution 1280x720 --script tools/preview/water_preview.gd -- builds/water-preview --duration=8 --seed=12345
```

`--still`, `--time=N`, `--overview`, `--no-clouds`, `--coverage`, `--bed`, `--seed=N`
and `--coast=x,y` select captures and diagnostic views. Debug fields show
coverage/wetness/receivers, foam/shore height, coast metadata or seabed material
IDs (red sand, green silt, blue stone). Water diagnostics bypass the authored
colour transfer and sunlight, preserving exact zero/one mask channels in Forward+. They do not change ordinary water rendering.
The water-only pixel fixtures disable procedural habitat paint and cosmetic
props; explicit shoreline objects still exercise reflections. Habitat placement
and shoreline prop reflections are covered by `island_details_test` and
`island_reflections_test`. `water_effects`, `water_reflections`,
`environmental_animation` and `set_animation_time(seconds)` control presentation.

The 2026-10-18 water regression review is saved in
`builds/water-fixes-20261018/qa.json`. Both renderers pass all 61 checks;
six normal game captures are pixel-identical before and after the diagnostic
fix. The authored water colours, wave behaviour and ordinary lighting path
are unchanged.
