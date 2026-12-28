# Edit game art

1. On a Mac, double-click [Live Preview.command](Live%20Preview.command).
   It opens the latest family. Leave its Terminal window open while drawing.
   A green dot marks each family with a saved draft. For a static view, open
   [the local catalogue](catalogue.html) in a browser. Search for a sprite,
   or pick a family. Click a drawing to inspect its name, size and pivot. Use
   the copy button to find its family file.
2. Edit that **.aseprite** file in Aseprite and save. For example, use
   [tropical](trees/tropical.aseprite) for rainforest crowns or
   [camps](settlements/camps.aseprite) for expedition gear.
3. Click **Refresh** or press **R** in the catalogue. The latest **saved**
   draft is shown at native resolution. Compare it with **Show game export**.
   **Full sheet** includes marks beyond the named slices. Press Control+C
   in Terminal to stop previewing. Neither viewing nor refreshing exports art.
4. When ready to publish, run `python3 tools/export_art.py` from the project
   root. Reopen the game from the project to see changes. A packaged app
   needs a new build.

To export just one family run `python3 tools/export_art.py trees/tropical`.
Unrelated saved families stay pending. If you save again during import, the
export lists that file as `Pending`. A build waits until the export finishes.

Run `python3 tools/preview_art.py` to preview without reopening the browser.
Add `--once` to refresh the preview cache and exit. Aseprite renders temporary
copies of changed families. The catalogue reads the last snapshot in
`builds/art-preview/` and the exported PNGs directly from disk. Check the
displayed save time if you stop the preview or save while refreshing.

## Which sheet to edit

Edit island bushes, brambles and flowering shrubs in
[shrubs](plants/shrubs.aseprite). The optional bush layer shares the
two 16×16 drawings from this sheet. **Placed** marks bridge tiles, cement
road tiles (`terrain/gravel`), farm rows and crop animations. They can
appear in custom builds and saved worlds. Island generation uses
[gardens](settlements/gardens.aseprite) for vegetables and cottage herbs.

## Painting rules

- The current acacia paint sits two pixels left and one above its slice
  boxes. Both preview and export read it there. The single isolated palm
  margin mark at (112, 86) stays in the sheet. These registrations live in
  `tools/art/slices.json`. Remove the corresponding `source_offset` or
  `margin_marks` if you realign the boxes or clean the margin.
- One grid square is **16 × 16 pixels**. The slice rectangle is the sprite's
  native canvas. It can be rectangular, and tree widths must be even. The
  pivot is measured from the slice's top left and may lie on its bottom edge.
- Paint on visible layers. The locked **Guides - 16 px cell + pivot** layer
  is excluded. Keep the slice names, dimensions, pivots and frame count.
  You can move a slice together with its artwork on every frame. Leave space
  outside slices transparent. Keep tree and prop pixels fully opaque or clear.
- Each family starts with a shared indexed palette. Changing a swatch changes
  every pixel using that index. Add a swatch for an isolated edit. You control
  colours, line weight and silhouettes. The exporter never resizes, quantizes,
  dithers or adjusts outlines.
- Roads and farm plots use the transparency you paint. Open [the dirt road](terrain/dirt.aseprite),
  [paving](terrain/paving.aseprite), [gravel](terrain/gravel.aseprite) or [fields](terrain/fields.aseprite)
  to change their colour or edges. [The meadow base](terrain/grassland.aseprite) sets the
  grass pigment used to place the separate meadow texture and blades.
- Crops have eight animation frames and tides have ten. Single-frame trees
  move in the renderer. Inspect animation with the catalogue's play control.
- Keep tree roots and major branches aligned with the physical model. Small
  alpha edits automatically inherit neighbouring surface data. A large shape
  change can require a new fit for the 3D shadow volumes.

## What ships

The live families cover trees, plants, rocks and landforms, settlement props,
interiors, buildings, terrain, water and animation. Keep only current game assets and
licences in `asset/`. Technical masks, lighting data, procedural effects and
[app branding](../asset/branding/README.md) have separate formats. Godot ignores
the authoring folder. Ship the released PNGs and prepared resources with the code.

The initial migration used Aseprite's [Color Quantization](https://www.aseprite.org/api/command/ColorQuantization)
on overly nuanced families. Candidate palettes were compared at native size
using perceptual colour error and local contrast, preserving alpha. The
already limited tree paintings kept their existing pixels.

## Export checks

Use Python 3, Aseprite with scripting, and the project's Godot version.
Set `ASEPRITE_BIN` and `GODOT_BIN` for nonstandard installations. The exporter
opens saved files in a separate batch process and leaves your open tabs alone.

| Command | Purpose |
| --- | --- |
| `python3 tools/export_art.py --check` | Check the saved masters, registry, catalogue, outputs and resource fingerprints without running Aseprite or Godot. |
| `python3 tools/export_art.py --check-published` | Verify the game export and list any pending drafts. |
| `python3 tools/export_art.py --verify` | Also export every slice and frame to a temporary directory and compare pixels. |
| `python3 tools/test_art_export.py` | Test invalid registrations, stale entries, extra files and rollback. |

[Slice metadata](../tools/art/slices.json) maps stable IDs to dimensions, pivots
and PNG destinations. The Aseprite batch script replaces only registered
rectangles, retaining unrelated technical pixels. The export command prepares
dependent Godot resources only when inputs change. Keep the changed families,
PNGs, metadata, resources, `exports.json` and `.catalogue.js` together. If an
export rejects a slice, fix the named slice in Aseprite and retry. New sprite
IDs require a runtime registration and matching slice metadata.
