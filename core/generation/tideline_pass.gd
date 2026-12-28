extends GenerationStage

# One short stretch of coast owns a scene. A proposed wash-up needs land
# behind its entire footprint and an actual seaward approach. Sample the
# existing shore list so cost depends on the number of scenes, not map area.
const Art = preload("res://core/world/settlement_art.gd")
const Catalog = preload("res://core/generation/settlement_catalog.gd")
const T = WorldTypes.Tile
const L = WorldTypes.Layer
const SEPARATION = 38
const DIRECTION = [Vector2i.DOWN, Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT]

func _init() -> void:
	super(&"tideline", [&"paths"])

func generate(run: TerrainGenerationRun) -> Array[Dictionary]:
	var context = run.context
	var chosen: Array[Dictionary] = []
	if context.climate.is_empty() or context.land_cells < 512 or context.shores.is_empty():
		return chosen
	for site in context.ruins:
		if site.has("landing"): _landing(run, site)
	var rng = context.random(731)
	var ocean = context.ocean_water()
	var width = context.size
	var habitat = context.habitat()
	var quota = clampi(roundi(context.shores.size() * rng.randf_range(.003, .006)), 1, 14)
	var used = {}
	for attempt in range(quota * 10):
		if chosen.size() >= quota: break
		var address = context.shores[rng.randi_range(0, context.shores.size() - 1)]
		var beach = Vector2i(address % width, address / width)
		if context.reserved(beach, 10) or _near_site(beach, context.ruins, chosen): continue
		var normal = _approach(beach, context, ocean)
		if normal == Vector2i.ZERO: continue
		var sand = run.world.get_cell(beach.x, beach.y, L.TERRAIN) == T.SAND
		var key = WorldTypes.coordinate_hash(beach.x, beach.y, context.stage_seed(732))
		var kind = _pick(context, sand, habitat.shelter[address], key, used)
		if kind.is_empty(): continue
		# The sprite anchor is at its near edge. A flat south-facing ledge
		# can sit right on the lip. Other aspects need a little room inland.
		var inset = 1 if normal.y <= 0 else 0
		var at = beach - normal * inset
		if not _open(run, at): continue
		if sand and run.world.get_cell(at.x, at.y, L.TERRAIN) != T.SAND: continue
		_place(run, at, kind)
		used[kind] = true
		chosen.append({"kind":kind, "cell":at, "shore":beach, "direction":normal})
		# A small piece of the same story, along the tide line. Break up
		# pairs by following the bend of the beach instead of stamping a row.
		var companion = _companion(kind, key)
		if companion.is_empty(): continue
		if used.has(companion): continue
		var tangent = Vector2i(-normal.y, normal.x) * (1 if key & 4 else -1)
		for distance in [6, -8]:
			var other = at + tangent * distance + normal * int(key % 3 - 1)
			if not _open(run, other) or context.reserved(other, 6): continue
			if context.island_at(other) != context.island_at(at): continue
			if habitat.coast_distance[other.y * width + other.x] > 4: continue
			if (run.world.get_cell(other.x, other.y, L.TERRAIN) == T.SAND) != sand: continue
			_place(run, other, companion)
			used[companion] = true
			break
	return chosen

# Use one of the two verges already kept clear by VegetationPass. A root
# on the upper verge keeps the projected sprite off a horizontal track.
static func _landing(run: TerrainGenerationRun, site: Dictionary) -> void:
	var shore: Vector2i = site.landing
	var bounds: Rect2i = site.bounds
	var gate = shore.clamp(bounds.position, bounds.end - Vector2i.ONE)
	var normal = (shore - gate).sign()
	# A working landing wears a narrow dirt track from the last paved
	# cell. Leave the final two cells for carrying goods across the beach.
	if site.get("village", false):
		var distance := absi(shore.x - gate.x) + absi(shore.y - gate.y)
		for step in range(1, distance - 1):
			var at: Vector2i = gate + normal * step
			if not run.world.has_cell(at.x, at.y, L.PATH):
				run.world.set_cell(at.x, at.y, L.PATH, T.DIRT_ROAD)
	var key = WorldTypes.coordinate_hash(shore.x, shore.y, run.context.stage_seed(733))
	var verge = Vector2i.LEFT if key & 1 else Vector2i.RIGHT
	if normal.x: verge = Vector2i.UP
	var id = Art.FIXTURES.find(Catalog.WATERFRONT[site.blueprint])
	assert(id > Art.YARD)
	# A road can turn across one side of the approach. Small landing
	# gear can sit beside it, provided the base and its back stay clear.
	for side in [verge, -verge]:
		for inset in [1, 2, 3]:
			var at: Vector2i = shore - normal * inset + side
			if _open(run, at, true) and _decorate(run.world, at, id): return

