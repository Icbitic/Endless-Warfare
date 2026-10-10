class_name WaterSurfaceBuilder
extends RefCounted

# Worker-owned presentation data. The 17-cell halo covers the bounded shoreline
# transform, swash rounding and normal; a shared one-cell border makes interpolation at
# chunk seams independent of build order, floating origin and residency.
const HALO = 17
const REACH = 14.0
const INPUT_SIZE = WorldTypes.CHUNK_SIZE + HALO * 2
const FIELD_SIZE = WorldTypes.CHUNK_SIZE + 2
const MAX_DEPTH = 128.0
# A short upwind fan measures local shelter; this is presentation fetch, not a
# global weather simulation. Every sample fits inside the existing halo.
const FETCH_RAYS = [
	[Vector2i(2, -3), Vector2i(5, -6), Vector2i(7, -10)],
	[Vector2i(3, -2), Vector2i(7, -4), Vector2i(11, -6)],
	[Vector2i(1, -4), Vector2i(2, -8), Vector2i(3, -12)],
]

class Fields:
	var surface = PackedByteArray()
	var coast = PackedByteArray()
	var seabed = PackedByteArray() # 33x33 rounded display-tile keys, not depth.
	var profiles = PackedByteArray() # 34x34 corner-cell edge profiles; worker-only.

