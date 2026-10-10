# Water caustic masks

`caustics.png` and `caustic-highlights.png` are unchanged copies of
`CausticTexture.png` and `CausticTextureHighlights.png` from
[Jess Hammer's 2D pixel water shader](https://github.com/jess-hammer/2d-pixel-water-shader-godot).
Copyright (c) 2024 jess-hammer, MIT; see `LICENSE-Jess-Hammer.txt`.
Source revision: `91f3f4a7ddc38a75d279db461af58a8c829e3e66`.

These source masks are retained in the asset library with their license.
The current water renderer does not load them. `PixelWaterPattern` compiles
original native-pixel mottles and broken ripple marks; depth, waves and
reflections come from the shared presentation shaders.
