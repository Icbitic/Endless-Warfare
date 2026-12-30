class_name IslandGround
extends RefCounted

# Worker-owned, light-independent landscape fields. Material boundaries are
# evaluated on the native pixel lattice; a logical cell spans 16 native pixels.
# Low relief affects lighting only, keeping the simulation and object roots flat.
enum Kind { MEADOW, DRY, SCRUB, WET, LITTER, ROCK, TRAIL, LITTER_LIGHT, LITTER_DEEP, GRAVEL, DAMP_SOIL, TILLED, FURROW, HARDPAN, PAVER, PAVER_LIP, RUSH, GOLD, HEATH, SHALE, OCHRE, CHALK, CINDER, RILL, GLEAM, SPRING_DEEP, STREAM_BANK }
# Codes 27–30 encode the high bits of travel time on RILL pixels.
# These are not swatches. Keep the base in sync with the water shader.
const CURRENT_BASE = 27
enum Neighbour { RUINS = 1, PATH = 2 }
enum Clearance { OBJECTS = 1, SHORE_ONE = 2, SHORE_THREE = 4, SHORE_FOUR = 8 }
const Atlas = preload("res://core/rendering/settlement_atlas.gd")
const MARGIN = 2
const FIELD_SIZE = WorldTypes.CHUNK_SIZE + MARGIN * 2
const GRID = WorldTypes.CHUNK_SIZE * 3
const PATCH_SIZE = 8
const LAYERS: Array[int] = [Kind.DRY, Kind.GOLD, Kind.SCRUB, Kind.HEATH, Kind.LITTER_LIGHT, Kind.LITTER, Kind.LITTER_DEEP, Kind.WET, Kind.RUSH, Kind.DAMP_SOIL, Kind.ROCK, Kind.SHALE, Kind.GRAVEL, Kind.OCHRE, Kind.CHALK, Kind.CINDER, Kind.TRAIL]
const PALETTE = [Color("95b66c"), Color("a2bc6d"), Color("86a767"),
	Color("7ca372"), Color("7a9b66"), Color("999b76"), Color("b4a26d"),
	Color("86a765"), Color("6e9167"), Color("a6a779"), Color("8c754e"), Color("976e4f"), Color("7a5741"),
	Color("bf9e6b"), Color("c4b290"), Color("908166"),
	Color("70a581"), Color("bcbc6b"), Color("75965c"), Color("ada28d"),
	Color("c39873"), Color("c5b797"), Color("858078"), Color("609887"), Color("aacdb2"),
	Color("457567"), Color("706445")]
const OFFSETS = [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]
var palette = PackedColorArray(PALETTE)
var world: WorldData
var coords: Vector2i
var origin: Vector2i
var base: Vector2i
var land = PackedByteArray()
var mud = PackedByteArray()
var heights = PackedFloat32Array()
var crowns = PackedFloat32Array()
var blocked = PackedByteArray()
var coast = PackedByteArray()
var pools = PackedByteArray()
var trails: Array[Dictionary] = []
var beds: Dictionary[Vector2i, bool] = {}
var _springs: Array[Dictionary] = []
var _thermal_pool := Vector3.ZERO
var _scuffs: Dictionary[Vector2i, Vector2i] = {}
var _treads: Array[Dictionary] = []
# Coarse material beneath a narrower native track or small soil mark.
var _underpaint: Dictionary[Vector2i, int] = {}
var litter_level: int = 2
var _habitat_material = PackedVector4Array()
var _habitat_relief = PackedVector4Array()
var _kinds = PackedByteArray()
var _trail_coverage = PackedFloat64Array()
var _near_structures = PackedByteArray()
var _detail_clearance = PackedByteArray()
var _litter = PackedFloat64Array()
var _geology = PackedFloat64Array()
var _kernel = RenderKernel.new()
var _tiles = PackedInt32Array()
var _plants = PackedInt32Array()
var _objects = PackedByteArray()
var _tree_sum = PackedInt32Array()
var _tree_disk = PackedInt32Array()
var _banks = PackedByteArray()
var _districts = PackedByteArray()
var _water_bodies = PackedByteArray()

func tile_at(p: Vector2i) -> int:
	var i = _index(p)
	return _tiles[i] if i >= 0 else world.get_cell(p.x,p.y,0)

func plant_at(p: Vector2i) -> int:
	var i = _index(p)
	return _plants[i] if i >= 0 else world.get_cell(p.x,p.y,WorldTypes.Layer.PLANT)

func has_layer(p: Vector2i, layer: int) -> bool:
	var i = _index(p)
	return (_objects[i] & (1 << layer)) != 0 if i >= 0 else world.get_cell(p.x,p.y,layer) >= 0

func is_blocked(p: Vector2i) -> bool:
	var i = _index(p)
	if i >= 0: return _objects[i] != 0 or _plants[i] == WorldTypes.Tile.TREE
	for layer in range(WorldTypes.Layer.PATH,WorldTypes.Layer.PLANT):
		if world.get_cell(p.x,p.y,layer) >= 0: return true
	return world.get_cell(p.x,p.y,WorldTypes.Layer.PLANT) == WorldTypes.Tile.TREE

func tree_count(p: Vector2i, radius: int, circular: bool = false) -> int:
	var local = p - base
	if (circular and radius != 5) or local.x < radius or local.y < radius or local.x + radius >= GRID or local.y + radius >= GRID:
		var count = 0
		for y in range(-radius,radius+1):
			for x in range(-radius,radius+1):
				if (not circular or x*x+y*y <= radius*radius) and plant_at(p+Vector2i(x,y)) == WorldTypes.Tile.TREE: count += 1
		return count
	if circular: return _tree_disk[local.y*GRID+local.x]
	var a = local - Vector2i.ONE*radius
	var b = local + Vector2i.ONE*(radius+1)
	var stride = GRID+1
	return _tree_sum[b.y*stride+b.x]-_tree_sum[a.y*stride+b.x]-_tree_sum[b.y*stride+a.x]+_tree_sum[a.y*stride+a.x]


static func geographic_palette(geographic: Vector2i, seed_value: int) -> PackedColorArray:
	var pigments = PackedColorArray(PALETTE)
	var climate = WorldClimate.normals(Vector2(geographic),seed_value)
	var shift: Color = climate.ground-PALETTE[Kind.MEADOW]
	# Mineral shelves retain their stone colour. Pockets of scrub hold a
	# little more green than the surrounding dry grass or tundra.
	# Lowland reeds follow water, even at the dry end of the rainfall range.
	# Keep the downs a sun-bleached olive, separate from the beach pigment.
	var arid := smoothstep(.02,.19,shift.r) * (1.0-smoothstep(32.0,43.0,absf(climate.latitude)))
	for kind_id in range(pigments.size()):
		var amount = 0.38 if kind_id in [Kind.ROCK,Kind.SHALE,Kind.GRAVEL,Kind.TRAIL,Kind.DAMP_SOIL,Kind.TILLED,Kind.FURROW,Kind.HARDPAN,Kind.PAVER,Kind.PAVER_LIP] else 1.0
		if kind_id >= Kind.OCHRE: amount = 0.12
		if kind_id == Kind.SCRUB: amount = 0.72
		if kind_id in [Kind.WET,Kind.RUSH]: amount -= .66 * arid
		if kind_id == Kind.GOLD: amount -= .86 * arid
		if kind_id in [Kind.LITTER_LIGHT,Kind.LITTER,Kind.LITTER_DEEP]: amount -= .22 * arid
		pigments[kind_id] = pigments[kind_id]+shift*amount
	return pigments