static func build(world: WorldData, coords: Vector2i, kernel: TerrainKernel) -> Fields:
	var origin = coords * WorldTypes.CHUNK_SIZE - Vector2i.ONE * HALO
	var area = Rect2i(origin, Vector2i.ONE * INPUT_SIZE)
	var land = PackedByteArray()
	land.resize(INPUT_SIZE * INPUT_SIZE)
	var sand = PackedByteArray()
	sand.resize(land.size())
	var materials = PackedInt32Array()
	materials.resize(land.size())
	materials.fill(WorldTypes.Tile.WATER)
	var known = PackedByteArray()
	known.resize(land.size())
	var elevations = PackedFloat32Array()
	elevations.resize(land.size())
	elevations.fill(NAN)
	var pond_sources = PackedByteArray()
	pond_sources.resize(land.size())
	var has_pond = false
	for chunk_coords in world.chunks:
		var chunk: WorldChunkData = world.chunks[chunk_coords]
		var base: Vector2i = chunk_coords * WorldTypes.CHUNK_SIZE
		var overlap = Rect2i(base, Vector2i.ONE * WorldTypes.CHUNK_SIZE).intersection(area)
		for y in range(overlap.position.y, overlap.end.y):
			for x in range(overlap.position.x, overlap.end.x):
				var input = (y - origin.y) * INPUT_SIZE + x - origin.x
				var cell = (y - base.y) * WorldTypes.CHUNK_SIZE + x - base.x
				land[input] = int(chunk.terrain[cell] != WorldTypes.Tile.WATER)
				materials[input] = chunk.terrain[cell]
				sand[input] = int(chunk.terrain[cell] == WorldTypes.Tile.SAND)
				if not chunk.elevation.is_empty():
					elevations[input] = chunk.elevation[cell]
					known[input] = 1
				if land[input] == 0 and chunk.water_bodies[cell] == WorldTypes.WaterBody.POND:
					pond_sources[input] = 1
					has_pond = true
	var distances = kernel.distance_grid(Vector2i.ONE * INPUT_SIZE, land, int(REACH))
	var water_sources = PackedByteArray()
	water_sources.resize(land.size())
	for index in range(land.size()):
		water_sources[index] = 1 - land[index]
	var banks = kernel.distance_grid(Vector2i.ONE * INPUT_SIZE, water_sources, int(REACH))
	var pond_distances = kernel.distance_grid(Vector2i.ONE * INPUT_SIZE, pond_sources, int(REACH)) if has_pond else PackedFloat32Array()
	var result = Fields.new()
	var data = result.surface
	data.resize(FIELD_SIZE * FIELD_SIZE * 4)
	result.coast.resize(data.size())
	result.profiles.resize(FIELD_SIZE * FIELD_SIZE)
	var signed = PackedFloat32Array()
	signed.resize(land.size())
	for index in range(land.size()):
		signed[index] = maxf(0.0, distances[index] - 0.5) if land[index] == 0 else -maxf(0.0, banks[index] - 0.5)
		if is_nan(elevations[index]):
			elevations[index] = 1.0 if land[index] != 0 else -(0.7 + minf(distances[index], REACH) * 0.85)
	var shoreline = _round_shoreline(signed)
	for y in range(FIELD_SIZE):
		for x in range(FIELD_SIZE):
			var input = (y + HALO - 1) * INPUT_SIZE + x + HALO - 1
			var normal = Vector2(shoreline[input + 1] - shoreline[input - 1], shoreline[input + INPUT_SIZE] - shoreline[input - INPUT_SIZE]).normalized()
			if land[input] != 0 and banks[input] <= ShoreProfile.REACH:
				# Sand is a flat presentation material. Generated beaches are admitted
				# by the same material-independent survey as grass and mud banks.
				result.profiles[y * FIELD_SIZE + x] = ShoreProfile.Edge.GENTLE if materials[input] == WorldTypes.Tile.SAND else ShoreProfile.classify(land, elevations, known,
					INPUT_SIZE, input, ShoreProfile.outward(land, INPUT_SIZE, input), banks[input])
			var point = coords * WorldTypes.CHUNK_SIZE + Vector2i(x - 1, y - 1)
			var chunk_coords = WorldData.chunk_at(point)
			var local = point - chunk_coords * WorldTypes.CHUNK_SIZE
			var index = local.y * WorldTypes.CHUNK_SIZE + local.x
			var depth = maxf(0.0, -elevations[input])
			var body = WorldTypes.WaterBody.OCEAN
			var water = true
			if world.chunks.has(chunk_coords):
				var chunk: WorldChunkData = world.chunks[chunk_coords]
				body = chunk.water_bodies[index]
				water = chunk.terrain[index] == WorldTypes.Tile.WATER
			if not water and has_pond:
				# Carry the nearest basin onto low sand. Coverage is independent of
				# identity, so even a receded pond keeps its smaller shore motion.
				if banks[input] < REACH and pond_distances[input] <= banks[input]:
					body = WorldTypes.WaterBody.POND
			var seabed = input
			if not water and banks[input] < REACH:
				# Carry adjacent seabed depth onto the bank. Interpolating toward a
				# land depth of zero would invent shallows and surf at deep cliffs.
				var offset = Vector2i((normal * (banks[input] + 0.75)).round())
				var offshore = (Vector2i(x + HALO - 1, y + HALO - 1) + offset).clamp(Vector2i.ONE, Vector2i.ONE * (INPUT_SIZE - 2))
				seabed = offshore.y * INPUT_SIZE + offshore.x
				depth = maxf(0.0, -elevations[seabed])
			if body == WorldTypes.WaterBody.POND:
				depth = minf(depth, 4.0)
			var output = (y * FIELD_SIZE + x) * 4
			# Source distances are between cell centers. Subtract half a cell on
			# each side to measure from the coast itself, avoiding a doubled slope
			# through the first beach cell and an artificially pinched run-up.
			var signed_distance = shoreline[input]
			# Square-root depth packing retains useful precision in the shallows.
			data[output] = roundi(sqrt(clampf(depth / MAX_DEPTH, 0.0, 1.0)) * 255.0)
			data[output + 1] = roundi((0.5 + signed_distance / (REACH * 2.0)) * 255.0)
			data[output + 2] = 255 if body == WorldTypes.WaterBody.POND else 0
			var slope = Vector2(maxf(0.0, -elevations[seabed + 1]) - maxf(0.0, -elevations[seabed - 1]), maxf(0.0, -elevations[seabed + INPUT_SIZE]) - maxf(0.0, -elevations[seabed - INPUT_SIZE])).length() * 0.5
			data[output + 3] = roundi(clampf(slope / 4.0, 0.0, 1.0) * 255.0)
			result.coast[output] = roundi((normal.x * 0.5 + 0.5) * 255.0)
			result.coast[output + 1] = roundi((normal.y * 0.5 + 0.5) * 255.0)
			var fetch = 0.0
			# A beach receives the incoming water's exposure. Starting every ray
			# inside land previously suppressed the bore as it crossed onto sand.
			# The three-cell offset plus twelve-cell ray fits the 17-cell halo,
			# including its shared texture border; no chunk-dependent clamping.
			var fetch_offset = Vector2i((normal * minf(banks[input] + 0.75, 3.0)).round()) if not water else Vector2i.ZERO
			var fetch_origin = input + fetch_offset.y * INPUT_SIZE + fetch_offset.x
			for ray in FETCH_RAYS:
				for offset: Vector2i in ray:
					if land[fetch_origin + offset.y * INPUT_SIZE + offset.x] != 0:
						break
					fetch += 1.0 / 9.0
			# Wind travels southwest. The shore-facing term separates exposed
			# beaches from lee coasts even when both have open water nearby.
			var facing = 0.5 + 0.5 * normal.dot(Vector2(0.6, -0.8))
			var near = clampf(1.0 - absf(signed[input]) / REACH, 0.0, 1.0)
			var exposure = lerpf(1.0, (0.18 + facing * 0.82) * fetch, near)
			result.coast[output + 2] = 0 if body == WorldTypes.WaterBody.POND else roundi(exposure * 255.0)
			# Sand here is only a local swash receiver. Submerged sediment uses
			# filtered bathymetry in SeabedTiles, never a nearest-bank lookup
			# whose Voronoi boundaries would colour large rectangular water patches.
			var bank = Vector2i(x + HALO - 1, y + HALO - 1)
			var sandy = 0
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var sample_point = (bank + Vector2i(dx, dy)).clamp(Vector2i.ZERO, Vector2i.ONE * (INPUT_SIZE - 1))
					sandy += sand[sample_point.y * INPUT_SIZE + sample_point.x]
			result.coast[output + 3] = roundi(sandy / 9.0 * 255.0)
	result.surface = data
	result.seabed = SeabedTiles.build(data, elevations, pond_sources, coords, world.world_seed)
	return result

static func _round_shoreline(source: PackedFloat32Array) -> PackedFloat32Array:
	# One bounded binomial filter rounds cell corners for the visual waterline.
	# Only the 34x34 output and its normal stencil are needed. The full transform
	# radius plus this filter, normal and border fit the halo, so seams agree.
	var result = PackedFloat32Array()
	result.resize(source.size())
	for y in range(HALO - 2, HALO + WorldTypes.CHUNK_SIZE + 2):
		for x in range(HALO - 2, HALO + WorldTypes.CHUNK_SIZE + 2):
			var index = y * INPUT_SIZE + x
			var above = index - INPUT_SIZE
			var below = index + INPUT_SIZE
			result[index] = (source[above - 1] + source[above] * 2.0 + source[above + 1]
				+ source[index - 1] * 2.0 + source[index] * 4.0 + source[index + 1] * 2.0
				+ source[below - 1] + source[below] * 2.0 + source[below + 1]) / 16.0
	return result
