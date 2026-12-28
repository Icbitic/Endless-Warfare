extends RefCounted

const Art = preload("res://core/world/settlement_art.gd")
const TrailEquipment = preload("res://core/rendering/trail_equipment.gd")
const P = Art.Part
const SIDE = WorldTypes.CHUNK_SIZE

# Every entry excludes wild growth. Only an open yard may carry a border.
var clear: Dictionary[Vector2i, bool] = {}
var interiors: Dictionary[Vector2i, int] = {}
var furniture: Array[Dictionary] = []

# Share a single scan between soil, plant exclusions and render batches.
# Use the same halo as wild detail so adjacent chunks see the same apron.
func _init(snapshot: WorldData, coords: Vector2i) -> void:
	var sites: Dictionary[Vector2i, String] = {}
	var bounds = Rect2i(coords * SIDE, Vector2i.ONE * SIDE).grow(WoodlandDetails.HALO)
	for owner: Vector2i in snapshot.chunks:
		var field: PackedByteArray = snapshot.chunks[owner].settlement
		if field.is_empty(): continue
		var origin = owner * SIDE
		var area = Rect2i(origin, Vector2i.ONE * SIDE).intersection(bounds)
		for y in range(area.position.y, area.end.y):
			var start = Art.CELLS + (y - origin.y) * SIDE - origin.x
			for x in range(area.position.x, area.end.x):
				var id = field[start + x]
				if id == Art.EMPTY: continue
				var cell = Vector2i(x, y)
				clear[cell] = id == Art.YARD
				if not Art.visible(id): continue
				if Art.indoor(id):
					interiors[cell] = id - Art.INTERIOR
					continue
				var kind: String = Art.exterior(id)
				furniture.append({"cell": cell, "kind": kind, "preset": "fixture:" + kind})
				if snapshot.climate_enabled and field[start + x - Art.CELLS] == Art.Finish.NONE:
					sites[cell] = kind
	var drawings := TrailEquipment.drawings(sites, snapshot.climate_offset, snapshot.climate_seed)

	# Reserve the visible foot as well as the root. Do this once while
	# building the snapshot so detail generation has no side effects.
	for place in furniture:
		var equipped := drawings.has(place.cell)
		if equipped:
			place.kind = drawings[place.cell]
			place.preset = "fixture:" + place.kind
		if place.kind in ["ladder", "pail", "ewer", "basket"]:
			# Keep broad wild fronds from growing through the feet or
			# handles. A marked yard still owns any planted edging.
			for dx in [-1, 1]:
				var side: Vector2i = place.cell + Vector2i(dx, 0)
				if not clear.has(side): clear[side] = false
		if not equipped and not IslandGround.SITES.has(place.kind): continue
		# Leave space for the foot of a landmark and for a pennant's free end.
		var back = -1 if place.kind in ["windsock", "flag-cairn"] else 0
		for y in range(back, 2):
			for x in range(-1,2):
				clear[place.cell + Vector2i(x,y)] = false
	# A floor edit can remove the other half in a neighbouring chunk.
	# Both lighting and colour use this same filtered set.
	for cell in interiors.keys():
		var id = interiors[cell]
		var step = Art.other_half(Art.INTERIOR + id)
		if step != Vector2i.ZERO and interiors.get(cell + step, -1) != (id ^ 1):
			interiors.erase(cell)

# A door is walkable floor, but its two jambs take the ends of the wall.
# Only join in the frame's own direction, including across a chunk seam.
func joins_wall(cell: Vector2i, step: Vector2i) -> bool:
	var part = interiors.get(cell, -1)
	if step.y == 0 and step.x != 0: return part == P.DOOR or part == P.JAMB
	if step.x == 0 and step.y != 0: return part == P.SIDE_DOOR or part == P.SIDE_JAMB
	return false

# Wall and furniture templates share the solid instance batch. The first
# tile owns both halves. Neighbours still stamp the full contact footprint.
func append_shadows(foliage: Dictionary, visuals: TileVisuals, origin: Vector2i) -> void:
	var bounds = Rect2i(origin, Vector2i.ONE * SIDE)
	for cell in interiors:
		if not bounds.has_point(cell): continue
		var profile: ShadowCasterProfile = visuals.interiors.profiles.get(interiors[cell])
		if not profile: continue
		var local = cell - origin
		var point = Vector3(local.x, 0, local.y * FoliageChunkBuilder.GROUND_SCALE) * WorldTypes.CELL_SIZE
		profile.append_solids(foliage.casters[0], point, 0)
		var box = profile.bounds(0)
		box.position += point
		foliage.box_bounds = foliage.box_bounds.merge(box) if foliage.box_bounds.has_volume() else box

