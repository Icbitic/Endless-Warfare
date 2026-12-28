# Structures

Open [the catalogue](../../art/catalogue.html) and filter by buildings, interiors
or settlements. `art/buildings/` holds the connected 16×16 fence and wall
variants, flagstones, tileable floor finishes and joinery. The floor, wall and
fence drawings share a one-metre reference cell.

The fence has a split post cap, a shaded shaft, and two open rails.
The wall has a chipped cap and a lower shaded course. The floor ends at
the wall footprint. The drawing and projected shadow share one cell anchor.

The asset selects the reusable `core:fence` shadow profile: one grounded post
and two rails rotated toward connected neighbours. Its 16 physical variants
compile once, independently of the top-down texture's ambiguous vertical
connectors. Both north/south and east/west rails cast real shadows with an open
gap. They share the existing box batch, with one owner chunk and no per-post
nodes or per-frame CPU work. See [object shadow assets](../../docs/OBJECT_SHADOWS.md).

Save the family, then follow the [native export instructions](../../art/README.md).
