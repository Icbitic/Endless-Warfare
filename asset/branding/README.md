# Endless Warfare icons

A ruined watchtower, gold banner and grassy island connect the app identity to
the game's ruins, beaches and colony-building setting. Slate, olive, sandstone
and teal match the world palette. The selected emblem uses broad tower and
island shapes with a gold pennant and transparent background at every size.

## Files and integration

- `endless-warfare-compact-source.png`: selected source artwork, unchanged and
  byte-identical to the user's chosen `exec-e22cdaf2-ed0a-4e64-9291-a2b6156b25a5.png`.
- `endless-warfare-source.png`: retained alternate artwork, unused by the build.
- `endless-warfare-{16,24,32,48,64,128,256,512,1024}.png`: the selected emblem
  for project, window and platform icons.
- `endless-warfare.icns`: macOS icon with standard and Retina representations.
- `endless-warfare.ico`: Windows icon with seven RGBA PNG representations.
- `prompts.json`: exact prompts and the active source selection.

The 256px PNG is the project/window icon and boot splash. Native icon settings
and desktop export presets select ICNS on macOS and ICO on Windows. Linux uses
the PNG. Original root `icon.png` and `bootsplash.png` are retained unchanged.
Source artwork and prompt documentation are excluded from exported game packs.

Sources were created with Codex's built-in image generation tool, then visually
selected. No external API, CLI image generation or game texture replacement was
used. The conversion step establishes a 32px grid for small icons and a 128px
grid for larger icons from the same selected source, then uses nearest-neighbor
scaling throughout. It preserves source files and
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