func include_fixtures(plants: Array[Dictionary], field: IslandGround = null) -> Array[Dictionary]:
	if clear.is_empty(): return plants
	var result = plants.filter(func(plant): return not clear.has(plant.cell))
	if field != null:
		_plant_gardens(result, field)
		_plant_borders(result, field)
		_plant_sites(result, field)
	result.append_array(furniture)
	return result

const L = WorldTypes.Layer
const R = WorldClimate.Region
const BORDERS = {
	R.EQUATORIAL: ["tropical-fern", "ginger", "wildflowers", "clover"],
	R.SUBTROPICAL: ["dry-tussock", "dry-sage", "juniper-sprig", "dry-grass"],
	R.TEMPERATE: ["leafy-bush", "flowering-shrub", "wildflowers", "clover"],
	R.COLD: ["bilberry", "heath", "moss-patch", "short-grass"],
	R.POLAR: ["saxifrage", "cushion-plant", "arctic-lichen", "arctic-lichen"],
}

# Adjacent raised beds identify a garden. A lone pumpkin at a market
# is produce. Add a soil strip and a companion row only inside that yard.
func _plant_gardens(result: Array[Dictionary], field: IslandGround) -> void:
	var anchors: Dictionary[Vector2i, String] = {}
	for item in furniture:
		if item.kind in ["cabbages", "radishes"] and not field.is_blocked(item.cell):
			anchors[item.cell] = item.kind
	if anchors.size() < 2: return
	var roots = anchors.keys()
	roots.sort()
	var planted = {}
	for root: Vector2i in roots:
		for along: Vector2i in [Vector2i.RIGHT, Vector2i.DOWN]:
			var mid = root + along
			var end = mid + along
			if not anchors.has(end) or not _garden_space(mid, field): continue
			# Baskets are wider than one cell. Continue their strip under
			# the leaves, stopping at a path, fence or occupied yard.
			for centre: Vector2i in [root, mid, end]:
				_bed_row(centre, field)
			var key = WorldTypes.coordinate_hash(mid.x, mid.y, field.world.world_seed + 17749)
			var tropical = field.world.climate_enabled and WorldClimate.woodland_region(
				root + field.world.climate_offset, field.world.climate_seed) == R.EQUATORIAL
			# A full-height crop can stand behind the low cabbage box.
			# In front of a planter only a low spreading vine will fit.
			if along.x:
				var choices = ["rice", "maize", "pole-bean"] if tropical else ["barley", "pole-bean", "bean-frame"]
				var head = root if anchors[root] == "cabbages" else end
				var at = head + Vector2i.UP
				if anchors[head] == "cabbages" and _crop_room(at, [head], field, planted):
					planted[at] = choices[(key >> 5) % choices.size()]
			elif anchors[end] != "cabbages":
				continue
			var front = mid + Vector2i.DOWN * along.x
			if _crop_room(front, [root, end], field, planted):
				planted[front] = "maize" if tropical and along.x else "squash-vine"
	for cell in planted:
		_bed_row(cell, field)
		var kind: String = planted[cell]
		result.append({"cell": cell, "kind": kind, "preset": "fixture:" + kind})

func _bed_row(at: Vector2i, field: IslandGround) -> void:
	field.beds[at] = true
	for dx in [-1, 1]:
		var p = at + Vector2i(dx, 0)
		if _garden_space(p, field): field.beds[p] = true

func _crop_room(at: Vector2i, boxes: Array, field: IslandGround, planted: Dictionary) -> bool:
	if not _garden_space(at, field): return false
	for y in range(-1, 2):
		for x in range(-1, 2):
			var p = at + Vector2i(x, y)
			if p in boxes: continue
			if planted.has(p) or not clear.get(p, true): return false
			if y < 0 and x == 0 and field.is_blocked(p): return false
	return true