func _init(source: WorldData, owner: Vector2i, leaf_volume: int = 2, overview: bool = false) -> void:
	world = source
	litter_level = clampi(leaf_volume,0,3)
	coords = owner
	origin = owner * WorldTypes.CHUNK_SIZE
	base = origin - Vector2i.ONE * WorldTypes.CHUNK_SIZE
	if world.climate_enabled:
		palette = geographic_palette(origin + Vector2i.ONE*(WorldTypes.CHUNK_SIZE/2) + world.climate_offset,world.climate_seed)
	var surveyed = 0
	var chunks: Array = []
	for delta: Vector2i in ChunkInterest.HALO:
		var point = coords+delta
		if not world.chunks.has(point): continue
		var chunk: WorldChunkData = world.chunks[point]
		if not chunk.landform_height.is_empty() or not chunk.elevation.is_empty():
			surveyed |= 1 << ((delta.y + 1) * 3 + delta.x + 1)
		chunks.append({"coords":point,"terrain":chunk.terrain,"objects":chunk.objects,"elevation":chunk.elevation,
			"landform_height":chunk.landform_height,"water_bodies":chunk.water_bodies})
	var fields = _kernel.habitat_fields(coords,chunks,world.map_size,overview)
	land = fields.land
	mud = fields.mud
	heights = fields.heights
	crowns = fields.crowns
	blocked = fields.blocked
	coast = fields.coast
	pools = fields.pools
	_tiles = fields.tiles
	_plants = fields.plants
	_objects = fields.objects
	_tree_sum = fields.tree_sum
	_tree_disk = fields.tree_disk
	_banks = fields.banks
	_water_bodies = fields.water_bodies
	if world.climate_enabled:
		fields.climate = _climate_samples()
		if surveyed:
			fields.surveyed = surveyed
			fields.district_origin = base + world.climate_offset
			fields.district_seed = world.climate_seed
	var samples = _kernel.habitat_samples(base,world.world_seed,litter_level,fields)
	_habitat_material = samples.material
	_habitat_relief = samples.relief
	_litter = samples.litter
	_geology = samples.geology
	var thresholds = _build_trails()
	_prepare_trail_coverage()
	# Worker-local categorical materials and repeated spatial predicates share
	# the same immutable inputs and authored mask packer.
	var layout = _kernel.habitat_layout(base,world.world_seed,litter_level,fields,samples,_trail_coverage)
	_kinds = layout.kinds
	_districts = layout.districts
	# Carry the earth shoulder along the road and through each junction.
	# Use the same native transition masks as the surrounding yard.
	for index in thresholds: _kinds[index] = Kind.TRAIL
	_near_structures = layout.neighbours
	_detail_clearance = layout.clearance
	# The ecology keeps a full cell clear of roots. Save the original
	# ground on either side of the much narrower painted track.
	for tread in _treads:
		for step in range(1, tread.steps + 1):
			var cell: Vector2i = tread.root + tread.direction * step
			var index = _index(cell)
			if index < 0 or _underpaint.has(cell): continue
			_underpaint[cell] = _kinds[index]
			_kinds[index] = Kind.TRAIL
			_trail_coverage[index] = 1.0

# Both native terrain passes share one climate sample per source chunk.
# Keep the geographic address independent of which neighbour owns this halo.
func _climate_samples() -> PackedVector4Array:
	var samples = PackedVector4Array()
	var size = WorldTypes.CHUNK_SIZE
	for y in range(3):
		for x in range(3):
			var center = base + Vector2i(x, y) * size + Vector2i.ONE * (size / 2)
			var climate = WorldClimate.normals(Vector2(center + world.climate_offset), world.climate_seed)
			var region: int = climate.region
			# Wet subtropical woodland shares the rainforest floor.
			if region == WorldClimate.Region.SUBTROPICAL and climate.moisture >= WorldClimate.DRY_WOODLAND_MOISTURE:
				region = WorldClimate.Region.EQUATORIAL
			samples.append(Vector4(
				smoothstep(55.0, 76.0, absf(climate.latitude)),
				(1.0 - smoothstep(0.38, 0.64, climate.moisture)) * smoothstep(8.0, 22.0, climate.temperature),
				smoothstep(19.0, 26.0, climate.temperature) * smoothstep(0.5, 0.8, climate.moisture),
				region))
	return samples

func _noise(p: Vector2i, salt: int, period: int) -> float:
	return _kernel.habitat_noise(p, salt, period, world.world_seed)

static func noise_at(p: Vector2i, salt: int, period: int, seed_value: int) -> float:
	# Integer lattice addresses retain full precision at remote world positions.
	var first = Vector2i(WorldTypes.floor_div(p.x, period), WorldTypes.floor_div(p.y, period))
	var t = Vector2(posmod(p.x, period), posmod(p.y, period)) / period
	t = t * t * (Vector2.ONE * 3.0 - t * 2.0)
	var values: Array[float] = []
	for d in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]:
		values.append(WorldTypes.coordinate_hash(first.x + d.x, first.y + d.y, seed_value + salt) / 2147483647.0 - .5)
	return lerpf(lerpf(values[0], values[1], t.x), lerpf(values[2], values[3], t.x), t.y)

static func coarse(p: Vector2i, seed_value: int, elevation: float, coast_distance: float, pool_distance: float, coverage: float, wet_ground: bool) -> Array:
	var block = Vector2i(WorldTypes.floor_div(p.x, PATCH_SIZE), WorldTypes.floor_div(p.y, PATCH_SIZE))
	var key = WorldTypes.coordinate_hash(block.x, block.y, seed_value + 31711)
	if not patch_rect(block, seed_value).has_point(p) or ((key >> 22) & 255) > 150:
		return [Vector4.ZERO, Vector4.ZERO]
	var exposed = 1.0 - smoothstep(2.0, 15.0, coast_distance)
	var damp = 1.0 - smoothstep(1.0, 7.0, pool_distance)
	var climate = noise_at(p, 83021, 24, seed_value)
	var gp = Vector2i(WorldTypes.floor_div(p.x * 68 + p.y * 25, 100), WorldTypes.floor_div(p.y * 115 - p.x * 12, 100))
	var rock = clampf(.38 + noise_at(gp, 70111, 31, seed_value) * 1.3 + minf(elevation, 22.0) * .006, 0.0, 1.0)
	rock *= smoothstep(2.0, 5.0, coast_distance) * (1.0 - damp * .85)
	var dry = exposed * clampf(.65 + climate * 1.6, .1, 1.0) * (1.0 - damp)
	var wet = maxf(damp * .88, .66 if wet_ground else 0.0)
	var litter = clampf((coverage - .4) * 1.2, 0.0, 1.0)
	var scrub = clampf(dry * .55 + rock * .65 + climate * .2 - coverage * .3, 0.0, 1.0)
	return [Vector4(rock, dry, wet, litter), Vector4(scrub, 0, 0, 0)]

func _index(p: Vector2i) -> int:
	var local = p - base
	return local.y * GRID + local.x if local.x >= 0 and local.x < GRID and local.y >= 0 and local.y < GRID else -1

