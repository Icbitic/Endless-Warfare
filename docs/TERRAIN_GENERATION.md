# Terrain generation

The runtime world uses signed coordinates across a continuous ocean. The current
generator is version **54**. Each manifest pins the seed, complete profile and
built-in content fingerprint. The standalone launcher preserves an incompatible
save and reports a startup error. Development resets are separate. Within a
supported manifest the settlement layout selects the baseline that generated
the island before any player edits.

## Island identity goal

Give every island a character a player can remember, and make a walk across
it reveal different places. A new seed should change what there is to discover
as well as the outline of the coast. Trees, forest and a village alone do
little to distinguish two islands in the same climate.

A single island can contain several distinct regions. On a large island,
a reed-fringed lowland, a belt of closed forest and an exposed stone ridge
might each fill several screens. Let relief, drainage and exposure decide
where regions settle. Give each one a characteristic ground surface, plant
community and rhythm of open and sheltered space. Let their edges mingle.
Keep the local climate believable and let small islands stay simple.

First check a whole island with the buildings and landmark props hidden.
A player should still be able to pick out its different regions. Then place
landmarks, paths and traces of use where those regions would support them.
Look for distinct views at walking scale inside the same latitude band, and
avoid a fixed list of regions that repeats on every island.

Start with the land. A sheltered bay might lead past abandoned salt pans to
a broken sluice. On another island, a chain of ponds might end in a reed bed
beside a disused drying rack. A windward headland can stay wild. Give places
a relationship through water, shelter, geology or traces of a past use.
Vary which features are present, how they cluster and what survives. Leave
quiet stretches between discoveries and let some islands be uninhabited.

Judge new work by comparing several seeds **in the same biome**, then walking
from shore to interior and back by another route. The player should be able
to describe which island they visited, how its parts differ and what they
found away from town. Check that distinctive features read at map and walking
scale, hold up in motion and make sense through weather and seasons. Keep
the 16-pixel grid, restrained palettes, clear silhouettes and stable shadows.
Preserve existing worlds and construction. Measure travel and frame time on
the standalone game against the 60 FPS target.

## Geographic hierarchy

`WorldRegionPlanner` indexes geographic regions on a 24,576-cell planning lattice. Seeded anchors jitter by up to 6,000 cells; local priority thinning keeps accepted archipelagos at least 18,000 cells apart. Each landscape has bounded 6,400-cell support, leaving at least 5,200 cells between supports. Anchor queries are cheap and reject nonintersecting sites before any elevation is built. Planning returns typed `WorldRegionPlan` descriptors without building elevation. `WorldRegions` dispatches through a small built-in provider table and retains at most 16 completed regional fields. `ArchipelagoGenerator` is the current provider; `ArchipelagoAtlas` is its island-only view for domain and home discovery. Additional region kinds belong to this same planning grid and must have bounded influence. No fishing-ground generator is implemented.

The native regional generator creates a shared signed landscape first. Four geographic families (drowned highlands, volcanic arcs, skerry labyrinths and lagoon provinces) combine with four compositions (an open inner sea, two unequal provinces, a fading frontier and irregular branching groups). Curved ridges, uneven breadth and height, shared domain warping, sinuous erosion, warped fractures, lagoon basins and explicit deep crossings shape this landscape. The rules have continuously varying parameters, orientation and unequal branches. These are stylized geographic approximations, not a tectonic or hydraulic simulation.

Erosion cuts channels into the shared height field before checking sea level.
Rock resistance varies along each cut, so reaches of the same channel can
narrow, widen and form points and coves. `ocean_coast_complexity` controls
erosion detail. The nautical chart follows the retained land and seabed
from this same generator. A rejected rise below a sea lane stays underwater
at every zoom.

Sea level discovers connected island components on a globally anchored 16-tile lattice. No independent island uplift or random oval island pockets remain. Fine coastline detail also samples the same regional field. The island scale changes fracture spacing within the regional landscape; it does not compress ocean travel distances. Components with at least 6,500 coarse land tiles and a useful interior become claimable islands. Smaller or narrow landforms remain unclaimable islets. Wider flooded fractures create natural passages. A deterministic largest-first selection enforces a 96-tile water passage between substantial islands, allowing a further 48 tiles for interpolation, detail and smoothing. A conflicting substantial component is rejected whole, never clipped at chunk borders. Oversized components are also lowered below sea level before publication. Complete sampling batches are capped at 961 by 961 tiles. Substantial islands reserve conservative chunks following their actual coast, rather than their square sampling rectangle. Their reservations cannot overlap. Islets neither compete for this spacing nor reserve chunks; they may share a chunk with another landmass.