func _garden_space(p: Vector2i, field: IslandGround) -> bool:
	return clear.get(p, false) and not field.is_blocked(p) and field.plant_at(p) < 0 \
		and field.tile_at(p) in [WorldTypes.Tile.LAND, WorldTypes.Tile.MUD] and field._trail(p) < .1

# One or two low plants tucked against a wall or fence. The planting group
# belongs to a four-cell stretch of facade, so adjacent chunks agree.
# A low understory at one shoulder. Keep the opening, water and tent flap
# legible and let nearby plants that were already there take precedence.
const FRINGE = {
	"wellspring": {
		R.EQUATORIAL:["taro","ginger","moss-patch","reeds"],
		R.SUBTROPICAL:["broadleaf-seedling","reeds","moss-patch","fern"],
		R.TEMPERATE:["reeds","fern","moss-patch","wildflowers"],
		R.COLD:["cottongrass","bilberry","moss-patch","heath"],
		R.POLAR:["cottongrass","cushion-plant","arctic-lichen","saxifrage"],
	},
	"nurse-log": {
		R.EQUATORIAL:["tropical-fern","mushrooms","leaf-mat","broadleaf-seedling"],
		R.TEMPERATE:["fern","mushrooms","leaf-pile","sapling"],
		R.COLD:["bilberry","mushrooms","conifer-litter","moss-patch"],
	},
}
# Let the taller plants emerge from the same pocket as the low leaves.
# The back row sits at the flank, leaving the front of the drawing open.
const COMPANIONS = {
	"travertine": ["moss-patch","pebbles","reeds","loose-stone"],
	"mudpot": ["loose-stone","gravel","pebbles","stones"],
	"salt-crust": ["gravel","pebbles","dry-grass","loose-stone"],
	"tree-fern": ["ginger","tropical-fern","moss-patch","broadleaf-seedling"],
	"buttress": ["tropical-fern","leaf-mat","mushrooms","fern"],
	"bromeliad": ["tropical-fern","tropical-fern","broadleaf-weed","ginger"],
	"yucca": ["dry-sage","dry-tussock","dry-grass","pebbles"],
	"prickly-pear": ["aloe","pebbles","dry-grass","dry-tussock"],
	"aloe-bloom": ["dry-grass","aloe","pebbles","dry-grass"],
	"bracket-stump": ["mushrooms","moss-patch","fern","moss-patch"],
	"thorn-rose": ["flowering-shrub","clover","wildflowers","short-grass"],
	"cloudberry-mound": ["heath","cloudberry","moss-patch","heath"],
}
const PEBBLES = ["stones","loose-stone","pebbles","gravel"]
const CLUMPS = [
	[Vector2i(2,-1),Vector2i(2,0),Vector2i(-1,2),Vector2i(-3,1)],
	[Vector2i(2,0),Vector2i(3,1),Vector2i(1,2),Vector2i(-2,-1)],
	[Vector2i(-2,1),Vector2i(1,-1),Vector2i(2,0),Vector2i(0,2)],
	[Vector2i(1,-1),Vector2i(2,-1),Vector2i(-2,1),Vector2i(-2,2)],
]