func has_neighbourhood(p: Vector2i, radius: int) -> bool:
	var local = p-base
	return local.x >= radius and local.y >= radius and local.x < GRID-radius and local.y < GRID-radius

func detail_sites(halo: int, salt: int, nest_period: int) -> PackedInt32Array:
	return _kernel.habitat_sites(base, world.world_seed + salt, halo, nest_period,
			_tiles, _plants, _kinds, coast, pools, _banks, _water_bodies)

func district_at(p: Vector2i) -> int:
	var i = _index(p)
	return _districts[i] if i >= 0 and not _districts.is_empty() else TerrainHabitat.District.COMMON

func kind_at(p: Vector2i) -> int:
	var i = _index(p)
	return _kinds[i] if i >= 0 else Kind.MEADOW

func rock_potential(p: Vector2i) -> float:
	var i = _index(p)
	if i < 0: return 0.0
	if land[i] != 0: return _geology[i]
	var point = Vector2i(WorldTypes.floor_div(p.x * 68 + p.y * 25,100),WorldTypes.floor_div(p.y * 115 - p.x * 12,100))
	return clampf(.38 + _noise(point,70111,31) * 1.3 + minf(heights[i],22.0)*.006,0.0,1.0)

func litter_amount(p: Vector2i) -> float:
	var i = _index(p)
	return _litter[i] if i >= 0 else 0.0

func leaf_kind(p: Vector2i) -> int:
	var amount = litter_amount(p)
	if amount < .22: return Kind.MEADOW
	return Kind.LITTER_LIGHT if amount < .46 else (Kind.LITTER if amount < .92 else Kind.LITTER_DEEP)

# Suitability chooses materials; authored TerrainTransitionMasks draw the joins.
func _habitat(p: Vector2i) -> Array:
	var i = _index(p)
	return [_habitat_material[i],_habitat_relief[i]] if i >= 0 else [Vector4.ZERO,Vector4.ZERO]

func pooling_at(p: Vector2i) -> float:
	# Presentation-only storage potential. Geometry and distance to the sea
	# govern pooling, independently of the categorical grass/sand paint edges.
	var i = _index(p)
	if i < GRID or i >= GRID * (GRID - 1) or i % GRID == 0 or i % GRID == GRID - 1 or land[i] == 0:
		return 0.0
	var height = minf(heights[i],32.0)
	var west = minf(heights[i - 1],32.0)
	var east = minf(heights[i + 1],32.0)
	var north = minf(heights[i - GRID],32.0)
	var south = minf(heights[i + GRID],32.0)
	var slope = Vector2(east - west,south - north) * 0.0765
	var curvature = ((west + east + north + south) * 0.25 - height) * 0.09
	var hollow = smoothstep(0.001,0.025,curvature)
	var crest = smoothstep(0.001,0.025,-curvature)
	var storage = lerpf(0.45,0.95,maxf(hollow,_habitat_material[i].z * 0.9)) * (1.0 - crest * 0.75)
	var drainage = smoothstep(2.0,10.0,float(coast[i]))
	return storage * drainage * (1.0 - smoothstep(0.08,0.24,slope.length()))

static func patch_rect(block: Vector2i, seed_value: int) -> Rect2i:
	var key = WorldTypes.coordinate_hash(block.x, block.y, seed_value + 31711)
	var size = Vector2i(1 + int(key % 5 == 0), 1 + int((key >> 5) % 7 == 0))
	var position = block * PATCH_SIZE + Vector2i(1 + (key >> 10) % (PATCH_SIZE - size.x - 1),
		1 + (key >> 16) % (PATCH_SIZE - size.y - 1))
	return Rect2i(position, size)

# Two vec4 bands retain independent material and low-relief data. Material
# weights are categorical here: no interpolated scalar can redraw an edge.
func sample(p: Vector2i) -> Array:
	var i = _index(p)
	if i < 0 or land[i] == 0: return [Vector4.ZERO, Vector4.ZERO]
	var selected = _kinds[i]
	var a = Vector4.ZERO
	var b = Vector4(0, 0, _habitat_relief[i].z, _habitat_relief[i].w)
	if selected >= Kind.RUSH: b.x = -selected
	elif selected == Kind.ROCK: a.x = 1.0
	elif selected == Kind.DRY: a.y = 1.0
	elif selected == Kind.WET: a.z = 1.0
	elif selected == Kind.DAMP_SOIL: a.z = -1.0
	elif selected == Kind.LITTER_LIGHT: a.w = .33
	elif selected == Kind.LITTER: a.w = .66
	elif selected == Kind.LITTER_DEEP: a.w = 1.0
	elif selected == Kind.GRAVEL: a.x = .5
	elif selected == Kind.SCRUB: b.x = 1.0
	elif selected == Kind.TRAIL: b.y = 1.0
	return [a,b]

static func kind(value: Array) -> int:
	var a: Vector4 = value[0]
	var b: Vector4 = value[1]
	if b.x < 0.0: return -int(b.x)
	var selected = Kind.MEADOW
	if a.y > .55: selected = Kind.DRY
	if b.x > .55: selected = Kind.SCRUB
	if a.w > .20: selected = Kind.LITTER_LIGHT if a.w < .5 else (Kind.LITTER if a.w < .85 else Kind.LITTER_DEEP)
	if a.z > .48: selected = Kind.WET
	if a.z < -.5: selected = Kind.DAMP_SOIL
	if a.x > .35: selected = Kind.GRAVEL if a.x < .85 else Kind.ROCK
	if b.y > .48: selected = Kind.TRAIL
	return selected

# Worn yards and wave-scoured shelves use the same native transition masks
# as the adjoining ground. Work in world cells before grass and detail
# placement so a plant never grows through the exposed stone underneath it.
const APRONS = {
	"sea-arch": Vector2(2.7, 2.1), "stacks": Vector2(2.4, 1.7), "shelf-rock": Vector2(2.3, 1.7),
	"basalt": Vector2(3.0, 2.1), "spire": Vector2(3.3, 2.1), "tower": Vector2(2.6, 2.2),
	"beacon": Vector2(2.1, 1.8), "signal": Vector2(2.1, 1.8), "crane": Vector2(2.5, 2.1), "well": Vector2(2.4, 1.9),
	"millstone": Vector2(2.3, 2.1), "kiln": Vector2(2.5, 2.0), "cart": Vector2(2.0, 1.8),
	"bench": Vector2(2.6, 1.9), "sawhorse": Vector2(2.1, 1.5),
	"pump": Vector2(2.6, 1.8), "produce": Vector2(2.4, 1.7), "forge": Vector2(2.0, 2.0),
	"fire-ring": Vector2(1.9, 1.6), "chopping-block": Vector2(1.6, 1.4),
	"stall": Vector2(2.1, 1.8), "thatch": Vector2(2.2, 1.7), "hand-pump": Vector2(1.6, 1.4),
	"baker-stall": Vector2(2.9, 2.2), "potter-stall": Vector2(2.8, 2.2), "palm-stall": Vector2(2.9, 2.1),
	"cloth-stall": Vector2(2.4, 2.0), "fruit-stall": Vector2(2.4, 2.0),
	"cider-press": Vector2(2.5, 2.0), "bread-oven": Vector2(2.0, 1.7),
	"saw-frame": Vector2(2.6, 1.9), "indigo-vat": Vector2(2.1, 1.7),
	"storm-bell": Vector2(1.9, 1.7),
}
# Permanent stacks wear the ground. A basket or wash basin can sit on grass.
const STOCK = {
	"casks": Vector2(1.9, 1.3), "beams": Vector2(1.9, 1.3),
	"woodpile": Vector2(1.6, 1.3),
	"trestle": Vector2(1.4, 1.2), "planks": Vector2(1.6, 1.3),
	"baking-table": Vector2(1.7, 1.3), "wood-shed": Vector2(1.8, 1.5),
	"dye-rail": Vector2(1.8, 1.3), "madder-rail": Vector2(1.8, 1.3),
	"spinning-wheel": Vector2(1.7,1.4), "plane-bench": Vector2(2.2,1.5),
	"madder-vat": Vector2(1.7, 1.4), "loom": Vector2(1.9, 1.5),
}
# A working surface wears on the walk to a lane. Stop at obstructions,
# including the planted edges of gardens. The same short sight line is
# available from either chunk's halo and uses no temporary pathfinding.
func _approach(root: Vector2i, fixtures: Dictionary = {}) -> Vector2i:
	var nearest = Vector2i.ZERO
	var limit = 6
	for step in OFFSETS:
		for distance in range(1, limit):
			var p: Vector2i = root + step * distance
			if fixtures.has(p) or tile_at(p) not in [WorldTypes.Tile.LAND, WorldTypes.Tile.MUD]: break
			if has_layer(p, WorldTypes.Layer.PATH):
				nearest = step * distance
				limit = distance
				break
			if is_blocked(p) or plant_at(p) >= 0: break
	return nearest

