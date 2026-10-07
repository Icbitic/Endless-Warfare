# Shadow-free source artwork

The active atlas and foliage strips remove baked ground-cast shadows so the
directional light can cast the shadows of trees, fences and other objects once.
Painted shading inside leaves, trunks, fence wood and other opaque artwork stays
unchanged. Atlas coordinates, dimensions, TileSets, IDs, poses and the palette
are preserved. Custom mod artwork is unaffected.

Byte-identical originals are committed in
[`asset/originals/before-dynamic-shadows/`](../asset/originals/before-dynamic-shadows/).
Its `manifest.json` records the source commit, original SHA-256 hashes, exact
shadow RGBA values and removal counts:

| Active asset | Removed shadow texels |
|---|---:|
| `asset/Tiles.png` | 1,111 |
| `asset/animations/tree-wind.png` | 40 |
| `asset/animations/bush-wind.png` | 8 |

Only grey cast-shadow texels with RGBA `(28,28,28,179)`, `(28,28,28,215)`,
`(28,28,28,249)` and the faint bush speck `(44,43,44,6)` become transparent.
All other texels, including other translucent artwork, are identical to the
backups. The build is scoped to the three core files; it never filters mod art.

Rebuild or verify the active assets from the immutable backups:

```sh
/path/to/Godot --headless --path . --script tools/remove_baked_shadows.gd
/path/to/Godot --headless --path . --import
/path/to/Godot --headless --path . --script tools/remove_baked_shadows.gd -- --check
```

`--check` verifies backup hashes, removal counts and every active pixel without
writing files. It runs in the full validator. The animation builder reads the
cleaned atlas, so rebuilding crown poses preserves the cleanup. Fence footprint
casters and dead-tree silhouettes now derive only from actual object pixels;
baked ground shadows no longer become extruded caster geometry.

To restore original imagery, copy each backup to the active path recorded in the
manifest and reimport the project. The backup files themselves remain untouched.

Backups have a `.gdignore` and are excluded by every export preset. The packed
mod test confirms that the backup manifest does not ship. Native and exported
rendering tests cover object/cloud shadow coverage and exact cleaned tree pixels.
The optional 2D fallback uses the cleaned artwork without dynamic cast shadows.

## Visual edit provenance

The built-in image-generation tool was used for a visual editing study. That
study is not the game atlas: the production assets are the reproducible native
pixel build above. No generated replacement pixels are used in the game.
No Python image editing was used.

The exact built-in edit prompt was:

```text
Use case: precise-object-edit. Asset type: visual review of an existing native-pixel game sprite atlas. Input image is the edit target, a 512x256 atlas of tiny 8-pixel-grid sprites. Remove ONLY baked ground-cast shadows from the existing tree, dead-tree, bush, fence and other object sprites, making those shadow pixels fully transparent. Those shadows are translucent near-black grey (native RGBA 28,28,28 with alpha 179/215/249, and one very faint bush shadow RGBA 44,43,44 alpha 6). Keep every opaque sprite pixel, including painted dark facets and shading within the trees, fence wood, walls, floors, and roads. Keep the atlas layout, object silhouettes, earthy palette, native pixel boundaries, transparency, image dimensions, and all non-shadow artwork unchanged. Do not redraw or invent objects. No blur, no antialiasing, no new shadows, labels, or background. This is a visual review for a lossless code-native asset build that separately enforces identical non-shadow texels.
```
