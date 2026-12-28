extends SceneTree

const Atlas = preload("res://core/rendering/settlement_atlas.gd")
const Art = preload("res://core/world/settlement_art.gd")
const P = Art.Part
const ENTRANCES = [P.DOOR, P.SIDE_DOOR, P.JAMB, P.SIDE_JAMB]
const Catalog = preload("res://core/generation/settlement_catalog.gd")
const Details = preload("res://core/rendering/settlement_details.gd")
const L = WorldTypes.Layer
const T = WorldTypes.Tile
const SIDE = WorldTypes.CHUNK_SIZE
var failures = 0
var _silhouettes = {}
var layouts = {}
var villages = {}
var orientations = 0
var content = ContentCatalog.built_in()

func _initialize() -> void: call_deferred("_run")

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		if failures <= 20: push_error("SETTLEMENT: " + message)

func _run() -> void:
	_check_catalogue()
	_check_population()
	var context = TerrainGenerationContext.new(96, 99, TerrainGenerationProfile.new())
	for region in WorldClimate.Region.values():
		context.climate = {"region": region}
		for large in [false, true]:
			for choice in Catalog.choices(context, large):
				var plan = Catalog.resolve(choice.duplicate(), context.seed_value)
				check(region != WorldClimate.Region.POLAR or not plan.get("village", false), "polar shore has no farming village")
				if not plan.has("buildings") or layouts.has(plan.id): continue
				layouts[plan.id] = true
				if plan.village:
					villages[plan.id] = true
					_check_room_access(plan)
				_check_plan(plan)
				_check_variants(choice, plan)
	_check_remnants()
	check(layouts.size() >= 54 and villages.size() >= 26, "regional plans remain selectable")
	_check_supports()
	_check_transmission()
	_check_fittings()
	_check_doors()
	_check_windows()
	_check_light_transport()
	_check_room_bounce()
	_check_lanes()
	_check_shore_tracks()
	_check_yards()
	_check_junctions()
	_check_shore()
	_check_tideline()
	print("SETTLEMENT_RESULT: ", "PASS" if not failures else "FAIL", " layouts=", layouts.size(),
		" villages=", villages.size(), " rotations=", orientations, " failures=", failures)
	quit(int(failures > 0))

# Cover every combination of the four camp detail bits. Exercise several
# different parcels per market, including their joined walls and rear doors.
func _check_variants(choice: Dictionary, plan: Dictionary) -> void:
	var camp: bool = plan.get("camp", false)
	if not camp and not Catalog.Street.DISTRICTS.has(plan.id): return
	var seen = {hash(plan.fixtures if camp else plan.rows): true}
	for seed_value in (16 if camp else 4):
		var alt = Catalog.resolve(choice.duplicate(), seed_value)
		var shape = hash(alt.fixtures if camp else alt.rows)
		if seen.has(shape): continue
		seen[shape] = true
		_check_plan(alt)
	check(seen.size() >= (2 if camp else 4), plan.id + " has distinct layouts before rotation")

func _check_population() -> void:
	const Network = preload("res://core/generation/settlement_network.gd")
	var c = TerrainGenerationContext.new(256, 0, TerrainGenerationProfile.new())
	c.mainland_cells = 24000
	var camps := 0
	var towns := 0
	var wild := 0
	var ruins := 0
	var kinds := {}
	var regions = WorldClimate.Region.values()
	const N = 1000
	for i in N:
		c.seed_value = i * 4831
		c.climate = {"region": regions[i % regions.size()]}
		var itinerary := Network.itinerary(c, 2)
		if itinerary.is_empty():
			wild += 1
			continue
		var first = itinerary[0][0].id
		if first in Network.CAMPS:
			camps += 1
			kinds[first] = true
			check(itinerary.size() == 1 and itinerary[0].all(func(p): return p.id in Network.CAMPS), "camps cannot expand or become houses")
		elif first in Network.NEIGHBOURS:
			towns += 1
			check(c.climate.region != WorldClimate.Region.POLAR, "no polar town")
		elif not Network._occupied(first):
			ruins += 1
			check(itinerary.size() == 1, "a ruin cannot grow suburbs")
	check(camps > N / 2 and kinds.size() == Network.CAMPS.size(), "single camps predominate and every camp can occur")
	check(towns > N / 20 and towns < N / 6, "only a minority support a village or larger town")
	check(wild > N / 12 and ruins > 0 and ruins < N / 8, "wild islands and occasional abandoned sites")

func _check_remnants() -> void:
	# The regional catalogue selects one historic plan of each size per
	# seed. Cover the rest, including the movable walls of shared rooms.
	for variant in range(-2, 3):
		for large in [false, true]:
			var originals = RuinBlueprints.large(variant) if large else RuinBlueprints.small(variant)
			for original in originals:
				var plan = Catalog.Historic.furnish(original, large)
				check(not original.has("finish") and not original.has("remnants"), "legacy blueprint unchanged")
				if not layouts.has(plan.id):
					layouts[plan.id] = true
					_check_plan(plan)
				var occupied = {}
				var broken = {"walls": {}, "floors": {}}
				for part: Vector3i in plan.remnants:
					var at = Vector2i(part.x, part.y)
					var step = Art.other_half(Art.INTERIOR + part.z)
					broken.floors[at + step] = true
					for cell in [at] if step == Vector2i.ZERO else [at, at + step]:
						check(not occupied.has(cell) and plan.rows[cell.y][cell.x] == ".", plan.id + " has space for each fitting")
						occupied[cell] = true
				check(occupied.size() >= 4, plan.id + " retains its former purpose")
				for at in plan.fixtures:
					check(plan.rows[at.y][at.x] == " ", plan.id + " props on bare ground")
					occupied[at] = true
				for cell: Vector2i in occupied:
					for step in TerrainGenerationContext.NEIGHBORS:
						var p: Vector2i = cell + step
						if p.x >= 0 and p.y >= 0 and p.x < plan.rows[0].length() and p.y < plan.rows.size():
							check(plan.rows[p.y][p.x] != "+", plan.id + " keeps clear approaches")
				var items = {}
				preload("res://core/generation/room_furnishings.gd").fit_remnants(plan, items, broken, 1)
				for item in items.values():
					check(item - Art.INTERIOR in [P.JAMB, P.SIDE_JAMB], plan.id + " no furniture on missing floor")

func _check_catalogue() -> void:
	var current = TerrainGenerationProfile.new()
	check(Art.FIXTURES.size() <= Art.INTERIOR and Art.FIXTURES[103] == "linens" and Art.FIXTURES[117] == "chart-board",
		"yard props keep their wire IDs without overlapping interior fittings")
	_check_regional_choices(current)
	_check_craft_rooms(current)

func _check_craft_rooms(profile: TerrainGenerationProfile) -> void:
	const Plan = preload("res://core/generation/settlement_plan.gd")
	var damage = {"walls": {}, "floors": {}}
	for region in [WorldClimate.Region.EQUATORIAL, WorldClimate.Region.SUBTROPICAL]:
		var studio = "weaver" if region == WorldClimate.Region.EQUATORIAL else "press"
		var town = "indigo_yard" if studio == "weaver" else "fruit_press"
		var context = TerrainGenerationContext.new(96, 18, profile)
		context.climate = {"region": region}
		var choices = Catalog.choices(context, true).filter(func(plan): return plan.id == town)
		check(choices.size() == 1, town + " is available in its region")
		if choices.size() != 1: continue
		var plan = Catalog.resolve(choices[0], context.seed_value)
		var items: Dictionary = Plan.dress(plan, damage, context.seed_value, 0).items
		for room in plan.buildings:
			if room.role not in [studio, "store", "cottage"]: continue
			var lamps = 0
			var bed_tiles = 0
			var front: Vector2i = room.door - room.bounds.get_center()
			for at: Vector2i in items:
				if not room.bounds.has_point(at): continue
				var item = items[at]
				if item == Art.INTERIOR + P.LAMP: lamps += 1
				var part = item - Art.INTERIOR
				if part >= 0 and part < P.STOVE and part % Art.VERTICAL < P.PANTRY:
					bed_tiles += 1
					var step = Art.other_half(item)
					var across = step.x * front.x + step.y * front.y == 0
					check(across, town + " has a crosswise cottage bed")
			if room.role == "cottage":
				check(bed_tiles == 2 and lamps == 1, town + " keeps one bed and lamp")
			else:
				var lit = room.role == studio
				check(lamps == int(lit), town + " adds a task lamp in the workshop alone")

