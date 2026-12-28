class_name TerrainGenerationContext
extends RefCounted

# Worker-owned scratch data. 1 means land here; it is not a saved tile handle.
const NEIGHBORS = [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]
var size: int
var seed_value: int
var profile: TerrainGenerationProfile
var center: Vector2i
var clearing_radius: int
var land = PackedByteArray()
var mainland = PackedByteArray()
var mainland_cells: int = 0
var land_cells: int = 0
var island_ids = PackedInt32Array()
var islands: Array[Dictionary] = []
var shores = PackedInt32Array()
var ruins: Array[Dictionary] = []
var ruin_plans: Dictionary = {}
var ruin_path_exits: Array[Dictionary] = []
var pond_count: int = 0
var climate: Dictionary = {}
var _habitat: TerrainHabitat
var _ocean_water = PackedByteArray()

func _init(size_value: int, seed_number: int, settings: TerrainGenerationProfile):
	size = size_value
	seed_value = seed_number
	profile = settings
	center = Vector2i(size / 2, size / 2)
	clearing_radius = settings.clearing_radius(size)
	land.resize(size * size)

static func stage_seed_for(base: int, salt: int) -> int:
	return (base + salt * 104729) % 2147483647

func stage_seed(salt: int) -> int:
	return stage_seed_for(seed_value, salt)

func random(salt: int) -> RandomNumberGenerator:
	var rng = RandomNumberGenerator.new()
	rng.seed = stage_seed(salt)
	return rng

func noise(salt: int, scale: float, octaves: int = 2) -> FastNoiseLite:
	var field = FastNoiseLite.new()
	field.seed = stage_seed(salt)
	field.frequency = 1.0 / scale
	field.fractal_octaves = octaves
	field.fractal_gain = 0.5
	return field

func habitat() -> TerrainHabitat:
	if _habitat == null:
		_habitat = TerrainHabitat.new(self)
	return _habitat

func ocean_water() -> PackedByteArray:
	if _ocean_water.is_empty():
		_ocean_water = TerrainKernel.new().ocean_grid(Vector2i.ONE * size, land)
	return _ocean_water

func is_land(x: int, y: int) -> bool:
	return x >= 0 and y >= 0 and x < size and y < size and land[y * size + x] != 0

func reserved(pos: Vector2i, margin: int = 0) -> bool:
	return pos.distance_squared_to(center) <= (clearing_radius + margin) * (clearing_radius + margin)

func protect_start() -> void:
	for y in range(maxi(1, center.y - clearing_radius), mini(size - 1, center.y + clearing_radius + 1)):
		for x in range(maxi(1, center.x - clearing_radius), mini(size - 1, center.x + clearing_radius + 1)):
			if Vector2i(x, y).distance_squared_to(center) <= clearing_radius * clearing_radius:
				land[y * size + x] = 1

func island_at(pos: Vector2i) -> int:
	return island_ids[pos.y * size + pos.x] if is_land(pos.x, pos.y) else -1

func find_islands() -> void:
	# The landscape can be revised while connecting islands or adding pools.
	# Ground-condition caches belong to the final mask, never an earlier pass.
	_habitat = null
	_ocean_water = PackedByteArray()
	var topology = TerrainKernel.new().land_topology(Vector2i.ONE * size, land, center)
	assert(not topology.is_empty(), "Native land topology failed")
	mainland = topology.mainland
	mainland_cells = topology.mainland_cells
	land_cells = topology.land_cells
	island_ids = topology.island_ids
	shores = topology.shores
	islands.assign(topology.islands)