`arch.landforms` contains all rendered terrain recipes; `arch.islands` contains only substantial domain islands. Terrain `code` indexes a packed feature-identity lattice. Independent `domain_code` indexes domain islands, with zero for islets. Recipes have stable IDs, bounds, seeds, orientations and geographic roles. Islets are omitted from home candidates and inherit the island or far-ocean domain already covering their chunk. Gateways plan home candidates in bounded pages of a deterministic square spiral; PostgreSQL persists the exhausted-page cursor and unique player/island claims. New players can be placed in further archipelagos without generating intervening ocean or scanning every previous claim.

`DomainAtlas` assigns every 32×32 chunk permanently. A bounded 32-entry anchor-neighborhood cache avoids repeating seed hashes for nearby ownership lookups. Substantial coast reservations cannot overlap. Islets never seed domain ownership or the coastal envelope, including when they share a substantial island's chunk. `DomainEnvelope` builds the shared local-water envelope independently of ownership. Final substantial-island silhouettes provide a guaranteed 192-tile shore belt. Islets remain physical terrain and affect seabed samples, but create no shore belt of their own. Regional seabed samples at chunk centers are overlaid with the same finished island heights used by streamed terrain, including submerged slopes and pool bottoms. Water depths are clamped at zero over land, then smoothed with a padded 5×5 box average. Shelf waters extend the belt when `(distance_to_shore / 768)^2 + (depth / 300)^2 <= 1`. The depth is a native generation unit; it is not a nautical measurement. This soft depth-and-distance rule follows shelves without giving an arbitrarily long shallow ridge unlimited territory.

Circular closing with a 384-tile radius smooths each connected coastal/shelf group separately and suppresses narrow ocean incursions within it. It does not globally bridge independent groups across deep water. Enclosed waters stay island-owned even when deep. Detached shelf patches with no cardinal connection to an island footprint are discarded. The cleanup converges before ownership is published. Sheltered water can exceed the coastal/shelf target. Outlying islands can retain compact, separate coastal domains, with far-ocean domains between them and the main shelf.

`DomainPartition` assigns this envelope through native deterministic best-first growth from every reserved footprint, ordered by squared straight-line distance to actual reserved chunks. The nearest source propagates with each candidate; overlapping sample rectangles never influence ownership. Every new chunk attaches through a cardinal same-owner neighbor, guaranteeing one connected domain per island. One rule serves interior and exterior islands. All geometric work uses local chunk coordinates, including distant signed addresses. Work-buffer rectangles do not determine coastlines or territory borders.

Servers discover cold regional fields and build water partitions through `DomainPlanningService` on bounded workers. Discovery publishes recipes first and releases reserved land requests before water partitioning finishes. Already known reservations route immediately while their water plans warm in the background. Concurrent requests share an archipelago job; publication, cache eviction and callbacks run on the server thread. Queue overload returns a retryable failure. Neither field discovery nor a cold water plan blocks socket polling or host heartbeats. Gateways discover home-candidate pages through `HomePlanningService`, with coalesced jobs, bounded admission and a four-page cache. Empty geographic pages remain valid and advance claim discovery; queue overload is a separate retryable result. Completed plans use the atlas's 32-entry LRU cache and indexed water ownership reads.

Coastal requests can also finish before the full water survey. The finished
coast guarantees a six-chunk belt. Within that belt a run of neighbouring
chunks can prove which reservation wins. A tie between two sources on the
same island leaves the identity of the winning source uncertain. Its reach
at the next cardinal neighbour grows by at most one chunk. The planner
continues only if every competing reservation lies beyond that distance.
Disputed claims still wait for the full partition. `domain_planning_test`
compares the early answers with native growth in both shallow and deep water.

Water outside the depth-guided envelope uses regular 32×32-chunk ocean domains. Archipelagos are independent. Domain identity and boundaries are independent of exploration order and physical host placement. Regional discovery, finished geometry and terrain/domain height composition share one production pipeline.

## Height and depth

Built-in providers implement `generate(plan, world_seed, profile)`. A region can contain spatial metadata without changing terrain. Providers that change geography publish the native field buffers (`field_origin`, `field_size`, `elevation`, `field_features`, `center`, `reach`, `seed`) and optional landform recipes; `WorldEnvironmentSampler` composes only these physical fields. Adding a region kind means defining its planning selection and seed namespace, then registering its provider in `WorldRegions.PROVIDERS`. It does not require another terrain-loading or actor-ownership pipeline.

