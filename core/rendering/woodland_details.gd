class_name WoodlandDetails
extends RefCounted

# Cosmetic habitat groups are derived from the immutable world snapshot.
# They do not add simulation IDs, collision or resources. Every root and native
# pixel stays on the 16-pixel art grid, independently of camera and sunlight.
const LAYER = 6 # Presentation-only root namespace, outside simulation layers.
const BLOCK = 11
const HALO = 16
const CLEARANCE = {"fallen-log": 36, "chalk": 25, "sandstone": 25, "basalt": 25}
const PATTERNS = [
	["leafy-bush", "leafy-bush", "berry-bush", "bramble"],
	["berry-bush", "leafy-bush", "berry-bush"],
	["boulder", "stones", "stones", "stones"],
	["sapling", "leafy-bush", "sapling"],
	["fallen-log", "mushrooms", "stump", "mushrooms"],
	["bramble", "bramble", "leafy-bush"],
	["wildflowers", "wildflowers", "wildflowers"],
	["reeds", "reeds", "bramble"]]

static func build(world: WorldData, coords: Vector2i, visuals: TileVisuals, habitat: IslandGround = null) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not visuals.mesh_objects.details_enabled or visuals.mesh_objects.detail_kinds.is_empty(): return result
	# Every terrestrial/shore motif needs land in this complete data halo;
	# freshwater pads remain eligible even when a basin fills the entire halo.
	if habitat != null and not habitat.land.has(1) and not habitat._water_bodies.has(WorldTypes.WaterBody.POND): return result
	var origin = coords * WorldTypes.CHUNK_SIZE
	var area = Rect2i(origin - Vector2i.ONE * HALO, Vector2i.ONE * (WorldTypes.CHUNK_SIZE + HALO * 2))
	var anchors = area.grow(4)
	var first = Vector2i(WorldTypes.floor_div(anchors.position.x, BLOCK), WorldTypes.floor_div(anchors.position.y, BLOCK))
	var last = Vector2i(WorldTypes.floor_div(anchors.end.x, BLOCK), WorldTypes.floor_div(anchors.end.y, BLOCK))
	var proposals: Array[Dictionary] = []
	var complete_habitats = habitat != null and visuals.mesh_objects.island_details_enabled
	var island_plants = IslandDetails.new(world, habitat, visuals) if complete_habitats else null
	for by in range(first.y, last.y + 1):
		for bx in range(first.x, last.x + 1):
			var key = _hash(Vector2i(bx, by), world.world_seed + 82731)
			var center = Vector2i(bx * BLOCK + 1 + key % 9, by * BLOCK + 1 + (key >> 5) % 9)
			if not anchors.has_point(center): continue
			var trees = _trees(world, center, 6, habitat)
			var ground = habitat.kind_at(center) if complete_habitats else ground_at(world, center)
			# Open meadows retain larger quiet spaces; edges have more understory.
			var density = .78 if trees > 0 or ground in [IslandGround.Kind.SCRUB, IslandGround.Kind.WET] else .30
			if float((key >> 11) & 255) / 255.0 > density: continue
			var motif = (key >> 19) % 7
			if ground == IslandGround.Kind.ROCK: motif = 2
			elif ground == IslandGround.Kind.WET: motif = 7
			elif ground == IslandGround.Kind.SCRUB: motif = 5
			elif ground in [IslandGround.Kind.LITTER_LIGHT,IslandGround.Kind.LITTER,IslandGround.Kind.LITTER_DEEP] and (key & 3) == 0: motif = 4
			if trees == 0 and ground in [IslandGround.Kind.MEADOW, IslandGround.Kind.DRY] and motif in [0, 1, 4, 5]: motif = 2 if (key & 4) == 0 else 6
			if trees > 3 and motif == 6: motif = 4
			var family: Array = PATTERNS[motif]
			# A fallen limb shelters fungi along its length. A pair of
			# flowers shares a little clover. Give both a compact footprint.
			var tuft = complete_habitats and family[0] in ["fallen-log", "wildflowers"]
			if tuft:
				if family[0] == "wildflowers":
					family = ["wildflowers", "clover", "wildflowers"]
				elif key & 128:
					family = ["fallen-log", "mushrooms", "stump", "fern"]
				else:
					family = ["fallen-log", "moss-patch", "seed-cluster", "mushrooms"]
			var slots: Array = IslandDetails.TUFT_GROUPS[(key >> 8) % IslandDetails.TUFT_GROUPS.size()]
			for index in range(family.size()):
				var kind: String = family[index]
				var offset = Vector2i.ZERO
				if tuft:
					offset = slots[index]
					for turn in range((key >> 16) % 4): offset = Vector2i(-offset.y, offset.x)
				elif index > 0:
					var offset_key = _hash(center, world.world_seed + 19711 + index * 317)
					offset = Vector2i(int(offset_key % 7) - 3, int((offset_key >> 7) % 7) - 3)
				var cell = center + offset
				if not area.grow(2).has_point(cell): continue
				if island_plants != null:
					kind = island_plants.plant_for_site(cell, kind)
					# Different woodland bushes can all resolve to sage on a
					# dry island. Give each patch one woody centre and let
					# shorter grasses occupy its remaining shrub slots.
					if kind == "dry-sage" and index > 0:
						kind = "dry-tussock" if index == 1 else "dry-grass"
					# A fen can extend well beyond the pond margin. Check the
					# actual root even when the motif kept its original species.
					if not island_plants.eligible(cell, kind): continue
				if not eligible(world, cell, kind, visuals, habitat): continue
				if habitat != null:
					var local_ground = habitat.kind_at(cell) if complete_habitats else ground_at(world, cell)
					if local_ground == IslandGround.Kind.TRAIL: continue
					if local_ground == IslandGround.Kind.ROCK and kind not in ["stones", "boulder"]: continue
					if kind == "reeds" and local_ground != IslandGround.Kind.WET: continue
				var proposal = {"cell": cell, "kind": kind, "preset": "detail:" + kind,
					"priority": _hash(cell, world.world_seed + 93179 + motif), "group": Vector2i(bx, by)}
				if tuft:
					proposal.groundcover = true
					proposal.habitat = family[0]
				proposals.append(proposal)
	if island_plants != null:
		proposals.append_array(island_plants.proposals(coords))
	# An exposed ledge or a fallen trunk is a focal point. Compete only
	# with its own kind. Loose chips and plants can stay in little groups.
	var accents = {}
	# Two motifs can propose the same root. Collapse these before thinning so
	# the visible batch and neighbour field always have one owner per cell.
	var unique = {}
	for proposal: Dictionary in proposals:
		if complete_habitats and CLEARANCE.has(proposal.kind):
			if not accents.has(proposal.kind): accents[proposal.kind] = []
			accents[proposal.kind].append(proposal)
		var previous = unique.get(proposal.cell)
		if previous == null or proposal.priority > previous.priority or (proposal.priority == previous.priority and proposal.kind > previous.kind):
			unique[proposal.cell] = proposal
	# Local priority thinning gives exactly the same winners on either side of
	# a chunk boundary, without a scan-order-dependent greedy placement pass.
	for proposal: Dictionary in unique.values():
		var cell: Vector2i = proposal.cell
		if not area.has_point(cell): continue
		var rejected = false
		if accents.has(proposal.kind):
			for other in accents[proposal.kind]:
				if cell.distance_squared_to(other.cell) > CLEARANCE[proposal.kind]: continue
				if other.priority > proposal.priority or (other.priority == proposal.priority and other.cell < cell):
					rejected = true
					break
			if rejected: continue
		# On the integer cell grid, squared distance <4 is exactly these eight
		# adjacent roots. The unique-root index preserves the same priority
		# winners without comparing every pair of proposals in the whole halo.
		for dy in range(-1,2):
			for dx in range(-1,2):
				if dx == 0 and dy == 0: continue
				var other = unique.get(cell+Vector2i(dx,dy))
				if other == null: continue
				if (proposal.get("groundcover",false) or other.get("groundcover",false)) and proposal.group == other.group and proposal.get("habitat","") == other.get("habitat",""):
					if dy == 0: proposal.drift_x = _hash(proposal.group, world.world_seed + 7319) % 9 - 4
					continue
				if other.priority > proposal.priority or (other.priority == proposal.priority and other.kind > proposal.kind):
					rejected = true
					break
			if rejected: break
		if rejected: continue
		result.append(proposal)
	result.sort_custom(func(a, b): return a.cell.y < b.cell.y or (a.cell.y == b.cell.y and a.cell.x < b.cell.x))
	return result

