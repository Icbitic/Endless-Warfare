# Pixel coasts and water

The renderer keeps the original eight-pixel terrain grid and rounded block
corners. Bank geometry, ground material and water reach are separate choices:

| Ground | Gentle edge | Steep edge |
| --- | --- | --- |
| Grass | Dry grass above a narrow exposed earth rim; small wave lap | Original shaded face and dark underside; dry upper ground |
| Mud | Dry upper soil above a narrow damp rim; small wave lap | Original shaded soil bank; dry upper ground |
| Sand | Beach, exposed grain and retained wetness | Never generated or compiled |

`core/generation/shore_profile.gd` surveys the shared elevation field during
beach generation and on mesh workers. Grass and mud
need a small drop at the waterline, shallow nearshore water and a gentle seabed
gradient. Surveys align to the land and water cell centres, so opposite coast
directions agree and a hillside behind a gentle lip cannot turn it into a cliff.
Three surveys along the coast average small local variations. Missing elevation
uses the authored raised grass/mud bank; sand is always gentle. The bounded survey
fits inside the existing 17-cell snapshot halo and changes no authoritative data.
Beach suitability tapers within those same geometry limits. Shallow water below
a raised headland cannot create a flat beach. Shelter and coherent width fields
choose beach stretches only after that geometry check.
The native coastal profile weathers moderate relief on both sides of sea level
before this survey. Default beach selection favours sustained gentle stretches;
it no longer reduces otherwise suitable banks to negligible widths.

`TerrainBlendAtlas` compiles 1,296 four-corner material/profile combinations.
The original water silhouette remains exact in every tile. Raised grass/mud
combinations reuse the original rectangles and variants. Gentle tiles lower the
shaded face in whole pixels; mixed profiles taper the cliff's end cap. Material
joins and height joins work within the same tile. Gentle grass/mud rims occupy
at most two native pixels from water in the authored silhouette. Their exposed
earth palette is compiled from the existing bank colours; ordinary grass is
never a wash receiver. Identical pixel/mask pairs
share atlas space. No terrain PNG is overwritten.

A shared RGBA atlas mask marks meadow grass, natural mud and sand in RGB. Alpha
identifies exposed substrate: 1/3 earth rim, 2/3 mud rim, 1 sand; zero protects
meadow grass, raised banks, upper mud and overlays. Bare rims receive neither
procedural grass nor mud clod relief. Both render paths and foliage placement use the selected
profile tile. Floors, farms, paths and manual bridges never inherit wash from a
matching sprite colour.

## Water style

