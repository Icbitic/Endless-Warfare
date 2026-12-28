// TerrainPatternAtlas: bed at (0,0), meadow at
// (0,144), sand at (0,400).
// Packing changes no native source pixels.
// Native colour and categorical data share an unconverted nearest sampler;
// pigment fetches explicitly decode colour for the active renderer.
uniform sampler2D terrain_patterns : filter_nearest, repeat_disable;