static func _near_site(p: Vector2i, sites: Array[Dictionary], chosen: Array[Dictionary]) -> bool:
	for site in sites:
		if site.bounds.grow(14).has_point(p): return true
	for scene in chosen:
		if p.distance_squared_to(scene.shore) < SEPARATION * SEPARATION: return true
	return false

static func _approach(p: Vector2i, context: TerrainGenerationContext, ocean: PackedByteArray) -> Vector2i:
	var area = Rect2i(0, 0, context.size, context.size)
	for normal: Vector2i in DIRECTION:
		if not area.has_point(p + normal * 5): continue
		var open = true
		for i in range(1, 6):
			var wet = p + normal * i
			if not ocean[wet.y * context.size + wet.x]:
				open = false
				break
		if open: return normal
	return Vector2i.ZERO

static func _open(run: TerrainGenerationRun, p: Vector2i, compact: bool = false) -> bool:
	for x in range(p.x - 1, p.x + 2):
		for y in range(p.y - 1, p.y + 1):
			if not run.context.is_land(x,y): return false
			if (not compact or x == p.x) and run.world.has_cell(x,y,L.PATH): return false
	return true

static func _place(run: TerrainGenerationRun, at: Vector2i, kind: String) -> void:
	# Clear just the base and the nearby roots whose crowns would cover it.
	var id = Art.FIXTURES.find(kind)
	assert(id > Art.YARD)
	for y in range(at.y - 2, at.y + 4):
		for x in range(at.x - 2, at.x + 3):
			if not run.context.is_land(x,y) or run.world.has_cell(x,y,L.PATH): continue
			var cell = Vector2i(x,y)
			_decorate(run.world, cell, id if cell == at else Art.YARD)

static func _decorate(world: WorldData, cell: Vector2i, id: int) -> bool:
	var coords = WorldData.chunk_at(cell)
	var local = cell - coords * WorldTypes.CHUNK_SIZE
	var chunk: WorldChunkData = world.chunks[coords]
	var index = local.y * WorldTypes.CHUNK_SIZE + local.x
	if not chunk.settlement.is_empty() and (chunk.settlement[index] or chunk.settlement[index + Art.CELLS] > Art.YARD): return false
	chunk.decorate(index, Art.Finish.NONE, id)
	return true

static func _pick(context: TerrainGenerationContext, sand: bool, shelter: float, key: int, used: Dictionary) -> String:
	var settled = context.profile.ruin_density > 0.0 and context.profile.max_ruins > 0
	settled = settled and not context.ruins.is_empty() and not context.ruins[0].get("camp", false)
	var choices: Array[String] = []
	if sand:
		choices.append("drift-root")
		if settled: choices.append("cargo")
	elif shelter < 0.55:
		choices.assign(["stacks","sea-arch","basalt"])
	else:
		choices.assign(["shelf-rock","spire"])
		if settled: choices.append("jetty")
	for i in choices.size():
		var kind = choices[((key >> 9) + i) % choices.size()]
		if not used.has(kind): return kind
	return ""

static func _companion(kind: String, key: int) -> String:
	match kind:
		"cargo": return "casks" if key & 16 else "coil"
		"jetty": return "posts" if key & 16 else "net"
		"sea-arch": return "stacks" if key & 16 else "shelf-rock"
	return ""
