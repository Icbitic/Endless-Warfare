# Water caustic masks

`caustics.png` and `caustic-highlights.png` are unchanged copies of
`CausticTexture.png` and `CausticTextureHighlights.png` from
[Jess Hammer's 2D pixel water shader](https://github.com/jess-hammer/2d-pixel-water-shader-godot).
Copyright (c) 2024 jess-hammer, MIT; see `LICENSE-Jess-Hammer.txt`.
Source revision: `91f3f4a7ddc38a75d279db461af58a8c829e3e66`.

`WaterVisuals` packs the two source alpha masks into one shared RG8 texture,
preserving every mask byte. Both render paths bind this texture. Packing keeps
the Compatibility canvas within its eight-custom-sampler budget and uses one
quarter of the memory of two RGBA8 masks.
`water_patterns.gdshaderinc` adapts Jess's moving texture distortion, intermittent
caustic highlights and opposing-noise specular selection. Samples use nearest
filtering and whole-pixel distortion. Our bathymetry and coastal motion supply
the breaker/swash envelope; the masks break it into pixel foam fragments.

The seabed is a separate, stationary rounded-tile material atlas compiled by
`SeabedTiles`. Depth, shore movement, retained wet sand and object reflections
remain our shared presentation implementation. Jess's demo scripts and trail
system are not dependencies.
