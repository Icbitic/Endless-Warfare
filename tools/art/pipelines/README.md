# Art pipelines

Each folder holds one drawing recipe. The [shared snapper](../snapper/README.md) turns a transparent PNG into a fresh Aseprite draft.

| Recipe | Example | Reproduce from the project root |
| --- | --- | --- |
| [Pixel trees](pixel-trees/README.md) | Six temperate conifers | `python3 tools/art/snapper/run.py tools/art/pipelines/pixel-trees` |

For a new pipeline, add a short guide, an example PNG and a `recipe.json`. Include the original prompt for generated artwork. Link the recipe here and reuse the same command with its folder path.

For hand edits and publication, see [Edit game art](../../../art/README.md).