func _check_regional_choices(current: TerrainGenerationProfile) -> void:
	const R = WorldClimate.Region
	var trades = {R.EQUATORIAL: "indigo_yard", R.SUBTROPICAL: "fruit_press",
		R.TEMPERATE: "mill_court", R.COLD: "timber_post", R.POLAR: "storm_watch"}
	for region in trades:
		for large in [false, true]:
			var context = TerrainGenerationContext.new(96, 99, current)
			context.climate = {"region": region}
			var choices = Catalog.choices(context, large).map(func(plan): return plan.id)
			check(choices == Catalog.choices(context, large).map(func(plan): return plan.id), "same region and seed have a stable choice order")
			var addition: String = trades[region] if large else ""
			if not large and region in [R.COLD, R.POLAR]: addition = "storm_watch"
			if not large and region in [R.SUBTROPICAL, R.TEMPERATE]: addition = "relay_station"
			if not addition.is_empty():
				check(choices.has(addition), "the local craft appears in the expected region")

func _plain() -> WorldData:
	var world = WorldData.new(96, 99, content)
	world.notifications_enabled = false
	for y in range(3):
		for x in range(3):
			var chunk = WorldChunkData.new()
			chunk.terrain.fill(T.LAND)
			world.chunks[Vector2i(x, y)] = chunk
	return world

func _field(world: WorldData, cell: Vector2i, plane: int) -> int:
	var coords = WorldData.chunk_at(cell)
	var field: PackedByteArray = world.chunks[coords].settlement
	if field.is_empty(): return 0
	var local = cell - coords * SIDE
	return field[plane * Art.CELLS + local.y * SIDE + local.x]

func _check_plan(plan: Dictionary) -> void:
	var size = Vector2i(plan.rows[0].length(), plan.rows.size())
	var pristine = plan.duplicate(true)
	pristine.wall_decay = [0.0, 0.0]
	pristine.floor_loss = 0.0
	for rotation in range(4):
		var name = "%s / %d" % [plan.id, rotation]
		var world = _plain()
		# Cross a chunk corner in both directions, including narrow huts.
		var span = Vector2i(size.y, size.x) if rotation % 2 else size
		var site = Rect2i(Vector2i.ONE * SIDE - span / 2, span)
		var rng = RandomNumberGenerator.new()
		rng.seed = 163
		var exits = RuinsPass.new()._stamp(world, pristine, site, rotation, rng)
		var lanes: Array[Vector2i] = []
		var doors: Array[Vector2i] = []
		var expected = {}
		for y in range(size.y):
			for x in range(size.x):
				var local = Vector2i(x, y)
				var p = site.position + RuinBlueprints.rotate_cell(local, size, rotation)
				var mark: String = plan.rows[y][x]
				var item = _field(world, p, 1)
				check(world.has_cell(p.x, p.y, L.WALL) == (mark == "#"), name + " wall footprint")
				check(world.has_cell(p.x, p.y, L.FLOOR) == (mark in [".", "+"]), name + " floor stays inside")
				check(world.has_cell(p.x, p.y, L.PATH) == (mark == ":"), name + " lane footprint")
				if mark != " ": check(_field(world, p, 0) != Art.Finish.NONE, name + " missing material")
				if mark == "+": doors.append(p)
				if mark == ":": lanes.append(p)
				if plan.fixtures.has(local):
					check(Art.visible(item) and Art.FIXTURES[item] == plan.fixtures[local], name + " rotated fixture")
					expected[p] = plan.fixtures[local]
				elif item >= Art.INTERIOR:
					var part = item - Art.INTERIOR
					var footing = "+" if part in ENTRANCES else "."
					check(mark == footing and world.has_cell(p.x, p.y, L.FLOOR),
						"%s %s at %s requires floor '%s', got '%s'" % [name, P.find_key(part), p, footing, mark])
					var delta = Art.other_half(item)
					if delta != Vector2i.ZERO:
						check(_field(world, p + delta, 1) == (item ^ 1), name + " incomplete paired object")
				elif item > Art.YARD: check(false, name + " extra furniture")
				if mark in ["+", ":"]:
					var doorway = mark == "+" and (item - Art.INTERIOR) in ENTRANCES
					check(world.is_walkable(p) and (item <= Art.YARD or doorway), name + " obstructed entrance")
		if "cabbages" in plan.fixtures.values():
			_check_crops(world, expected, name)
		else: _check_silhouettes(world, expected, name)
		for gate in exits:
			check(not site.has_point(gate.position + gate.direction), name + " outward road")
		if Catalog.Street.DISTRICTS.has(plan.id):
			var square = 0
			for p in lanes:
				if lanes.has(p + Vector2i.RIGHT) and lanes.has(p + Vector2i.DOWN) and lanes.has(p + Vector2i.ONE):
					square += 1
			check(square >= 16 and exits.size() in [2, 3, 4], name + " open market with narrow approaches")
		for building in plan.buildings:
			var door = site.position + RuinBlueprints.rotate_cell(building.door, size, rotation)
			check(doors.has(door), name + " room entrance missing")
			if building.get("interior", false):
				# Follow the shared aisle out to the public door. Furniture,
				# a missing floor or an interior door to nowhere all fail.
				var step: Vector2i = (building.door - building.bounds.get_center()).sign()
				var at: Vector2i = building.door
				while true:
					at += step
					var global = site.position + RuinBlueprints.rotate_cell(at, size, rotation)
					if not site.has_point(global) or not world.has_cell(global.x, global.y, L.FLOOR):
						check(false, name + " isolated rear room")
						break
					if doors.has(global): break
					check(_field(world, global, 1) == Art.EMPTY, name + " blocked inner passage")
				doors.erase(door)
			else:
				check(lanes.any(func(p): return door.distance_squared_to(p) == 1), name + " room disconnected from street")
		if plan.village:
			_check_streets(world, lanes, doors, site, name)
		# Include the same seam neighbours as the renderer. The prop builder
		# needs roots on both sides, but emits a fixture only once per snapshot.
		var plants: Array[Dictionary] = []
		for cell in expected: plants.append({"cell": cell, "kind": "wild"})
		var dressed = Details.new(world.capture_region(Vector2i.ONE), Vector2i.ONE).include_fixtures(plants)
		for plant in dressed:
			if not Rect2i(SIDE, SIDE, SIDE, SIDE).has_point(plant.cell): continue
			check(expected.get(plant.cell) == plant.kind, name + " wild root in a fixture")
			expected.erase(plant.cell)
		for cell in expected: check(WorldData.chunk_at(cell) != Vector2i.ONE, name + " lost a furnished cell")
		orientations += 1

func _check_crops(world: WorldData, expected: Dictionary, name: String) -> void:
	var halo = world.capture_region(Vector2i.ONE)
	var field = IslandGround.new(halo, Vector2i.ONE)
	var items = Details.new(halo, Vector2i.ONE)
	field.place_aprons(items.furniture)
	var full = expected.duplicate()
	for plant in items.include_fixtures([], field):
		if plant.has("border") or expected.has(plant.cell): continue
		check(not full.has(plant.cell) and field.beds.has(plant.cell), name + " one crop per garden root")
		full[plant.cell] = plant.kind
	check(not field.beds.is_empty(), name + " neighbouring planters share soil")
	for cell in field.beds:
		check(not field.is_blocked(cell) and field.plant_at(cell) == -1 and _field(world, cell, 1) > 0, name + " crops stay inside a reserved yard")
	_check_silhouettes(world, full, name + " crops")