# Scenery belongs to patches of terrain, even away from roads. A seam of
# exposed rock runs between outcrops, water follows the fall of the ground,
# and traffic wears a short walk between things used together.
# Inner and outer materials, radius at the root, possible other ends.
const SITES = {
	"ore-chute": [Kind.SHALE, Kind.OCHRE, 2.7, ["copper-lode", "ore-cart"]],
	"mill-wheel": [Kind.DAMP_SOIL, Kind.WET, 2.1, ["sluice"]],
	"grape-vine": [Kind.LITTER_LIGHT, Kind.SCRUB, 1.65, []],
	"fallen-mill": [Kind.GRAVEL, Kind.DRY, 2.45, ["beams"]],
	"sulphur": [Kind.CHALK, Kind.OCHRE, 2.25, ["hot-spring"]],
	"sun-gate": [Kind.GRAVEL, Kind.HEATH, 2.1, []],
	"hollow-root": [Kind.LITTER_DEEP, Kind.LITTER, 2.3, ["old-growth"]],
	"torn-canopy": [Kind.DRY, Kind.GRAVEL, 2.1, []],
	"hoist": [Kind.GRAVEL, Kind.DRY, 1.9, ["cargo"]],
	"quarry-face": [Kind.ROCK, Kind.SHALE, 3.4, ["copper-lode", "adit"]],
	"hot-spring": [Kind.CHALK, Kind.SHALE, 2.65, ["mudpot"]],
	"basalt-spires": [Kind.CINDER, Kind.SHALE, 3.5, ["basalt", "pillow-lava"]],
	"old-growth": [Kind.LITTER_DEEP, Kind.LITTER, 2.75, ["nurse-log"]],
	"broken-snag": [Kind.LITTER, Kind.HEATH, 1.9, ["windthrow"]],
	"wrecked-beacon": [Kind.GRAVEL, Kind.ROCK, 2.35, ["fallen-signal", "beams"]],
	"guardian": [Kind.GRAVEL, Kind.HEATH, 1.45, []],
	"adit": [Kind.SHALE, Kind.OCHRE, 3.3, ["copper-lode", "scree"]],
	"copper-lode": [Kind.OCHRE, Kind.SHALE, 2.35, ["scree"]],
	"apple-tree": [Kind.LITTER_LIGHT, Kind.SCRUB, 1.55, []],
	"pear-tree": [Kind.LITTER_LIGHT, Kind.SCRUB, 1.6, []],
	"sluice": [Kind.WET, Kind.RUSH, 1.5, []],
	"sun-shrine": [Kind.GRAVEL, Kind.LITTER_LIGHT, 1.9, ["column"]],
	"windthrow": [Kind.LITTER, Kind.DRY, 2.25, ["drift-root"]],
	"travertine": [Kind.RUSH, Kind.WET, 2.45, []],
	"mudpot": [Kind.CINDER, Kind.SHALE, 2.05, []],
	"salt-crust": [Kind.CHALK, Kind.GRAVEL, 2.15, []],
	"hoodoo": [Kind.OCHRE, Kind.SHALE, 2.8, ["scree"]],
	"scree": [Kind.OCHRE, Kind.SHALE, 1.7, []],
	"pillow-lava": [Kind.CINDER, Kind.ROCK, 2.3, []],
	"erratic": [Kind.CINDER, Kind.ROCK, 2.25, []],
	"ice-lens": [Kind.CINDER, Kind.SHALE, 2.15, []],
	"fossil": [Kind.CHALK, Kind.SHALE, 2.6, []],
	"tree-fern": [Kind.LITTER, Kind.HEATH, 2.1, []],
	"buttress": [Kind.LITTER_DEEP, Kind.LITTER, 2.3, []],
	"bromeliad": [Kind.LITTER_LIGHT, Kind.SCRUB, 1.7, []],
	"yucca": [Kind.GRAVEL, Kind.DRY, 1.8, []],
	"prickly-pear": [Kind.GRAVEL, Kind.DRY, 1.65, []],
	"aloe-bloom": [Kind.SCRUB, Kind.DRY, 1.65, []],
	"bracket-stump": [Kind.LITTER_DEEP, Kind.LITTER_LIGHT, 1.8, []],
	"thorn-rose": [Kind.MEADOW, Kind.SCRUB, 1.85, []],
	"cloudberry-mound": [Kind.WET, Kind.HEATH, 1.8, []],
	"rock-shelter": [Kind.ROCK, Kind.GRAVEL, 2.45, ["shelf-rock"]],
	"waystone": [Kind.GRAVEL, Kind.DRY, 1.95, ["rubble"]],
	"flag-cairn": [Kind.GRAVEL, Kind.DRY, 1.65, ["rubble"]],
	"windsock": [Kind.GRAVEL, Kind.DRY, 1.55, ["expedition-sled", "beams"]],
	"arch": [Kind.GRAVEL, Kind.DRY, 1.9, ["column"]],
	"wellspring": [Kind.WET, Kind.SCRUB, 2.75, []],
	"nurse-log": [Kind.LITTER_DEEP, Kind.LITTER_LIGHT, 2.6, ["drift-root"]],
	"trail-tent": [Kind.TRAIL, Kind.DRY, 1.85, ["fire-ring"]],
	"survey-tripod": [Kind.TRAIL, Kind.DRY, 1.65, ["chart-board", "trail-map", "herbarium"]],
}

func _spring_space(i: int) -> bool:
	if i < 0 or _plants[i] >= 0 or _objects[i] != 0: return false
	if not land[i]: return _water_bodies[i] == WorldTypes.WaterBody.POND
	return _tiles[i] != WorldTypes.Tile.SAND and _kinds[i] != Kind.TRAIL

