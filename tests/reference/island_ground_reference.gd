# Independent pre-optimization oracle for native material and pixel parity.
extends RefCounted

# Worker-owned, light-independent landscape fields. Material boundaries are
# evaluated on the native pixel lattice; a logical cell spans 16 native pixels.
# Low relief affects lighting only, keeping the simulation and object roots flat.
enum Kind { MEADOW, DRY, SCRUB, WET, LITTER, ROCK, TRAIL, LITTER_LIGHT, LITTER_DEEP, GRAVEL, DAMP_SOIL, TILLED, FURROW, HARDPAN, PAVER, PAVER_LIP }
const MARGIN = 2
const FIELD_SIZE = WorldTypes.CHUNK_SIZE + MARGIN * 2
const GRID = WorldTypes.CHUNK_SIZE * 3
const PATCH_SIZE = 8
const LAYERS: Array[int] = [Kind.DRY, Kind.SCRUB, Kind.LITTER_LIGHT, Kind.LITTER, Kind.LITTER_DEEP, Kind.WET, Kind.DAMP_SOIL, Kind.ROCK, Kind.GRAVEL, Kind.TRAIL]
const PALETTE = [Color("95b66c"), Color("a2bc6d"), Color("86a767"),
	Color("7ca372"), Color("7a9b66"), Color("999b76"), Color("b4a26d"),
	Color("86a765"), Color("6e9167"), Color("a6a779"), Color("8c754e"), Color("976e4f"), Color("7a5741"),
	Color("bf9e6b"), Color("c4b290"), Color("908166")]
const OFFSETS = [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]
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
var litter_level: int = 2
var _samples: Dictionary = {}
var _raw_samples: Dictionary = {}
var _patches: Dictionary = {}

func _init(source: WorldData, owner: Vector2i, leaf_volume: int = 2) -> void:
	world = source
	litter_level = clampi(leaf_volume,0,3)
	coords = owner
	origin = owner * WorldTypes.CHUNK_SIZE
	base = origin - Vector2i.ONE * WorldTypes.CHUNK_SIZE
	land.resize(GRID * GRID)
	mud.resize(GRID * GRID)
	blocked.resize(GRID * GRID)
	heights.resize(GRID * GRID)
	crowns.resize(GRID * GRID)
	var sea = PackedInt32Array()
	var fresh = PackedInt32Array()
	var roots: Array[Vector2i] = []
	for y in range(GRID):
		for x in range(GRID):
			var p = base + Vector2i(x, y)
			var i = y * GRID + x
			var tile = world.get_cell(p.x, p.y, WorldTypes.Layer.TERRAIN)
			land[i] = int(tile >= 0 and tile != WorldTypes.Tile.WATER)
			mud[i] = int(tile == WorldTypes.Tile.MUD)
			if land[i] == 0:
				var owner_chunk = WorldData.chunk_at(p)
				var local = p - owner_chunk * WorldTypes.CHUNK_SIZE
				var pond = world.chunks.has(owner_chunk) and world.chunks[owner_chunk].water_bodies[local.y * 32 + local.x] == WorldTypes.WaterBody.POND
				if pond: fresh.append(i)
				else: sea.append(i)
				continue
			var chunk: WorldChunkData = world.chunks[WorldData.chunk_at(p)]
			var local = p - WorldData.chunk_at(p) * 32
			heights[i] = maxf(0.0, chunk.landform_height[local.y * 32 + local.x] if not chunk.landform_height.is_empty() else world.elevation_at(p))
			for layer in range(WorldTypes.Layer.PATH, WorldTypes.Layer.PLANT):
				if world.get_cell(p.x, p.y, layer) >= 0: blocked[i] = 1
			if world.get_cell(p.x, p.y, WorldTypes.Layer.PLANT) == WorldTypes.Tile.TREE: roots.append(p)
	coast = _distance(sea, 16)
	pools = _distance(fresh, 12)
	for root in roots:
		for dy in range(-5, 4):
			for dx in range(-4, 5):
				var p = root + Vector2i(dx, dy)
				var i = _index(p)
				if i < 0: continue
				var radial = Vector2(dx / 3.6, (dy + 1.0) / 3.4).length_squared()
				crowns[i] += pow(maxf(0.0, 1.0 - radial), 1.1)
	_build_trails()

