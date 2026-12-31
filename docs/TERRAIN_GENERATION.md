# Authoritative terrain and map streaming

The server builds terrain with [ew-terrain](../crates/terrain/src/lib.rs). The gateway and simulation hosts pin the world seed, terrain version, profile and content fingerprint to one database manifest. Change the terrain version when changing seeded geography or authored placement rules.

## Generation

The world wraps every 1,572,864 cells horizontally and extends from −196,608
through 196,607 vertically. One cell is a metre. Each chunk covers 32 × 32
cells. Negative addresses use floor division. The expanded world has twice
the width and height of generator 56 and four times its area.

The [layout](../crates/terrain/src/archipelago.rs) starts with a seeded
ridge field that wraps east to west. It reserves open water for distant
groups first. New chains follow the regional bearing, bend, break, branch
or gather around a centre. Their members share some geology. Local
reach and relief vary within the chain. A spatial index locates overlapping
search windows without treating their edges as coastlines.

A fresh world targets 1,180–1,360 archipelagos. Distances below are between
the centres of nearest groups, taking the short way around the date line.
They are targets for a distribution. The exclusion test also keeps the
actual generation footprints apart. Coast-to-coast sailing distances vary.

| Nearest centre | Character | Count on seed 18 |
| --- | --- | ---: |
| 6 to under 12 km | Close neighbours | 264 |
| 12 to 18 km | Ordinary crossings | 899 |
| Over 18 to under 25 km | Wider passages | 36 |
| 25 to 40 km | Remote groups | 37 |
| Over 40 to under 50 km | Open sea | 1 |
| 50 km and over | Isolated regions | 4 |

