# Native environment frames

These are sibling animation assets. The atlas and tree/bush strips now remove
baked cast shadows; byte-identical originals are preserved under
`asset/originals/before-dynamic-shadows/`. See [the cleanup guide](../../docs/ASSET_SHADOWS.md).
TileSets and every non-shadow texel remain unchanged.

| File | Layout | Use |
|---|---|---|
| `tree-wind.png` | 10×128; eight 10×16 vertical frames | Living tree crown poses |
| `bush-wind.png` | 10×64; eight 10×8 vertical frames | Bush crown poses |
| `young-crops-wind.png` | 40×64; four sections, eight vertical frames | Young crop tips |
| `ripe-crops-wind.png` | 40×64; four sections, eight vertical frames | Mature crop tips |
| `water-ripples.png` | 256×128; eight 64×64 frames in a 4×2 grid | Transparent ripples |
| `foliage-poses.json` | Row offsets, palette and source regions | Reproducible native art build |
| `water-ripples-source.png` | Original generated sheet | Development source; excluded from exports |

Foliage frames are authored at the original scale with explicit one-pixel
tip/crown/recovery poses in `foliage-poses.json`. Transparent side padding
prevents clipping. Rest poses retain the cleaned artwork; bases,
soil and crop roots stay fixed. Wild grass poses are compiled from small blade
components in the runtime terrain atlas, preserving their roots.

Water was generated with the built-in image-generation tool using `Tiles.png`
as a palette/style reference. Its original output is preserved as
`water-ripples-source.png`. `tools/export_environment_art.gd` normalizes it to
native patches, binary alpha, a transparent border, and exact colors `#486D65`,
`#658B7E`, `#89A58B`. Runtime blending keeps it subtle over the original water.
No Python image editing was used.

See [environment animation](../../docs/ENVIRONMENT_ANIMATION.md) for rebuilding,
rendering, compatibility, testing and previews. Rebuilding uses the saved
source and requires no new image generation.

## Exact water-generation prompt

```text
Use case: stylized-concept. Asset type: transparent sprite animation sheet for the existing 8-pixel-grid Godot pixel-art colony game. Reference image: the supplied Tiles.png is ONLY a palette and pixel style reference; do not copy the whole atlas and do not paint a scene. Create one production-quality seamlessly looping 8-frame sprite sheet of sparse, calm water ripple highlights, arranged in exactly FOUR columns by TWO rows, chronological row-major order, with equally sized square cells and NO gutters, labels, grid lines, or background. Target image 1024x512: each 256x256 cell represents exactly a 64x64 native pixel tile at 4x nearest-neighbor scale, so every native pixel is a perfectly square 4x4 block with hard edges, no antialiasing. All background must be real alpha transparency, not a checkerboard. Use only three low-contrast opaque ripple colors: shadow teal #486D65, medium highlight #658B7E, and rare glint #89A58B. These will lie over the game's still muted water color #53786F. Within each 64x64 native cell draw only a handful of short horizontal dashes, delicate stepped shallow ripple arcs and tiny glints, each at most one native pixel thick and 2-7 native pixels long. Keep the density very sparse and calm; no large circles, splashes, foam, reflections of objects, plants, islands, borders or waves shaped like icons. Leave at least 3 native pixels entirely transparent on every cell edge so adjoining independently phased tiles never clip a stroke. Animate coherent ripple clusters: subtly widen by one native pixel, drift right by one native pixel, dim and fade; other clusters brighten; maintain the same positions/cluster identities between frames and seamless transition from final frame to first. Strict flat pixel clusters, no gradients, blur, texture noise or translucent feathering. Match the understated earthy retro pixel palette of the reference. The eight cells must be exactly aligned for programmatic extraction. High craftsmanship: readable delicate movement and evenly balanced sparse negative space.
```