func _check_silhouettes(world: WorldData, objects: Dictionary, name: String) -> void:
	# A stand of produce, for example, can overhang a path when the plan
	# turns by 90 degrees, even though its root stays on the original cell.
	var pixels = WorldTypes.CELL_PIXELS
	var boxes: Array[Rect2i] = []
	for pos: Vector2i in objects:
		var kind: String = objects[pos]
		if not _silhouettes.has(kind):
			var ink: Image = load("res://asset/structures/settlements/%s/art.png" % kind).get_image()
			var bounds = ink.get_used_rect()
			check(bounds.has_area() and bounds.size.x <= 3 * pixels and bounds.size.y <= 3 * pixels, kind + " fits a three-cell sprite")
			bounds.position += Vector2i(pixels/2 - ink.get_width()/2, pixels - ink.get_height())
			_silhouettes[kind] = bounds
		var box: Rect2i = _silhouettes[kind]
		box.position += pos * pixels
		for other in boxes:
			check(box.intersection(other).get_area() <= pixels, name + " overlapping yard objects at " + str(pos))
		boxes.append(box)
		for y in range(box.position.y / pixels, (box.end.y - 1) / pixels + 1):
			for x in range(box.position.x / pixels, (box.end.x - 1) / pixels + 1):
				var tile = Rect2i(x*pixels, y*pixels, pixels, pixels)
				var inset = 0
				if world.has_cell(x,y,L.PATH): inset = 3
				elif world.has_cell(x,y,L.WALL) or world.has_cell(x,y,L.FENCE): inset = 1
				elif world.has_cell(x,y,L.FLOOR) and _field(world,Vector2i(x,y),1)-Art.INTERIOR in ENTRANCES:
					check(not box.intersects(tile), name + " an object covers the entrance")
				if inset:
					check(box.intersection(tile.grow(-inset)).get_area() <= pixels, "%s %s overhang at %s" % [name, kind, pos])

# Furnishings are visual. Treat the painted furniture as solid here to
# check that the room still makes sense when approached from the door.
func _check_room_access(plan: Dictionary) -> void:
	var fitter = preload("res://core/generation/room_furnishings.gd").new()
	for building in plan.buildings:
		var room: Dictionary = building.duplicate()
		var inside: Rect2i = room.bounds.grow(-1)
		for key in 32:
			room.key = key
			var items = {}
			fitter.fit(room, items, {"walls": {}, "floors": {}}, 0, true)
			var queue = [room.door]
			var reachable = {room.door: true}
			var head = 0
			while head < queue.size():
				var cell: Vector2i = queue[head]
				head += 1
				for d in TerrainGenerationContext.NEIGHBORS:
					var at: Vector2i = cell + d
					if reachable.has(at) or not inside.has_point(at): continue
					# Every adjacent item is within reach. Only a rug
					# allows the visitor to continue through its cell.
					reachable[at] = true
					if not items.has(at) or items[at] - Art.INTERIOR in [P.RUNNER, P.RUNNER_END, P.RUNNER_SIDE, P.RUNNER_SIDE_END]:
						queue.append(at)
			for at in items:
				if reachable.has(at) or reachable.has(at + Art.other_half(items[at])): continue
				check(false, "%s %s key %d cannot reach %s at %s" % [
					plan.id, room.role, key, P.find_key(items[at] - Art.INTERIOR), at])

func _check_streets(world: WorldData, lanes: Array[Vector2i], doors: Array[Vector2i], site: Rect2i, name: String) -> void:
	check(not lanes.is_empty(), name + " no lane")
	if lanes.is_empty(): return
	var queue = [lanes[0]]
	var seen = {lanes[0]: true}
	var head = 0
	while head < queue.size():
		var p: Vector2i = queue[head]
		head += 1
		for d in TerrainGenerationContext.NEIGHBORS:
			var next: Vector2i = p + d
			if not seen.has(next) and (lanes.has(next) or doors.has(next)):
				seen[next] = true
				queue.append(next)
	check(seen.size() == lanes.size() + doors.size(), name + " disconnected lane")
	for p in lanes:
		for d in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN, Vector2i.DOWN * 2]:
			var q = p + d
			if world.has_cell(q.x, q.y, L.FLOOR) or world.has_cell(q.x, q.y, L.WALL) or world.has_cell(q.x, q.y, L.FENCE) or lanes.has(q): continue
			if site.has_point(q): check(_field(world, q, 1) != Art.EMPTY, name + " unprotected street verge")

func _check_supports() -> void:
	var library = TileVisuals.new().mesh_objects
	var registry: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://asset/structures/settlements/details.json"))
	for variant in registry.variants:
		var item: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(variant.manifest))
		var model: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(item.geometry))
		var image: Image = load(item.art).get_image()
		var side = image.get_width()
		var feet: Array = model.primitives.filter(func(p): return p.role == "root")
		check(model.primitives.size() <= 8, item.id + " fits the prop shader")
		if variant.kind in ["weather-vane", "sign", "laundry", "dye-rail", "madder-rail", "spinning-wheel", "trail-map", "storm-bell",
				"windsock", "flag-cairn", "herbarium", "survey-tripod", "waystone"]:
			var preset: Dictionary = library.presets["fixture:" + variant.kind]
			var matches = 0
			for drawing in preset.variants:
				if drawing.art != item.id: continue
				var shade: Dictionary = library.batches[drawing.parts[1]]
				_check_panel(item.id, shade, image, variant.kind in ["herbarium", "survey-tripod", "waystone"])
				matches += 1
			check(matches == 1, item.id + " has exactly one baked shadow")
		# A gap beneath a raised seat or a rail must not acquire a central foot.
		for x in side:
			var ink = image.get_pixel(x, side-1).a > .5 or image.get_pixel(x, side-2).a > .5
			var support = feet.any(func(p): return absf(x+.5-side*.5-p.center[0]) < p.radii[0])
			check(ink == support, item.id + " planted base at " + str(x))

# Viewed face on, a closed panel has twice the native ink area (front
# and back). A solid card across an opening adds area to both faces.
func _check_panel(id: String, shade: Dictionary, image: Image, has_frame: bool) -> void:
	check(shade.static_caster and not shade.has("impostor_arrays"), id + " keeps cutouts at any zoom")
	var triangles: PackedVector3Array = shade.mesh.get_faces()
	var area = 0.0
	for i in range(0, triangles.size(), 3):
		area += absf((triangles[i+1] - triangles[i]).cross(triangles[i+2] - triangles[i]).z) * .25
	var ink = 0
	for y in image.get_height():
		for x in image.get_width():
			ink += int(image.get_pixel(x, y).a > .5)
	var unit = WorldTypes.PIXELS_PER_UNIT
	check(absf(area * unit * unit / FoliageChunkBuilder.HEIGHT_SCALE - ink) < .1, id + " cast silhouette matches native paint")
	var bounds: AABB = shade.mesh.get_aabb()
	var depth = bounds.size.z * unit
	check(absf(bounds.position.y) < .001, id + " grounded")
	check(depth >= 5.9 and depth < 16 if has_frame else depth <= 2.1, id + " side-lit depth")

