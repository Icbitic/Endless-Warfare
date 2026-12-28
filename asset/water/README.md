# Jess Hammer water assets

`caustics.png`, `caustic-highlights.png` and `shore-tiles.png` are unchanged copies of
`CausticTexture.png`, `CausticTextureHighlights.png` and
`WaterTilesOffsetWithBlur.png` from
[Jess Hammer's 2D pixel water shader](https://github.com/jess-hammer/2d-pixel-water-shader-godot).
Copyright (c) 2024 jess-hammer, MIT; see `LICENSE-Jess-Hammer.txt`.
Source revision: `91f3f4a7ddc38a75d279db461af58a8c829e3e66`.

`WaterVisuals` packs the source caustic/highlight alpha masks into RG of one
shared RGBA8 texture. BA stores the original shoreline height and coverage for
all sixteen corner cases and ten animation poses. A further column stores the
maximum wetted footprint. Packing preserves the source bytes and keeps the
production terrain material within its ten-custom-sampler budget.
Four source noise inputs share a second immutable RGBA8 texture.

`water_patterns.gdshaderinc` ports Jess's caustic/highlight mix, opposing-noise
glints and stepped foam. `water_tide.gdshaderinc` plays the original rounded
shore drawings with their original relative holds on the terrain's eight-pixel
grid. The ocean loop takes 2.5 seconds; small timing and frequency adjustments
close the world clock and floating-origin phase exactly. Pools keep a fixed
shoreline without breaking foam, retaining subdued caustics and reflections.

The seabed is a separate, stationary rounded-tile material atlas compiled by
`SeabedTiles`, with small pixel teeth and two painted transition tones. Filtered
bathymetry selects broad substrate areas without random material patches.
Depth selection, protected terrain receivers, the recurrent damp sand fringe
and scene reflections are project integration. Jess's demo scripts and trail
system are not dependencies. See `docs/WATER_RENDERING.md` for details.