func _noise(p: Vector2i, salt: int, period: int) -> float:
	return noise_at(p, salt, period, world.world_seed)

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

func _distance(seeds: PackedInt32Array, reach: int) -> PackedByteArray:
	var result = PackedByteArray()
	result.resize(GRID * GRID)
	result.fill(255)
	var queue = seeds.duplicate()
	for i in seeds: result[i] = 0
	var head = 0
	while head < queue.size():
		var i = queue[head]
		head += 1
		if result[i] >= reach: continue
		var local = Vector2i(i % GRID, i / GRID)
		for d in OFFSETS:
			var n = local + d
			if n.x < 0 or n.y < 0 or n.x >= GRID or n.y >= GRID: continue
			var next = n.y * GRID + n.x
			if result[next] != 255: continue
			result[next] = result[i] + 1
			queue.append(next)
	return result

func _height(p: Vector2i) -> float:
	var i = _index(p)
	var actual = heights[i] if i >= 0 else 0.0
	# Compress the entire relief range without a hard plateau. Simulation
	# elevations and native registration stay unchanged.
	return actual * 3.68 / (32.0 + actual) + _noise(p, 94043, 43) * 1.5

func rock_potential(p: Vector2i) -> float:
	var i = _index(p)
	if i < 0: return 0.0
	var point = Vector2i(WorldTypes.floor_div(p.x * 68 + p.y * 25,100),WorldTypes.floor_div(p.y * 115 - p.x * 12,100))
	return clampf(.38 + _noise(point,70111,31) * 1.3 + minf(heights[i],22.0)*.006,0.0,1.0)

func litter_amount(p: Vector2i) -> float:
	var i = _index(p)
	if litter_level == 0 or i < 0 or land[i] == 0 or blocked[i] != 0: return 0.0
	var shelter = crowns[i]
	if shelter < .18: return 0.0
	var neighbours = (_height(p + Vector2i.LEFT) + _height(p + Vector2i.RIGHT) + _height(p + Vector2i.UP) + _height(p + Vector2i.DOWN)) * .25
	var hollow = clampf((neighbours - _height(p)) * .7,0.0,.16)
	var broken = _noise(p,91291,4) * .24
	var volume = shelter * [0.0,.48,.86,1.28][litter_level] + hollow + broken
	return maxf(0.0,volume)

func leaf_kind(p: Vector2i) -> int:
	var amount = litter_amount(p)
	if amount < .22: return Kind.MEADOW
	return Kind.LITTER_LIGHT if amount < .46 else (Kind.LITTER if amount < .92 else Kind.LITTER_DEEP)