func _plant_sites(result: Array[Dictionary], field: IslandGround) -> void:
	var occupied = {}
	for place in furniture:
		if not IslandGround.SITES.has(place.kind): continue
		if occupied.is_empty():
			for plant in result: occupied[plant.cell] = true
		var root: Vector2i = place.cell
		var key = WorldTypes.coordinate_hash(root.x,root.y,field.world.world_seed + 4531)
		var sign_x = 1 if key & 1 else -1
		var region = R.TEMPERATE
		if field.world.climate_enabled:
			region = WorldClimate.woodland_region(root + field.world.climate_offset,field.world.climate_seed)
		var edge: Array = FRINGE.get(place.kind,{}).get(region,BORDERS[region])
		var kinds: Array = COMPANIONS.get(place.kind,edge)
		var surface = IslandGround.SITES[place.kind][0]
		if (surface >= IslandGround.Kind.SHALE or surface in [IslandGround.Kind.ROCK,IslandGround.Kind.GRAVEL]) and kinds == edge:
			kinds = [PEBBLES[key >> 4 & 1],edge[3] if key & 64 else "gravel",PEBBLES[2],PEBBLES[3]]
		var offsets: Array = CLUMPS[(key >> 5) % CLUMPS.size()]
		for i in offsets.size():
			if i == 3 and key & 2: break
			var cell: Vector2i = root + offsets[i] * Vector2i(sign_x,1)
			if clear.has(cell) or occupied.has(cell) or field.is_blocked(cell) or field.plant_at(cell) >= 0: continue
			if field.tile_at(cell) not in [WorldTypes.Tile.LAND,WorldTypes.Tile.MUD]: continue
			if field.kind_at(cell) == IslandGround.Kind.TRAIL or field._trail(cell) > .1: continue
			var kind: String = kinds[i]
			if not IslandDetails.kind_allowed(field.world,cell,kind): continue
			result.append({"cell":cell, "kind":kind, "preset":"detail:" + kind})
			occupied[cell] = true
	# Anchor the two shoulders in the reserved footprint of the spring.
	# Leave the middle strip open for water, including when a reed leans.
	for spring in field._springs:
		var root: Vector2i = spring.root
		var key := WorldTypes.coordinate_hash(root.x,root.y,field.world.world_seed + 1193)
		var region := R.TEMPERATE
		if field.world.climate_enabled:
			region = WorldClimate.woodland_region(root+field.world.climate_offset,field.world.climate_seed)
		var side := -signi(spring.end.x) if spring.end.x else (1 if key & 1 else -1)
		for step in [side,-side]:
			var cell := root + Vector2i(step,1)
			if occupied.has(cell) or field.is_blocked(cell) or field.plant_at(cell) >= 0: continue
			if field.tile_at(cell) not in [WorldTypes.Tile.LAND,WorldTypes.Tile.MUD] or field.kind_at(cell) == IslandGround.Kind.TRAIL: continue
			var kind := "pebbles" if key & 8 else "moss-patch"
			if step == side:
				match region:
					R.EQUATORIAL: kind = "mossy-rock" if key & 4 else "taro"
					R.SUBTROPICAL: kind = "marsh-rush"
					R.TEMPERATE: kind = "marsh-rush" if key & 4 else "mossy-rock"
					R.COLD: kind = "cottongrass"
					R.POLAR: kind = "cushion-plant"
			if not IslandDetails.kind_allowed(field.world,cell,kind): continue
			result.append({"cell":cell,"kind":kind,"preset":"detail:"+kind,"drift_x":0})
			occupied[cell] = true

func _plant_borders(result: Array[Dictionary], field: IslandGround) -> void:
	for cell in clear:
		if not clear[cell] or not field.tile_at(cell) in [WorldTypes.Tile.LAND, WorldTypes.Tile.MUD]: continue
		if field.is_blocked(cell) or field.plant_at(cell) >= 0: continue
		if field._trail(cell) > .1 or field.kind_at(cell) == IslandGround.Kind.TRAIL: continue
		var side = Vector2i.ZERO
		for step: Vector2i in IslandGround.OFFSETS:
			if field.has_layer(cell + step, L.WALL) or field.has_layer(cell + step, L.FENCE):
				side = step
				break
		if side == Vector2i.ZERO: continue
		var along = cell.y if side.x else cell.x
		var group = Vector2i(cell.x, cell.y >> 2) if side.x else Vector2i(cell.x >> 2, cell.y)
		var key = WorldTypes.coordinate_hash(group.x, group.y, field.world.world_seed + 31133)
		# Planted runs alternate with open stretches. Keep a single taller
		# plant among low companions and let the entrance interrupt the run.
		if (key & 7) < 3: continue
		var length = 2 + ((key >> 3) & 1)
		var start = (key >> 4) % (5 - length)
		var slot = (along & 3) - start
		if slot < 0 or slot >= length: continue
		if not _clear_border(cell, field): continue
		var region = R.TEMPERATE
		if field.world.climate_enabled:
			var at = cell + field.world.climate_offset
			region = WorldClimate.woodland_region(at, field.world.climate_seed)
			if region == R.SUBTROPICAL and WorldClimate.moisture_at(Vector2(at), field.world.climate_seed) >= WorldClimate.DRY_WOODLAND_MOISTURE:
				region = R.EQUATORIAL
		# Shorter plants on the viewer's side leave the wall cap visible.
		var small = side == Vector2i.UP or slot != ((key >> 12) % length)
		var kind: String = BORDERS[region][(2 if small else 0) + (((key >> 7) + slot) & 1)]
		result.append({"cell": cell, "kind": kind, "preset": "detail:" + kind, "border": side})

