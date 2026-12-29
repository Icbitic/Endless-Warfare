# Authoritative terrain and map streaming

The server builds terrain with [ew-terrain](../crates/terrain/src/lib.rs). The gateway and simulation hosts pin the world seed, terrain version, profile and content fingerprint to one database manifest. Change the terrain version when changing seeded geography or authored placement rules.

## Generation

The world wraps every 786,432 cells horizontally and extends from −98,304 through 98,303 vertically. One cell is one metre and one chunk is 32 × 32 cells. Floor division applies to negative addresses.

1. The regional plan fixes island groups, elevation, connected land and reservations. Domain partitioning assigns ownership independently of client views.
2. A complete island survey determines its coastline, ocean and inland basins, including across chunk boundaries. Placement uses the resulting elevation and habitat. [Site plans](../crates/terrain/data/sites.json) are data with four rotations per plan. The Rust site pass chooses locations and assembles settlements.
3. Gameplay chunks and close chart pages share composed terrain and decoration. SQL stores changes separately. Cached baselines can be discarded without losing gameplay.
4. [Spatial pages](../crates/terrain/src/world/map.rs) integrate regional samples for distant maps. Area coverage retains small islands. A distant bin is an aggregate, so use the gameplay chunk for exact interactions.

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

## Regional settlements

The [site pass](../crates/terrain/src/sites.rs) filters plans by climate and
uses the island's own random stream. Islands without a domain or 512 dry cells
stay empty. Most eligible islands try a single camp. Other candidates include
ruins, workshops and villages. Large towns need at least 6,500 dry cells.
An island with at least 13,500 dry cells can have up to six related sites.
The pass checks slope, coast access, clearance around the starting point and
other buildings before stamping each plan. An unsuitable site may stay wild.

The marker survey runs the same placement pass as playable chunks. It sends
the centre, type and area of each site. The client chooses which marks fit
the current chart and hides smaller ones when they overlap.

## Page format

Send a `map_page` request with an ID, `step` and signed page `coords`. A page starts at its index times its span. Coordinates on the wire are canonical. The Godot cache can reference the same page on either side of the date line. Responses have a byte count, SHA-256 of the uncompressed data and base64-encoded Zstandard payload. Numeric payloads are little-endian. No image or engine object crosses the connection.

| Step | Payload |
| --- | --- |
| 1 | 128 × 128 cells in 16 chunk blocks. Delta-coded signed heights in sixteenths of a metre, water body, terrain, six object planes, finish and fixture. Also used for stride 2. |
| 4, 8 | 128 × 128 bins with signed height, tree, sand, wall, floor, path and roof counts. |
| 16 through 512, powers of two | 128 × 128 bins of land elevation, water depth, dry fraction and regional influence. |
| 1024 | Same measurements in 64 × 64 bins. |
| 0 | Whole-ocean depth survey, 768 × 192 floats. |
| −1, −3 | Settlement markers per 2,048 cells and navigable island addresses per 8,192 cells respectively. Empty lists are valid. |
| −2 | Read-only settlement visit, including 16 chunks. |

[MapPages](../core/world/map_pages.gd) allows five outstanding requests and 36 new requests per second. It holds at most 1,024 entries and 48 MiB of raw payloads. Movement prefetches the next page when demand allows. Whole-world pages use a finite set of disk slots keyed by coordinate and scale. Manifest checks reject stale data. The server retains 256 compressed pages. The Rust world separately bounds region, island, decoration, partition and chunk caches.

The client keeps up to 768 local chunks and requests up to 160 with 16 in flight. Local chunks carry full float elevations. Live summary pages use bounded spatial queries and a revision token. A contiguous edit updates subscribed chunks in place of a full refresh. A gap forces a refresh. Renderer jobs collect all inputs before scheduling a worker, preserve complete coverage through zoom handoffs and release obsolete work. [RenderKernel](../native/src/map_fields.cpp) interprets measurements in bulk. Godot selects palette, contours, lighting and landmark art.

## Verification

```sh
cargo test --locked -p ew-terrain
cargo run --locked --release -p ew-terrain --example benchmark
python3 tools/test_cluster.py --tls --visual
```

Run the last check locally with a display. The offline renderer suite reads snapshots through `cargo build --release --locked -p ew-terrain --example fixture`. Only tests and preview tools invoke that executable.