# Suitability chooses materials; authored TerrainTransitionMasks draw the joins.
func _habitat(p: Vector2i) -> Array:
	if _raw_samples.has(p): return _raw_samples[p]
	var i = _index(p)
	if i < 0 or land[i] == 0: return [Vector4.ZERO, Vector4.ZERO]
	var exposed = 1.0 - smoothstep(2.0, 15.0, float(coast[i]))
	var damp = 1.0 - smoothstep(1.0, 7.0, float(pools[i]))
	var climate = _noise(p, 83021, 24)
	var geologic_point = Vector2i(WorldTypes.floor_div(p.x * 68 + p.y * 25, 100), WorldTypes.floor_div(p.y * 115 - p.x * 12, 100))
	var geology = _noise(geologic_point, 70111, 31)
	var rock = clampf(.38 + geology * 1.3 + minf(heights[i], 22.0) * .006, 0.0, 1.0)
	rock *= smoothstep(2.0, 5.0, float(coast[i])) * (1.0 - damp * .85)
	rock *= 1.0 - smoothstep(.5, 1.6, crowns[i]) * .20
	var dry = exposed * clampf(.65 + climate * 1.6, .1, 1.0) * (1.0 - damp)
	var wet = maxf(damp * .88, float(mud[i]) * .66)
	var litter = litter_amount(p)
	var scrub = clampf(dry * .55 + rock * .65 + climate * .2 - crowns[i] * .18, 0.0, 1.0)
	var slope = Vector2(_height(p + Vector2i.RIGHT) - _height(p + Vector2i.LEFT),
		_height(p + Vector2i.DOWN) - _height(p + Vector2i.UP)) * -.85
	slope = slope.clamp(Vector2.ONE * -.32, Vector2.ONE * .32)
	if blocked[i] != 0:
		rock = 0.0
		slope = Vector2.ZERO
	var value = [Vector4(rock, dry, wet, litter), Vector4(scrub, 0.0, slope.x, slope.y)]
	_raw_samples[p] = value
	return value

func _patch(block: Vector2i) -> Dictionary:
	if _patches.has(block): return _patches[block]
	var key = WorldTypes.coordinate_hash(block.x, block.y, world.world_seed + 31711)
	var rect = patch_rect(block, world.world_seed)
	var center = rect.get_center()
	var selected = kind(_habitat(center))
	var wet = .48
	var litter = .22
	var scrub = .55
	var wet_point = center
	# A damp grass bank can host one tiny accent, rather than a broad paint block.
	for y in range(2, PATCH_SIZE, 3):
		for x in range(2, PATCH_SIZE, 3):
			var p = block * PATCH_SIZE + Vector2i(x,y)
			var i = _index(p)
			if i < 0 or land[i] == 0 or mud[i] != 0: continue
			var damp = (1.0 - smoothstep(1.0, 7.0, float(pools[i]))) * .88
			if damp > wet:
				wet = damp
				wet_point = p
	if wet > .48:
		selected = Kind.WET
		rect.position = (wet_point - rect.size / 2).clamp(block * PATCH_SIZE + Vector2i.ONE,
			(block + Vector2i.ONE) * PATCH_SIZE - rect.size - Vector2i.ONE)
	for dy in [-1,0,1]:
		for dx in [-1,0,1]:
			var p = center + Vector2i(dx,dy)
			var i = _index(p)
			if i < 0 or land[i] == 0: continue
			var value = _habitat(p)
			if value[0].z > wet and mud[i] == 0:
				wet = value[0].z
				selected = Kind.WET
			elif wet <= .48 and selected != Kind.DRY and value[0].w > litter:
				litter = value[0].w
				selected = Kind.LITTER
			elif wet <= .48 and litter <= .22 and selected != Kind.ROCK and value[1].x > scrub:
				scrub = value[1].x
				selected = Kind.SCRUB
	if selected not in [Kind.WET,Kind.DRY] and ((key >> 22) & 255) > 150: selected = Kind.MEADOW
	# These are one-cell accents (occasionally two cells across). The existing
	# authored corner masks alone create their rounded native-pixel boundaries.
	var value = {"rect": rect, "kind": selected}
	_patches[block] = value
	return value

static func patch_rect(block: Vector2i, seed_value: int) -> Rect2i:
	var key = WorldTypes.coordinate_hash(block.x, block.y, seed_value + 31711)
	var size = Vector2i(1 + int(key % 5 == 0), 1 + int((key >> 5) % 7 == 0))
	var position = block * PATCH_SIZE + Vector2i(1 + (key >> 10) % (PATCH_SIZE - size.x - 1),
		1 + (key >> 16) % (PATCH_SIZE - size.y - 1))
	return Rect2i(position, size)

