# Foliage rendering

## Supported artwork and scale

Each cell spans 16×16 art pixels and 8×8 world units. A tree can span several
cells. Its native painting retains its own rectangular grid and root position.
The [temperate family](../asset/vegetation/lightloom/forest/family.json)
sets the selection weights for 21 conifers. The [tree catalogue](../art/catalogue.html#trees/conifers)
shows their current canvases and pivots. All 123 drawings use their own
root and cast geometry.
A tree’s cell address and world seed select its crown. Removing a neighbour
leaves the standing silhouettes and their lighting geometry stable.

All plants keep their painted pose, including grass, reeds, crops and aquatic
foliage. The sun projects tree shadows from fitted volumes. The mirror uses
the same stationary painting while the surrounding water moves.

The regional family adds 102 paintings. Tropical forest uses seven tall
broadleaves and 32 smaller crowns. Three of the small crowns carry warm
golden fruit. The shores have twelve palms and six mangroves. Dry woodland
mixes nine mature acacias, six younger forms and eight junipers. Cold forests
draw from twelve mature spruces and ten saplings. A few young spruces
lean into a short left branch. The squat juniper has a similar sloping
crest above a low, spreading crown. Polar islands stay treeless.

On cold and polar islands, cottongrass grows in narrow groups along open
freshwater banks. Mature plants carry two ivory seed heads above the leaves.
The low shoots break up the line where the bank turns.
On polar islands, creeping willow grows slightly farther from fresh water.
Trailing stems, low shoots and upright catkins cast small, separate shadows
among cushion plants and heath. On rocky ground, saxifrage has eight forms.
Thirteen of the sixteen appearance slots are low rosettes or trailing mats.
The taller white clump, pink pair and nodding stem have one slot apiece.
The drawing choice leaves each plant's position and species unchanged.
Temperate currants have a full upright form and a lower cane with a single
hanging fruit cluster. Separate shadow volumes follow the leaves, cane and
fruit, leaving an opening beneath the branch. In dry woodland, sage occupies
these shrub sites. In humid woodland, ginger grows at openings and tropical
ferns grow beneath overlapping crowns and beside water. At the edge of a
rainforest clearing, each plant samples the shade at its own stem.
In boreal clearings, short grass and heath grow around rocks. On stony
ground, low slabs, moss and pebbles take the place of tall seed heads.
Shaded sites carry ferns and dappled sites carry bilberries.
Ferns and moss gather in wet hollows and along the shaded spruce floor.
Each of the five bilberry drawings has shadow volumes fitted to its stems and
leaf clusters. The runner sits lower than the upright shoot.
Young acacias include a compact upright sapling and a wider forked tree.
Mature acacias also have a right-reaching form. Its high bough sits over the
right side of the trunk and a short leaf shelf grows on the left.
Some mature acacias drop a curved brown pod or a small split husk beside the
trunk. Beneath junipers, fallen grey-green sprigs lie among the grass and sage.
In open, well-drained grassland, small patches of two-headed strawflowers
and low buds grow among straw grass and seed heads. Dense shade, wet ground
and worn paths interrupt the flowering patches.
Dry sage grows as a low cushion or an upright sprig, with ochre foliage and
woody stems that use the acacia bark palette. In dry inland hollows more
than five cells from fresh water, short grasses, sage and tussocks form
small curved groups. Reeds still need a suitable bank at their own root,
even when the whole area is marked as wetland.
Dry junipers have sage-grey needles. The low forked juniper shows a gap
between the trunk and its left bough. The upright juniper has a narrow leader.
Five short grass forms grow around taller tussocks and outcrops. A sage
clump has a single central shrub with smaller plants beside it. Dry upper
beaches mix low scrub with pebbles and dune grass. At the same latitude a
wet coast can support the rainforest plants instead. In the shade, leaf
litter and small broadleaves gather around acacias and junipers.
At dappled spruce edges, bilberry bushes, upright shoots and low runners
grow among heath and moss. Around fallen logs the same ground gives way
to mushrooms and fallen needles.
On sheltered tropical mud, broad umbrella mangroves alternate with narrow
forked crowns. The fork opens above the stilt roots. Small sea-purslane
runners grow on spare mud beside seedlings, with a dusty pink bud among the
paired leaves. At the contact with soil the root ends pick up the bark colour.
The live sprites, contact fields and reflections resolve the same
species from latitude, moisture and permanent water-body data. Save a family
such as `art/trees/palm.aseprite` and run `python3 tools/export_art.py trees/palm`.
See the [artist guide](../art/README.md) for slice and pivot conventions.

Use connected leaf clusters and coloured edges. Follow a lit crown from its upper left down into
the branch fork. Along broad sunlit arcs the pen picks up the local leaf
colour. Use the deepest ink underneath and where two branches overlap.
At a diagonal turn, adjacent steps can meet corner to corner. The inside
of the turn takes the leaf-shadow colour so the stroke keeps its weight.
Judge small tips against both meadow and shaded foliage at play zoom.
See [Lospec on line weight and jaggies](https://lospec.com/articles/pixel-art-outlines)
and [its coloured-outline examples](https://lospec.com/articles/pixel-art-outlines-part-2-using-color/).
All 21 temperate conifers retain their own root positions. Keep distinct
material colours for flowers, berries, stones and fallen needles.

Paint the contour in the family itself. Keep the stroke connected between
boughs and protect single-pixel tips. The export copies the finished ink exactly.
For close browser views, Godot captures 44 or 66 cells at 16 pixels per cell.
That leaves a 5% margin on each side of the 40 and 60 cell views. Godot aligns
each capture to the artwork grid and reports the sampled center. The browser
applies the remaining pan in physical display pixels after enlargement, keeping
the original colors intact even between two native pixels.
The viewport raster stays anchored to the world as the camera pans.
Magnified trees and undergrowth read the original source pixels.
Zoomed-out views integrate pigment over the display footprint.
The chart groups planting density into four-cell plots.

Each uninterrupted seedling row uses one quad. Fitted lighting is still
evaluated at each painted pixel.

Warm and cool groups follow the planted roots. The tint leaves bark and
ink alone. A tree keeps its original growing site when its painting changes.

For art reviews, compare several overlapping trees and a clearing at ordinary
play zoom. A lit patch should read as a connected group of leaves. A short
dark line at a bough overlap and a glimpse of warm trunk keep neighboring trees
distinct. The woodland boulders, loose stones and mossy rocks share five stone
pigments. Their broad top facets catch the light and their lower edges pick up
the contour. The visual references are the woodland and shoreline in
[Chrnno's 涂鸦岛 gameplay](https://www.xiaohongshu.com/explore/6ada921b000000002c03ae52)
and the seasonal island compositions in
[birdie's 四季 gallery](https://www.xiaohongshu.com/explore/6ac2c34b000000000d020cdd).

Upright and spreading broadleaves, forked spruce and split-crown acacias
share their species' root rules. Heather can be a flowering cushion, an open
sprig or a trailing stem. The planting pattern turns between stands. In open
woodland, groups of sixteen slots share an orientation along each axis.
The sample shifts one rank every four lanes, so neighbouring groups keep
different silhouettes. For temperate conifers, spruce and acacia, a trunk’s
position within its slot also affects the drawing.

Palms share an orientation over sixteen cells. Their twelve drawings
interleave low fans, upright trees and leaning crowns with equal weights.
Each drawing occupies two of 24 ranks. A full four-by-four planting at
two-cell intervals includes every drawing. In a dense hollow the steps
along both axes keep identical palms more than three cells apart within
the stand. At stand boundaries and in restricted ridge or garden selections,
neighbouring palms can still match.

Dense trees use one cell per slot. A 32×32 stand turns and reflects a
small table of ranks. Each 4×4 square spans the sixteen slots and each
8×8 block visits all 64 quarters. The next block starts at a different
point in the distribution. This separates repeated crowns across block
edges without inspecting neighbours. Ground plants with at least five drawings share
an orientation across sixteen cells. Three or four drawings use stratified
quarters. Paired drawings use an irregular split to avoid alternating rows.

The base slot spans two cells for palms, three for temperate conifers,
four for boreal spruce, six for juniper, eight for acacia and nine for mature
rainforest broadleaves. Upright, broad and forked spruce carry most of the
stand. The two strongly leaning forms appear as accents.

Tropical understorey broadleaves and palms share a height pattern. A
stable rank at each geographic cell competes with the four adjoining
cells. The lowest rank earns a middle crown. The lowest in the surrounding
5×5 cells can grow taller. The other cells carry low crowns. Ranks cross
the longitude seam and ignore which chunks are loaded, so cutting one tree
leaves the surrounding shapes intact.

The catalog groups existing drawings by native height. Broadleaf groups
start at 32 and 43 pixels for middle and tall crowns, palm groups at 25
and 38. Within each group the slot advances every cell to separate
repeated silhouettes. Finite landscape previews and the close camera choose the same drawing
with its original pixels, scale, material and shadow caster.

A harvesting ladder on unpaved ground selects a fruiting crown on the
tropical tree one cell above it. The three small fruit trees share their
existing art, roots, materials and shadow casters. The
original species, saved fixtures and occupation of the cells stay the same.
Buildings and work yards retain priority over fruiting crowns.

Trees beside buildings use a narrow selection up to 32 pixels wide and
24 pixels high, or 32 high for temperate conifers. Exposed ridges and
downs use short trees with room to spread sideways, up to 34 pixels high
or 38 for temperate conifers. Both selections share their source drawings,
roots, materials and shadow geometry.

Regional openings alternate loose groups with small tufts. In boreal
clearings and dry grassland a tuft pairs seed heads with grass and leaves
a gap to one side. Rocky tundra shelters small groups of heath, lichen and
cushion plants. Sparse stony slopes have small lichen outcrops. Deeper
turf carries trailing bearberry, and the wet fringe gives way to heath
and saxifrage inland. If a trail or trunk interrupts a group the remaining
plants keep their places.

On wet tropical islands, shorter broadleaves, young palms and intermediate
canopy trees grow close enough for their crowns to overlap. The largest
trees retain ten cells between trunks. Moisture and canopy gaps vary
the planting across an island. A patch of undergrowth can taper to one side
or curve into a clearing. Where it crosses the rainforest canopy edge,
seedlings favour the opening and ferns and moss occupy the shaded end.
Away from wet banks, flowering shrubs grow at the fringe and give way
to short grass and smaller wildflowers in direct sun.
The compact umbrella broadleaf has an exposed trunk fork beneath a raised
right bough. Gaps open to the edge of a crown let sunlight through.
Enclosed leaf gaps are sealed in the cast silhouette alone.
Mid-sized rainforest trees include a tall left crown with a separate low
right bough. Check disconnected patches against the fitted shadow volumes.
Palm stands mix shorter arched and fan-shaped crowns with taller feather
palms. Every drawing has its own trunk pivot.
New generation profiles record this density. Existing saves reproduce their
original trunk locations when streamed again.

Map coordinates retain eight world units per cell. The orthographic camera
renders two native pixels per world unit at the authored scale. Root registration,
the visible receiver mesh, fitted shadow volumes and ambient contact use the
same presentation transform. New trees accept rectangular canvases with even
widths and an explicit root. The camera elevation is 55 degrees.

Cosmetic ground objects can sit on different native texels within their owning
cell. Paint, contact, shadow and reflection passes all use that seeded root.
Dry woodland and tundra colonies gather in broad patches with exposed ground
between them. In the tundra two shoots flank the first plant, opening a
quarter or three eighths of a turn apart. On stony ground, low companions
stay within one cell of the cluster. On open heath, shoots can trail away.
Each worker samples climate once per source chunk in its
three-by-three neighbourhood. The terrain kernel applies those samples as
it builds material and leaf cover. Exposed rock and scrub follow the same
fertility field as the smaller plants. Overlapping workers use the same
geographic coordinates, including at a latitude boundary.

Fern patches mix low shoots, upright fiddleheads and spreading adult fronds.
The widest drawing spans more than two cells and gets one eighth of the
samples. Each drawing keeps its native pixel grid. Three fitted volumes
follow the leaf clusters in temperate and tropical ferns, leaving light
between the fronds when the sun casts their shadows.

## Ownership

`MeshObjectLibrary` loads only current materials and registers Lightloom trees
and the small woodland/island props. It publishes immutable spawn metadata.
`NativePixelGeometry` builds pixel receivers and closed volume meshes on the
main thread. `MeshObjectBuilder` emits seeded packed transforms on workers.
An object's root chunk owns its complete geometry; the visual halo preserves
objects that overhang a chunk boundary.

`FoliageViewport.RootBatch` retains the planted transforms for each mesh.
The native mesh buffer filters packed roots against the projected artwork
bounds for the painted and mirrored views. It skips the upload when a
camera move leaves the visible subset unchanged. The caster region also extends toward the sun by the height
of the tallest caster in that batch times the sun slope. Rounding this bound
outward reduces rebuilds as the sun moves. The actual light direction and
shadow grid retain their precision. At the horizon all casters remain eligible.
The analytic shadow pass also rejects individual fitted lobes beyond the
receiver bounds. Each lobe's own height and the difference between the
camera and solar slopes bound the possible reach on the ground. The check
is disabled at grazing angles. It leaves the atlas resolution and the
projected sun grid unchanged.

There is no normal-relit predecessor tree constructor or alternate tree mode.
Required C++ kernels are built by `python3 tools/build_native.py`; missing native
functionality is an installation error, rather than a different renderer.

## Lightloom

Trees use one source painting each. Their light-facing shapes are drawn into
the leaf clusters. Sky fill, sun colour and intensity, weather, and shadows from
other objects remain live. The direct and ambient responses use the same source
for live and cached receivers. `LightloomReceiverCache` batches fitted
receiver calculations while the engine sun, shadow map, tint and weather stay
live. `CanopyNeighbours` handles additional occlusion from other roots and
excludes self occlusion. Closed volumes cast attached ground shadows.
Forward+ evaluates the fitted trunk and branch lobes at every native zoom.
Crowns keep their sculpted shadow volumes through every native zoom. Sun
direction selects the light-facing triangles. Cached trees share a single
upright quad. The atlas stores the root, painted bounds and source rectangle
for each drawing.
The silhouette comes from the original texel slots. Empty slots are
transparent and never read lighting. One draw per chunk handles all
eligible species, with a separate subset for shore reflections on dry
ground. Each root keeps the same light receivers in the scene and mirror.
When the cache is unavailable the renderer uses the original pixel quads.
The tree shader averages the painted RGB values before converting them
to linear light. A footprint that crosses a silhouette keeps the centre
texel's ink in the uncovered fraction. This keeps the thin, dark edge
visible as more leaves fit into one screen pixel. Alpha still comes from
the original silhouette. Sun, ambient light and the receiver field all
operate in the same space as before. The canopy handoff test follows one
fixed patch of dense tropical forest through ten zoom and pan poses.

The camera uses three crops near native density. The middle crop keeps
its spare rows so that small reversals around one screen pixel per art
pixel reuse the same targets. The widest crop sets the sampling pitch
for reflections across all three, even when only a smaller crop is drawn.
At two display pixels per painted pixel and above, the final composite
reads one exact texel. Between 1× and 2× the sampling footprint narrows
quadratically. This keeps outlines legible at the first wheel step while
reducing uneven line weights. Minified views keep area sampling.
Only the final display changes. Foliage, shadow and reflection passes all
retain their world coordinates.

Shared receiver and centroid fields retain the full rectangular paintings.
Each centroid's fourth channel numbers the painted pixels in row order from
one. Zero means transparent. Each root stores the start of its own contiguous
run in the chunk's lighting textures. Both the main camera and its mirror
use that same address. Only the last texture row can contain unused slots.
All lighting calculations still use the original coordinates, footprint
neighbours and full precision. The live receiving shader remains the reference
for diagnostic comparisons.
The retired static crown-contact mask is absent from runtime initialization,
chunk payloads and shaders. Ground ambient contact remains `ContactOcclusion`.

Independent overview algorithms live in `tests/reference/` and
are used for parity checks. Production code never imports these references.

## Placement and ground

`WoodlandDistribution` combines gently warped stands, canopy gaps and ground
suitability. Seeded root priorities preserve cross-chunk spacing, overlapping
crowns inside stands, irregular openings and thin woodland edges. Living and
dead tree generation keeps a four-cell water setback, including ponds and
diagonal inlets. Existing saved objects are not repositioned by rendering.
A root selects the same variant for its paint, reflection and shadow.
The temperate meadow and canopy share the palette in `daylight_palette.gdshaderinc`.
Seasonal colour follows the local latitude, moisture and hemisphere. Meadow
and litter warm in autumn, with a gentler shift across open ground. At
close range, groups of ferns and low foliage pick up stronger copper
tones in the same places as broadleaf crowns. The field is sampled at
each root. Evergreens and
bark keep their pigment. The native view applies the seasonal ground
palette before snow. The effect fades at the equator.
Short grass uses a height multiplier of 0.72 before regional scaling. A blade samples
the sun at its raised height up to a horizontal displacement of one tuft
width. This keeps the lit fringe close to the edge of a long shadow. The native generator orders broad tufts first, then
finer blades in seeded groups. Roots and projected tips must fit the authored
grass mask. This keeps green bars off the
sand. As the camera pulls back, a shorter prefix draws without replacing
the buffer.
`IslandGround`, `WoodlandDetails` and `IslandDetails` place
habitat-specific ground accents and sparse small props. Woodland, shore and regional details use registered native canvases from 8 to
40 pixels. Rainforest clearings carry occasional ginger among fern and seedlings.
Dry stands collect tussocks and sage, boreal stands carry heath and conifer
litter, and tundra cushions gather around rock with pockets of saxifrage.

Small isolated deposits anchor loose stones. A two-cell outcrop can pair
chips with a larger rock. Damp soil under the canopy can support a fern
or moss. On isolated deposits, the visible soil follows the planted foot
at native resolution, including across chunk seams.

Simple props use translation-only chunk batches. Contiguous row spans
share geometry when the motion across the row is linear. The fragment
shader reads each covered texel's original pigment and fitted normal.
Hanging cloth keeps per-pixel corners so the posts remain fixed. For thin
upright fixtures the offline baker joins identical runs of ink into narrow
boxes in the shared shadow batch. This lets sun reach through a gate, the
fork of a weather vane and the space below a clothesline. The painted relief
still supplies normals. A single light probe envelope encloses the cutout
so its own crossbars cannot shade it as the camera moves. On snowy
days the source silhouette limits accumulation on sheltered front faces.
The shader checks the sunlight path through the plant and its neighbours at
the visible sample. At wide zoom this skips lighting work for tiny covered
leaves while preserving the native outline, ground contact and reflection.

Authored mud cells keep their terrain identity, elevation and bank geometry.
Their upper surface uses wet meadow or connected canopy litter, with bare damp
soil restricted to pond margins and occasional one- or two-cell scuffs. The
same categorical palette and painted corner masks serve native and wide views.
Habitat paint covers the mud border's accent pixels as well as its base fill,
and uses its own broad relief. Wet meadow and bare damp soil use the original
mud pixel pattern at full strength: the same seeded strokes, compact clods,
pigment offsets and sun-responsive facets. The pattern is applied after the
habitat base paint, while the old painted border flecks remain covered.
Shore debris forms short, interrupted groups along the local waterline tangent.
Sandy beaches retain shells, seaweed and driftwood; rocky details stay on rocky
land margins, and moss also gathers around broken masonry.

## Wide views

When navigating the streamed ocean, zooming out to 200 cells across fades
gameplay directly into the nautical chart. Zooming back inside 188 cells
restores the native scene. The 240 ms handoff keeps the two cameras aligned
to the same world cells. Close chart sheets use the server's surveyed
coast and elevation, four-cell plots of sand and planting density, and
one-cell plans of paths, floors, walls and roofs. They skip sprite readback,
individual tree stamps, furniture, crown shadows and walking-view stencils.
The same chart covers exposed edges while a finer survey is in flight.

Village snapshots stay in native detail while they fit the chunk budget.
Larger finite worlds and the editor use the same chart, with a gradual blend
based on screen scale and available chunks. Broad surveys summarize districts
by wall, floor and road coverage.

Chart workers read snapshots of terrain and objects. The renderer warms a
400-cell sheet and retains up to six completed sheets with a combined 32 MiB
limit on architectural data. Hidden detail and reflection viewports stop
rendering once the chart takes over.

## Validation

Use the registered tests, with Forward+ for visual checks:

```sh
python3 tools/validate.py --tests tree_asset_test overview_raster_test
python3 tools/validate.py --visual-only --visual-tests tree_paint_render_test lightloom_game_test landscape_overview_test chart_zoom_test landscape_transition_test weather_render_test zoom_shadow_stability_test
python3 tools/preview.py
```

The maintained preview uses the actual `WorldRenderer`. Diagnostics and renders
are generated under `builds/validation/` and `builds/preview/`.