func _check_transmission() -> void:
	var world = _plain()
	var coords = Vector2i.ONE
	var base: WorldChunkData = world.chunks[coords]
	var local = Vector2i(4, 5)
	var cell = local + Vector2i.ONE * SIDE
	var i = local.y * SIDE + local.x
	var empty = ChunkCodec.decode(ChunkCodec.encode(base))
	check(empty != null and empty.settlement.is_empty(), "legacy chunk omitted the unused field")
	base.set_cell(local, L.FLOOR, T.CLEAN_FLOOR)
	base.decorate(i, Art.Finish.TIMBER, Art.FIXTURES.find("stool"))
	var received = ChunkCodec.decode(ChunkCodec.encode(base))
	check(received != null and received.settlement == base.settlement, "network preserves both planes")
	# The first 128 codes include reserved slots for retired drawings.
	check(Art.FIXTURES.size() == Art.INTERIOR and Art.visible(Art.INTERIOR - 1) and Art.visible(Art.INTERIOR),
		"the final outdoor and first indoor fixtures are distinct and visible")
	check(Art.LANDMARK >= Art.INTERIOR + Art.Part.size() and Art.LANDMARK + Art.LANDMARKS.size() <= 256,
		"landmarks fit the outdoor tail of the fixture byte")
	for name in Art.LANDMARKS:
		var outdoor := Art.exterior_id(name)
		check(Art.visible(outdoor) and not Art.indoor(outdoor) and Art.exterior(outdoor) == name,
			"landmark code resolves independently of rooms " + name)
	# Keep saved artwork indices readable even when the drawing is retired.
	for id in [-1, Art.EMPTY, Art.YARD, Art.INTERIOR + Art.Part.size(), 255]:
		check(not Art.visible(id), "unknown and empty fixtures are never drawn")
	for kind in Art.RETIRED:
		var id = Art.FIXTURES.find(kind)
		var old = _plain()
		old.chunks[coords].decorate(i, Art.Finish.NONE, id)
		check(id > Art.YARD and Art.valid(old.chunks[coords].settlement), kind + " keeps its former slot")
		check(Details.new(old, coords).furniture.is_empty(), kind + " absent from local rendering")
		var stamps = {}
		OverviewArchitecture.collect(old.chunks, Vector2i.ZERO, Rect2i(0,0,96,96), stamps)
		check(stamps.is_empty(), kind + " absent from world map")
	var saved = world.capture_region(coords)
	var roof = ChunkCodec.copy_with_edits(base, coords, {"%d:%d:%d" % [cell.x, cell.y, L.ROOF]: T.ROOF_PANEL})
	check(roof.settlement == base.settlement, "a roof edit preserves the furnishings")
	var removed = ChunkCodec.copy_with_edits(roof, coords, {"%d:%d:%d" % [cell.x, cell.y, L.FLOOR]: -1})
	check(removed.settlement[i] == 0 and removed.settlement[i + Art.CELLS] == 0, "a removed floor cannot leave a floating bed")
	check(roof.settlement == base.settlement and base.settlement[i] == Art.Finish.TIMBER, "edits never mutate the generated baseline")
	base.settlement[i] = Art.Finish.size()
	check(ChunkCodec.decode(ChunkCodec.encode(base)) == null, "unknown finish rejected")
	check(_field(saved, cell, 0) == Art.Finish.TIMBER, "captured region owns its material data")
	base.settlement[i] = Art.Finish.TIMBER
	base.settlement[Art.CELLS + i] = Art.INTERIOR + Art.Part.size()
	check(ChunkCodec.decode(ChunkCodec.encode(base)) == null, "unknown fixture rejected")
	base.settlement[Art.CELLS + i] = Art.LANDMARK
	check(ChunkCodec.decode(ChunkCodec.encode(base)) == null, "natural landmark rejects an indoor finish")
	base.settlement[i] = Art.Finish.NONE
	for id in [Art.LANDMARK, Art.LANDMARK + Art.LANDMARKS.size() - 1]:
		base.settlement[Art.CELLS + i] = id
		var outside = ChunkCodec.decode(ChunkCodec.encode(base))
		check(outside != null and outside.settlement == base.settlement, "outdoor detail survives transport")
	base.settlement[Art.CELLS + i] = Art.LANDMARK + Art.LANDMARKS.size()
	check(ChunkCodec.decode(ChunkCodec.encode(base)) == null, "unknown outdoor detail rejected")
	base.settlement.resize(Art.CELLS)
	check(ChunkCodec.decode(ChunkCodec.encode(base)) == null, "truncated planes rejected")

func _fixture(world: WorldData, cell: Vector2i, part: int) -> void:
	var owner = WorldData.chunk_at(cell)
	var local = cell - owner * SIDE
	world.chunks[owner].decorate(local.y * SIDE + local.x, Art.Finish.TIMBER, Art.INTERIOR + part)

# Decode the light channels in the same compact strip the shader receives.
func _light_cell(world: WorldData, cell: Vector2i, strip: int = 1) -> PackedByteArray:
	var owner = WorldData.chunk_at(cell)
	var origin = owner * SIDE
	var side = IslandGround.FIELD_SIZE * WorldTypes.CELL_PIXELS
	var width = maxi(side / 4, (strip + 1) * IslandGround.FIELD_SIZE)
	var data = PackedByteArray()
	data.resize(width * (side + IslandGround.FIELD_SIZE) * 4)
	var field = {"values":data, "size":Vector2i(width,side + IslandGround.FIELD_SIZE)}
	var snap = world.capture_region(owner)
	Details.new(snap,owner).stamp_lights(field, IslandGround.new(snap, owner))
	var p = cell - origin
	var i = ((side + p.y) * width + IslandGround.FIELD_SIZE * strip + p.x) * 4
	return field.values.slice(i,i+4)

func _check_windows() -> void:
	# A timber room straddles four chunks. Each receiver points to the
	# wall cell selected by the neighbouring worker.
	var world = _plain()
	var center = Vector2i.ONE * SIDE
	var door = center + Vector2i(0,3)
	for y in range(-3,4):
		for x in range(-4,5):
			var p = center + Vector2i(x,y)
			var wall = (absi(x) == 4 or absi(y) == 3) and p != door
			world.set_cell(p.x,p.y,L.WALL if wall else L.FLOOR,T.WALL if wall else T.CLEAN_FLOOR)
			world.set_cell(p.x,p.y,L.ROOF,T.ROOF_PANEL)
	_fixture(world,door,P.DOOR)
	var none = PackedByteArray([0,0,0,0])
	var west = center + Vector2i(-4,0)
	var north = center + Vector2i(0,-3)
	check(_light_cell(world,center,4) == PackedByteArray([56,72,72,0]),
		"window distances are measured from the receiving floor")
	check(_light_cell(world,north,4) == PackedByteArray([255,0,0,0])
		and _light_cell(world,west,4) == PackedByteArray([0,255,0,0]),
		"windows align across both axes of the chunk seam")
	check(_light_cell(world,door,4) == none, "a door never doubles as a window")
	var yard = north + Vector2i.UP
	check(_light_cell(world,yard) == none, "dark houses cast no window light")
	_fixture(world,center,P.LAMP)
	var spill = _light_cell(world,yard)
	check(spill[0] >= 128 and (spill[0] & 3) == 0 and spill[1] > 0 and spill[2] == 0 and spill[3] == 0,
		"the first row of grass receives the north window, separate from thresholds and outdoor lights")
	check(absi(spill[1] - _light_cell(world,north,2)[3]) <= 1, "outside colour follows the interior wall face")
	check(_light_cell(world,yard + Vector2i.UP)[0] >= 128 and _light_cell(world,yard + Vector2i.UP * 2) == none,
		"only the two nearest rows receive the window")
	world.set_cell(yard.x,yard.y,L.WALL,T.WALL)
	check(_light_cell(world,yard + Vector2i.UP) == none, "a second wall screens the lane")
	world.set_cell(yard.x,yard.y,L.WALL,-1)
	for y in range(center.y-2,center.y+3):
		world.set_cell(west.x-1,y,L.FLOOR,T.CLEAN_FLOOR)
	check(_light_cell(world,west,4) == none and _light_cell(world,center,4)[1] == 0,
		"shared walls have no exterior window")
	world.set_cell(center.x-1,center.y+1,L.ROOF,-1)
	check(_light_cell(world,center,4) == none, "broken roofs are open to the sky")
	check(_light_cell(world,yard) == none, "the yard loses its window light when the roof is gone")
	world.set_cell(center.x-1,center.y+1,L.ROOF,T.ROOF_RAFTER_CROSS)
	check(_light_cell(world,center,4) == none, "bare rafters do not seal a room")
	world.set_cell(center.x-1,center.y+1,L.ROOF,T.ROOF_PANEL)
	world.set_cell(north.x+2,north.y,L.WALL,-1)
	check(_light_cell(world,north,4) == none, "ruined rooms have no glazing")