# Two vec4 bands retain independent material and low-relief data. Material
# weights are categorical here: no interpolated scalar can redraw an edge.
func sample(p: Vector2i) -> Array:
	if _samples.has(p): return _samples[p]
	var i = _index(p)
	if i < 0 or land[i] == 0: return [Vector4.ZERO, Vector4.ZERO]
	var source = _habitat(p)
	var block = Vector2i(WorldTypes.floor_div(p.x, PATCH_SIZE), WorldTypes.floor_div(p.y, PATCH_SIZE))
	var patch = _patch(block)
	var selected: int = patch.kind if patch.rect.has_point(p) else Kind.MEADOW
	# Leaf fall forms connected canopy-shaped layers. Single-cell authored
	# corner masks keep their boundaries registered and softly stepped.
	var leaves = leaf_kind(p)
	if leaves != Kind.MEADOW and selected not in [Kind.ROCK,Kind.TRAIL]: selected = leaves
	if selected == Kind.LITTER and litter_level == 0: selected = Kind.MEADOW
	if mud[i] and not blocked[i]:
		selected = leaves if leaves != Kind.MEADOW else Kind.WET
		var key = WorldTypes.coordinate_hash(block.x,block.y,world.world_seed+31711)
		if leaves == Kind.MEADOW and (pools[i] <= 1 or key%5 == 0 and patch_rect(block,world.world_seed).has_point(p)):
			selected = Kind.DAMP_SOIL
	if blocked[i] != 0: selected = Kind.MEADOW
	var trail = _trail(p)
	if trail > .48: selected = Kind.TRAIL
	var a = Vector4.ZERO
	var b = Vector4(0, 0, source[1].z, source[1].w)
	if selected == Kind.ROCK: a.x = 1.0
	elif selected == Kind.DRY: a.y = 1.0
	elif selected == Kind.WET: a.z = 1.0
	elif selected == Kind.DAMP_SOIL: a.z = -1.0
	elif selected == Kind.LITTER_LIGHT: a.w = .33
	elif selected == Kind.LITTER: a.w = .66
	elif selected == Kind.LITTER_DEEP: a.w = 1.0
	elif selected == Kind.GRAVEL: a.x = .5
	elif selected == Kind.SCRUB: b.x = 1.0
	elif selected == Kind.TRAIL: b.y = 1.0
	var value = [a, b]
	_samples[p] = value
	return value

static func kind(value: Array) -> int:
	var a: Vector4 = value[0]
	var b: Vector4 = value[1]
	var selected = Kind.MEADOW
	if a.y > .55: selected = Kind.DRY
	if b.x > .55: selected = Kind.SCRUB
	if a.w > .20: selected = Kind.LITTER_LIGHT if a.w < .5 else (Kind.LITTER if a.w < .85 else Kind.LITTER_DEEP)
	if a.z > .48: selected = Kind.WET
	if a.z < -.5: selected = Kind.DAMP_SOIL
	if a.x > .35: selected = Kind.GRAVEL if a.x < .85 else Kind.ROCK
	if b.y > .48: selected = Kind.TRAIL
	return selected

