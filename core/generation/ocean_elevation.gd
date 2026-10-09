class_name OceanElevation
extends RefCounted

# Authoring/profiling sampler over the same native batches used by the server.
const GRID = 16
var _seed: int
var _arches: Array
var _complexity: float
var _kernel = TerrainKernel.new()
var _seabed: Dictionary = {}
var _islands: Dictionary = {}

func _init(seed_value: int, arches: Array, coast_complexity: float = TerrainGenerationProfile.DEFAULTS.ocean_coast_complexity):
	_seed = seed_value
	_arches = arches
	_complexity = coast_complexity

func seabed(cell: Vector2i) -> float:
	var coords = WorldData.chunk_at(cell)
	if not _seabed.has(coords):
		if _seabed.size() >= 256:
			_seabed.erase(_seabed.keys()[0])
		_seabed[coords] = _kernel.seabed_grid(coords * 32, Vector2i.ONE * 32, _seed, _arches)
	var local = cell - coords * 32
	return _seabed[coords][local.y * 32 + local.x]

func height(cell: Vector2i, recipe: Dictionary) -> float:
	if not recipe.bounds.has_point(cell):
		return seabed(cell)
	if not _islands.has(recipe.id):
		if _islands.size() >= 16:
			_islands.erase(_islands.keys()[0])
		_islands[recipe.id] = _kernel.island_grid(recipe, _seed, _arches, _complexity)
	var local: Vector2i = cell - recipe.bounds.position
	return _islands[recipe.id][local.y * recipe.bounds.size.x + local.x]
