# Environment animation

Animation belongs to the native-resolution 3D presentation pass. It changes no
simulation cells, generation versions or network state. The clock can be fixed
with `WorldRenderer.set_animation_time(seconds)`; omitting the argument returns
to GPU playback. `environmental_animation = false` restores the resting view.
Weather, water and hanging cloth can move. Vegetation stays in its planted
pose at every wind strength, on land, underwater and in the mirror. The
browser preview honours the system's reduced-motion preference.

## Active motion and shadows

| Object | Visible animation | Cast shadow |
| --- | --- | --- |
| Trees and seedlings | One stationary painting per tree | Fixed crown and trunk volumes projected by the sun |
| Short meadow grass | Still in wind, responds to direct contact | Receives shadows on raised blades |
| Shrub (optional) | Static native 16×16 card | Matching light-facing alpha card |
| Crop | First authored pose of the current growth stage | Alpha card from the same pose |
| Dead tree, fence, wall | Static artwork | Shared solid or silhouette profile |
| Ferns, flowers, reeds and tussocks | Static | Compact fitted volumes |
| Washing lines, nets, drying racks and banners | A gust pulls at the hanging fabric while posts and ropes stay planted | Fixed fitted volumes |
| Seagrass, rockweed and lily pads | Fixed in place under waves and ice | Contact where present |
| Clouds | Drifting closed volumes | Separate ground shade mask |
| Water | Shared shader and worker-built shoreline fields | Planar object reflections |

Advancing just the prop clock leaves seagrass, lily pads and their neighbours
in place. `island_reflections_test.gd` isolates that clock from moving water
colours before freezing, under ice and after thawing.

Each temperate conifer keeps its own native canvas.
The family is registered in `asset/vegetation/lightloom/forest/family.json`.
Each tree belongs to its root cell. Its painting, fitted receiver and shadow
volumes share a pivot on the 16-pixel grid. Bush presentation is temporarily
disabled by default; its visibility switch also hides actual bush casters.

Original reference artwork stays outside the exported game.

## Motion and ownership

The fronts that move fabric travel in world coordinates. Six fronts over
48 seconds vary the length of each lull and the strength of the next gust.
`woodland_motion.gdshaderinc` drives the same hem in instanced and batched
props. Its displacement falls to zero at the line and both posts. Both corners
along each shared edge use the same displacement. Heavy rain reduces the travel of
wet cloth by up to 42% and settled snow reduces it by up to 60%. The
same factors apply to flags, without moving their poles or shadows.

Grass responds only to explicit contact points. No wind or current displaces
vegetation. The landscape overview also keeps its grass shadow fringe fixed.
Lighting can change as the sun, weather, clouds and seasons change. Water
has a 240-second cycle. Cloud drift uses the unwrapped clock. Its projected
shade preserves the contrast of cast shadows.

`MeshObjectLibrary` loads model resources and frozen spawn metadata once per
renderer catalog. Workers emit packed transforms. `FoliageViewport` uploads
shared MultiMeshes and replays presentation parameters when materials are
configured. Playback adds no object nodes or CPU mesh rebuilds.

`EnvironmentAnimationAtlas` copies the first native row of each crop strip,
including its side margins, into the runtime atlas. The surface normals and
alpha caster use that same pose. The other frames stay in the artist's files.

## Artwork and provenance

The imported grass quad, masks and noise retain their MIT notice and source hashes
in [the Pixelage asset notes](../asset/vegetation/pixelage/README.md).
Save artwork in its [Aseprite family](../art/README.md). Each tree keeps its own
canvas and root. The 21 temperate conifers share a foliage palette with distinct
crowns. Review captures use the production renderer. See [foliage](FOLIAGE_RENDERING.md)
for the drawing and lighting contract.

## Verification and preview

`tree_asset_test` checks compiled topology, normals, leaf pivots, roots and
single ownership across signed chunk seams.
`environment_animation_test` advances wind and checks that the crowns,
trunks, grass, shrubs and crops stay fixed while water moves.
`settlement_render_test` holds the entire scene still and advances just the
prop clock to check the free hem, fixed supports and the animation switch.
`prop_batch_render_test` compares poses through both prop renderers.
`water_render_test` checks coast timing, damp retreat, still ponds and
phase continuity.

Capture generated scenery through the production renderer:

```sh
/path/to/Godot --path . --minimized --resolution 1040x584 \
  --script tools/preview/environment_preview.gd -- /tmp/environment-preview 0 4 --foliage
ffmpeg -framerate 24 -i /tmp/environment-preview/frame-%04d.png \
  -c:v libx264 -crf 16 -pix_fmt yuv420p environment-preview.mp4
```

Append `--still` to disable environmental animation and capture one frame. It
also checks that advancing the clock by 37.125 seconds leaves every captured
pixel unchanged. `--foliage` frames an open meadow and wooded
shore with cloud shadows disabled; the default view includes woodland and ruins.
These captures use generated world data and the production renderer.
