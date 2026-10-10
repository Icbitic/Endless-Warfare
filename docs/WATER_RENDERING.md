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
joins and height joins work within the same tile. Sand joins use small clustered
pixel teeth from `PixelTerrainEdge`, shared with seabed material joins. This
compilation stencil moves boundaries by at most one pixel per axis and leaves
the outer pixel ring unchanged so adjoining tiles still meet. Interiors stay
solid; there is no animated edge noise. Gentle grass/mud rims occupy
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

Ponds use muted green-grey water, rounded silt/stone beds, quiet patterned
ripples and object reflections. Oceans use a cooler blue palette, rounded sand
and silt shallows, travelling wave sets and a thin cream beach-wash outline. The supplied
pond screenshot guides the balance of calm water, underwater shapes and small
highlights. Official [Eastward media](https://eastwardgame.com/media/) and
[Sea of Stars](https://seaofstarsgame.co/) provide additional visual references;
no reference artwork is copied into the game.

`water_patterns.gdshaderinc` adapts the texture layering in
[Jess Hammer's pixel water](https://github.com/jess-hammer/2d-pixel-water-shader-godot).
The licensed caustic and highlight masks in `asset/water` are packed losslessly
into one shared RG8 texture and bound in both render paths, with nearest sampling,
whole-pixel distortion and intermittent highlights. This keeps the Compatibility
canvas within eight custom texture samplers; its built-in atlas and seven
engine-reserved slots fill the sixteen-slot budget on the target Mac.
Opposing noise layers select sparse glints. A smaller noise stencil cuts long
highlight webs into intermittent marks; caustic underpainting stays subdued.
Offshore breaking envelopes cut through these masks to produce foam fragments.
The beach waterline uses its own rounded tile contour rather than caustic webs.
Broad shaded wave faces,
blinking procedural dashes and posterized depth contours are removed. Wave
timing and physical depth remain continuous beneath these drawn shapes.

`SeabedTiles` selects sand, silt or stone per corner cell from broad bathymetry,
basin identity and a seeded 32-cell variation lattice. A five-cell water-only
kernel filters depth on a world-aligned four-cell lattice before interpolation.
An isolated shallow sample or rapidly alternating depths cannot create tiny
bright flecks. Dry land samples never flatten the underwater depth; nearest
same-basin water extends onto bank corners within the existing snapshot halo.
Integer lattice coordinates retain precision in distant ocean regions.
Selection does not read dry bank materials or noisy cell-scale derivatives.
Each four-corner combination addresses one of 81 eight-pixel tiles in a shared
72×72 RGBA8 atlas. Its sixteen flat rounded masks follow the terrain's half-cell
display grid without importing shaded cliff faces. The shader selects material
IDs with nearest sampling. R contains the material; B and A contain a neighbour
material and one of two painted transition weights. These one/two-pixel tones
follow the slightly irregular boundary, without a smooth gradient or a third
substrate. G stores the clean rounded sand-mask distance reused by beach wash.
Visual optical thickness follows the discrete tiles, without depth-colour rings;
continuous bathymetry still drives waves, shoaling and swash. The thin shore
sheet joins this bed over four native pixels.
`SandSurfaceTexture` supplies stationary grain on both dry and submerged sand;
the other substrates use a quieter version of that grain. All presentation
textures are immutable and shared; no terrain PNG is overwritten.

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

A shared-border 33×33 R8 seabed field stores display-tile keys, adding 1,089 bytes
per chunk (10,337 bytes total). Each byte represents four material corners, not
a sampled or quantized simulation depth. Its one-tile overlap stitches rounded
transitions across chunk seams. It is built once by the mesh worker and bound in
both render paths when installing the job.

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
`water_seabed.gdshaderinc`, `water_tide.gdshaderinc`, `water_patterns.gdshaderinc`, `water_waves.gdshaderinc`
and `water_coast.gdshaderinc`. A shared 128×128 noise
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

The visible beach wash samples this same trajectory at four shared half-cell
corners and selects the rounded tile mask from the seabed atlas. Nearby flood
states are evaluated at six samples per second; interpolating their signed
mask distances advances the outline through whole native pixels instead of
popping an entire tile. Coverage stays binary. A thin cream lip and a quieter
understroke follow that contour. Only beach pixels use the tile flood; small
grass/mud rim laps keep their bounded sub-tile reach. Corner queries omit wave
dispersion, foam and wetness history, and add no texture sampler or upload.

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
`seabed_test` checks all 81 discrete material combinations, every possible
matching tile edge, rounded corner silhouettes, restrained edge teeth, discrete
transition tones, noise rejection, fixed allocation and seeded chunk seams at
signed and distant coordinates. Shore profile tests also verify that the
grass/sand teeth agree with the sand receiver mask.
`water_render_test` checks motion, reflections, beach coverage, wetness retention,
stationary seabed geometry, material selection, large ponds and origin shifts. It also verifies raised
faces and ordinary low-bank grass stay unchanged, exposed rims receive a small
lap with bounded runup, and both rendering paths
agree at a low/raised join across a four-chunk junction. Terrain, mud, beach and
ocean pixel tests protect the existing artwork and fractional-zoom seams.
The water pixel test also checks the canvas sampler budget and exact packed-mask
bytes so additional effects cannot silently corrupt terrain sampling. It checks
that the moving rounded waterline advances without whole-tile jumps.

Run `python3 tools/validate.py --visual`. For production-generated art review:

```
godot --path . --resolution 1280x720 --script tools/water_preview.gd -- builds/water-preview --still --time=9.0
```

The tool loads actual regions and bathymetry, saving an ocean/pond gallery.
Remove `--still` for 24 seconds of 24-fps PNG frames. `--overview`, `--no-clouds`,
`--coverage`, `--bed`, `--seed=N` and `--coast=x,y` select views and diagnostic
fields. `--duration=N` bounds a motion capture to N seconds. Review motion as well
as stills for contrast, repetition and calm areas.

`water_effects` disables water styling while retaining selected profile tiles.
`water_reflections` stops the object pass. `environmental_animation = false`
freezes motion, and `set_animation_time(seconds)` produces deterministic captures.
Shader debug modes disable reflections and expose coverage/wetness/receivers,
foam/faces, coast/exposure, wave energy, swash dynamics or seabed material IDs
(red sand, green silt, blue stone).
Ship wakes, buoyancy and tide simulation remain unimplemented.
