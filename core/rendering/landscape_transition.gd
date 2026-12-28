class_name LandscapeTransition
extends RefCounted

# Screen coverage controls representation, never the native artwork size.
# Finish before either bounded chunk budget can be exhausted. The one-chunk
# margin is continuous (no chunk-alignment steps while panning or zooming).
const CLOSE_CELL_PIXELS = 3.0
const WIDE_CELL_PIXELS = 2.0
const BLEND_SECONDS = 0.24
const TREE_HANDOFF_START = 240.0
const TREE_HANDOFF_END = 340.0

static func weight(cell_pixels: float, cells: Vector2, mesh_budget: int, terrain_budget: int, width: float) -> float:
	var by_pixels = 1.0 - smoothstep(WIDE_CELL_PIXELS, CLOSE_CELL_PIXELS, cell_pixels)
	var chunks = cells / WorldTypes.CHUNK_SIZE
	var mesh_use = (chunks.x + 1.0) * (chunks.y + 1.0) / maxi(1, mesh_budget)
	var terrain_use = (chunks.x + 3.0) * (chunks.y + 3.0) / maxi(1, terrain_budget)
	var by_budget = smoothstep(0.55, 0.94, maxf(mesh_use, terrain_use))
	return maxf(maxf(by_pixels, by_budget), smoothstep(250.0, 500.0, width))

static func tree_weight(cell_pixels: float, width: float) -> float:
	# Complete the canopy handoff alongside native detail, not after it. The
	# old 340–500 band left half-visible tiny sprites over broad stand shapes
	# long after the native renderer had stopped, creating a noisy extra phase.
	return smoothstep(3.8, 6.5, cell_pixels) * (1.0 - smoothstep(TREE_HANDOFF_START, TREE_HANDOFF_END, width))

static func crown_weight(cell_pixels: float, width: float) -> float:
	# The shader already hands individual trees directly to source crowns via
	# (1 - tree_weight). A second near-distance fade exposed broad stand paint
	# between those representations, making readable crowns look translucent.
	# Fade to broad stands only once the crowns become too small to resolve.
	return (1.0-smoothstep(720.0,1100.0,width))*smoothstep(0.65,1.25,cell_pixels)
