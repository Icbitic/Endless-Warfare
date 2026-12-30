class_name OverviewArchitecture
extends RefCounted

# Architecture needs cell-scale coverage, unlike the four-cell habitat fields.
# Work on immutable snapshot dictionaries and publish images, never GPU objects.
const RoomBounce = preload("res://core/rendering/room_bounce.gd")
const TrailEquipment = preload("res://core/rendering/trail_equipment.gd")
const Atlas = preload("res://core/rendering/settlement_atlas.gd")
const Art = preload("res://core/world/settlement_art.gd")
# Private layers in the snapshot so a removed building always takes its
# material and furnishings with it when the server supplies a newer chunk.
const FINISH = -1
const FIXTURE = -2
const DETAIL_REACH = 3 # The largest native landmark spans three 16px cells.
const MARGIN = 16 # Includes the roof's maximum horizon-clamped shadow reach.
const LAYERS = [WorldTypes.Layer.PATH,WorldTypes.Layer.FLOOR,WorldTypes.Layer.FENCE,WorldTypes.Layer.WALL,WorldTypes.Layer.ROOF]

static func collect(source: Dictionary, offset: Vector2i, area: Rect2i, objects: Dictionary, overrides: Dictionary = {}) -> void:
	for coords in source:
		if not Rect2i(offset+coords*32,Vector2i.ONE*32).intersects(area): continue
		var chunk = source[coords]
		var field: PackedByteArray = chunk.get("settlement", PackedByteArray()) if chunk is Dictionary else chunk.settlement
		if not field.is_empty():
			var origin: Vector2i = offset + coords * 32
			for i in range(Art.CELLS):
				var fixture = field[Art.CELLS + i]
				if field[i] == 0 and fixture <= Art.YARD: continue
				var cell = origin + Vector2i(i % 32, i / 32)
				if not area.has_point(cell) or overrides.has(WorldData.chunk_at(cell)): continue
				if field[i]: objects[Vector3i(cell.x,cell.y,FINISH)] = field[i]
				if Art.visible(fixture): objects[Vector3i(cell.x,cell.y,FIXTURE)] = fixture
		for local in chunk.objects:
			if local.z not in LAYERS: continue
			var point: Vector2i = offset+coords*32+Vector2i(local.x,local.y)
			# A loaded chunk overrides absence as well as presence. Removed walls
			# and roofs must not reappear from the procedural island baseline.
			if not area.has_point(point) or overrides.has(WorldData.chunk_at(point)): continue
			objects[Vector3i(point.x,point.y,local.z)] = source[coords].objects[local]

static func build(bounds: Rect2i, stride: int, objects: Dictionary, visuals: TileVisuals, ink: Image, cancelled: Callable, seed_value: int = 0, geography: Dictionary = {}) -> Array[Image]:
	var density = 2/stride
	var size = bounds.size*density
	var colour = Image.create(size.x,size.y,false,Image.FORMAT_RGBA8)
	var roofs = Image.create(size.x,size.y,false,Image.FORMAT_R8)
	var fittings = {}
	var rooms = {}
	var stamps = {}
	var roof_stamps = {}
	var paints = {}
	for layer in LAYERS:
		for cell in objects:
			if cancelled.call(): return [colour,roofs]
			if cell.z != layer: continue
			var point = Vector2i(cell.x,cell.y)
			if not bounds.grow(1).has_point(point): continue
			var tile: int = objects[cell]
			if not visuals.has_tile(tile) or tile == WorldTypes.Tile.TREE: continue
			var target = (point-bounds.position)*density
			if layer == WorldTypes.Layer.ROOF:
				if not bounds.has_point(point): continue
				if not roof_stamps.has(tile): roof_stamps[tile] = _roof(visuals.shadow_profile(tile),density)
				roofs.blit_rect(roof_stamps[tile],Rect2i(0,0,density,density),target)
				continue
			var neighbours = 0
			for dy in range(-1,2):
				for dx in range(-1,2):
					if visuals.tiles_connect(tile,objects.get(cell+Vector3i(dx,dy,0),-1)):
						neighbours |= 1 << ((dy+1)*3+dx+1)
			var rect = visuals.tile_region(tile,layer,neighbours,point)
			if not stamps.has(rect):
				stamps[rect] = _pigment(ink,rect,density,WorldTypes.CELL_PIXELS)
			var stamp: Image = stamps[rect]
			var finish: int = objects.get(Vector3i(point.x, point.y, FINISH), 0)
			if finish and layer in [WorldTypes.Layer.PATH, WorldTypes.Layer.FLOOR, WorldTypes.Layer.WALL]:
				var key = [rect, finish, layer, tile]
				if not paints.has(key):
					paints[key] = _paint(stamp, layer, tile, finish - 1)
				stamp = paints[key]
			# Bridges can have a second row of supports. Keep the authored
			# extent and clip it, rather than squeezing the overhang into a cell.
			colour.blend_rect(stamp,Rect2i(Vector2i.ZERO,stamp.get_size()),target)
			if layer == WorldTypes.Layer.FLOOR and finish:
				var slot = Vector3i(point.x, point.y, FIXTURE)
				var id: int = objects.get(slot, 0)
				if not Art.indoor(id): continue
				var mate = Art.other_half(id)
				if mate != Vector2i.ZERO and objects.get(slot + Vector3i(mate.x, mate.y, 0), 0) != (id ^ 1): continue
				rooms[point] = id - Art.INTERIOR
				var part = id - Art.INTERIOR
				var district = part >= Art.Part.HALL
				var key = id + (finish << 8) if district else id
				if not fittings.has(key):
					var piece = Atlas.district_tile(part, finish - Art.FIRST_REGIONAL) if district else Rect2i(part%16 * 16, part/16 * 16, 16, 16)
					fittings[key] = _pigment(Atlas.regional if district else visuals.interiors.art, Rect2(piece), density, WorldTypes.CELL_PIXELS)
				colour.blend_rect(fittings[key], Rect2i(0,0,density,density), target)
	_fixtures(colour, objects, bounds, density, visuals.mesh_objects, cancelled, seed_value, geography)
	if not cancelled.call(): _lighting(roofs,bounds,density,objects,rooms)
	return [colour,roofs]