func _check_doors() -> void:
	var unlit = PackedByteArray([0,0,0,0])
	for step in [Vector2i.DOWN,Vector2i.UP,Vector2i.LEFT,Vector2i.RIGHT]:
		var world = _plain()
		var door = Vector2i(SIDE,SIDE)
		if step.x + step.y > 0: door -= step
		for i in 7:
			var p = door - step * i
			world.set_cell(p.x,p.y,L.FLOOR,T.CLEAN_FLOOR)
		_fixture(world,door,P.DOOR if step.x == 0 else P.SIDE_DOOR)
		var path = door + step
		check(_light_cell(world,door) == unlit and _light_cell(world,path) == unlit,
			"a closed door never creates a light")
		_fixture(world,door - step * 5,P.LAMP)
		check(_light_cell(world,path) == unlit, "distant lamp falls short of threshold")
		_fixture(world,door - step * 2,P.STOVE)
		var spill = _light_cell(world,path)
		var edge = int(step.x != 0) * 2 + int(step.x + step.y < 0)
		check(spill[2] >= 4 and (spill[2] & 3) == edge and spill[3] == 0,
			"actual stove light reaches the near edge of the correct outside cell")
		check(_light_cell(world,path + step) == unlit and _light_cell(world,door)[2] == 0,
			"light under a door never becomes a path or doorway emitter")
		var block = door - step
		world.set_cell(block.x,block.y,L.WALL,T.WALL)
		check(_light_cell(world,block)[1] != 0, "a visible wall face receives firelight")
		check(_light_cell(world,path) == unlit and _light_cell(world,door) == unlit,
			"walls stop the indoor light and any leakage below the door")

		# Light running along a continuous wall should reach its front edge.
		# Place the lamp beside a chunk boundary and turn the wall four ways.
		world = _plain()
		var source = Vector2i.ONE * SIDE
		var along = Vector2i(step.y,-step.x)
		for i in range(-3,4):
			var tile = source + along*i
			world.set_cell(tile.x,tile.y,L.FLOOR,T.CLEAN_FLOOR)
			tile += step
			world.set_cell(tile.x,tile.y,L.WALL,T.WALL)
			tile += step
			world.set_cell(tile.x,tile.y,L.FLOOR,T.CLEAN_FLOOR)
		_fixture(world,source,P.LAMP)
		for i in range(-3,4):
			var face = source + step + along*i
			check(_light_cell(world,face)[0] != 0, "wall face receives an oblique ray")
			check(_light_cell(world,face + step) == unlit, "wall blocks the next room")

func _check_light_transport() -> void:
	var outside = Details.RoomBounce.OUTSIDE
	var wall = Details.RoomBounce.WALL
	var seed_light = PackedVector2Array([Vector2(1.0,0.85)])
	var open = PackedInt32Array([outside,outside,outside,outside])
	var sealed = PackedInt32Array([wall,wall,wall,wall])
	var covered = PackedByteArray([1])
	check(TerrainKernel.room_bounce(open,seed_light,covered,2,outside) == seed_light,
		"an exposed cell has no returning rays")
	var lit = TerrainKernel.room_bounce(sealed,seed_light,covered,1,outside)
	check(lit.size() == 1 and lit[0].is_equal_approx(seed_light[0] * 1.77),
		"closed faces return the same fraction of the lamp and hearth bands")
	# The two endpoints have no direct link. Only a second step can light both.
	var hall = PackedInt32Array([outside,outside,1,outside, outside,0,2,outside, outside,1,outside,outside])
	var exposed = TerrainKernel.room_bounce(sealed,seed_light,PackedByteArray([0]),1,outside)
	check(exposed[0].x < lit[0].x and exposed[0].y > seed_light[0].y, "without a roof the walls still return some energy")
	check(TerrainKernel.room_bounce(hall,seed_light,covered,1,outside).is_empty(),
		"every floor sample needs a ceiling bit")
	covered = PackedByteArray([1,1,1])
	var first = TerrainKernel.room_bounce(hall,seed_light,covered,1,outside)
	var second = TerrainKernel.room_bounce(hall,seed_light,covered,2,outside)
	check(first.size() == 3 and second.size() == 3 and first[2] == Vector2.ZERO
		and second[2].x > 0.0 and second[2].x < first[1].x and second[2].y < second[2].x,
		"light arrives in order and fades along a hall")
	hall[2] = 3
	check(TerrainKernel.room_bounce(hall,seed_light,covered,2,outside).is_empty(),
		"the transport rejects a link beyond the room")

func _check_room_bounce() -> void:
	var world = _plain()
	# A lamp in one room reaches past its direct radius across two chunk
	# boundaries. There is another complete room behind a closed door.
	for y in range(28,39):
		for x in range(28,41):
			if x == 28 or x == 40 or y == 28 or y == 38 or (x == 34 and y != 30):
				world.set_cell(x,y,L.WALL,T.WALL)
			else:
				world.set_cell(x,y,L.FLOOR,T.CLEAN_FLOOR)
	var lamp = Vector2i(32,30)
	var door = Vector2i(34,30)
	var far = Vector2i(29,37)
	var neighbour = Vector2i(35,30)
	var unlit = PackedByteArray([0,0,0,0])
	_fixture(world,lamp,P.LAMP)
	_fixture(world,door,P.SIDE_DOOR)
	_fixture(world,neighbour,P.COLD_STOVE)
	var uncovered = _light_cell(world,far,2)
	var direct = _light_cell(world,lamp)
	for y in range(29,38):
		for x in range(29,34):
			world.set_cell(x,y,L.ROOF,T.ROOF_PANEL)
	var fill = _light_cell(world,far,2)
	check(fill[0] > uncovered[0] and uncovered[0] > 0 and direct == _light_cell(world,lamp),
		"a ceiling retains more indirect light without moving the flame")
	check(_light_cell(world,far) == unlit and fill[0] > 0 and fill[3] > 0,
		"the corner outside the lamp radius reflects warm light")
	check(fill[0] < _light_cell(world,lamp,2)[0] and _light_cell(world,far,3) == unlit,
		"bounce fades with distance and keeps the light source colour")
	var a = _light_cell(world,Vector2i(31,31),2)
	var b = _light_cell(world,Vector2i(32,31),2)
	var c = _light_cell(world,Vector2i(31,32),2)
	var d = _light_cell(world,Vector2i(32,32),2)
	check(a[3] > 0 and a[3] == b[2] and b[2] == c[1] and c[1] == d[0],
		"four chunk owners agree on the same irradiance sample")
	var faces = _light_cell(world,Vector2i(34,31),2)
	check(faces[1] > 0 and faces[2] == 0, "a shared wall has independent faces")
	check(_light_cell(world,neighbour) == unlit and _light_cell(world,neighbour,2) == unlit,
		"a closed door blocks both direct and reflected light")
	check(_light_cell(world,Vector2i(29,39),2) == unlit, "room light stays off the street")
	_fixture(world,door,P.SIDE_JAMB)
	check(_light_cell(world,neighbour)[0] > 0 and _light_cell(world,neighbour,2)[0] > 0,
		"a surviving arch without a door passes both kinds of light")
	_fixture(world,lamp,P.COLD_STOVE)
	check(_light_cell(world,far,2) == unlit and _light_cell(world,far,3) == unlit,
		"removing the last source clears its room")
	_fixture(world,lamp,P.FORGE)
	check(_light_cell(world,far,2) == unlit and _light_cell(world,far,3)[0] > 0,
		"the forge bounces in the warmer hearth band")

	# The caravan inn's stove and its last bench sit at opposite corners
	# of a ten by six interior. This distance uses the full light halo.
	world = _plain()
	for y in range(27,35):
		for x in range(25,37):
			if x in [25,36] or y in [27,34]:
				world.set_cell(x,y,L.WALL,T.WALL)
			else:
				world.set_cell(x,y,L.FLOOR,T.CLEAN_FLOOR)
	_fixture(world,Vector2i(26,28),P.STOVE)
	var bare = _light_cell(world,Vector2i(35,33),3)
	for y in range(28,34):
		for x in range(26,36):
			world.set_cell(x,y,L.ROOF,T.ROOF_PANEL)
	var bench = _light_cell(world,Vector2i(35,33),3)
	check(bench[3] >= 24 and bench[3] < bench[0],
		"the far corner of the inn keeps a visible, graded hearth tone")
	for y in range(28,34):
		for x in range(31,36):
			world.set_cell(x,y,L.ROOF,T.ROOF_RAFTER_NS)
	var partial = _light_cell(world,Vector2i(35,33),3)
	check(bench[3] > partial[3] and partial[3] > bare[3], "light escapes only where ceiling panels are missing")