# Spring water wells up underneath the stone. A shallow bay can join the
# nearest pond when its bank is low and unobstructed. Otherwise it stays a pool.
func _spring(root: Vector2i, key: int) -> Vector2i:
	const N = WorldTypes.CELL_PIXELS
	var end := Vector2i.ZERO
	var foot := Vector2(N*.5,N)
	var points := PackedVector2Array()
	var best := 21
	var source: float = heights[_index(root)]
	for y in range(5):
		for x in range(-4,5):
			var target := Vector2i(x,y)
			var cost := target.length_squared() + maxi(0, 2-y)*2
			if cost >= best: continue
			var i := _index(root+target)
			if i < 0 or land[i] or _water_bodies[i] != WorldTypes.WaterBody.POND: continue
			var mouth := (Vector2(target) + Vector2(.5,.5))*N
			var line := mouth - foot
			var mid := foot + line*.5 + Vector2(0, minf(absf(line.x)*.24,13.0))
			var route := PackedVector2Array()
			var steps := ceili(line.length()*.38)
			var height := source
			for step in range(steps+1):
				var t := float(step)/steps
				var p := foot.lerp(mid,t).lerp(mid.lerp(mouth,t),t)
				var j := _index(root + Vector2i((p/N).floor()))
				if not _spring_space(j): break
				if not land[j]:
					route.append(p)
					end = target
					points = route
					best = cost
					break
				if heights[j] > height + .65: break
				height = minf(height,heights[j])
				route.append(p)
	# Use the same chunk-local native bounds for painting and reflection
	# culling, including a mouth or a source in a neighbouring chunk.
	var anchor := (root - origin) * N
	var center := anchor + Vector2i(N/2,N+4)
	var bounds := Rect2i(center-Vector2i(22,14), Vector2i(45,34))
	if not points.is_empty():
		bounds = bounds.merge(Rect2i(anchor + Vector2i(points[-1]) - Vector2i(19,18), Vector2i(39,37)))
	_springs.append({"root":root,"end":end,"points":points,"phase":key%31,"bounds":bounds})
	return end

func _place_site(root: Vector2i, kind: String, fixtures: Array[Dictionary]) -> void:
	var site: Array = SITES[kind]
	if kind == "hot-spring":
		# The paired outlets straddle a single basin. Both are within the
		# 16-cell halo of every chunk that touches the water.
		for other in fixtures:
			if other.kind == "mudpot" and root.distance_squared_to(other.cell) <= 13 * 13:
				var middle := Vector2(root - origin) + Vector2(other.cell - root) * 0.5 + Vector2(0.5, 0.5)
				_thermal_pool = Vector3(middle.x, middle.y, 1.0)
				break
	var key = WorldTypes.coordinate_hash(root.x,root.y,world.world_seed + 61501)
	var side = -1 if key & 1 else 1
	var end = Vector2i(side * 2, 1 if key & 2 else -1)
	if kind in ["wellspring","travertine"]:
		end = _spring(root,key)
		if end == Vector2i.ZERO: end = Vector2i(side,1)
	else:
		var limit = 26
		for other in fixtures:
			var d: Vector2i = other.cell - root
			if d.length_squared() < limit and other.kind in site[3]:
				limit = d.length_squared()
				end = d
	var line = Vector2(end)
	var radius: float = site[2]
	var reach = Vector2i.ONE * ceili(radius + .4)
	var lo = end.min(Vector2i.ZERO) - reach
	var hi = end.max(Vector2i.ZERO) + reach
	for y in range(lo.y,hi.y + 1):
		for x in range(lo.x,hi.x + 1):
			var cell = root + Vector2i(x,y)
			var i = _index(cell)
			if i < 0 or not land[i] or blocked[i] or _plants[i] >= 0 or _underpaint.has(cell): continue
			if _kinds[i] == Kind.TRAIL: continue
			var p = Vector2(x,y)
			var t = clampf(p.dot(line) / line.length_squared(), 0.0, 1.0)
			var mark = WorldTypes.coordinate_hash(cell.x,cell.y,world.world_seed + 8077)
			var wear = (mark % 11 - 5) * .103 + x * side * .08
			var distance = p.distance_to(line * t) + wear
			var width = radius * (1.0 - .55 * t)
			if distance >= width: continue
			if _kinds[i] == Kind.ROCK and site[0] < Kind.RUSH and site[0] != Kind.WET: continue
			if _tiles[i] == WorldTypes.Tile.SAND: continue
			_kinds[i] = site[0] if distance < width * .67 else site[1]

func place_aprons(fixtures: Array[Dictionary]) -> void:
	if fixtures.is_empty(): return
	var occupied = {}
	for fixture in fixtures: occupied[fixture.cell] = true
	for fixture in fixtures:
		var kind: String = fixture.kind
		if SITES.has(kind) and not is_blocked(fixture.cell):
			_place_site(fixture.cell,kind,fixtures)
			continue
		var radius: Vector2 = APRONS.get(kind, STOCK.get(kind, Vector2.ZERO))
		if radius == Vector2.ZERO: continue
		var root: Vector2i = fixture.cell
		if is_blocked(root): continue
		var stone = kind in ["sea-arch", "stacks", "shelf-rock", "basalt", "spire", "beacon", "signal", "tower"]
		var approach = Vector2i.ZERO if stone or STOCK.has(kind) else _approach(root, occupied)
		var direction = approach.sign()
		if approach != Vector2i.ZERO:
			var key = WorldTypes.coordinate_hash(root.x, root.y, world.world_seed + 9841)
			# Walk from the road centre to the work surface, narrowing to
			# the same width as a lane, rather than a whole terrain cell.
			var distance = absi(approach.x) + absi(approach.y)
			for step in range(1, distance):
				_trail_coverage[_index(root + direction * step)] = 1.0
			_treads.append({"root": root + approach, "direction": -direction, "steps": distance, "key": key, "work": true})
		var reach = Vector2i(radius.ceil())
		for y in range(-reach.y, reach.y + 1):
			for x in range(-reach.x, reach.x + 1):
				var p = root + Vector2i(x,y)
				var i = _index(p)
				if i < 0 or not land[i] or blocked[i] or _underpaint.has(p): continue
				var key = WorldTypes.coordinate_hash(p.x, p.y, world.world_seed + 8077)
				var wear = (key % 11 - 5) * .052
				if stone:
					var d = (Vector2(x, y + .28) / radius).length_squared() + wear
					if d <= 1.05:
						_kinds[i] = Kind.ROCK if d < .57 or _kinds[i] == Kind.ROCK else Kind.GRAVEL
					continue
				if _kinds[i] in [Kind.ROCK, Kind.GRAVEL, Kind.TRAIL] or plant_at(p) >= 0: continue
				# Bias wear towards the street. An isolated object only
				# scuffs the patch immediately at its feet.
				var shift = Vector2(direction) * .38 if approach != Vector2i.ZERO else Vector2(0,.28)
				var d = ((Vector2(x,y) - shift) / radius).length_squared() + wear
				if d < .34: _kinds[i] = Kind.TRAIL
				elif d < .80: _kinds[i] = Kind.DRY