static func ground_at(world: WorldData, cell: Vector2i) -> int:
	# Motifs query local real-world habitat, not a chunk-relative distance
	# texture. Both owners therefore see the same reeds and wet-edge groups.
	for dy in range(-4, 5):
		for dx in range(-4, 5):
			if dx * dx + dy * dy > 16: continue
			var p = cell + Vector2i(dx, dy)
			var owner = WorldData.chunk_at(p)
			if not world.chunks.has(owner): continue
			var chunk: WorldChunkData = world.chunks[owner]
			var local = p - owner * 32
			var i = local.y * 32 + local.x
			if chunk.terrain[i] == WorldTypes.Tile.MUD or (chunk.terrain[i] == WorldTypes.Tile.WATER and chunk.water_bodies[i] == WorldTypes.WaterBody.POND):
				return IslandGround.Kind.WET
	return IslandGround.Kind.MEADOW

static func eligible(world: WorldData, cell: Vector2i, kind: String, visuals: TileVisuals, habitat: IslandGround = null) -> bool:
	if not IslandDetails.kind_allowed(world,cell,kind): return false
	var tile = habitat.tile_at(cell) if habitat != null else world.get_cell(cell.x, cell.y, 0)
	if not world.contains(cell) or not visuals.grass_tiles.has(tile): return false
	var setback = 4 if kind == "sapling" else (1 if kind == "reeds" else 3)
	if habitat != null and habitat.has_neighbourhood(cell,setback):
		var flags = habitat._detail_clearance[habitat._index(cell)]
		var shore_bit = IslandGround.Clearance.SHORE_FOUR if setback == 4 else (IslandGround.Clearance.SHORE_ONE if setback == 1 else IslandGround.Clearance.SHORE_THREE)
		var occupied = habitat.plant_at(cell)
		return (flags & IslandGround.Clearance.OBJECTS) != 0 and (flags & shore_bit) != 0 and (occupied < 0 or occupied in [WorldTypes.Tile.BUSH,WorldTypes.Tile.DEAD_TREE])
	for dy in range(-setback, setback + 1):
		for dx in range(-setback, setback + 1):
			if dx * dx + dy * dy > setback * setback: continue
			var p = cell + Vector2i(dx, dy)
			if not world.contains(p) or (habitat.tile_at(p) if habitat != null else world.get_cell(p.x, p.y, 0)) == WorldTypes.Tile.WATER: return false
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var p = cell + Vector2i(dx, dy)
			if habitat != null:
				if habitat.is_blocked(p): return false
				continue
			for layer in range(WorldTypes.Layer.PATH, WorldTypes.Layer.PLANT):
				if world.get_cell(p.x, p.y, layer) >= 0: return false
			var plant = world.get_cell(p.x, p.y, WorldTypes.Layer.PLANT)
			if plant == WorldTypes.Tile.TREE: return false
	var occupied = habitat.plant_at(cell) if habitat != null else world.get_cell(cell.x, cell.y, WorldTypes.Layer.PLANT)
	return occupied < 0 or occupied in [WorldTypes.Tile.BUSH, WorldTypes.Tile.DEAD_TREE]

static func _trees(world: WorldData, cell: Vector2i, radius: int, habitat: IslandGround = null) -> int:
	if habitat != null: return habitat.tree_count(cell,radius)
	var count = 0
	for y in range(cell.y - radius, cell.y + radius + 1):
		for x in range(cell.x - radius, cell.x + radius + 1):
			if world.get_cell(x, y, WorldTypes.Layer.PLANT) == WorldTypes.Tile.TREE: count += 1
	return count

static func _hash(cell: Vector2i, seed_value: int) -> int:
	return WorldTypes.coordinate_hash(cell.x, cell.y, seed_value)