func texture_field(borders: TerrainTransitionMasks) -> Dictionary:
	# One sampler holds categorical native pixels plus a small relief strip.
	# Packing bounds sampler use alongside water and reflection fields.
	var side = FIELD_SIZE * WorldTypes.CELL_PIXELS
	var data = PackedByteArray()
	data.resize(side * (side + FIELD_SIZE) * 4)
	var counts = {}
	var slopes = 0
	for y in range(FIELD_SIZE):
		for x in range(FIELD_SIZE):
			var p = origin + Vector2i(x - MARGIN, y - MARGIN)
			var value = sample(p)
			var offset = ((side + y) * side + x) * 4
			data[offset] = roundi((value[1].z * .5 + .5) * 255.0)
			data[offset + 1] = roundi((value[1].w * .5 + .5) * 255.0)
			if x >= MARGIN and y >= MARGIN and x < FIELD_SIZE - MARGIN and y < FIELD_SIZE - MARGIN and land[_index(p)] != 0:
				var selected = Kind.keys()[kind(value)]
				counts[selected] = counts.get(selected, 0) + 1
				slopes += int(Vector2(value[1].z, value[1].w).length() > .04)
	# Reuse the same native corner family and final fleck cleanup used
	# by grass/mud/sand joins. Display tiles sit between logical cell centres.
	var tiles = {}
	for y in range(-MARGIN - 1, WorldTypes.CHUNK_SIZE + MARGIN):
		for x in range(-MARGIN - 1, WorldTypes.CHUNK_SIZE + MARGIN):
			var p = origin + Vector2i(x, y)
			var materials = [kind(sample(p)), kind(sample(p + Vector2i.RIGHT)),
				kind(sample(p + Vector2i.DOWN)), kind(sample(p + Vector2i.ONE))]
			var variant = WorldTypes.coordinate_hash(p.x, p.y, 1)
			var key = Vector4i(materials[0], materials[1], materials[2], materials[3])
			var cache_key: Array = [key]
			for material in LAYERS:
				var corners = 0
				for bit in range(4): corners |= int(materials[bit] == material) << bit
				cache_key.append(variant % borders.coverage[corners].size())
			if not tiles.has(cache_key):
				var backing = Kind.MEADOW if Kind.MEADOW in materials else materials[0]
				tiles[cache_key] = borders.compose(materials, LAYERS, backing, variant)
			var tile: PackedByteArray = tiles[cache_key]
			var start = Vector2i(x + MARGIN, y + MARGIN) * borders.side + Vector2i.ONE * (borders.side / 2)
			for dy in range(borders.side):
				var py = start.y + dy
				if py < 0 or py >= side: continue
				for dx in range(borders.side):
					var px = start.x + dx
					if px >= 0 and px < side: data[(py * side + px) * 4] = tile[dy * borders.side + dx]
	var pigments = PackedVector3Array()
	for colour: Color in PALETTE:
		pigments.append(Vector3(colour.r, colour.g, colour.b))
	return {"values": data, "size": Vector2i(side, side + FIELD_SIZE), "counts": counts, "slope_cells": slopes,
		"transition_family": "TerrainTransitionMasks", "palette": pigments, "thermal_pool": Vector3.ZERO}

func _build_trails() -> void:
	var area = Rect2i(origin - Vector2i.ONE * 24, Vector2i.ONE * 80)
	for owner: Vector2i in world.chunks:
		for local: Vector3i in world.chunks[owner].objects:
			if local.z != WorldTypes.Layer.PATH: continue
			var p = owner * 32 + Vector2i(local.x, local.y)
			if not area.has_point(p) or world.get_cell(p.x, p.y, WorldTypes.Layer.PATH) == WorldTypes.Tile.BRIDGE: continue
			var neighbours: Array[Vector2i] = []
			for d in OFFSETS:
				if world.get_cell(p.x + d.x, p.y + d.y, WorldTypes.Layer.PATH) >= 0: neighbours.append(d)
			if neighbours.size() != 1: continue
			var heading = -neighbours[0]
			if world.get_cell(p.x + heading.x, p.y + heading.y, WorldTypes.Layer.FLOOR) >= 0: continue
			var key = WorldTypes.coordinate_hash(p.x, p.y, world.world_seed + 53047)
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

func _trail(p: Vector2i) -> float:
	var coverage = 0.0
	for segment: Dictionary in trails:
		var offset = Vector2(segment.root - p)
		var a: Vector2 = segment.a + offset
		var b: Vector2 = segment.b + offset
		if minf(a.length_squared(), b.length_squared()) > 5.0: continue
		var ab = b - a
		var t = clampf(-a.dot(ab) / maxf(ab.length_squared(), .00001), 0.0, 1.0)
		coverage = maxf(coverage, (1.0 - smoothstep(.18, .85, (a + ab * t).length())) * segment.opacity)
	return coverage