# Register exposed soil to the actual scattered foot. Broad shelves and
# pond banks keep their ordinary four-corner terrain transitions.
func place_scuffs(details: Array[Dictionary], layout: MeshObjectBuilder.Layout) -> void:
	for item in details:
		if not item.get("scuff", false): continue
		var cell: Vector2i = item.cell
		var kind = kind_at(cell)
		if kind == Kind.DAMP_SOIL and OFFSETS.any(func(d): return kind_at(cell+d) == Kind.DAMP_SOIL): continue
		_underpaint[cell] = Kind.WET if kind == Kind.DAMP_SOIL else Kind.MEADOW
		var root: Vector3 = layout.detail(item).transform.origin
		_scuffs[cell] = Vector2i((Vector2(root.x, root.z / FoliageChunkBuilder.GROUND_SCALE) * WorldTypes.PIXELS_PER_UNIT).round())

func texture_field(borders: TerrainTransitionMasks, compact: bool = false) -> Dictionary:
	# One sampler holds categorical native pixels plus a relief/pooling strip.
	# Packing bounds sampler use alongside water and reflection fields.
	var side = FIELD_SIZE * WorldTypes.CELL_PIXELS
	var slope_values = PackedVector2Array()
	slope_values.resize(FIELD_SIZE*FIELD_SIZE)
	var counts = {}
	var names = Kind.keys()
	var slopes = 0
	for y in range(FIELD_SIZE):
		for x in range(FIELD_SIZE):
			var p = origin + Vector2i(x - MARGIN, y - MARGIN)
			var i = _index(p)
			var slope = Vector2(_habitat_relief[i].z,_habitat_relief[i].w)
			slope_values[y*FIELD_SIZE+x] = slope
			if x >= MARGIN and y >= MARGIN and x < FIELD_SIZE - MARGIN and y < FIELD_SIZE - MARGIN and land[i] != 0:
				var selected = names[_kinds[i]]
				counts[selected] = counts.get(selected, 0) + 1
				slopes += int(slope.length() > .04)
	# The native packer runs the same authored masks, layer order and final
	# connected-fleck cleanup. It changes no material choice or native pixel.
	var materials = PackedByteArray()
	var width = FIELD_SIZE+2
	materials.resize(width*width)
	for y in range(width):
		for x in range(width):
			materials[y*width+x] = kind_at(origin+Vector2i(x-MARGIN-1,y-MARGIN-1))
	for cell in _underpaint:
		var local = cell - origin + Vector2i.ONE * (MARGIN + 1)
		if Rect2i(0, 0, width, width).has_point(local):
			materials[local.y * width + local.x] = _underpaint[cell]
	# Open chunks use one byte per native pixel. Roofed chunks also store
	# rain coverage, snow coverage and the direction of its edge.
	var channels = 1 if compact else 4
	var row_bytes = side * channels
	var data = _kernel.habitat_texture(origin, materials, slope_values, borders.coverage, compact)
	if not _scuffs.is_empty(): _paint_scuffs(data, side, channels)
	if not _springs.is_empty(): _paint_rills(data, side, channels)
	if not _treads.is_empty(): _paint_treads(data, side, channels)
	if not beds.is_empty(): _paint_beds(data, side, channels)
	# The coarse strip's blue channel was unused. Keep every existing native
	# material/shelter pixel and slope byte intact, with no new GPU allocation.
	for y in range(FIELD_SIZE):
		for x in range(FIELD_SIZE):
			var p = origin + Vector2i(x - MARGIN,y - MARGIN)
			data[(side + y) * row_bytes + x * 4 + 2] = roundi(pooling_at(p) * 255.0)
	# Godot converts Color shader arguments to linear. Transfer numeric RGB so
	# native and map shaders each perform exactly one display-to-linear decode.
	var pigments = PackedVector3Array()
	for colour: Color in palette: pigments.append(Vector3(colour.r,colour.g,colour.b))
	return {"values": data, "size": Vector2i(row_bytes / 4, side + FIELD_SIZE), "counts": counts, "slope_cells": slopes,
		"transition_family": "TerrainTransitionMasks", "palette": pigments, "thermal_pool": _thermal_pool}

func _build_trails() -> PackedInt32Array:
	var thresholds = PackedInt32Array()
	var area = Rect2i(origin - Vector2i.ONE * 24, Vector2i.ONE * 80)
	# The 24-cell reach fits in the adjacent chunks. The chart may hold a
	# whole island. Keep capture_region's row order for trail segments.
	for slot in 9:
		var owner := coords + Vector2i(slot % 3 - 1, slot / 3 - 1)
		if not world.chunks.has(owner): continue
		var field: PackedByteArray = world.chunks[owner].settlement
		for local: Vector3i in world.chunks[owner].objects:
			if local.z != WorldTypes.Layer.PATH: continue
			var p = owner * 32 + Vector2i(local.x, local.y)
			if not area.has_point(p) or world.get_cell(p.x, p.y, WorldTypes.Layer.PATH) == WorldTypes.Tile.BRIDGE: continue
			var neighbours: Array[Vector2i] = []
			for d in OFFSETS:
				if world.get_cell(p.x + d.x, p.y + d.y, WorldTypes.Layer.PATH) >= 0: neighbours.append(d)
			var village = not field.is_empty() and field[local.y * WorldTypes.CHUNK_SIZE + local.x]
			if village: thresholds.append(_index(p))
			if neighbours.size() != 1: continue
			var heading = -neighbours[0]
			if has_layer(p + heading, WorldTypes.Layer.FLOOR):
				continue
			var key = WorldTypes.coordinate_hash(p.x, p.y, world.world_seed + 53047)
			if village:
				_add_tread(p, heading, key)
				continue
			var length = 12 + key % 11
			var previous = Vector2.ZERO
			for step in range(1, length + 1):
				var bend = sin(float(step) / length * PI) * (float((key >> 8) % 7) - 3.0) * .65
				var next = Vector2(heading * step) + Vector2(-heading.y, heading.x) * bend
				var cell = p + Vector2i(next.round())
				var i = _index(cell)
				if i < 0 or land[i] == 0 or coast[i] < 3 or pools[i] < 2: break
				if world.get_cell(cell.x, cell.y, WorldTypes.Layer.FLOOR) >= 0 or world.get_cell(cell.x, cell.y, WorldTypes.Layer.WALL) >= 0: break
				trails.append({"a": previous, "b": next, "opacity": 1.0 - smoothstep(.52, 1.0, float(step) / length), "root": p})
				previous = next

	return thresholds

# A short worn tread links an authored lane to the forest or shoreline.
# It changes neither road connectivity nor the surface used by gameplay.
func _add_tread(p: Vector2i, heading: Vector2i, key: int) -> void:
	var steps = 0
	# A waterfront lane can start up to ten cells from the sea. Follow a
	# clear approach to the beach. Unused inland exits break up after a few
	# steps. Ownership stays with the gate, including across chunk seams.
	for step in range(1, 12):
		var cell = p + heading * step
		if tile_at(cell) in [WorldTypes.Tile.SAND, WorldTypes.Tile.WATER]: break
		if step == 11 or is_blocked(cell) or plant_at(cell) >= 0:
			steps = mini(steps, 2 + key % 2)
			break
		steps = step
	if steps > 0:
		var next = p + heading * (steps + 1)
		_treads.append({"root": p, "direction": heading, "steps": steps, "key": key,
			"coast": tile_at(next) in [WorldTypes.Tile.SAND, WorldTypes.Tile.WATER],
			"stone": world.get_cell(p.x, p.y, WorldTypes.Layer.PATH) == WorldTypes.Tile.STONE_ROAD})