func _clear_border(cell: Vector2i, field: IslandGround) -> bool:
	# A booth can rise three cells above its foot. A flower directly
	# behind the awning would appear to sprout out of its roof.
	for dx in range(-1, 2):
		var front = cell + Vector2i(dx, 2)
		if not clear.get(front, true) and not interiors.has(front): return false
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var p = cell + Vector2i(dx,dy)
			if field.has_layer(p, L.PATH) or field.beds.has(p) or not clear.get(p, true): return false
	return true

# Cache reachable fixtures in the existing terrain texture. RG stores
# lamps and stoves, B the daylight-sized crack under an inhabited threshold
# on the *outside* ground, A an outdoor fire or lantern. Doors never emit.
const RoomBounce = preload("res://core/rendering/room_bounce.gd")
const SOURCES = RoomBounce.SOURCES
const REACH = 4
const OUTDOOR_REACH = 3
const OVEN = 0
const LANTERN = 1

func stamp_lights(field: Dictionary, ground: IslandGround) -> void:
	if interiors.is_empty() and furniture.is_empty(): return
	var bounds = Rect2i(ground.origin, Vector2i.ONE * SIDE)
	var bounce = RoomBounce.new()
	bounce.stamp(field, ground, bounds, interiors)
	# A spare byte in the slope strip holds the furniture slot. Include
	# its two-cell apron so short light rays work across chunk corners.
	var apron = bounds.grow(IslandGround.MARGIN)
	var row: int = field.size.y - IslandGround.FIELD_SIZE
	for source in interiors:
		var kind = interiors[source]
		if apron.has_point(source):
			var p = source - apron.position
			field.values[((p.y + row) * field.size.x + p.x) * 4 + 3] = kind + 1
		if not _open(ground, source, false): continue
		if SOURCES.has(kind):
			_stamp(field, ground, bounds, source, SOURCES[kind])
		elif kind == P.DOOR or kind == P.SIDE_DOOR:
			_threshold(field, ground, bounds, source, kind == P.SIDE_DOOR)
			_windows(field, ground, bounds, source, kind == P.SIDE_DOOR, bounce)
	for prop in furniture:
		if Art.LIGHT_WELLS.has(prop.kind) and _open(ground,prop.cell,true):
			var type = OVEN if prop.kind in ["bread-oven", "forge"] else LANTERN
			_stamp(field, ground, bounds, prop.cell, 3, type)

# Light already reaching the bottom of a closed door can escape a few
# pixels. Only the first exterior cell receives a mark. Low two bits store
# the edge, the remaining bits the incident light from a reachable source.
func _threshold(field: Dictionary, ground: IslandGround, bounds: Rect2i, door: Vector2i, side: bool) -> void:
	var axis = Vector2i.RIGHT if side else Vector2i.DOWN
	for step in [axis, -axis]:
		var cell = door + step
		if not bounds.has_point(cell) or not _open(ground,cell,true) or not _open(ground,door-step,false): continue
		var spill = 0.0
		for fixture in interiors:
			if not SOURCES.has(interiors[fixture]): continue
			var delta = door - fixture
			var d2 = delta.length_squared()
			var radius = 4.0 if interiors[fixture] == P.LAMP else 3.5
			if d2 >= radius * radius or delta.x * step.x + delta.y * step.y <= 0: continue
			if _open(ground,fixture,false) and _clear_path(ground,door,delta,false):
				spill = maxf(spill, 1.0 - d2 / (radius * radius))
		var level = roundi(15.0 * spill * spill)
		if level == 0: continue
		var x = IslandGround.FIELD_SIZE + cell.x - bounds.position.x
		var y = field.size.y - IslandGround.FIELD_SIZE + cell.y - bounds.position.y
		var index = (y * field.size.x + x) * 4 + 2
		var edge = int(side) * 2 + int(step.x + step.y < 0)
		field.values[index] = maxi(field.values[index], level * 4 + edge)
		field.street_lights = true

