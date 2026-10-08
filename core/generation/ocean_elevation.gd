class_name OceanElevation
extends RefCounted

# No chunks, scenes, caches shared between workers, or mutable world state.
# Integer-relative sampling and a global interpolation grid keep queries
# independent of region partitioning and of exploration order.
const GRID = OceanBathymetry.GRID
var _seabed: OceanBathymetry
var _islands: IslandElevation

func _init(seed_value: int, arches: Array, coast_complexity: float = TerrainGenerationProfile.DEFAULTS.ocean_coast_complexity):
	_seabed = OceanBathymetry.new(seed_value, arches)
	_islands = IslandElevation.new(_seabed, coast_complexity)

func seabed(cell: Vector2i) -> float:
	return _seabed.sample(cell)

func height(cell: Vector2i, recipe: Dictionary) -> float:
	return _islands.height(cell, recipe)
