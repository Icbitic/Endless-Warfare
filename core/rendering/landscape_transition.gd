class_name LandscapeTransition
extends RefCounted

# Screen coverage controls representation, never the native artwork size.
# Finish before either bounded chunk budget can be exhausted. The one-chunk
# margin is continuous (no chunk-alignment steps while panning or zooming).
const CLOSE_CELL_PIXELS = 3.0
const WIDE_CELL_PIXELS = 2.0
const BLEND_SECONDS = 0.24
const CHART_ENTER = 200.0
const CHART_EXIT = 188.0

# Fade directly between native gameplay and the chart. A stationary
# streamed camera runs one renderer, even after a short wheel reversal.
static func streamed_weight(width: float, on_map: bool) -> float:
	return 1.0 if width >= (CHART_EXIT if on_map else CHART_ENTER) else 0.0

static func weight(cell_pixels: float, cells: Vector2, mesh_budget: int, terrain_budget: int, width: float) -> float:
	var by_pixels = 1.0 - smoothstep(WIDE_CELL_PIXELS, CLOSE_CELL_PIXELS, cell_pixels)
	var chunks = cells / WorldTypes.CHUNK_SIZE
	var mesh_use = (chunks.x + 1.0) * (chunks.y + 1.0) / maxi(1, mesh_budget)
	var terrain_use = (chunks.x + 3.0) * (chunks.y + 3.0) / maxi(1, terrain_budget)
	var by_budget = smoothstep(0.55, 0.94, maxf(mesh_use, terrain_use))
	return maxf(maxf(by_pixels, by_budget), smoothstep(250.0, 500.0, width))
