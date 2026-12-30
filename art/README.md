# Edit game art

For a new family, start with the [art pipelines](../tools/art/pipelines/README.md).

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

## Choosing colours

Use [DawnBringer’s Aurora](https://lospec.com/palette-list/aurora) for game
art. The [master palette](palettes/aurora.gpl) holds all 256 colours. Each
indexed sheet uses a smaller selection with index 0 reserved for transparency.

Open **File → Scripts → Aurora** to keep all 256 colours beside the canvas.
Left-click for foreground or right-click for background. In an indexed
family the picker reuses the matching swatch or appends one in an undoable
step. Avoid loading the whole preset over an indexed family because it
would change the colours of existing pixels. For new artwork, RGB mode
lets you use all 256 colours plus transparency.

On another Mac, copy [the master palette](palettes/aurora.gpl) as
`palettes/Aurora.gpl` and [the picker](../tools/art/Aurora.lua) as
`scripts/Aurora.lua` under `~/Library/Application Support/Aseprite/`.
Restart Aseprite to refresh both menus.

Keep the five bank shades distinct and use the same grass and water base
colours across terrain sheets. The renderer reads the straight south bank
to identify its layers. Leave `water/light` and `water/tides` unchanged when
recolouring artwork. Their channels store rendering data.

## Which sheet to edit

For a full tree pass, check [trees](trees/) **and** these six mixed sheets.
Keep the [tree pipeline](../tools/art/pipelines/pixel-trees/README.md) colours
on the tree layers so the other drawings keep their existing swatches.

| Tree artwork | Aseprite family |
| --- | --- |
| Apple and pear | [Island stories](settlements/island-stories.aseprite) |
| Potted citrus | [Gardens](settlements/gardens.aseprite) |
| Old growth and broken snag | [Island relics](settlements/island-relics.aseprite) |
| Tree fern | [Landmarks](plants/landmarks.aseprite) |
| Fir saplings, mangrove and broadleaf seedlings | [Seedlings](plants/seedlings.aseprite) |
| Creeping willows | [Tundra](plants/tundra.aseprite) |

Edit island bushes, brambles and flowering shrubs in
[shrubs](plants/shrubs.aseprite). The optional bush layer shares the
two 16×16 drawings from this sheet. **Placed** marks bridge tiles, cement
road tiles (`terrain/gravel`), farm rows and crop animations. They can
appear in custom builds and saved worlds. Island generation uses
[gardens](settlements/gardens.aseprite) for vegetables and cottage herbs.

## Painting rules

- The seven tree masters use the approved composite of **Snapped**,
  **Ink joins** and **Polish** at native size. Each family copy matches its
  registered slice positions. Acacias and palms use the same rules as
  the other trees.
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
- Crops have eight animation frames and tides have ten. Trees stand still
  as their shadows follow the sun. Inspect animation with the catalogue's play control.
- Keep tree roots on their pivots. Small alpha edits automatically inherit
  neighbouring surface data. The shadow mesh follows the painted silhouette.

### Replacing a whole tree

For a new branch structure, use `python3 tools/export_art.py --tree-masks DIR trees/tropical`
with the appropriate family. Put one `<slice ID>.bin` in `DIR` per changed tree.
Each native pixel takes one byte, in rows from the top left. Use 0 for transparent,
1 for foliage including fruit, and 2 for exposed wood. Mismatches with the saved
alpha stop publication. The exporter fits receiving surfaces and uses the same
classification for cast shadows. Enclosed gaps in the crown mask are filled
only for shadow casting. The exported PNG retains its native transparency.
The exporter stores the fit with the existing geometry.
The temporary masks are optional inputs for this step only. Regular edits
and builds need no extra files. To compare the registration, run
`python3 tools/export_art.py --verify --tree-masks DIR` immediately after export.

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
