# Animated crops

Temperate conifers use one registered painting per tree form. Fitted geometry
catches snow and casts moving shadows. Wind animates the tree in the renderer.
The [tree registry](../vegetation/lightloom/forest/family.json) tracks the 21 temperate variants.

`art/effects/crops.aseprite` contains the eight actual frames. Each named slice
exports to its part of `young-crops-wind.png` or `ripe-crops-wind.png`.
See the [artist guide](../../art/README.md). Each tree occupies one logical
root cell, sixteen art pixels wide. Its crown can overhang neighbouring cells.

The optional bush layer shares the 16×16 leafy shrub and bramble in
`art/plants/shrubs.aseprite` through `asset/vegetation/bushes.json`.
They are rooted within one logical cell. Their visible
and alpha-caster cards share seeded mirroring and wind. Grass uses the source
quad and two alpha masks.

See [environment animation](../../docs/ENVIRONMENT_ANIMATION.md),
[object lighting](../../docs/OBJECT_LIGHTING.md) and
[shadow-free artwork](../../docs/ASSET_SHADOWS.md).