# At most one extra byte per architecture sample, and only in a view that
# includes a working light. Red remains the exact shelter coverage.
static func _lighting(roofs: Image, bounds: Rect2i, density: int, objects: Dictionary, rooms: Dictionary) -> void:
	var levels = RoomBounce.new().overview(bounds,rooms,objects)
	for key in objects:
		if key.z != FIXTURE: continue
		var id = objects[key]
		if Art.indoor(id) or not Art.LIGHT_WELLS.has(Art.exterior(id)): continue
		var cell = Vector2i(key.x,key.y)
		if _built_on(objects,cell): continue
		for offset in [Vector2i.ZERO,Vector2i.UP,Vector2i.DOWN,Vector2i.LEFT,Vector2i.RIGHT]:
			var p = cell + offset
			if not bounds.has_point(p) or _built_on(objects,p): continue
			levels[p] = maxf(levels.get(p,0.0),0.97 if p == cell else 0.24)
	if levels.is_empty(): return
	roofs.convert(Image.FORMAT_RG8)
	for cell in levels:
		var origin: Vector2i = (cell - bounds.position) * density
		for y in density:
			for x in density:
				var p = origin + Vector2i(x,y)
				var value = roofs.get_pixelv(p)
				value.g = levels[cell]
				roofs.set_pixelv(p,value)

static func _built_on(objects: Dictionary, p: Vector2i) -> bool:
	return objects.has(Vector3i(p.x,p.y,WorldTypes.Layer.FLOOR)) or objects.has(Vector3i(p.x,p.y,WorldTypes.Layer.WALL))

# At one or two samples per cell the fine board grain is below a texel.
# Retain the authored coverage (including fractures) and use the same inks.
static func _paint(stamp: Image, layer: int, tile: int, style: int) -> Image:
	var tint: Color
	match layer:
		WorldTypes.Layer.FLOOR:
			if style >= Art.Finish.FIELDSTONE:
				tint = Atlas.regional.get_pixel(12 * 16 + 4, (style - Art.Finish.FIELDSTONE) * 16 + 3)
			else:
				var origin := Vector2i(style % 3, style / 3) * 32
				tint = Atlas.floors.get_pixelv(origin + Vector2i(1,2))
		WorldTypes.Layer.WALL:
			tint = Atlas.regional.get_pixel(8, (style - Art.Finish.FIELDSTONE) * 16 + 7) if style >= Art.Finish.FIELDSTONE else Atlas.joinery.get_pixel(1, style)
		WorldTypes.Layer.PATH:
			if tile not in [WorldTypes.Tile.DIRT_ROAD, WorldTypes.Tile.STONE_ROAD]: return stamp
			tint = Atlas.joinery.get_pixel(12, int(tile == WorldTypes.Tile.STONE_ROAD))
	var result = stamp.duplicate()
	for y in range(result.get_height()):
		for x in range(result.get_width()):
			tint.a = stamp.get_pixel(x,y).a
			result.set_pixel(x,y,tint)
	return result