# Join overlapping, shallow cross sections before painting. A bend has one
# continuous bank. All proportions and glints are measured in native pixels.
static func _pool_section(depth: PackedByteArray, size: Vector2i, center: Vector2, radius: Vector2) -> void:
	var low := Vector2i((center-radius).floor()).max(Vector2i.ZERO)
	var high := Vector2i((center+radius).ceil()).min(size)
	for y in range(low.y,high.y):
		var dy := (y+.5-center.y)/radius.y
		for x in range(low.x,high.x):
			var dx := (x+.5-center.x)/radius.x
			var score := ceili((1.0 - dx*dx - dy*dy)*radius.y*4.0)
			var i := y*size.x+x
			if score > depth[i]: depth[i] = score

func _paint_rills(data: PackedByteArray, side: int, channels: int) -> void:
	const N = WorldTypes.CELL_PIXELS
	var bounds := Rect2i(0,0,side,side)
	for spring in _springs:
		var anchor: Vector2i = (spring.root-origin+Vector2i.ONE*MARGIN)*N
		var phase: int = spring.phase
		var points: PackedVector2Array = spring.points
		var center := anchor + Vector2i(N/2,N+4)
		var full: Rect2i = spring.bounds
		full.position += Vector2i.ONE * MARGIN * N
		var rect := full.intersection(bounds)
		if not rect.has_area(): continue
		var mask := PackedByteArray()
		mask.resize(full.get_area())
		var eye := Vector2(center-full.position)
		var sign_x := 1 if phase & 1 else -1
		var extent := phase%4
		_pool_section(mask,full.size,eye,Vector2(14+extent,9+phase%3))
		_pool_section(mask,full.size,eye+Vector2(sign_x*(8+extent),3+phase%6),Vector2(10,9))
		_pool_section(mask,full.size,eye+Vector2(-sign_x*(4+phase%5),7+phase%4),Vector2(9+extent,7+phase%3))
		for n in points.size():
			var t := float(n)/points.size()
			var w := 10.0 + cos(n*.31+phase)*2.1 + 6.0*t*t
			_pool_section(mask,full.size,Vector2(anchor-full.position)+points[n],Vector2(w,w*.86))
		var first := _index(origin-Vector2i.ONE*MARGIN)
		for y in range(rect.position.y,rect.end.y):
			var row := first + (y/N) * GRID
			var i := -1
			var allowed := false
			var j := (y-full.position.y)*full.size.x + rect.position.x-full.position.x-1
			for x in range(rect.position.x,rect.end.x):
				j += 1
				var d := mask[j]
				if d <= 0: continue
				if row + x/N != i:
					i = row + x/N
					allowed = _spring_space(i) and (land[i] != 0 or not points.is_empty())
				if not allowed: continue
				var pos := (y*side+x)*channels
				if (data[pos] & 31) == Kind.TRAIL: continue
				var back := j >= full.size.x and mask[j-full.size.x] < d
				var r := Vector2i(x,y)-center
				if d <= 11 and land[i]:
					if back: data[pos] = Kind.STREAM_BANK if d > 5 else Kind.DAMP_SOIL
					elif d < 7: data[pos] = Kind.RUSH
					else: data[pos] = Kind.WET
					continue
				var sheen := (r.y == 1 and absi(r.x-sign_x) <= 1) or (r.y == 5 and absi(r.x+sign_x*2) < 2)
				var depth := 7 if not land[i] else clampi((d-11)/4,0,7)
				if r.y < 0 and r.length_squared() < 47:
					data[pos] = Kind.SPRING_DEEP | (depth<<5)
					continue
				data[pos] = (Kind.GLEAM if sheen else Kind.RILL) | (depth<<5)

		if not points.is_empty():
			_current(data,side,channels,anchor,points,phase)

# The current carries short glints downstream. Store travel from the spring
# as 32 ordered phases, never writing across a dry bank or an edited tile.
static func _current(data: PackedByteArray, side: int, channels: int, anchor: Vector2i, points: PackedVector2Array, seed_value: int) -> void:
	var reach := points.size()-1
	if reach < 5: return
	for step in range(reach*4):
		var n := step/4
		var advance := step*.25/reach
		var tangent := points[n+1] - points[n]
		var center := points[n] + tangent*(step%4)*.25 + Vector2.DOWN*6.0*(1.0-advance)
		var across := tangent.orthogonal().normalized()
		for lane in 2:
			if lane and (advance < .19 or advance > .86): continue
			var drift := sin(advance*6.5+seed_value)*1.5 + (2.5 if lane else -2.5)
			var p := anchor + Vector2i((center + across*drift).floor())
			if p.x < 0 or p.y < 0 or p.x >= side or p.y >= side: continue
			var at := (p.y*side+p.x)*channels
			if (data[at] & 31) != Kind.RILL or data[at] >> 5 < 4: continue
			var phase := roundi((advance + 0.03*sin(TAU*advance))*22.0)+lane*9
			data[at] = (CURRENT_BASE + (phase >> 3)) | ((phase & 7) << 5)

func _paint_scuffs(data: PackedByteArray, side: int, channels: int) -> void:
	# Low, irregular marks only a few pixels beyond the pebbles or fern.
	const RUNS = [[-2, 3], [-5, 4], [-6, 5], [-6, 7], [-5, 7], [-5, 4], [-2, 3]]
	var area = Rect2i(0, 0, side, side)
	for cell in _scuffs:
		var center = _scuffs[cell] + Vector2i.ONE * MARGIN * WorldTypes.CELL_PIXELS
		var key = WorldTypes.coordinate_hash(cell.x, cell.y, world.world_seed + 7411)
		var kind = kind_at(cell)
		var run = 1 if key & 1 else -1
		for y in RUNS.size():
			var lo = RUNS[y][0] - ((key >> (y / 2 + 4)) & 1)
			var hi = RUNS[y][1] + ((key >> (y / 2 + 12)) & 1)
			for x in range(lo, hi):
				var p = center + Vector2i(run * x, y - 5)
				if area.has_point(p): data[(p.y * side + p.x) * channels] = kind