Ponds use muted green-grey water, quiet submerged pixel mottles, short intermittent
ripples and object reflections. Oceans use a cooler blue palette, depth-dependent
shallows, travelling wave sets and restrained two-tone breakers. The supplied
pond screenshot guides the balance of calm water, underwater shapes and small
highlights. Official [Eastward media](https://eastwardgame.com/media/) and
[Sea of Stars](https://seaofstarsgame.co/) provide additional visual references;
no reference artwork is copied into the game.

`PixelWaterPattern` compiles one original 256×256 nearest-filtered texture:
submerged mottles in red, broken ripple strokes in green and stroke phases in
blue. `SandSurfaceTexture` supplies shared, stationary sand grain. Both textures
are immutable and shared between worlds. The surface samples native integer
world pixels; ripple movement advances in whole pixels. Seven related colour
anchors use stepped intermediate shades and final RGB quantization. Glossy
warped caustics and the former specular overlay are removed. The licensed Jess
Hammer masks remain in the asset library but have no runtime dependency.

Depth and seabed slope determine underwater sediment independently of dry bank
materials. Gentle shallow beds favour sand, while deeper or steeper beds expose
darker substrate. Broad seeded fields vary the sediment depth range. Opposing
banks therefore share one underwater field, with no nearest-bank material
projection, chunk-based pond decision or rectangular colour cutoff.

## Data and streaming

`TerrainDecorationPipeline` classifies enclosed water against the complete
island's exterior-ocean mask. Chunks carry a 1,024-byte `water_bodies` field beside
authoritative elevation. Region assembly, caches, worker snapshots and
`ChunkCodec` preserve it, so partially loaded ponds retain their identity.
Protocol version 3 requires this field; there is no old-format reader.

`WaterSurfaceBuilder` consumes immutable mesh snapshots. Bounded native distance
transforms calculate distances to land and water, and extend pond identity onto
nearby banks. The 17-cell halo includes the 14-cell distance reach, a one-cell
binomial filter, the normal stencil and shared texture border. Only swash
coverage and optics use the rounded distance; it never repaints a raised face.
Two shared-border 34×34 RGBA8 fields use 9,248 bytes per cached chunk:

- Surface: square-root packed depth, signed shore distance, pond identity and
  seabed slope.
- Coast: outward normal, local exposure and nearby sand coverage for seaward
  drawdown.

A worker-only 1,156-byte profile buffer selects tiles and is discarded with the
mesh job. It adds no per-chunk GPU texture. Textures are created when installing
a completed job. Neighbouring chunks compute identical shared borders.

Exposure combines coast orientation with a short three-ray upwind survey. It
measures local shelter under the prevailing southwest swell, not global fetch
or weather. Seabed depth extends onto nearby land without interpolation toward
zero, so deep cliffs cannot acquire an invented shallow shelf. Cosmetic water
never changes terrain, domains, saves or network state.

## Motion, wetness and lighting

The spatial shader and 2D fallback share `water_surface.gdshaderinc`,
`water_waves.gdshaderinc` and `water_coast.gdshaderinc`. A shared 128×128 noise
texture controls wave groups, coast variation and foam. There are no procedural
noise loops or texture rebuilds per frame.

Three unequal waves form offshore sets and lulls. The main twelve-second swell
supplies coastal arrival. A finite-depth dispersion approximation slows crests
near shore; energy-flux shoaling and a height/depth breaking limit generate the
bore. A frozen launch energy drives ballistic swash: fast decelerating uprush,
a pause at maximum reach and slower accelerating backwash. Broad variation makes
unequal tongues. Beach wash reaches at most 28 native pixels. Exposed grass/mud
bank rims cap that launch reach at 1.5 pixels, with the same arrival clock;
the upper grass and soil remain dry. Seaward drawdown
is bounded to 0.75 pixels. Pond bank motion stays below 0.7 pixels. Deep cliffs
and ponds receive no ocean breakers.

Exposed gentle rims and beaches accept the moving sheet and retain four-step dampening after it
retreats. One sand material represents the whole beach. The current and two
previous crest footprints preserve high-water marks through weaker waves and
clock rollovers. Wetness fades in place over roughly 28–32 seconds after arrival;
it does not shrink as a parallel outline. Inland grain stays stationary. This
analytic history needs no persistent buffers, uploads or simulation messages.
A four-pixel optical join connects the beach sheet to authoritative bathymetry.

This is physically informed presentation, not a mass-conserving fluid solver.
Gravity uses game scale. It does not solve full refraction, currents, pressure,
tides or interactions between swash sheets. The motion relationships follow
[US Army Corps of Engineers coastal guidance](https://www.publications.usace.army.mil/Portals/76/Publications/EngineerManuals/EM_1110-2-1420.pdf)
and observed [swash trajectories](https://agupubs.onlinelibrary.wiley.com/doi/abs/10.1029/2003JC002213);
coefficients are artistic game settings.

`WaterReflectionPass` uses a mirrored camera in the shared 3D world. Tree/crop
cards, shrubs and fence, wall and manual bridge geometry appear in reflections.
Terrain, water, grass and cloud bodies are excluded. Reflections use integer
wave distortion and a subdued, water-tinted blend. Sun and cloud geometry cast
real directional shadows onto water separately. The 2D fallback shares water
colour and coverage without scene reflections.

One reflection viewport per renderer is capped at 1,024 pixels per side. It
stops when no visible chunk has water or reflections are disabled. Animation
changes no nodes, meshes or authoritative state. Water closes its 240-second
cycle and the 65,536-pixel floating-origin phase boundary exactly; chunk
residency and build order cannot restart its animation.

## Validation and art review

`shore_profile_test` checks slope-based profile selection in all four coast
directions, raised ledges above shallow shelves, always-gentle sand,
shared borders, bounded memory, all 1,296 tile silhouettes and receiver masks,
including the absence of receivers on meadow grass. `beaches_test` verifies
that shallow shelves below cliffs cannot become beaches.
`water_test` covers basin identity, immutable snapshots, depth, slope and exposure.
`water_render_test` checks motion, reflections, beach coverage, wetness retention,
underwater continuity, large ponds and origin shifts. It also verifies raised
faces and ordinary low-bank grass stay unchanged, exposed rims receive a small
lap with bounded runup, and both rendering paths
agree at a low/raised join across a four-chunk junction. Terrain, mud, beach and
ocean pixel tests protect the existing artwork and fractional-zoom seams.

Run `python3 tools/validate.py --visual`. For production-generated art review:

```
godot --path . --resolution 1280x720 --script tools/water_preview.gd -- builds/water-preview --still --time=9.0
```

The tool loads actual regions and bathymetry, saving an ocean/pond gallery.
Remove `--still` for 24 seconds of 24-fps PNG frames. `--overview`, `--no-clouds`,
`--coverage`, `--bed`, `--seed=N` and `--coast=x,y` select views and diagnostic
fields. Review motion as well as stills for contrast, repetition and calm areas.

`water_effects` disables water styling while retaining selected profile tiles.
`water_reflections` stops the object pass. `environmental_animation = false`
freezes motion, and `set_animation_time(seconds)` produces deterministic captures.
Shader debug modes disable reflections and expose coverage/wetness/receivers,
foam/faces, coast/exposure, wave energy, swash dynamics or seabed suitability.
Ship wakes, buoyancy and tide simulation remain unimplemented.
