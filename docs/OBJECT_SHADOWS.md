# Object shadows

The logical world remains 2D with 16×16 native pixels per cell. The client renders
an orthographic 3D scene. Shadow geometry and visible native pixels share root
registration, but have separate responsibilities.

## Current representations

- Lightloom trees and foliage props use native pixel receivers backed by fitted
  volumes. Closed crown/trunk/root geometry casts shadows. Own-tree shading is
  painted into each sprite. Neighbouring trees contribute live shadows.
- Small ordinary props use the shared `WoodlandPropBatch` atlas and batched
  shallow geometry. Compound props share a cross-section through their
  fitted volumes. Its slope follows the object height and camera pitch.
  The analytic pass reads the original alpha from the shared atlas on one
  extra quad. The fallback mesh uses opaque runs of the same pixels.
  Posts, arches and raised rails retain their open spaces. Each compound
  prop starts its external light probe outside the entire shape so the
  joining surface cannot shade the artwork itself.
- Sprite profiles describe other native objects and structures. Their shadows
  follow authored material masks and grounded profiles.
- `ContactOcclusion` stamps sun-independent root/contact templates and broader
  canopy ambient fields across chunk boundaries. It selects the same species
  as the visible mesh using the snapshot's climate seed and coastal habitat.

`ChunkMeshJob` builds immutable arrays and neighbour/contact fields from a
bounded snapshot. `FoliageViewport` creates GPU resources on the main thread.
One root chunk owns each object and the halo supplies nearby occluders.
Seeded depth tiers keep overlapping pixel receivers stable across submissions.

Each of the 123 trees has its own closed caster. The exporter uses the
registered crown and bark mask. For smaller plants without tags it infers
the wood from stem colours and the lowest rows. A flood from the outside
keeps open forks, roots and the spaces between fronds. Only enclosed gaps
inside a leaf mass are filled, and only in the cast mask.

[SpriteShadow](../core/rendering/sprite_shadow.gd) grows patches from
highlights in the crown. Each patch extends to the common sprite plane
while keeping its outer depth. Adjacent patches overlap across the full
seam, so an oblique ray cannot slip through a solid painted surface.
The front and back are triangulated inside the painted contour and walls
connect their edges. Only interior vertices are thinned.
The lowest stem edge sits half a native pixel below the root. Contact
shading uses the painted feet, so an overhanging limb casts no extra
vertical blob under its tip.

All this work happens at export. In play the mesh stays still while the
real sun angle controls the projection, including full-length evening
shadows. The reflection pass also uses stationary vegetation. Waves and
clouds have their own motion.

At low sun, shadowed patches of meadow in the open pick up a cooler sky
colour. Ground sheltered under the crowns retains the deeper shade. Both
the meadow and the landscape view use this palette, separately from the
coverage of each shadow pixel.

## Lighting and stability

`CanopyNeighbours` excludes the receiving root. Fitted exposure and receiving
footprints limit additional shading to surfaces that can receive direct light.
The native receiver cache computes the same visibility model in batches.
The atlas and individual quads fetch the same fitted receiver in the
fragment shader. Both project the world-space point directly onto the
shadow grid. Transforming through camera space and back could otherwise
shift a sample by one shadow texel when the drawing mode changed.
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
checks cover registration and dynamic behavior. The tree check reprojects
the batched caster for each sprite and compares it with the original
opaque pixels plus enclosed leaf gaps. The checks also verify that every
patch spans the common plane and every compound prop samples its own
atlas rectangle. Further checks cover closed volumes, root registration
and receiver alignment. Independent algorithms in
`tests/reference/` serve the tests only.
Use `python3 tools/validate.py --list` for the authoritative suite definitions.
