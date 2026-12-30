# Shadow-free source artwork

Paint shadows inside objects by hand. Leave the ground transparent so that
changing sunlight casts each shadow once. [Aseprite export](../art/README.md)
keeps painted pixels intact. Technical receiver data and closed volumes supply
lighting, reflections and moving shadows. For source model licensing see
[Pixelage asset notes](../asset/vegetation/pixelage/README.md).

## Invisible building roofs

Ruin roof panels, chipped sheets and rafters have no visible artwork. Their
profiles in `content/builtin.json` feed `ObjectShadowBuilder` and the existing
shadow-only solid batches. They cast at their actual authored height, including
through partial gaps, while the room floor remains visible. Roof undersides
meet the wall tops and sheets overlap the wall line. Generation composes
covered rooms, open rooms and short eave remnants without a beam lattice or
physics-based rejection. Beam and composite profiles remain available for
optional structural diagnostics. The ruin generator leaves them out.
Raised panels cast no baked contact shade. `ruin_roofs_render_test` verifies zero visible
roof pixels with shadows disabled, additional roof shadows when enabled, and
changes under a moving sun.

## Raised timber walks

Bridges and piers use the same planks. Each path cell owns one thin,
raised slab in [TileVisuals](../core/rendering/tile_visuals.gd). Its top
sets the height at which the shader samples direct light. Sunlight can
pass underneath, and the sea keeps its original elevation. The visible
supports of an east–west span can extend into the next chunk. That chunk
draws only its part of the sprite. The caster stays with the original
cell so the shadow joins continuously in both directions.