`native/src/geography.cpp` owns regional landscape construction, island discovery and the shared `OceanField` sampler. Integer lattice hashes, broad ocean basins, submarine ridges and trenches provide the deep-ocean background. Regional fields transition to that background inside their bounded support. Each sampling thread keeps the last four lattice corners for each of the seven seabed layers. For each 512-cell bin, ridge distances at its centre plus or minus the half diagonal bound the distance anywhere inside. Taper and elevation bounds retain all segments that might affect support or uplift, in their original order. A wider bound covers the coordinate warp, so deep ocean can skip both warp lookups without changing the seabed. Lagoons can still use ridges beyond the usual 3.5-width limit. A globally anchored 16-cell interpolation lattice makes sampling independent of request boundaries, including distant negative coordinates. Noise uses local regional coordinates to preserve precision. Elevation and terrain identity together use about 5.2 MB per field; it is generated only for intersecting/explored archipelagos, never for the intervening world.

`TerrainKernel.elevation_grid` samples the signed field. `seabed_grid` provides its water-only baseline, and `island_grid` extracts a complete landform from the same heights using terrain identity, independently of chunk ownership. `feature_grid` batches the same warped terrain identity for diagnostics; it does not own submerged water. `IslandGeometry` refines connected land, preserves usable interiors and adds enclosed pools. Its shared cache retains at most 4,000,000 height cells with their masks/topology and precomputed land-chunk footprints. Domain allocation reuses these footprints rather than rescanning every island tile. Native batches in `native/src/landscape.cpp` identify land and exterior ocean, then reconcile finished coast depths with a linear-time octile transform. An eight-cell centred survey of the original elevation gradient varies the shore profile: gentle shelves stay shallow, steep banks deepen sooner. The profile starts half a cell from land centres and meets the regional seabed at its sampling perimeter. No chunk-boundary coastline trimming remains. Finished land and enclosed water own their complete footprint. Composition starts with zero exclusive owners and resolves them from the finished exterior-ocean masks. Open-water slopes always combine with the regional seabed by their shallowest height, regardless of coarse island IDs or traversal order. This avoids ID-shaped depth steps while protecting land and whole pools. `WorldEnvironmentSampler` runs the same native `compose_island_grid` for streamed terrain, domain bathymetry and geographic charts.

`native/src/terrain.cpp` owns bounded sampling batches, shore distances and connected territory growth. Height and coastal-depth batches are capped at 1,048,576 cells; land connectivity and exterior-ocean scans also serve handcrafted test buffers up to 4096×4096. Scratch buffers and noise objects belong to each request. These batches have no duplicate GDScript implementations. `IslandTerrainGenerator`, domain allocation and the authoring sampler share finished geometry; decoration runs only when terrain is requested.

Depth is in game world units, not calibrated metres. It is available through `depth X Y` and diagnostic previews. The [water presentation](WATER_RENDERING.md) uses depth for categorical seabed tiles and shallow-water colour. Jess-style animated noise and a tile-shaped shore wash provide the waves; physical-wave shoaling/exposure calculations have been removed. Enclosed water carries pond identity through cached and streamed chunks. Ship draft, diving and underwater gameplay are not implemented.

## Cache and worker ownership

`GenerationCache` provides bounded LRU retention and coalesces simultaneous misses by key. The first caller builds inline on its worker; other callers share that completion. Builders never run under the cache mutex. Clearing a cache advances its publication epoch, preventing earlier in-flight work from repopulating it; existing waiters still finish. Oversized results are delivered without retention. Failures are not retained. There are no scene nodes or mutable world objects in these caches.

Regional recipe containers and finished geometry containers are recursively read-only. Their packed buffers are read-only by contract inside the generation layer. `IslandGeometry.generate` duplicates writable buffers into a fresh decoration context. `OceanTerrain` retains at most 1,500,000 decorated height cells as frozen data-only baselines. Streaming intersects source and destination chunks once per block. Islands that contribute only submerged slopes keep their depth contribution and skip decoration. Authoring tools can still reconstruct a complete mutable island. A caller's edits cannot corrupt another request's baseline. Cache limits count retained samples/fields, not total process RSS; active requests and atlas references also retain their working data.

Geometry keys include every input that changes finishing, while decoration-only settings do not invalidate geometry. Stage seed namespaces remain independent. Cache residency, thread scheduling and query order cannot change the generated world. Provider registration is built-in code; there is no mod or compatibility registry.

## Landscape and decoration

Long-term geographical climate controls island ecology independently of current
weather. Latitude bands in both hemispheres cover equatorial (0–15°),
subtropical (15–35°), temperate (35–55°), cold/subpolar (55–70°), and polar
(70–90°) regions. Rainfall and maritime temperature variation distinguish dry
scrub from wetter subtropical woodland. The equator wraps horizontally; the
north/south extent reaches the poles. Local solar time depends on longitude.