# Planting rows meet on the same native pixel grid even when their
# planters belong to different chunks. Leave an uneven lip at open ends.
func _paint_beds(data: PackedByteArray, side: int, channels: int) -> void:
	const N = WorldTypes.CELL_PIXELS
	var area = Rect2i(origin - Vector2i.ONE * MARGIN, Vector2i.ONE * FIELD_SIZE)
	for cell in beds:
		if not area.has_point(cell): continue
		var start = (cell - area.position) * N
		var key = WorldTypes.coordinate_hash(cell.x, cell.y, world.world_seed + 8107)
		var left = 0 if beds.has(cell + Vector2i.LEFT) else 2
		var right = N if beds.has(cell + Vector2i.RIGHT) else N - 2
		var top = 0 if beds.has(cell + Vector2i.UP) else 3
		var bottom = not beds.has(cell + Vector2i.DOWN)
		# Low dry-stone riser on the exposed front of broad planted
		# benches. Single-row trellises stay flush with the soil.
		var bench = bottom and top == 0 and has_layer(cell, WorldTypes.Layer.FLOOR)
		for y in range(top, N):
			var rim = (top and y == top) or (bottom and y == N - 1)
			var curve = 4 if rim else int((top and y < top + 3) or (bottom and y >= N - 3)) * 2
			var cut = curve + ((key >> (y / 3)) & 1)
			var x0 = left + cut if left else 0
			var x1 = right - cut if right < N else N
			for x in range(x0, x1):
				var colour = Kind.TILLED
				var clod = (key >> (x / 3 + y / 2)) & 7
				if bench and y >= N - 4:
					var joint = (x + (key & 3)) % 7
					if y == N - 1 or joint == 0:
						colour = Kind.FURROW
					elif y == N - 4:
						colour = Kind.PAVER if joint < 5 else Kind.PAVER_LIP
					else:
						colour = Kind.PAVER_LIP if clod < 6 else Kind.DAMP_SOIL
				elif (rim and y > top) or (y == 8 and clod < 6) or (y == 9 and clod < 2):
					colour = Kind.FURROW
				elif (y == 6 or y == 13) and clod < 2:
					colour = Kind.TRAIL
				elif clod == 7:
					colour = Kind.DAMP_SOIL
				data[((start.y + y) * side + start.x + x) * channels] = colour

# Depth of intact grass at the end of each worn strip, in native pixels.
# Stagger the two traffic lines so unused tracks break up into the verge.
const VERGES = [
	[16, 14, 10, 9, 8, 10, 11, 10, 7, 5, 5, 6, 8, 13, 14, 16],
	[16, 13, 11, 10, 9, 8, 8, 9, 11, 11, 9, 9, 11, 12, 15, 16],
	[14, 13, 10, 8, 6, 6, 7, 10, 11, 13, 13, 12, 12, 13, 14, 16],
]

# Both shoulders follow the same bend. A gate leading into the woods
# fades to grass. The way to a landing stays worn right down to the bank.
func _paint_treads(data: PackedByteArray, side: int, channels: int) -> void:
	const N = WorldTypes.CELL_PIXELS
	var bounds = Rect2i(0, 0, side, side)
	var anchor = (origin - Vector2i.ONE * MARGIN) * N
	for tread in _treads:
		var heading: Vector2i = tread.direction
		var across = Vector2i(-heading.y, heading.x)
		var start = tread.root * N - anchor + Vector2i.ONE * (N / 2)
		# The centre lies between four pixels. Mirror the starting
		# texel too so west/north strips stop within their own cell.
		start += (heading + across).min(Vector2i.ZERO)
		var work = tread.has("work")
		var coast = tread.get("coast", false)
		var stone = tread.get("stone", false)
		var length: int = tread.steps * N
		if not work: length += N/2 - (0 if coast else (tread.key >> 6) % 6)
		var bend: int = (tread.key >> 3) % 7 - 3
		var drift: int = (tread.key >> 8) % 7 - 3
		var verge = VERGES[(tread.key >> 13) % VERGES.size()]
		for i in length:
			var t = float(i) / length
			var band = WorldTypes.coordinate_hash(i / 5, 0, tread.key)
			var width = roundi((4.5 if work else 7.0) - 1.5 * t)
			var waves = sin(t * PI) * bend + t * drift
			var offset = clampi(roundi(waves), width - N/2, N/2 - width)
			var low = -width + int((band & 3) == 1)
			var high = width - int((band & 12) == 8)
			for dx in range(low, high):
				var end_depth = N
				if not coast and not work and length - i <= N:
					var lane = dx if tread.key & 1 else -dx - 1
					end_depth = length - i - verge[N/2 + lane]
					# A final small scuff across the gap.
					if end_depth <= 0 and absi(2 * lane + 5) + 2 * absi(length - i - 3) > 4: continue
				var pixel = start + heading * i + across * (offset + dx)
				if not bounds.has_point(pixel): continue
				var index = (pixel.y * side + pixel.x) * channels
				var tone = Kind.TRAIL
				var depth = mini(end_depth, mini(dx - low, high - dx - 1))
				if work:
					if depth == 0 and (band & 64) == 0 and dx != 0: tone = Kind.DRY
				elif depth > 1 + int((band & 16) > 0):
					tone = Kind.HARDPAN
				if stone and end_depth > 2 and i >= N/4 and i < 2*N and depth > 0:
					tone = _worn_stone(anchor + pixel, i, tread.key, tone)
				# Preserve the deepest wear where two paths meet, regardless
				# of which neighbouring chunk provided a fixture first.
				if data[index] >= Kind.HARDPAN or data[index] == Kind.TRAIL:
					tone = maxi(tone, data[index])
				data[index] = tone

# Continue the same horizontal courses as the lane atlas even on a
# northbound path. Retire entire bricks as the lane blends into earth.
static func _worn_stone(pixel: Vector2i, distance: int, key: int, earth: int) -> int:
	var u = pixel.x + Atlas.OFFSETS[(pixel.y >> 2) & 3]
	var column = u & 15
	var which = int(column >= 7)
	var wear = WorldTypes.coordinate_hash((u >> 4) * 2 + which, pixel.y >> 2, key)
	if distance > 10 + wear % 22: return earth
	var y = pixel.y & 3
	var x = column - which * 7
	if x == 0: return Kind.PAVER_LIP if y in [1,2] else earth
	if y == 3: return Kind.PAVER_LIP if x < 6 + which * 2 else earth
	if y == 0 and x == 1 and wear & 32: return earth
	return Kind.PAVER

func _trail(p: Vector2i) -> float:
	var i = _index(p)
	if i >= 0: return _trail_coverage[i]
	var coverage = 0.0
	for segment: Dictionary in trails:
		coverage = maxf(coverage,_segment_coverage(p,segment))
	return coverage

func _prepare_trail_coverage() -> void:
	_trail_coverage.resize(GRID*GRID)
	# Only a segment's nearby integer cells can pass the original endpoint
	# distance gate. Evaluate those cells once, in the original segment order.
	# Keeping this tiny vector calculation in GDScript preserves its exact
	# rounding before the categorical native material thresholds are applied.
	for segment: Dictionary in trails:
		var offset = Vector2(segment.root-base)
		var a: Vector2 = segment.a+offset
		var b: Vector2 = segment.b+offset
		var first = Vector2i((a.min(b)-Vector2.ONE*3.0).floor()).max(Vector2i.ZERO)
		var last = Vector2i((a.max(b)+Vector2.ONE*3.0).ceil()).min(Vector2i.ONE*(GRID-1))
		for y in range(first.y,last.y+1):
			for x in range(first.x,last.x+1):
				var i = y*GRID+x
				_trail_coverage[i] = maxf(_trail_coverage[i],_segment_coverage(base+Vector2i(x,y),segment))

static func _segment_coverage(p: Vector2i, segment: Dictionary) -> float:
	var offset = Vector2(segment.root-p)
	var a: Vector2 = segment.a+offset
	var b: Vector2 = segment.b+offset
	if minf(a.length_squared(),b.length_squared()) > 5.0: return 0.0
	var ab = b-a
	var t = clampf(-a.dot(ab)/maxf(ab.length_squared(),.00001),0.0,1.0)
	return (1.0-smoothstep(.18,.85,(a+ab*t).length()))*segment.opacity