static func _fixtures(image: Image, objects: Dictionary, bounds: Rect2i, density: int, library: MeshObjectLibrary, cancelled: Callable, seed_value: int, geography: Dictionary) -> void:
	var cells: Array[Vector3i] = []
	var sites: Dictionary[Vector2i, String] = {}
	for cell in objects:
		if cell.z != FIXTURE or Art.indoor(objects[cell]): continue
		cells.append(cell)
		if geography.get("enabled",false) and not objects.has(Vector3i(cell.x,cell.y,FINISH)):
			sites[Vector2i(cell.x,cell.y)] = Art.exterior(objects[cell])
	var drawings := TrailEquipment.drawings(sites, geography.get("offset",Vector2i.ZERO), geography.get("seed",0))
	# Match the front-to-back relationship of the native world regardless
	# of chunk order. Include roots just below or beside a clipped map.
	cells.sort_custom(func(a, b): return a.y < b.y if a.y != b.y else a.x < b.x)
	var stamps = {}
	for cell in cells:
		if cancelled.call(): return
		var id: int = objects[cell]
		var pos := Vector2i(cell.x, cell.y)
		var preset: Dictionary = library.presets["fixture:" + drawings.get(pos,Art.exterior(id))]
		var variant = MeshObjectBuilder.variant_for(preset, pos, seed_value)
		var part: int = variant.parts[0]
		if not stamps.has(part):
			var batch = library.batches[part]
			var art: Image = library.prop_batch.sources[batch.prop_variant].art
			var tile = WorldTypes.CELL_PIXELS
			var radius = ceili((art.get_width() - tile) / (2.0 * tile))
			var size = Vector2i(1 + 2 * radius, ceili(art.get_height() / float(tile))) * tile
			var pad = Image.create(size.x,size.y,false,Image.FORMAT_RGBA8)
			var origin = size - art.get_size()
			origin.x /= 2
			pad.blit_rect(art, Rect2i(Vector2i.ZERO,art.get_size()), origin)
			stamps[part] = _pigment(pad, Rect2(Vector2.ZERO, Vector2(size)), density, tile)
		var stamp: Image = stamps[part]
		var bottom = (Vector2i(cell.x, cell.y + 1) - bounds.position) * density
		var top = bottom - Vector2i((stamp.get_width() - density) / 2, stamp.get_height())
		image.blend_rect(stamp, Rect2i(Vector2i.ZERO,stamp.get_size()), top)

static func _pigment(ink: Image, rect: Rect2, density: int, tile_pixels: int) -> Image:
	var step = tile_pixels/density
	var size = Vector2i(rect.size)/step
	var result = Image.create(size.x,size.y,false,Image.FORMAT_RGBA8)
	for y in range(size.y):
		for x in range(size.x):
			var sum = Color(0,0,0,0)
			for dy in range(step):
				for dx in range(step):
					var value = ink.get_pixelv(Vector2i(rect.position)+Vector2i(x*step+dx,y*step+dy))
					sum += Color(value.r*value.a,value.g*value.a,value.b*value.a,value.a)
			if sum.a > 0.0:
				result.set_pixel(x,y,Color(sum.r/sum.a,sum.g/sum.a,sum.b/sum.a,sum.a/float(step*step)))
	return result

static func _roof(profile: ShadowCasterProfile, density: int) -> Image:
	var result = Image.create(density,density,false,Image.FORMAT_R8)
	var step = 8/density
	# Integrate the actual union of roof parts, including broken edges and
	# narrow rafters. Counting each part's area would double-count overlaps.
	for y in range(density):
		for x in range(density):
			var covered = 0
			for dy in range(step):
				for dx in range(step):
					var p = Vector2(x*step+dx+.5,y*step+dy+.5)
					for box: AABB in profile.boxes(0):
						var footprint = Rect2(Vector2(box.position.x,box.position.z/FoliageChunkBuilder.GROUND_SCALE),Vector2(box.size.x,box.size.z/FoliageChunkBuilder.GROUND_SCALE))
						if footprint.has_point(p):
							covered += 1
							break
			result.set_pixel(x,y,Color(float(covered)/float(step*step),0,0))
	return result