Temperate woods have green conifers with several crown widths, heights and
leader shapes. Wet tropical islands mix understorey trees, occasional large
crowns, palms and shoreline mangroves. Acacias and junipers mark drier
country. Cold forests thin toward the treeline. A tree occupies one root
cell and keeps its drawing as chunks stream in. Wind moves the crown.
Sunlight determines the shape and direction of its shadow.

Woodland and meadow use groups of plants. Sheltered tree bases can carry ferns,
moss, redcurrants, fungi and fallen wood. Glades and path edges carry short
grass, flowers and clover, with space between groups. Wet pockets favour reeds.
Gravel, shells and driftwood follow the appropriate banks. Ruin fragments use
the structure footprint and its margins. Each root belongs to one chunk and the
neighbourhood uses absolute world coordinates, so groups continue across chunk
boundaries. All of these details use the native density of sixteen pixels per
one-metre cell.

The island overview rebuilds loaded habitat using the native snapshot's climate
enabled state, geographic offset, climate seed and finite bounds. Both summary
cache levels include those dependencies. Decorated unloaded islands pass their
own geographic origin to the same habitat builder; very distant stand proxies
remain coarse approximations. Native terrain and the overview share regional
material swatches, applied before lighting and weather. During the zoom overlap,
the native surface stencil marks grass and mud as habitat receivers while keeping
authored masonry and coast pixels distinct. Flat atlas grass cannot overwrite a
regional rock or gravel field, and the regional palette is not tinted twice.

The client caches the regional chart at strides 64 through 1024 under
`user://charts`. Each wrapped region has one replaceable file. The format,
terrain version, seed and shape settings must match. A missing or damaged
entry is rebuilt from the elevation field. The cache never feeds generation
or changes a save. Local play surveys the complete band at startup. It
keeps three full charts at strides 256, 512 and 1024 ready before the
camera opens. A distant jump has a continuous chart under it immediately.
Finer surveys replace it as complete views. A partial chart never covers
part of the screen while the rest shows a different sea or ice layer.


Ground details use native pixel drawings on several canvas sizes. Their
slice pivots place objects of different sizes on the same 16-pixel ground
grid. Fitted geometry supplies cast shadows and weather receivers. The
[family sheets](../art/README.md) export at their painted resolution.
Saved drafts can be previewed separately from published drawings.

The native elevation sampler uses bounded monotone Hermite curves over the
regional 16-tile lattice. Shared tangents remove the abrupt slope changes of
straight interpolation, giving shore contours smoother coves and headlands.
The coarse interpolation stays within its four enclosing heights and preserves
lattice samples exactly, so curving a submerged channel cannot invent an island.
The sampler retains only one patch of four horizontal cubic coefficients and
reuses it during dense scans. Region queries include the two-sample stencil
margin. The curved field is sampled before land masking and coastal-depth
finishing, so streamed terrain, domain bathymetry and charts receive the same
coast.

Fine coastal detail resamples this field at a bounded curved coordinate, moving
elevation and terrain identity together. This lets headlands cross coarse
identity aprons without cutting their outward bends into straight grid edges.
Two scales of detail prevent a broad bend from cancelling the original contour
into a long flat run. The displacement is at most twelve tiles per axis. Only
patches neighboring a sea-level crossing participate; analytic cubic derivatives set a distance-based
fade between 10 and 22 cells from the coast. An absolute height cutoff would
freeze steep banks into straight lines, so steep and gentle coasts use the same
horizontal rule. The same warp continues below water.
Substantial islands reserve a 32-tile apron around each coarse positive sample,
covering interpolation, warp and smoothing. Recipes add 64 tiles of sampling
padding, leaving at least a full chunk of natural border water. Landscape
finishing never cuts coasts to a proportional rectangular margin. Global
coordinates remain integers; only local offsets use floats, retaining tile
precision at distant signed addresses.

Accepted islands and islets retain their nearshore depth field. Beyond a
32-tile apron, unsupported submerged peaks gradually acquire additional depth,
reaching at least 64 depth units at 96 tiles from retained land samples. A
quadrature combination preserves underwater relief without leaving almost
exposed phantom islands where candidate landforms were rejected. The correction
fades out below 128 depth units, leaving the deep-ocean background unchanged.

