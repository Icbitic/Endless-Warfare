# Endless Warfare icons

A ruined watchtower, gold banner and grassy island connect the app identity to
the game's ruins, beaches and colony-building setting. Slate, olive, sandstone
and teal match the world palette. The detailed icon includes a cypress and
coastline; the compact emblem keeps broad tower and island shapes for small sizes.

## Files and integration

- `endless-warfare-source.png`: original full artwork, unchanged.
- `endless-warfare-compact-source.png`: original compact artwork, unchanged.
- `endless-warfare-{16,24,32,48}.png`: compact emblem for small window/file icons.
- `endless-warfare-{64,128,256,512,1024}.png`: detailed app icon.
- `endless-warfare.icns`: macOS icon with standard and Retina representations.
- `endless-warfare.ico`: Windows icon with seven RGBA PNG representations.
- `prompts.json`: exact prompts for the two selected source artworks.

The 256px PNG is the project/window icon and boot splash. Native icon settings
and desktop export presets select ICNS on macOS and ICO on Windows. Linux uses
the PNG. Original root `icon.png` and `bootsplash.png` are retained unchanged.
Source artwork and prompt documentation are excluded from exported game packs.

Sources were created with Codex's built-in image generation tool, then visually
selected. No external API, CLI image generation or game texture replacement was
used. The conversion step establishes 128px and 32px pixel grids respectively,
then uses nearest-neighbor scaling throughout. It preserves source files and
alpha transparency, without smoothing or redrawing their contents.

## Rebuild the platform files

```sh
python3 tools/build_icons.py --godot '/path/to/Godot'
```

Godot 4.7.2 performs PNG conversion. Python's standard library packages the ICO;
macOS `iconutil` packages the ICNS from an iconset under ignored `builds/branding/`.
On other systems the committed ICNS remains usable and is left unchanged.
Both the generated source artwork and derived sizes are committed so normal
development and exports do not require running the generation tool.

Godot documents the [macOS export icon settings](https://docs.godotengine.org/en/stable/classes/class_editorexportplatformmacos.html#class-editorexportplatformmacos-property-application-icon)
and [Windows export icon settings](https://docs.godotengine.org/en/stable/classes/class_editorexportplatformwindows.html#class-editorexportplatformwindows-property-application-icon).