Existing claims and occupied waters have priority over the new layout.
See [save upgrades](PERSISTENCE.md#expanding-an-existing-world).

1. The regional plan fixes island groups, elevation, connected land and reservations. Domain partitioning assigns ownership independently of client views.
2. A complete island survey determines its coastline, ocean and inland basins, including across chunk boundaries. Placement uses the resulting elevation and habitat. [Site plans](../crates/terrain/data/sites.json) are data with four rotations per plan. The Rust site pass chooses locations and assembles settlements.
3. Gameplay chunks and close chart pages share composed terrain and decoration. SQL stores changes separately. Cached baselines can be discarded without losing gameplay.
4. [Spatial pages](../crates/terrain/src/world/map.rs) integrate regional samples for distant maps. Area coverage retains small islands. A distant bin is an aggregate, so use the gameplay chunk for exact interactions.

## Generating the first chunk

The Rust server samples independent rows of the seabed and regional relief
on up to two available generation workers. It merges in row order before
identifying connected components. A busy pool uses the calling worker alone.

The island still needs a shared flood fill, drainage, soil, roads, farms and
site decisions. The [landscape pass](../crates/terrain/src/landscape.rs)
defers the interiors of 32 m open-water tiles whose interpolation controls
are submerged throughout a 24 m margin. It keeps the four samples needed
for adjacent slopes and resolves enclosed lagoons before placement.
Local chunks and island charts use the same depth calculation.

[Wild planting](../crates/terrain/src/forest.rs) reserves planted rows first.
A requested window resolves earlier competing roots and crowns in their
original priority order, including competitors across the window boundary.
Site details resolve the small footprint they inspect. Subsequent requests
reuse the same decisions until the island plan is evicted.

The [disk cache](../crates/terrain/src/runtime.rs) stores four seabeds, 32
regional elevation fields and 4,096 unedited chunks across all seeds per
directory. Fixed slots use less than 171 MiB of payload at current limits,
plus filesystem overhead and temporary writes. Each slot checks its full
input key, exact length and SHA-256 checksum. A collision, interrupted
write or failed read causes regeneration. Chunk keys include the content
fingerprint, generator version and saved island versions. Hosts apply
PostgreSQL edits to a copy after lookup. These files are disposable and
can be omitted from save backups.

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
Measure travel and frame time on
the standalone game against the 60 FPS target.

## Seven histories

The [story pass](../crates/terrain/src/stories.rs) places related features
where the climate and land support them. Mining districts pair excavations
with exposed rock and damaged workshops. Agricultural areas combine old
field boundaries, fruit trees and irrigation. Storm damage follows exposed
ground. Volcanic islands pair basalt with thermal water. Sanctuaries use
stone paths and courts. Wilderness retains wet ground and old trees. Trading
sites cluster storage, stalls and roads. Different parts of one island can
tell different parts of its history.

Visit the [seven benchmark locations](../tools/benchmarks/benchmark_histories.gd)
on a fresh seed 12345 world with **Control + backtick** and the following
camera commands. Press **Home** to return. Edits and regions preserved from
older saves can change what you see.

| Camera command | Look for |
| --- | --- |
| `tp -576070 -36378` | A flooded excavation and a broken workshop near a lake |
| `tp -368565 14717` | Irrigation channels between rows of fruit trees |
| `tp -436750 141465` | A ruined mill on an exposed headland |
| `tp 4991 821` | A hot spring between basalt and the sea |
| `tp 1414 1284` | The shrine inside a forest courtyard |
| `tp 2114 821` | A freshwater spring under old-growth trees |
| `tp 5753 -3142` | Tamlan Port, where a market street leads south to the sail loft |

## Regional settlements

The [site pass](../crates/terrain/src/sites.rs) filters plans by climate and
uses the island's own random stream. Islands without a domain or 512 dry cells
stay empty. Most eligible islands try a single camp. Other candidates include
ruins, workshops and villages. Large towns need at least 6,500 dry cells.
An island with at least 13,500 dry cells can have up to six related sites.
The pass checks slope, coast access, clearance around the starting point and
other buildings before stamping each plan. An unsuitable site may stay wild.

[Regional assignment](../crates/terrain/src/traditions/regions.rs) starts
with 16 families of eight [architectural traditions](../crates/terrain/data/traditions.json).
Each family shares a centre. The eight local styles favour nearby coasts
according to climate, distance and membership of the same chain. The
latitude check covers the whole archipelago. Beyond 166 km from every
suitable home, a group stays unassigned. On seed 12345, 789 of 1,231
groups have a local tradition. Individual islands can still be unsuitable
for habitation. At a landing a second style may come from a compatible
neighbour within 24 km. This requires no trading relationships or
simulation traffic.

[Siting](../crates/terrain/src/sites/conditions.rs) scores water access,
soil, slope and material sources for each use. A sheltered landing needs
an approach from the sea. The builder tests neighbouring lots, then
[routes lanes](../crates/terrain/src/sites/streets.rs) between entrances
on dry ground, reusing existing paving. Where a wall reaches the edge
of a plot, the builder leaves a metre of air between buildings so a new
room cannot seal a neighbour's window. A path or a yard can provide
that space. A lot without a valid approach is skipped. The same policy
connects houses and the cultivated plots beyond the village.

Generation 59 checks small changes in grade within the proposed footprint
as well as the rise across the entire lot. On a detached plot,
[the builder](../crates/terrain/src/sites/frontage.rs) can set the house
back from the street and extend its front walk. Lanes avoid steep steps.
A [second path](../crates/terrain/src/sites/commons.rs) can cut through
a long detour between neighbouring districts. Road ends can lead to a
working court, a shore landing or a place to draw fresh water. Districts
without a nearby source look for room for a shared well or pump.

At a [landing](../crates/terrain/src/sites/commons.rs), a shallow shelf
can carry three to seven metres of timber deck. A steep drop or a shoal
without deep enough water leaves a beach landing. The deck occupies the
same walkable layer as a bridge and keeps the depth of the sea below.
The bank and planks can belong to different chunks. Visit `tp 390853 -60101`
to see the west-facing pier at Fig Wharf across a chunk boundary.

Each tradition has three [public, working and ruined plans](../crates/terrain/data/districts.json)
and its own [home](../crates/terrain/data/houses.json). Each plan uses
the same collision layers, roof support and light openings as the rest
of the settlement. The regional finish selects a row of 16 pieces in
[the building masters](../art/buildings). The six `places-*` sheets
provide matching fittings. One wall, door or floor cell is 16 × 16
native pixels. [Twelve old quarters](../crates/terrain/data/wards.json)
can leave an abandoned yard, a repaired room, or parts of a workshop
adapted to a different use. In [exposed ruins](../crates/terrain/src/traditions/districts/ruins.rs)
the loss of paving spreads from an existing breach, with more wear in
wet conditions. Thresholds, supports and the space around the surviving
centrepiece stay intact. A millstone, dye tub or sawn timber can hint at
the former use. These details belong to the generated baseline.

Small [additions](../crates/terrain/src/traditions/districts/additions.rs)
use a street the settlement has already built. The first borrows the
local floor plan, the next can belong to the district's trade or reuse
old paving. Their entrances must connect to the street, including after
rotation and reflection. A narrow plot can stay open. The additions use
the same doors, walls, furniture and collision layers as the main house.

Starting with generation 60, the [older street](../crates/terrain/src/traditions/districts/neighbourhoods.rs)
can remain beside a permanent village. A small camp never creates one.
The builder reuses 16 older floor plans. A surviving house can become a
workshop with local fittings. Wet ground under a corner or a history of
abandonment can leave a breach, a tool from the old trade and a single
sill leading to the lane. A settlement can have one of each.

A replacement home needs a separate dry plot and a walkable connection
across or along the lane. Eight plans pair related building traditions.
In a port the new house can follow the neighbouring coast's tradition.
The builder aligns its older local house plan with the entrance and
retains worn paving where a new approach crosses the former walls.
These layers record the settlement's history at creation. They never
rebuild over player changes or add a simulation task.

[Markets](../crates/terrain/src/traditions/districts/markets.rs) pair
eight shopfronts with eight working yards. The local plan determines
the shopfront and the trade helps choose the yard. The builder favours
level ground for the shop side and a short haul towards the shore.
Some districts retain an older weighing court. The cart track can meet
an existing road midway along its length, with a second approach if it
cuts a long detour. If steep ground or water blocks all three candidate
lots, the island retains a small trace of trade instead of an isolated
shopping street.

[Farms](../crates/terrain/src/sites/fields.rs) look for usable ground
within reach of a suitable village. The plot can face any of four ways
to follow its lane and local slope. Rice needs warmth, a level bench
and either enough rainfall or a freshwater bank. A small holding pool
feeds two wide beds or three stepped beds through a shared channel. Drier
sites can have vines and a press, apple and pear rows, or stepped grain
strips. Water, banks, paths and crops occupy ordinary world cells.

Generation 60 also looks for [market gardens](../crates/terrain/src/sites/fields/gardens.rs)
after laying out the main fields. Each side of a farm can support a
smaller holding if there is fertile soil and a short route from its
headland that avoids the working rows. Local climate and water determine
the pair of crops. Taro and pumpkins grow on warm wet plots, citrus and
sage in drier gardens, cabbages and radishes on cooler wet ground.

### Visiting the settlements

These routes use seed 12345 and generation 60. Use the console commands
in order or walk between the stops. Each row stays on a single island.
Islands already saved with an earlier generator keep their earlier layout.

| Settlement | Start | Next stop | What to look for |
| --- | --- | --- | --- |
| Pearl Fields | `tp 612228 -13792` | `tp 612266 -13753` | The sluice feeding three rice beds, then an earlier house beside a bend in the road |
| Tamlan Port | `tp 5753 -3142` | `tp 5767 -3113` | South from the market, past the pump, then east to the timber pier |
| Copper Cross | `tp 368271 -73441` | `tp 368286 -73382` | Vine rows, a press and the three counters facing the trade court |
| Silk Square | `tp -102162 16304` | `tp -102216 16336` | A drum pavilion and fabric workshop. Compare the open yard with the sound of rain under the eaves |
| Fir Haven | `tp -594032 125436` | `tp -594034 125462` | A jetty and the pump inland. At 57° south the noon shadows are longest around day 24 and shortest around day 72 |

For a short walk through two generations of a courtyard, start at
`tp -612603 -99245`. The street leads into a roofless room with one
surviving sill and an open breach. Walk 45 cells west and 10 south
to `tp -612648 -99235` to see a converted version of the same plan.
On another island, `tp 612228 -13772` puts the camera on the cart
track between taro and pumpkin beds.

For a comparison across districts, try the orchard at `tp -687007 -97157`,
the grain terraces at `tp 649959 -84191`, and the caravan court at
`tp -612612 -99225`. Player construction and the time of day can change
the appearance of these sites.

## Reading the chart

The broadest view uses the [server's archipelago names](../crates/terrain/src/world/names.rs).
The server spaces the names in wrapped world coordinates. The client
fades in progressively smaller groups as the distance between labels
grows on screen. Coastal ink and shelf contours use the height and
coverage survey. A change in lettering or tint never moves a coastline.

The regional survey shows permanent places, including ruins. The nearer
survey adds camps. Both use the same placement decisions as the playable
island. A sign can identify a wharf, farm, mill, market, kiln, fort,
sanctuary, beacon, well, dye yard, timber yard, bakery or lantern row.
The largest permanent district carries the island's
settlement name. The first word comes from a regional vocabulary, and
the ending describes the sign or activity. The order in which the camera
visits ports has no effect on the name. Camps have no lettering.
The client reserves space for both symbols and names, then yields to
individual buildings and streets. The server caches signs for up to 512
islands independently of the full landscapes.

## Page format

Send a `map_page` request with an ID, `step` and signed page `coords`. A page starts at its index times its span. Coordinates on the wire are canonical. The Godot cache can reference the same page on either side of the date line. Responses have a byte count, SHA-256 of the uncompressed data and base64-encoded Zstandard payload. Numeric payloads are little-endian. No image or engine object crosses the connection.

| Step | Payload |
| --- | --- |
| 1 | 128 × 128 cells in 16 chunk blocks. Delta-coded signed heights in sixteenths of a metre, water body, terrain, six object planes, finish and fixture. Also used for stride 2. |
| 4, 8 | 128 × 128 bins with signed height, tree, sand, wall, floor, path and roof counts. |
| 16 through 512, powers of two | 128 × 128 bins of elevation, depth, dry fraction and regional influence. At step 256, sparse coast records follow the grid. Each record has a two-byte bin index and 16 × 16 signed elevation samples. |
| 1024 | Same measurements in 64 × 64 bins. |
| 0 | Whole-ocean depth survey, 1,536 × 384 bytes at 1,024 metres per sample. |
| −1 | All settlement signs within a 2,048 × 2,048 cell page. |
| −2 | Read-only settlement visit, including 16 chunks. |
| −3 | Navigable island addresses per 8,192 × 8,192 cells. |
| −4 | Name directory at (0, 0). Each 36-byte entry holds four signed 32-bit integers (centre x and y, clearance, vertical offset) and 20 bytes for a zero-padded name. |
| −5 | Permanent settlement signs within a 4,096 × 4,096 cell page. |

Both sign formats use 24 bytes per entry on protocol 11. The first
three unsigned 16-bit values hold the page-relative x and y of the
centre and the area. One byte each gives the kind and symbol. The last
16 bytes hold an ASCII name padded with zeroes, or all zeroes for an
unnamed sign. A name that uses all 16 bytes has no terminator.
The lists on steps −1, −3 and −5 can be empty.

[MapPages](../core/world/map_pages.gd) allows five outstanding requests and normally sends up to 36 new requests per second. While navigating in the overview, foreground island pages can use idle terrain capacity up to a total of 96 requests per second. Speculation and world surveys keep their original pace. It holds at most 1,024 entries and 48 MiB of raw payloads. Movement prefetches the next page when demand allows. Whole-world pages use a finite set of disk slots keyed by coordinate and scale. Manifest checks reject stale data. The server retains 256 compressed pages. The Rust world separately bounds region, island, decoration, partition and chunk caches.

The client keeps up to 768 local chunks and requests up to 160 with 16 in flight. Local chunks carry full float elevations. Live summary pages use bounded spatial queries and a revision token. A contiguous edit updates subscribed chunks in place of a full refresh. A gap forces a refresh. Renderer jobs collect all inputs before scheduling a worker, preserve complete coverage through zoom handoffs and release obsolete work. [RenderKernel](../native/src/map_fields.cpp) interprets measurements in bulk. Godot selects palette, contours, lighting and landmark art.

## Verification

```sh
cargo test --locked -p ew-terrain
cargo run --locked --release -p ew-terrain --example benchmark
python3 tools/test_cluster.py --tls --visual
```

Run the last check locally with a display. The offline renderer suite reads snapshots through `cargo build --release --locked -p ew-terrain --example fixture`. Only tests and preview tools invoke that executable.
