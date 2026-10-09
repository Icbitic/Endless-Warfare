class_name OceanElevation
extends RefCounted

# Authoring/profiling sampler over the same native batches used by the server.
const GRID = 16
var _seed: int
var _arches: Array
var _profile: TerrainGenerationProfile
var _kernel = TerrainKernel.new()
var _seabed: Dictionary = {}
var _islands: Dictionary = {}

func _init(seed_value: int, arches: Array, settings: TerrainGenerationProfile = null):
	_seed = seed_value
	_arches = arches
	_profile = settings.copy() if settings else TerrainGenerationProfile.new()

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
		for arch in _arches:
			if arch.id == recipe.archipelago:
				_islands[recipe.id] = IslandGeometry.generate(recipe, _seed, _profile, arch).heights
				break
		assert(_islands.has(recipe.id), "Island height sampling requires its archipelago")
	var local: Vector2i = cell - recipe.bounds.position
	return _islands[recipe.id][local.y * recipe.bounds.size.x + local.x]