func _stamp(field: Dictionary, ground: IslandGround, bounds: Rect2i, source: Vector2i,
		channel: int, type: int = 0) -> void:
	var outside = channel == 3
	var reach = OUTDOOR_REACH if outside else REACH
	var diameter = 2 * reach + 1
	var span = diameter * diameter
	var area = Rect2i(source, Vector2i.ONE).grow(reach).intersection(bounds)
	if not area.has_area(): return
	var width: int = field.size.x
	var light_row: int = field.size.y - IslandGround.FIELD_SIZE
	var data: PackedByteArray = field.values
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var cell = Vector2i(x,y)
			var delta = source - cell
			var d2 = delta.length_squared()
			if d2 > reach * reach + (reach if outside else 0): continue
			var index = ((light_row + y - bounds.position.y) * width + IslandGround.FIELD_SIZE + x - bounds.position.x) * 4 + channel
			if cell != source:
				if _open(ground,cell,outside):
					if not _clear_path(ground,source,delta,outside): continue
				elif outside or not ground.has_layer(cell,L.WALL) or not _wall_visible(ground,source,delta):
					continue
			if data[index] != 0:
				var prev = (data[index] - 1) % span
				var offset = Vector2i(prev % diameter - reach, prev / diameter - reach)
				if offset.length_squared() < d2 or (offset.length_squared() == d2 and offset < delta): continue
			data[index] = 1 + delta.x + reach + diameter * (delta.y + reach) + type * span
			if outside: field.street_lights = true
	field.values = data

# A wall receives light on the face adjoining the room. Aiming at its
# centre would strike the previous wall tile at shallow angles.
func _wall_visible(ground: IslandGround, source: Vector2i, delta: Vector2i) -> bool:
	for step in [Vector2i(signi(delta.x),0), Vector2i(0,signi(delta.y))]:
		if step == Vector2i.ZERO: continue
		var ray = delta - step
		if _transmits(ground, source - ray, false) and _clear_path(ground,source,ray,false): return true
	return false

static func _open(ground: IslandGround, cell: Vector2i, outside: bool) -> bool:
	return ground.has_layer(cell, L.FLOOR) != outside \
		and not ground.has_layer(cell, L.WALL)

func _transmits(ground: IslandGround, cell: Vector2i, outside: bool) -> bool:
	if not _open(ground,cell,outside): return false
	var part: int = interiors.get(cell,-1)
	return part != P.DOOR and part != P.SIDE_DOOR

func _clear_path(ground: IslandGround, source: Vector2i, delta: Vector2i, outside: bool) -> bool:
	var steps = maxi(absi(delta.x), absi(delta.y))
	var prev = source
	for i in range(1, steps + 1):
		var p = source - Vector2i((Vector2(delta) * (float(i) / steps)).round())
		if i < steps and not _transmits(ground, p, outside): return false
		# Light cannot cut diagonally through two closed corners.
		if prev.x != p.x and prev.y != p.y and not _transmits(ground, Vector2i(prev.x, p.y), outside) \
				and not _transmits(ground, Vector2i(p.x, prev.y), outside): return false
		prev = p
	return true

# A fitted door identifies a room without adding any data to the save.
# The opening and both sides of the wall fit inside the same worker halo.
const WINDOW_COLUMN = 4 * IslandGround.FIELD_SIZE
const MAX_SPAN = WoodlandDetails.HALO - 3

func _window_room(ground: IslandGround, start: Vector2i, bounds: Rect2i) -> Rect2i:
	if not _transmits(ground, start, false): return Rect2i()
	var room = Rect2i(start, Vector2i.ONE)
	for step in RoomBounce.DIRECTIONS:
		var p = start + step
		while _transmits(ground, p, false):
			room = room.merge(Rect2i(p, Vector2i.ONE))
			if maxi(room.size.x, room.size.y) > MAX_SPAN: return Rect2i()
			p += step
	if not room.grow(3).intersects(bounds): return Rect2i()
	# Reject a missing wall, a missing roof, or an internal partition.
	# Only a sealed, rectangular room may project an undivided beam.
	for y in range(room.position.y - 1, room.end.y + 1):
		for x in range(room.position.x - 1, room.end.x + 1):
			var p = Vector2i(x,y)
			if room.has_point(p):
				var roof := ground.world.get_cell(x,y,L.ROOF)
				if not ground.world.content.has_flag(roof, ContentCatalog.Flag.PROVIDES_SHELTER): return Rect2i()
				if not _transmits(ground,p,false): return Rect2i()
			elif not ground.has_layer(p, L.WALL) and interiors.get(p, -1) not in [P.DOOR, P.SIDE_DOOR]:
				return Rect2i()
	return room

