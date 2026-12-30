# Pixel trees

[Original prompt](prompt.txt) · [Recipe](recipe.json) · [Full-size sheet](example.png)

<img src="example.png" width="440" alt="Six green conifers, each with a different crown and light from the upper left">

## Draw the family

ImageGen drew these six trees together using one isolated Scribble Isle tree as a style reference. For another family, attach one approved tree on transparency. Adapt the species, colors and six silhouettes in the first paragraph of the prompt. Keep the 3 × 2 layout, open gutters and clear ground.

- **Shape** — Build three to five overlapping boughs. Vary the widest point, the tip and the gaps between branches. The top row leans left, grows straight, then spreads wide. The bottom row exposes a side arm, forms a low shelf, then curls upward.
- **Line** — Use a single cool dark pixel on exposed edges. Let the line dissolve into the shadow under a branch. Leave the inner greens connected.
- **Light** — Group yellow-green highlights on the upper left. Keep broad sage faces, cool pine undersides and a short warm trunk. Leave cast shadows to the game.

## Make the editable sheet

```sh
python3 tools/art/snapper/run.py tools/art/pipelines/pixel-trees
```

The [snapper](../../snapper/README.md) uses the saved PNG. It recovers each grid separately and keeps the 20 resulting colors. Open the printed Aseprite file. Toggle **Ink joins** to check the branch gaps, then draw on **Polish**. Check each silhouette at 1× and the trunk against its pivot on the 16 × 16 grid.

This larger `conifers-b` take is a draft. Check [tree registration](../../../../art/README.md#replacing-a-whole-tree) before replacing the smaller `conifers-moss` set.