func _check_fittings() -> void:
	var world = _plain()
	var origin = Vector2i.ONE * SIDE
	for y in range(30, 39):
		for x in range(29, 37):
			world.set_cell(x, y, L.FLOOR, T.CLEAN_FLOOR)
	_fixture(world, Vector2i(31, 31), P.LAMP)
	_fixture(world, Vector2i(33, 31), P.STOVE)
	_fixture(world, origin, P.DOOR)
	_fixture(world, Vector2i(32, 34), P.COLD_STOVE)
	var left = Vector2i(31, 36)
	var right = left + Vector2i.RIGHT
	_fixture(world, left, P.BLUE)
	_fixture(world, right, P.BLUE_END)
	var side = IslandGround.FIELD_SIZE * WorldTypes.CELL_PIXELS
	var data = PackedByteArray()
	data.resize(side * (side + IslandGround.FIELD_SIZE) * 4)
	var field = {"values": data.duplicate(), "size": Vector2i(side, side + IslandGround.FIELD_SIZE)}
	var point = (side * side + IslandGround.FIELD_SIZE) * 4
	var snap = world.capture_region(Vector2i.ONE)
	var details = Details.new(snap, Vector2i.ONE)
	var ground = IslandGround.new(snap, Vector2i.ONE)
	details.stamp_lights(field, ground)
	check(field.values[point] == 31 and field.values[point+1] == 33 and field.values[point+2] == 0,
		"the door receives light from a lamp and a stove across the corner")
	var compact = ground.texture_field(TileVisuals.new().ground_transitions, true)
	details.stamp_lights(compact, ground)
	for y in range(SIDE):
		var start = ((side+y)*side+IslandGround.FIELD_SIZE)*4
		var dst = ((side+y)*compact.size.x+IslandGround.FIELD_SIZE)*4
		check(field.values.slice(start, start+IslandGround.FIELD_SIZE*12) == compact.values.slice(dst, dst+IslandGround.FIELD_SIZE*12),
			"open roofs preserve the positions of all indoor lights")
	check(field.values[point+side*8+1] != 41, "disused stove emits no firelight")
	check(field.values[point-4] == 0 and field.values[point+3] == 0, "source field preserves adjacent data")
	check(details.interiors.get(right) == P.BLUE_END and details.interiors.get(left) == P.BLUE, "intact bed across a chunk edge")
	for at in [Vector2i(31,32), Vector2i(32,31), Vector2i(33,32)]:
		world.set_cell(at.x, at.y, L.WALL, T.WALL)
	world.set_cell(left.x,left.y,L.FLOOR,-1)
	field.values = data
	snap = world.capture_region(Vector2i.ONE)
	details = Details.new(snap, Vector2i.ONE)
	details.stamp_lights(field, IslandGround.new(snap, Vector2i.ONE))
	check(field.values[point] == 0 and field.values[point+1] == 0 and field.values[point+2] == 0,
		"two blocked corners seal rooms even when a floor remains below the wall")
	check(not details.interiors.has(right), "losing a floor removes the other half of a bed")
	var kit = preload("res://core/rendering/interior_atlas.gd").new()
	# The frame straddles a four-chunk corner. Connect the two walls along
	# its axis only. A chair against the wall must not extend the masonry.
	for part in [P.DOOR, P.SIDE_DOOR, P.JAMB, P.SIDE_JAMB, P.CHAIR]:
		_fixture(world, origin, part)
		var axis = Vector2i.RIGHT if part in [P.DOOR, P.JAMB] else Vector2i.DOWN
		for step in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN, Vector2i.ONE]:
			var owner = WorldData.chunk_at(origin - step)
			var wall = Details.new(world.capture_region(owner), owner)
			var meets = part in ENTRANCES and (step == axis or step == -axis)
			check(wall.joins_wall(origin, step) == meets, "only the frame ends join the adjoining walls")
		if part in ENTRANCES:
			var at = Vector2i(part % 16, part / 16) * WorldTypes.CELL_PIXELS
			for edge in [0, WorldTypes.CELL_PIXELS - 1]:
				var sample = at + axis * edge + Vector2i(axis.y, axis.x) * (WorldTypes.CELL_PIXELS / 2)
				check(kit.art.get_pixelv(sample).a == 1.0, "jamb ink reaches both wall edges")
	var solid: ShadowCasterProfile = kit.profiles[P.SIDE_DOOR]
	check(is_equal_approx(solid.bounds(0).size.z, WorldTypes.CELL_SIZE * FoliageChunkBuilder.GROUND_SCALE)
		and is_equal_approx(kit.profiles[P.DOOR].bounds(0).size.x, float(WorldTypes.CELL_SIZE)), "door leaves fully span the opening")
	check(kit.profiles[P.PANTRY].bounds(0).end.y > kit.profiles[P.BLUE].bounds(0).end.y and not kit.profiles.has(P.RUNNER),
		"shelves rise above beds, woven floor coverings stay flat")

func _check_lanes() -> void:
	# A real lane ends one cell before a chunk corner. The foot track
	# must wear away across the seam and stop before the next occupied cell.
	var world = _plain()
	for x in range(28, 32):
		world.set_cell(x, 33, L.PATH, T.DIRT_ROAD)
		world.chunks[Vector2i(0, 1)].decorate(SIDE + x, Art.Finish.TIMBER, 0)
	world.set_cell(35, 33, L.PLANT, T.TREE)
	var snapshot = world.snapshot()
	var visuals = TileVisuals.new()
	var owner = Vector2i(0, 1)
	var a = IslandGround.new(world.capture_region(owner), owner)
	var b = IslandGround.new(world.capture_region(Vector2i.ONE), Vector2i.ONE)
	var left: PackedByteArray = a.texture_field(visuals.ground_transitions).values
	var right: PackedByteArray = b.texture_field(visuals.ground_transitions).values
	var pixels = WorldTypes.CELL_PIXELS
	var size = IslandGround.FIELD_SIZE * pixels
	var border = IslandGround.MARGIN * pixels
	var strip = 0
	var shared = true
	for y in range(size):
		for x in range(border * 2):
			var index = y * size + x
			if left[(index + SIDE * pixels) * 4] != right[index * 4]: shared = false
			if x == border + 3 and right[index * 4] == IslandGround.Kind.TRAIL: strip += 1
	check(shared and strip > 0 and strip < pixels, "a narrow continuous tread across both chunk owners")
	# A seed with a two- or three-cell exit. The worn surface should
	# break up near the end rather than taper to a long pointed line.
	var last_wide = -1
	var last_worn = -1
	for x in range(3 * pixels):
		var worn = 0
		for y in range(border + pixels, border + 2 * pixels):
			var kind = right[(y * size + border + x) * 4]
			if kind in [IslandGround.Kind.TRAIL, IslandGround.Kind.HARDPAN]: worn += 1
		if worn >= 8: last_wide = x
		if worn > 0: last_worn = x
	check(last_wide >= pixels and last_worn - last_wide <= 12, "a broad track breaks up without a needle tip")
	check(b.kind_at(Vector2i(35, 33)) != IslandGround.Kind.TRAIL, "trails never paint through tree roots")
	check(snapshot == world.snapshot(), "a visual tread cannot add a gameplay road")

	# The farthest waterfront gate sits ten cells back from open water.
	world.set_cell(35, 33, L.PLANT, -1)
	world.set_cell(42, 33, L.TERRAIN, T.WATER)
	for chunk in [owner, Vector2i.ONE]:
		var shore = IslandGround.new(world.capture_region(chunk), chunk)
		check(shore.kind_at(Vector2i(41,33)) == IslandGround.Kind.TRAIL, "both owners carry a clear lane to shore")
		check(shore.kind_at(Vector2i(42,33)) != IslandGround.Kind.TRAIL, "a tread ends before the water")

