# Object shadows

The logical world remains 2D with 16×16 native pixels per cell. The client renders
an orthographic 3D scene. Shadow geometry and visible native pixels share root
registration, but have separate responsibilities.

## Current representations

- Lightloom trees and foliage props use native pixel receivers backed by fitted
  volumes. Closed crown/trunk/root geometry casts shadows. Own-tree shading is
  painted into each sprite. Neighbouring trees contribute live shadows.
- Small ordinary props use the shared `WoodlandPropBatch` atlas and batched
  shallow geometry. Analytic volume casters preserve the approved native shape
  while reducing submission and vertex work.
- Sprite profiles describe other native objects and structures. Their shadows
  follow authored material masks and grounded profiles rather than source-image
  bounding boxes.
- `ContactOcclusion` stamps sun-independent root/contact templates and broader
  canopy ambient fields across chunk boundaries. It selects the same species
  as the visible mesh using the snapshot's climate seed and coastal habitat;
  a local island seed must not substitute a different tree's footprint.
  This is separate from the removed static crown-to-crown colour-overlay
  experiment.

`ChunkMeshJob` builds immutable arrays and neighbour/contact fields from a
bounded snapshot. `FoliageViewport` creates GPU resources on the main thread.
One root chunk owns each object and the halo supplies nearby occluders.
Seeded depth tiers keep overlapping pixel receivers stable across submissions.

A fitted trunk and crown can overlap in the sprite while missing each other
in depth. At a low sun angle their shadows would separate. Mesh preparation
plants the lower pole of the stem half a native pixel below the root and
places its upper pole inside the closest bough. The visible art and its
receiver normals keep their original coordinates.

Conifer and spruce crowns use a single closed mesh with two to four tiers.
At export, the span and filled pixels in each row of the painted crown
determine the spread and lean of the branches. The base intersects the stem
and the leader reaches the top of the fitted crown. The sun still projects
that full height. The shape costs no additional draw pass.

Palm crowns use a fan of seven folded fronds. Each one arches from the stem
joint to a hanging tip. Leaf coverage and the painted span on either side
of the stem control frond width and reach. The highest ridge reaches the
original crown height. Small gaps between fronds admit slivers of sunlight.
The fronds share a single shadow mesh, with no per-frame deformation.

At low sun, shadowed patches of meadow in the open pick up a cooler sky
colour. Ground sheltered under the crowns retains the deeper shade. Both
the meadow and the landscape view use this palette, separately from the
coverage of each shadow pixel.

Both the closed mesh and the analytic card use that stem. For the card,
the local centre encodes half its horizontal lean. The last component of
`CUSTOM0` marks the stem. The vertex shader includes the lean in the
projected bounds, and the fragment shader transforms the ray back into
the upright ellipsoid before finding the surface. Roots and rocks use
zero lean. This fits the existing batch format and casts no extra pass.

## Lighting and stability

`CanopyNeighbours` excludes the receiving root. Fitted exposure and receiving
footprints limit additional shading to surfaces that can receive direct light.
The native receiver cache computes the same visibility model in batches.
Sun direction, colour and energy remain dynamic without a geometry rebuild.

At close range the detail viewport draws one sample per native artwork pixel.
The sun's orthographic shadow map follows the ground pixel grid. Casters and
receiving probes use the same transform. Its first two coordinates identify
where the ray meets the ground, and its third retains physical depth along
the ray. As the sun travels, each ground pixel keeps its sample while the
silhouette advances. The transform leaves visible artwork and cloud motion
alone. At the horizon and below, rays can be parallel to the ground, so the
renderer uses ordinary light coordinates there.

Crown meshes, walls, cards and analytic props all use `shadow_position`.
The function projects a vertex from its world height and the solar slope.
Only the light camera origin is snapped. This keeps changes in camera depth
from moving a branch across a texel boundary. Blades sample their alpha
mask and light at the same projected pixel. Neighbouring planting lanes
have distinct depth priorities, so two overlapping blades cannot swap
places when the camera changes its near and far planes.

The native viewport keeps its center steady as its bounds expand during a
centered zoom. Wide views match the shadow spacing to the detail raster.
Broad coverage changes preserve geographic maps until replacements are ready.
Water reflections use a separate camera and a bounded shared field. Its camera
renders when visible shoreline water or rain puddles can use the result.
Reflection colour is lit once.

## Validation

The registered tree-asset, contact-occlusion, canopy-neighbour, object-shadow,
receiver-cache, prop-batching, island-reflection, weather and zoom-stability
checks cover registration and dynamic behavior. The tree check reconstructs
the analytic stem endpoints, matches both poles to closed-mesh vertices and
checks that the upper pole sits inside a crown lobe. Independent reference algorithms
remain in `tests/reference/`; production never loads historical renderers.
Use `python3 tools/validate.py --list` for the authoritative suite definitions.
