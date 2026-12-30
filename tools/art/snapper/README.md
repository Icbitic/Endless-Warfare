# Sprite snapper

Use Python 3, [Cargo](../../../rust-toolchain.toml) and Aseprite with scripting. Set `ASEPRITE_BIN` if Aseprite is outside PATH and the standard macOS location.

```sh
python3 tools/art/snapper/run.py tools/art/pipelines/pixel-trees
```

Pass any [pipeline](../pipelines/README.md) folder or a recipe JSON path. Each run fits a grid per sprite, shares colors across the sheet and votes for one color per cell. It verifies the layered `sheet.aseprite` in batch mode and prints its path under `builds/art-pipelines/`. Save your edits elsewhere before cleaning builds.

## Minimal recipe

```json
{
  "source": "example.png",
  "columns": 2,
  "colors": 22,
  "ids": ["crate", "barrel"]
}
```

Use a magnified PNG with one connected shape per sprite, clear transparent gutters and outer padding. Paths are relative to the recipe. List unique IDs in reading order. Choose 1–255 colors. The pivot follows the center of the bottom two painted rows on a 16 × 16 grid.

Optional fields

- `prompt` records a text file with the draft.
- `even_width` defaults to true. Set it to false to keep odd native widths.
- `pitch` overrides detection in source pixels per block, for example `{"crate": 10.5}` (4–64).
- `expected_sha256` checks the inputs and native layers. Omit it for new artwork. Once approved, copy `signature` from `slices.json` to pin the result.

Color clustering and cell voting adapt [SpriteFusion Pixel Snapper](https://github.com/Hugo-Dz/spritefusion-pixel-snapper/tree/02f9315d73d3219274d17767b36d9a231a6b1f4b) under the [MIT license](LICENSE-spritefusion).