# At each side of a chunk, cross from a roof-capable field into a
# compact one. Check every native texel at the turn from stone to dirt,
# including both shoulders, and the first cell beyond the gate.
func _check_shore_tracks() -> void:
	const N = WorldTypes.CELL_PIXELS
	const W = IslandGround.FIELD_SIZE * N
	const M = IslandGround.MARGIN
	const K = IslandGround.Kind
	var borders = TileVisuals.new().ground_transitions
	for heading in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var world = _plain()
		var across = Vector2i(-heading.y, heading.x)
		var gate = Vector2i.ONE * SIDE + across.abs() * 14 + (-heading).min(Vector2i.ZERO)
		var owner = WorldData.chunk_at(gate)
		var next = owner + heading
		for i in 8:
			var road = gate - heading * i
			world.set_cell(road.x, road.y, L.PATH, T.STONE_ROAD)
			world.chunks[owner].decorate((road.y % SIDE) * SIDE + road.x % SIDE, Art.Finish.TIMBER, 0)
		var shore = gate + heading * 2
		world.set_cell(shore.x, shore.y, L.TERRAIN, T.SAND if heading.x else T.WATER)
		var full = IslandGround.new(world.capture_region(owner), owner)
		var compact = IslandGround.new(world.capture_region(next), next)
		var a: PackedByteArray = full.texture_field(borders).values
		var b: PackedByteArray = compact.texture_field(borders, true).values
		var match_count = 0
		var inside = 0
		var outside = 0
		for step in range(-1, 3):
			for lane in range(-1, 2):
				var cell = gate + heading * step + across * lane
				var offset = (cell - next * SIDE + Vector2i.ONE * M) * N
				for y in N:
					for x in N:
						var index = (offset.y + y) * W + offset.x + x
						var stone = b[index] in [K.PAVER, K.PAVER_LIP]
						if step <= 1:
							var other = index + (heading.y * W + heading.x) * SIDE * N
							match_count += int(a[other * 4] == b[index])
						if step == 1 and lane == 0: inside += int(stone)
						elif step >= 1 or lane != 0: outside += int(stone or b[index] == K.HARDPAN)
		check(match_count == 9 * N * N, "paving crosses compact / full seam %s" % heading)
		check(inside > 12 and outside == 0, "broken stones stay between shoulders and stop before shore %s" % heading)

func _check_yards() -> void:
	var world = _plain()
	var visuals = TileVisuals.new()
	for x in range(19, 45):
		var owner = WorldData.chunk_at(Vector2i(x, 40))
		world.set_cell(x, 40, L.WALL, T.WALL)
		for y in [39,41]:
			world.chunks[owner].decorate((y % SIDE) * SIDE + x % SIDE, Art.Finish.TIMBER, Art.YARD)
	for y in range(41, 52):
		world.set_cell(29, y, L.PATH, T.STONE_ROAD)
	var booth = Vector2i(32, 43)
	world.chunks[Vector2i.ONE].decorate((booth.y % SIDE) * SIDE + booth.x % SIDE,
		Art.Finish.TIMBER, Art.FIXTURES.find("baker-stall"))
	var pump = Vector2i(34, 46)
	for x in range(29, 33):
		world.set_cell(x, 46, L.TERRAIN, T.MUD)
	world.chunks[Vector2i.ONE].decorate((pump.y % SIDE) * SIDE + pump.x % SIDE,
		Art.Finish.TIMBER, Art.FIXTURES.find("hand-pump"))
	# The same soil strip runs across mossy and muddy land and both
	# compact and sheltered terrain textures.
	for x in range(29, 35):
		for y in range(49, 53):
			var owner = WorldData.chunk_at(Vector2i(x, y))
			world.set_cell(x, y, L.TERRAIN, T.MUD if x >= 32 else T.LAND)
			var fixture = Art.YARD
			if y == 50 and x == 31: fixture = Art.FIXTURES.find("cabbages")
			if y == 50 and x == 33: fixture = Art.FIXTURES.find("radishes")
			world.chunks[owner].decorate((y % SIDE) * SIDE + x % SIDE, Art.Finish.TIMBER, fixture)
	var snapshot = world.snapshot()
	var gardens = []
	var fields: Array[PackedByteArray] = []
	for owner: Vector2i in [Vector2i(0,1), Vector2i.ONE]:
		var halo = world.capture_region(owner)
		var field = IslandGround.new(halo, owner)
		var detail = Details.new(halo, owner)
		field.place_aprons(detail.furniture)
		var plants = {}
		check(not detail._clear_border(booth + Vector2i(-1, -2), field), "market awnings overhang adjacent planting across a chunk edge")
		for item in detail.include_fixtures([], field):
			if not item.has("border"):
				if field.beds.has(item.cell) and _field(world, item.cell, 1) == Art.YARD:
					plants[item.cell] = item.kind
				continue
			var cell: Vector2i = item.cell
			check(not field.is_blocked(cell) and (cell.y != 41 or absi(cell.x - 29) > 1),
				"border respects walls and street entrances")
			check(IslandDetails.kind_allowed(halo, cell, item.kind), "local border variety")
			plants[cell] = item.kind
		check(field.beds.has(Vector2i(32,50)) and plants.has(Vector2i(32,51)), "a continuous garden and living companion row")
		gardens.append(plants)
		check(field._trail(Vector2i(31,46)) == 1.0, "pump reached across mud from the street")
		check(field._approach(pump, {Vector2i(31,46):true}) == Vector2i.ZERO, "a planter interrupts a tread")
		fields.append(field.texture_field(visuals.ground_transitions, owner.x == 1).values)
	check(not gardens[0].is_empty() and gardens[0] == gardens[1], "yard planting agrees across chunk owners")
	var width = IslandGround.FIELD_SIZE * WorldTypes.CELL_PIXELS
	var overlap = IslandGround.MARGIN * 2 * WorldTypes.CELL_PIXELS
	var continuous = true
	for y in range(width):
		for x in range(overlap):
			var p = y * width + x
			if fields[0][(p + width - overlap) * 4] != fields[1][p]: continuous = false
	check(continuous and world.snapshot() == snapshot, "work yard wear crosses the seam without changing the map")
	world.set_cell(32, 46, L.FENCE, T.FENCE)
	var blocked = IslandGround.new(world.capture_region(Vector2i.ONE), Vector2i.ONE)
	check(blocked._approach(pump) == Vector2i.ZERO, "a fence blocks the route to the pump")