func _window_slot(ground: IslandGround, corner: Vector2i, tangent: Vector2i, outward: Vector2i, length: int) -> int:
	# Prefer the middle, with clear floor on the inside and air outside.
	var slot = -1
	var best = -1
	for j in range(1, length - 1):
		var p = corner + tangent * j
		if not ground.has_layer(p, L.WALL) or not _open(ground, p + outward, true): continue
		if not ground.has_layer(p - tangent, L.WALL) or not ground.has_layer(p + tangent, L.WALL): continue
		var score = 2 * mini(j, length - 1 - j) + int(WorldTypes.coordinate_hash(p.x, p.y, ground.world.world_seed) & 1)
		if interiors.has(p - outward): score -= 5
		if score > best:
			best = score
			slot = j
	return slot

func _windows(field: Dictionary, ground: IslandGround, bounds: Rect2i, door: Vector2i, side_door: bool, bounce: RoomBounce) -> void:
	var row: int = field.size.y - IslandGround.FIELD_SIZE
	var width: int = field.size.x
	var axis = Vector2i.RIGHT if side_door else Vector2i.DOWN
	for inward in [axis, -axis]:
		var room = _window_room(ground, door + inward, bounds)
		if not room.has_area(): continue
		var visible = room.intersection(bounds)
		for k in 4:
			var outward: Vector2i = RoomBounce.DIRECTIONS[k]
			if outward == -inward: continue
			var tangent = Vector2i(absi(outward.y), absi(outward.x))
			var length = room.size.x if outward.y else room.size.y
			if length < 4: continue
			var corner = room.position + outward
			if outward.x > 0 or outward.y > 0: corner += (room.size - Vector2i.ONE) * outward
			var slot = _window_slot(ground, corner, tangent, outward, length)
			if slot < 0: continue
			var window = corner + tangent * slot
			var power = roundi(255.0 * bounce.brightness(window - outward))
			if power > 0: _sill(field, ground, bounds, window, k, tangent, power)
			if width < WINDOW_COLUMN + SIDE: continue
			if bounds.has_point(window):
				var at = window - bounds.position
				field.values[((row + at.y) * width + WINDOW_COLUMN + at.x) * 4 + k] = 255
			# One byte per face. The high nibble stores wall distance.
			# The low nibble is the lateral displacement, biased by eight.
			for y in range(visible.position.y, visible.end.y):
				var offset: int = ((row + y - bounds.position.y) * width + WINDOW_COLUMN - bounds.position.x) * 4 + k
				for x in range(visible.position.x, visible.end.x):
					var d = window - Vector2i(x,y)
					var along = d.x if outward.y else d.y
					if absi(along) > 7: continue
					var depth = absi(d.y if outward.y else d.x)
					field.values[offset + x * 4] = (depth << 4) + along + 8

# On open ground the lamp and stove channels are free. Store the direction
# to the pane and its actual incident light there. The high bit separates
# a yard receiver from a floor below a wall or a piece of furniture.
func _sill(field: Dictionary, ground: IslandGround, bounds: Rect2i, window: Vector2i, k: int, tangent: Vector2i, power: int) -> void:
	var outward: Vector2i = RoomBounce.DIRECTIONS[k]
	var base = (field.size.y - IslandGround.FIELD_SIZE) * field.size.x + IslandGround.FIELD_SIZE
	for depth in [1,2]:
		for offset in range(-1,2):
			var cell = window + outward * depth + tangent * offset
			if not bounds.has_point(cell) or not _open(ground,cell,true): continue
			if depth == 2 and not _open(ground,cell-outward,true): continue
			var p = cell - bounds.position
			var at = (base + p.y * field.size.x + p.x) * 4
			var code = 128 + (depth - 1) * 12 + (offset + 1) * 4 + k
			if field.values[at] > 0 and field.values[at] <= code: continue
			field.values[at] = code
			field.values[at+1] = power
			field.street_lights = true