`coast_profile_grid` then weathers the finished island's signed relief on both
sides of the waterline. The nearest six cells retain one quarter of the regional
height; the profile smoothly rejoins the interior and offshore relief by fourteen
cells. Moderate slopes become low banks while sufficiently abrupt headlands
remain steep. Signs, island outlines and interior elevations are preserved.
Both beaches and rendered grass/mud banks survey this same finished field.

The island pipeline uses independent stage seeds and a strict `TerrainGenerationProfile`:

- Landscape refinement preserves usable connected interiors and adds enclosed pools. Recipe padding keeps land away from sampling edges without clipping it.
- Soil uses slope, habitat and water proximity to place restrained wet banks and muddy pockets. Mud is a natural ground material, separate from paths.
- Beaches use one `SAND` ground material. `ShoreProfile` surveys the shared finished elevation/depth up to six cells offshore: beaches need a small waterline drop, shallow nearshore water and a gentle shelf. Rendering uses the same rule for low grass/mud banks, so a shallow shelf below a raised headland cannot create a beach. A broad field selects substantial stretches; a separate width field and habitat shelter vary their breadth between three and six cells. Geometry adjusts breadth after admission rather than multiplying several rejection scores. Native distance to raised/protected headlands tapers widths before rasterization. The native `shore_band` then unions bounded, coast-attached discs. Overlap closes narrow grass interruptions, and ends taper into arcs without clipping coastal pixels and stranding sand behind a cliff. A minimum seed radius suppresses tiny strands. Pools retain an unsanded buffer, and the starting clearing remains protected. Materials never change the island's land/water mask. Wetness belongs to the water renderer, not a second terrain ID.
- Vegetation samples an island-wide woodland intensity field (`WoodlandDistribution`): broad forest and smaller stand noise are gently domain-warped, then a separate field opens irregular canopy gaps. Smooth density transitions create fuller interiors, broken edges and occasional meadow trees, without fixed group sizes or circular clearings. Ground suitability reduces both stand extent and candidate density; ordinary woodland remains sparser on mud. Eligible roots compete in seeded priority order, applying only the profile minimum `tree_spacing` (default 2.5, permitted 1.0–8.0). Only accepted roots reserve space, so increasing spacing prunes the same eligible proposals. A four-cell water setback excludes live and dead trees from ocean and freshwater banks; a circular footprint check covers diagonal inlets that the habitat's four-neighbour distances approximate. The complete island is planted before chunk publication, preserving cross-chunk spacing. Existing trunks, structure footprints, starting clearings, independent bush placement and one-cell ownership remain intact.
- A single settlement plan governs each inhabited island. Camps stay small. Abandoned sites have worn edges, fenced yards and open entrances. Larger settlements have rooms, working yards and connecting streets.
- One-cell paths connect reachable sites on the same landmass. A planner builds one terrain cost field per island with multiple destinations. Zero excludes a cell, a negative cost reserves it for an entrance, and a positive cost admits a road. Direct curves, detours and shortcuts share that field. The native kernel fills each search rectangle, then the planner discounts existing roads and blocks junctions that would widen the path. Godot’s cardinal A* still chooses detours. A failed connection leaves both shores untouched. Bridge assets remain available for manual placement.

`TerrainGenerationContext`, `TerrainHabitat` and the decoration passes remain isolated GDScript worker code. The C++ kernel handles seabed/island heights, height-to-land masking, scan-order-independent eight-neighbor smoothing, connected-land height finishing, topology and coast-depth batches. Pool RNG and decoration remain isolated GDScript stages. Tests and previews use `tools/fixtures/island_fixture.gd` to select complete production islands. Small handcrafted buffers remain useful for isolated road and renderer tests; they contain no alternate world-generation rules. Terrain meshes, foliage and shadows are presentation only.

Ruin floor wear concentrates near collapsed masonry and missing paving, with
seeded sections and very few cracks in protected room interiors. Wear consumes
the existing random draw per floor cell, preserving building footprints and
later planting. `FloorOverlayAtlas` retains the original floor pigments, full
contrast, fissures and alpha while compiling native corner coverage. No colour
correction or desaturation is applied. Floor coverage still stops at walls.

### Regions within an island

Climate determines what can grow. On surveyed islands, `island_districts.hpp`
combines elevation, fresh water, sea exposure and shelter with continuous
fields at several scales. It samples geographic cells across the longitude
seam. The boundaries can run through a whole group of chunks. The ordinary
ground between stronger regions keeps its local plants and soil.

| Region | What to look for |
| --- | --- |
| Fen | Reeds, damp ground and pockets of deeper leaf litter under trees |
| Ridge | Exposed rock, low crowns and wooded folds across the slope |
| Downs | Open grass, golden patches and scattered small trees |
| Grove | Denser stands, scrub, fallen wood and sheltered undergrowth |
| Strand | Gravel shelves and windswept grass above the beach |