func _check_junctions() -> void:
	var atlas = Image.create(256, 144, false, Image.FORMAT_RGBA8)
	atlas.fill(Color.TRANSPARENT)
	Atlas.paint(atlas)
	var cells = {}
	for mask in 512:
		var corners = Atlas.paved_corners(mask)
		for i in 4:
			var x = i % 2 * 2
			var y = i / 2 * 6
			var closed = mask & (1 << (x + 3)) and mask & (1 << (y + 1)) and mask & (1 << (x + y))
			check(bool(corners & (1 << i)) == closed, "fill only complete street corners")
		var where = Atlas.lane_tile(mask, Vector2i(mask % 9, mask / 9))
		if cells.has(where):
			check(cells[where] == (mask & 170), "only diagonals share a junction")
			continue
		cells[where] = mask & 170
		for y in 16:
			for x in 16:
				var paint = atlas.get_pixelv(where + Vector2i(x, y))
				for axes in 4:
					var pair = roundi(paint[axes]*255.0)
					if pair: check((pair & 7) in range(1, 8) and (pair >> 3) in range(1, 8), "both road types have a palette entry")
					if x in [0, 15]:
						var gate = 8 if x == 0 else 32
						var inset = 1 if axes & 1 else 3
						check((pair != 0) == (bool(mask & gate) and y in range(inset, 16 - inset)), "east-west junction")
					if y in [0, 15]:
						var gate = 2 if y == 0 else 128
						var inset = 1 if axes & 2 else 3
						check((pair != 0) == (bool(mask & gate) and x in range(inset, 16 - inset)), "north-south junction")
	check(cells.size() == 24, "all road silhouettes selectable")
	# The centre strip continues across a tile boundary. The banks vary
	# between uninterrupted lengths and notches, even on one long road.
	for heading in [40, 130]:
		var axis = 1 if heading == 40 else 2
		var straight = 0
		var broken = 0
		for tile in cells:
			if cells[tile] != heading: continue
			var rim = 0
			var middle = 0
			var narrow = 0
			for i in 16:
				var p = tile + (Vector2i(i, 0) if axis == 1 else Vector2i(0, i))
				var step = Vector2i.DOWN if axis == 1 else Vector2i.RIGHT
				rim += int(atlas.get_pixelv(p + step)[axis] > 0.0)
				for y in [7, 8]:
					var paint = atlas.get_pixelv(p + step * y)
					middle += int((roundi(paint[axis]*255.0) & 7) >= 5)
					narrow += int((roundi(paint[0]*255.0) & 7) >= 5)
			check(middle == 32 and narrow < 16, "a raised strip on a cart road, worn flat on a footpath")
			if rim == 16: straight += 1
			else: broken += 1
		check(straight > 0 and broken > 0, "long road edges vary without a repeating notch")
	var world = _plain()
	for x in range(29,37): world.set_cell(x, 31, L.PATH, T.STONE_ROAD)
	for y in range(28,35): world.set_cell(32, y, L.PATH, T.DIRT_ROAD)
	for x in range(29,37):
		var p = Vector2i(x,31)
		check(Atlas.street_axes(world.capture_region(WorldData.chunk_at(p)), p, 170) == 1, "one through street across the seam")
	world.set_cell(32,35,L.PATH,T.DIRT_ROAD)
	check(Atlas.street_axes(world,Vector2i(32,31),170) == 3, "two through streets at the crossing")
	world.set_cell(37,31,L.FLOOR,T.CLEAN_FLOOR)
	var entry = Vector2i(36,31)
	var crossing = Vector2i(32,31)
	for p in [entry,crossing]:
		world.chunks[Vector2i.RIGHT].decorate(31 * SIDE + p.x - SIDE, Art.Finish.TIMBER, Art.EMPTY)
	for owner in [Vector2i.ZERO, Vector2i.RIGHT]:
		var field = IslandGround.new(world.capture_region(owner),owner)
		check(field.kind_at(entry) == IslandGround.Kind.TRAIL and field.kind_at(crossing) == IslandGround.Kind.TRAIL,
			"both owners see the same worn threshold and intersection")

func _check_shore() -> void:
	# Check the ocean approaches of nine generated landings on the current
	# coast, including a multi-block port and both sides of a tidal channel.
	for stop in [[18,2,8],[18,12,8],[18,3,25],[36,11,25],[18,7,45],[36,2,45],
			[18,5,60],[1,2,76],[18,3,76]]:
		_check_approach(IslandFixture.at_index(stop[0],stop[1],stop[2]))

func _check_approach(feature: Dictionary) -> void:
	var world: WorldData = feature.world
	var checked = 0
	for site in feature.report.ruins:
		if not site.has("landing"): continue
		var shore: Vector2i = site.landing
		var bounds: Rect2i = site.bounds
		var gate = shore.clamp(bounds.position, bounds.end - Vector2i.ONE)
		var normal = (shore - gate).sign()
		check(world.has_cell(gate.x, gate.y, L.PATH), "shore entrance alignment")
		check(world.get_cell(shore.x + normal.x, shore.y + normal.y, L.TERRAIN) == T.WATER, "slipway faces open water")
		var tangent = Vector2i(-normal.y, normal.x)
		var fixture = Art.FIXTURES.find(Catalog.WATERFRONT[site.blueprint])
		var found = 0
		var at = gate
		while at != shore:
			at += normal
			check(not world.has_cell(at.x, at.y, L.PLANT) and world.get_cell(at.x, at.y, L.TERRAIN) != T.WATER, "a clear haul to shore")
			check(_field(world, at, 1) <= Art.YARD, "equipment stays out of the haul lane")
			for side in [at - tangent, at + tangent]:
				if _field(world, side, 1) != fixture: continue
				check(at.distance_squared_to(shore) <= 9 and world.get_cell(side.x,side.y,L.TERRAIN) != T.WATER, "equipment on the dry verge at the shore")
				check(not world.has_cell(side.x,side.y,L.PLANT), "no tree under shore equipment")
				for y in [side.y, side.y - 1]:
					check(not world.has_cell(side.x, y, L.PATH), "shore equipment leaves the connecting road clear")
				found += 1
			checked += 1
		check(found == 1 and Art.visible(fixture), site.blueprint + " shore equipment")
	check(checked >= 5, "tested an ocean landing")

func _check_tideline() -> void:
	var seen = {}
	for example in [Vector2i(4,25), Vector2i(10,60), Vector2i(3,8), Vector2i(44,45)]:
		var feature = IslandFixture.create_biome(example.x, example.y)
		var world: WorldData = feature.world
		var sites: Array = feature.report.tideline
		for chunk: WorldChunkData in world.chunks.values():
			if chunk.settlement.is_empty(): continue
			for id in chunk.settlement.slice(Art.CELLS):
				check(id <= Art.YARD or Art.visible(id), "no retired vessels on land or sea")
		var earlier: Array[Vector2i] = []
		for area in sites:
			var p: Vector2i = area.cell
			var shore: Vector2i = area.shore
			var id = _field(world,p,1)
			check(id > Art.YARD and Art.FIXTURES[id] == area.kind, "the actual coastal fitting matches the site")
			check(world.get_cell(p.x,p.y,L.TERRAIN) != T.WATER and not world.has_cell(p.x,p.y,L.PLANT), "landmark rooted on an open bank")
			for other in earlier: check(other.distance_squared_to(shore) >= 38*38,"coastal scenes have breathing room")
			for step in range(1,6):
				var wet: Vector2i = shore + area.direction * step
				check(world.get_cell(wet.x,wet.y,L.TERRAIN) == T.WATER,"unobstructed access to the sea")
			for blueprint in feature.report.ruins:
				check(not blueprint.bounds.grow(12).has_point(p), "no coastal landmarks on top of buildings")
			earlier.append(shore)
			seen[area.kind] = true
	check(seen.size() >= 4, "distinct coastal discoveries across biomes")
