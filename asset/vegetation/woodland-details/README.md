# Tiny woodland details

The 35 drawings have individual native canvases. One world cell spans 16
art pixels. Ground debris stays below one cell. Reeds and saplings can rise above it.

Saplings and berries have separate material tags. Sky fill, sun strength,
external shadows and snow use the same world light as the trees.

Ground contact, surface normals and closed shadow volumes follow the registered drawings.

`core/rendering/woodland_details.gd` derives sparse, seeded habitat motifs:
rock groups, understory, young growth, flowers, pond-edge reeds and deadwood with mushrooms.
Placement respects water setbacks, buildings, paths and tree trunks. Local
priority thinning keeps chunk seams deterministic. Large outcrops and patches
are groups of these tiny assets. They have no collision or save state.

See the [artist guide](../../../art/README.md) to edit and export a drawing.
`tests/woodland_details_test.gd` checks native registration, placement,
signed and distant seams and lighting.