The same rock field places sandstone, limestone and volcanic outcrops. A
sandstone cap can rise over ochre scree. Fossils can crop out on a limestone
shelf. Sparsely placed stone groups and windfalls compete with nearby groups
of the same kind. Chips gather at the foot of ledges and fungi grow near fallen timber.

A freshwater lake changes the actual land mask. The generator samples
elevations on four sides of each candidate, favors low ground with a
raised rim and aligns the lake with the local contour. A single flood
from the source follows the slope and a seeded bend. Each step occupies a
2×2 patch, so narrow reaches can still fit the painted shore turns. The
first patch needs a dry disk. Each new patch checks just the leading
strip of its two-cell bank. If a bank would hit another body of water or
the start reserve, the entire candidate is discarded before any terrain
is changed. The survey and the detailed view share the finished depths.

A wellspring or travertine ledge starts with a pool on its near side.
Where the ground slopes gently toward a pond within four cells, a shallow
inlet can open between them. A rise, a structure or a path can block the
outlet. The ocean is never an outlet. These pools affect the surface paint.
Existing water cells, elevation, navigation and saved fixtures stay intact.

The two banks share a native mask even across a chunk boundary. The walking
renderer reads the same depth, lighting, ice and reflection model as a pond.
It records a downstream travel phase for small glints in the interior.
The current can move while its banks and cast shadows stay still.

The closest chart levels keep each 32×32-cell chunk’s material indices
and local palette alongside the 8×8 overview. More distant levels aggregate
colour, canopy cover and response to seasonal light. The map uses the
settlement layer when reconstructing a chunk so that the lanes through
a village follow the same route at walking and chart scales.

In a finite island preview, the seaward shelf blends into deep water
beyond fourteen cells from shore. The transition follows distance from
land and leaves inland pools alone. Only the rendered depths change.
The open ocean keeps its surveyed seabed.

The final `discoveries` pass picks stops across the entire landmass. It
favours an unvisited district and reserves space around settlements,
tideline features and earlier stops. A sequence of related objects can
suggest a journey. A mapping party might leave a survey tripod, a tent and
a fallen signal post. Some islands have only natural features. The pass runs
after planting and roofs, leaves smaller islets alone and records scenery
in the existing decoration data. Player construction takes precedence.

The generator uses one set of rules for all new islands. Contour-following
lakes, regional planting, landmarks and compact work groups share the same
island plan. Under geographical climate, openings break up wet equatorial
and subtropical stands. Trees can grow close together inside a stand.
Climate and `rainforest_density` control the strength of these openings.
Choosing a drawing for a tree leaves the saved planting plan intact.

On new islands, a harvest stop needs a tropical tree above the ladder and
an open approach for the basket. Where the orchard has no suitable tree,
the site can hold a natural landmark. Water stops, wells and woodcutting
sites keep small tools by the main fixture. A full cart needs more space.
Portable baskets and basins leave the original ground cover visible.

`island_regions_test` checks the ground before props, repeat visits, the
longitude seam, root spacing, canopy variety, player construction and
the join between adjacent ground textures.

### Regional settlements

Regional trades include indigo yards
near the equator, fruit presses in the subtropics, temperate mill courts
and cold-weather timber posts. Relay stations serve dry and temperate
routes. Storm watches face the coast on cold and polar islands. A settlement
has working areas as well as rooms. Logs, a saw, a bench and stacked boards
mark successive stages of a timber yard. At an indigo yard, vats sit near
the well and cloth hangs beside the market.

Buildings reserve an entrance and a clear aisle. Cottages
in nine trading and craft villages have a transverse bed on the back wall
and a street-side work area with supplies from the local trade. A weaver
lights the cloth bench and the fruit press keeps a lamp by its ledger.
The adjoining store stays dark. Only objects with a flame provide light.

[SettlementNetwork](../core/generation/settlement_network.gd)
uses a single seeded choice per habitable island. At default density the
following are requests before checking terrain, with islets left wild.

| Initial choice outside the polar regions | Share | Placement |
| --- | ---: | --- |
| Wild | 10.5% | Natural features only |
| Field camp | 59.5% | One open shelter and equipment for a specific task |
| Abandoned | 8% | A lone ruin or derelict complex |
| Working yard | 10% | A homestead or workshop |
| Village or market | 12% | A village, with room to try additional districts on larger islands |

The polar selection favours wilderness, camps and small stations. An open
camp has no generated wall, road, roof or second expedition. Shore camps
face the sea. A camp can still have natural springs, rocky outcrops or
a grove nearby. A smaller site can stand in for a larger one if space is
tight. Housing and industry keep clear of water and the starting area.

[Market streets](../core/generation/market_streets.gd) build the centre from
a local trade, an inn and their neighbours. Shops can share walls or have
a rear room with a clear aisle to the street. Small homes fill available
frontage. The road widens to two or three cells in front of the stalls.
The sides follow their respective shop doors and return to one cell
at a gate. Household yards attach to a side lane. A shared pump or bell
can close a service court. Nearby housing, crafts and gardens use the
same street material. Each district connects through a real entrance.
Vegetable beds and stock use the existing decoration layer.

The distinction between a settlement programme and its individual pieces
comes from the [Modern Village](https://github.com/EvilEyeGuy/CustomBaseFramework-Mod/blob/291a08b/1.6/Defs/CustomBaseFramework/PlanDefs/CBF_Plan_ModernVillage.xml)
and [Market Town](https://github.com/EvilEyeGuy/CustomBaseFramework-Mod/blob/291a08b/1.6/Mods/MedievalOverhaul/Defs/CustomBaseFramework/PlanDefs/CBF_Plan_MarketTown_New.xml)
plans and the [Custom Base Framework settlement guide](https://github.com/EvilEyeGuy/CustomBaseFramework-Mod/blob/291a08b/Wiki/pages/Modding-Settlements.html).
This project supplies its own layouts, furniture, artwork and placement
rules. The generator runs inside the existing island worker and needs no
external mod data.

At the edge of a settlement, tracks break into staggered patches of wear.
A clear landing keeps its approach to the sand. Long streets have a lighter
strip between the wheel tracks. Foot traffic wears it away at crossings
and on narrow paths. Snow stays packed on roads past the last buildings.
These marks continue across chunk edges and leave road connectivity unchanged.

Generator version 55 replaces earlier elevation, planting and settlement
layouts. The local development launcher can start a new world after an
explicit manifest mismatch. The packaged game reports the mismatch and
leaves existing data alone.

Cultivated soil and functional crops remain available for player construction.
Garden scenery leaves those gameplay layers clear.

## Dynamic loading

The gateway resolves geographic ownership once. Authenticated internal routing carries the selected domain and ownership epoch to the simulation host; host leases/epochs and construction permissions remain independently checked by native storage. Hosts allocate no domain or home planning service, so terrain generation does not wait for a duplicate shelf partition.

`TerrainService` coalesces requests by 32×32 chunk, uses the host’s `GenerationBudget` and caches at most 1,024 generated chunks. Admission is capped at 256 waiting callers, including callers coalesced onto the same chunk. A cold start dispatches one chunk first to populate the shared caches. A warm dispatch takes up to three adjacent queue entries within two chunks of the first, sharing available work across the existing worker slots. Each result, cache entry and caller retains its own chunk coordinate. Cache hits refresh recency. Shutdown resolves pending callers and releases admission. Geometry and frozen decoration are shared per island, without copying whole islands or generating a 512×512 region for a single requested chunk. SQL stores sparse authoritative edits separately and overlays chunk-indexed edits on the regenerated baseline.

`ChunkInterest` provides one ordered list for networking and meshes. Current viewport chunks come first, followed by a corridor toward predicted travel, with a complete neighbour halo for every admitted mesh. Demand is bounded to 160 chunks, with 16 concurrent network requests and a 192-chunk cache. Requests have unique identities; cancellation is checked before and after planning and routing. Obsolete queued planning frees admission without running, and late replies cannot overwrite a newer request. Failed chunks back off individually. Recent inactive snapshots and meshes remain cached for short return pans; eviction is bounded. Renderer prefetch leaves a quarter of its cache available for backtracking whenever viewport size permits.

Mesh jobs check cancellation between stages. Completed CPU jobs leave the worker count immediately and wait in a bounded, priority-ordered GPU upload queue. Identical snapshot refreshes update metadata without rebuilding nine neighbours. Terrain residency does not determine simulation ownership or require allocating the intervening ocean.

## Validation and previews

`generation_cache_test`, `world_regions_test`, `terrain_service_test`, `generation_test`, `geography_test`, `islet_test`, `infinite_ocean_test`, `bathymetry_test`, `soil_test`, `vegetation_test`, `beaches_test`, `water_test`, `domain_test`, `domain_planning_test` and `home_planning_test` cover deterministic recipes, useful land, islands/pools, finished depth and decoration seams, habitat, separate coastal groups, bounded asynchronous planning and signed distant addresses. Vegetation checks distinguish habitat eligibility from the spaced population; they verify minimum root distance, accepted-neighbour suppression, chunk seams and existing trunks. `tools/test_cluster.py` tests responsive cold planning, streamed authoritative terrain and production-client travel/reconnection. `ocean_render_test` checks visible coverage, floating-origin pixels and restored authored water when effects are disabled. `water_render_test` covers waves, reflections, sand wash and precise rebasing at a shoreline.

Run `python3 tools/validate.py --visual` for the current complete suite. Diagnostic tools include `tools/preview/ocean_atlas_preview.gd`, `tools/preview/bathymetry_preview.gd`, `tools/preview/soil_preview.gd`, `tools/preview/vegetation_preview.gd` and `tools/preview/beach_preview.gd`. They explicitly materialize local fixtures and use the production renderer; they do not create player saves or another simulation authority.

`python3 tools/domain_partition_preview.py --seed 12345` exports an 80,000×50,000-tile simulation partition chart, an automatically sized starting-archipelago detail and a depth/domain comparison and an archipelago shape gallery to `builds/domain-map/`. It requires NumPy, Pillow and Matplotlib. Godot samples the production `DomainAtlas.domain_for_chunk` for every chunk around each archipelago; the Python renderer composes these with the regular far-ocean blocks. The bathymetry panel uses the same smoothed finished heights as the envelope. `--reuse` redraws a matching existing export. `--compare PATH` adds full-map and three-region comparisons against an earlier export with the same seed and island layout. Godot script errors fail the export even if its process exits successfully. The images identify geographic domains, independently of claims, active actors and physical hosts. Land silhouettes include the final coast and pools; borders represent actual domain ownership. This read-only tool starts no servers and writes no player saves.

`tools/preview/ocean_atlas_preview.gd -- PATH SEED --gallery-only` renders six finished archipelago shapes without starting a world or servers. It requires a native renderer and exports `archipelago-gallery.png` plus `gallery.json`, including actual land area and recipe radius statistics. Panels fit each archipelago independently and label their world dimensions.

`python3 tools/geography_preview.py` exports a six-region gallery of finished production terrain and bathymetry to `builds/geography/`. It needs NumPy, Pillow and Matplotlib. Use `--seeds 5 8 7 12345 22 42` to select regions or `--render-only` to redraw an existing export. `--compare builds/domain-map-expanded` can compare a retained older diagnostic export; it is not save compatibility. The chart uses diagnostic depth colours; the game layers water effects over its original artwork.

`tools/benchmarks/benchmark_generation.gd` measures cold regional discovery, one finished island, four repeated geometry requests, one streamed region and a whole-archipelago domain partition in a fresh process. It exports checksums and timings to `builds/generation-benchmark.json`. Run Godot headless with `--script tools/benchmarks/benchmark_generation.gd -- 12345`; optional second argument selects the output path. Compare the same seed/profile/build environment and checksums before interpreting timing differences.

See [performance evidence](PERFORMANCE.md) for current generation, chunk-mesh and end-to-end camera-travel measurements with output checksums. Re-run the benchmarks without competing CPU workloads. Shared-budget metrics separately report queue wait and generation duration, and cache stats report retained packed-buffer bytes.

## Building roof remnants

`RuinRoofsPass` runs after vegetation. Original blueprint walls and doorways
separate rooms even when the ruin has lost masonry or floor tiles. Roof
composition changes only the independent `ROOF` layer; terrain, floors,
planting, walls, paths and movement occupancy are unaffected.

`RuinRoofLayout` gives each room a clear visual state: mostly covered, open,
or retaining a short piece of roof along a wall. Multi-room ruins mix these
states. Covered rooms have a few broad collapsed openings with native-pixel
edges, rather than random holes in every cell. Edge remnants taper along a
wall. Sheets extend onto the original wall line, and tree roots remain clear.
The seed and floor plan determine the result, independently of camera and sun.
No gravity solver, beam spacing, span limit or strength threshold controls
which roof cells may be generated or placed.

`core/simulation/ruin_roof_structure.gd` and `BeamStatics` are optional offline
structural diagnostics. Their tests exercise gravity loads, bearings, stress,
shear and sag. Production generation never invokes them or uses their result
to alter its roof layout.

Roof geometry remains **invisible**. Single-cell panel and chipped-edge profiles
join the existing shadow-only batches. Their undersides meet wall tops at five
world units (ten art pixels) above ground. Moving sunlight projects the real shapes onto
floors and meadows; wide views preserve their coverage through the overview
fields. No roof artwork or additional rendering pass is needed. This system
applies to buildings; islands retain their flat presentation.
