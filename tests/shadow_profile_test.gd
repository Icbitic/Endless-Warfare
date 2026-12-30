extends SceneTree

var failures = 0

# An ordinary asset can replace/reuse a profile without any builder changes.
class AssetCatalog extends ContentCatalog:
	var replacement: String
	var definitions: Dictionary
	func _init(profile: String, parts: Array) -> void:
		replacement = profile
		definitions = BuiltinContent.SHADOW_PROFILES.duplicate(true)
		definitions[profile] = {"anchor": [4, 7], "parts": parts}
	func shadow_profiles() -> Dictionary:
		return definitions
	func visual_for(tile: int) -> Dictionary:
		var visual = super.visual_for(tile).duplicate(true)
		if tile in [WorldTypes.Tile.FENCE, WorldTypes.Tile.WALL]:
			visual.shadow = replacement
		return visual

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("SHADOW_PROFILE: " + message)

func _initialize() -> void:
	var visuals = TileVisuals.new()
	_check_window_axes(visuals)
	_check_crop_roots(visuals)
	_check_decks(visuals)
	var profile = visuals.shadow_profile(WorldTypes.Tile.FENCE)
	check(visuals.shadow_profile(WorldTypes.Tile.LAND).casts_shadow() == false and visuals.shadow_profile(-1) == null, "non-casting and unknown assets produce no geometry")
	check(profile.boxes(186).is_read_only(), "workers share read-only precompiled geometry")
	for variant in range(16):
		var mask = 16
		var sides = 0
		for bit in range(4):
			if variant & (1 << bit):
				mask |= ShadowCasterProfile.SIDES[bit]
				sides += 1
		check(profile.boxes(mask).size() == 1 + sides * 2, "each connected arm adds both rails, including corners and four-way junctions")
		check(profile.boxes(mask) == profile.boxes(mask | 325), "diagonal neighbours do not change physical cardinal geometry")
		var bound = profile.bounds(mask)
		for box: AABB in profile.boxes(mask):
			check(bound.encloses(box), "compiled culling bounds include every physical part")
	# Opposite half-arms must meet exactly at the shared midpoint in map space.
	var east: Array = profile.boxes(32)
	var west: Array = profile.boxes(8)
	var south: Array = profile.boxes(128)
	var north: Array = profile.boxes(2)
	for rail in range(1, 3):
		check(is_equal_approx(east[rail].end.x, west[rail].position.x + 8), "east/west halves have a common endpoint")
		check(is_equal_approx(south[rail].end.z, north[rail].position.z + 8 * FoliageChunkBuilder.GROUND_SCALE), "north/south halves have a common endpoint")
		check(is_equal_approx(east[rail].position.y, north[rail].position.y), "rails retain their physical height when rotated")
	# Check the production worker across negative, zero and positive chunk seams.
	for boundary in [-32, 0, 32]:
		var world = WorldData.new(0, 42)
		world.notifications_enabled = false
		for y in range(boundary - 1, boundary + 2):
			world.set_cell(10, y, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
		var previous_end = -INF
		var total = 0
		for chunk_y in range(WorldTypes.floor_div(boundary - 1, 32), WorldTypes.floor_div(boundary + 1, 32) + 1):
			var coords = Vector2i(0, chunk_y)
			var cells = flatten(world, coords)
			var result = ObjectShadowBuilder.build(cells, coords, visuals, 42)
			var repeat = ObjectShadowBuilder.build(cells, coords, visuals, 42)
			check(result.casters == repeat.casters, "rebuilds reuse deterministic profile geometry")
			var bounds: Array[AABB] = unpack(result.casters[0])
			total += bounds.size()
			var first_rail = INF
			var last_rail = -INF
			for box in bounds:
				check(result.box_bounds.grow(0.0001).encloses(box), "chunk culling bounds include the uploaded instances")
				if box.size.y < 2 * FoliageChunkBuilder.HEIGHT_SCALE:
					first_rail = minf(first_rail, box.position.z + chunk_y * 256 * FoliageChunkBuilder.GROUND_SCALE)
					last_rail = maxf(last_rail, box.end.z + chunk_y * 256 * FoliageChunkBuilder.GROUND_SCALE)
			if previous_end > -INF:
				check(is_equal_approx(previous_end, first_rail), "owner chunks join physical rails without a gap or duplicate arm")
			previous_end = last_rail
		check(total == 11, "three connected cells own exactly three posts and eight half-rails")
	# A new compound preset works on two different object assets and layers.
	var parts = [{"kind": "box", "center": [0, 3, 0], "size": [2, 6, 2]}, {"kind": "sprite", "height": 9}]
	var custom = TileVisuals.new(AssetCatalog.new("test:object", parts))
	check(custom.shadow_profile(WorldTypes.Tile.FENCE) == custom.shadow_profile(WorldTypes.Tile.WALL), "objects referencing one preset share one compiled profile")
	var world = WorldData.new(64, 42)
	world.set_cell(10, 10, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
	world.set_cell(10, 10, WorldTypes.Layer.WALL, WorldTypes.Tile.WALL)
	var result = ObjectShadowBuilder.build(flatten(world, Vector2i.ZERO), Vector2i.ZERO, custom, 42)
	check(result.casters[0].size() == 2 * 16 and result.sprites[0].size() == 2 * 16, "two object layers in one cell independently cast compound solid and alpha silhouettes")
	var off = TileVisuals.new(AssetCatalog.new("test:off", []))
	result = ObjectShadowBuilder.build(flatten(world, Vector2i.ZERO), Vector2i.ZERO, off, 42)
	check(result.casters[0].is_empty() and result.sprites[0].is_empty(), "an empty asset preset explicitly disables shadow casting")
	var tree = visuals.shadow_profile(WorldTypes.Tile.TREE)
	check(not tree.casts_shadow() and not visuals.mesh_preset(WorldTypes.Tile.TREE).is_empty(), "mesh objects use their own authored geometry without duplicate sprite proxies")
	print("SHADOW_PROFILE_RESULT: ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)

func _check_decks(visuals: TileVisuals) -> void:
	# The downward support art can cross a seam. Only the owner casts.
	for axis in [Vector2i.RIGHT, Vector2i.DOWN]:
		var world = WorldData.new(0, 42)
		world.notifications_enabled = false
		for i in [-1, 0]:
			var p: Vector2i = axis * i
			world.set_cell(p.x, p.y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.WATER)
			world.set_cell(p.x, p.y, WorldTypes.Layer.PATH, WorldTypes.Tile.BRIDGE)
		var spans: Array[AABB] = []
		for coords in [-axis, Vector2i.ZERO]:
			var result = ObjectShadowBuilder.build(flatten(world, coords), coords, visuals, 42)
			var boxes = unpack(result.casters[0])
			check(boxes.size() == 1, "each owner contributes exactly one raised deck")
			if boxes.size() != 1: return
			var box: AABB = boxes[0]
			check(box.position.y > 0 and box.size.y < box.position.y, "daylight reaches under a deck")
			box.position += Vector3(coords.x, 0, coords.y * FoliageChunkBuilder.GROUND_SCALE) * WorldTypes.CHUNK_SIZE * WorldTypes.CELL_SIZE
			spans.append(box)
		var direction := Vector3(axis.x, 0, axis.y)
		check(is_equal_approx(spans[0].end.dot(direction), spans[1].position.dot(direction)), "neighbouring planks cast a continuous shadow")

func _check_crop_roots(visuals: TileVisuals) -> void:
	var image = visuals.texture.get_image()
	for tile in [WorldTypes.Tile.YOUNG_CROPS, WorldTypes.Tile.RIPE_CROPS]:
		for mask in [0, 8, 32, 40]:
			var source := visuals.tile_region(tile, WorldTypes.Layer.PLANT, mask, Vector2i.ZERO)
			var region: Rect2 = visuals.animation_region(source).region
			var bottom := image.get_region(Rect2i(region)).get_used_rect().end.y
			var margin := region.size.y - bottom
			var root := Vector2(4, 8)
			var sprites = [PackedFloat32Array(), PackedFloat32Array()]
			ObjectShadowBuilder._append_sprite(sprites, root, source, visuals.shadow_profile(tile).sprite_height, visuals, Vector2i.ZERO)
			var card: PackedFloat32Array = sprites[1]
			check(card.size() == FoliageChunkBuilder.INSTANCE_FLOATS, "one static planted pose for each crop section")
			if card.is_empty(): continue
			check(is_equal_approx(card[11] / FoliageChunkBuilder.GROUND_SCALE,
				root.y - margin / WorldTypes.PIXELS_PER_UNIT), "crop shadow is anchored to painted roots")
			check(is_equal_approx(card[7] + card[5] * margin / region.size.y, -ShadowCasterProfile.CONTACT_OVERLAP),
				"lowest opaque row touches raised soil")

func _check_window_axes(visuals: TileVisuals) -> void:
	var world = WorldData.new(64, 42)
	var at = Vector2i(32, 31)
	world.set_cell(at.x, at.y, WorldTypes.Layer.WALL, WorldTypes.Tile.WALL)
	world.set_cell(at.x, at.y, WorldTypes.Layer.ROOF, WorldTypes.Tile.ROOF_PANEL)
	var chunk = WorldData.chunk_at(at)
	var cells = flatten(world, chunk)
	var tile = Vector2(at - chunk * WorldTypes.CHUNK_SIZE) + Vector2.ONE * 0.5
	for face in 4:
		var result = ObjectShadowBuilder.build(cells, chunk, visuals, 42, {at:face})
		var boxes = unpack(result.casters[0])
		var out = ShadowCasterProfile.DIRECTIONS[face]
		var along = Vector2(absf(out.y), absf(out.x))
		check(boxes.size() == 5, "the frame replaces both the solid wall and roof overhang")
		# A ray down the inside edge must hit the lintel before reaching the sill.
		var lip = tile * WorldTypes.CELL_SIZE - out * (WorldTypes.CELL_SIZE * 0.5 - 0.25)
		var top = Vector3(lip.x, 1.18 * WorldTypes.CELL_SIZE, lip.y * FoliageChunkBuilder.GROUND_SCALE)
		check(boxes.any(func(box: AABB): return box.has_point(top)), "lintel meets the roof on face %d" % face)
		for pixel in WorldTypes.CELL_PIXELS:
			var p = tile * WorldTypes.CELL_SIZE + along * (pixel - 7.5) / WorldTypes.PIXELS_PER_UNIT
			for height in [0.20, 0.76, 1.18]:
				var ray = Vector3(p.x, height * WorldTypes.CELL_SIZE, p.y * FoliageChunkBuilder.GROUND_SCALE)
				var axis = Vector3(out.x, 0, out.y * FoliageChunkBuilder.GROUND_SCALE) * 4.0
				var blocked = false
				for box: AABB in boxes:
					if box.intersects_segment(ray + axis, ray - axis) != null: blocked = true
				var pane = height == 0.76 and (pixel in range(2,7) or pixel in range(9,14))
				check(blocked != pane, "only the painted pane columns pass light on face %d" % face)

func flatten(world: WorldData, coords: Vector2i) -> Array[PackedInt32Array]:
	var result: Array[PackedInt32Array] = []
	for layer in range(WorldTypes.LAYER_COUNT):
		var values = PackedInt32Array()
		for y in range(-1, 33):
			for x in range(-1, 33):
				var cell = coords * 32 + Vector2i(x, y)
				values.append(world.get_cell(cell.x, cell.y, layer))
		result.append(values)
	return result

func unpack(buffer: PackedFloat32Array) -> Array[AABB]:
	var result: Array[AABB] = []
	for index in range(0, buffer.size(), 16):
		var center = Vector3(buffer[index + 3], buffer[index + 7], buffer[index + 11])
		var size = Vector3(buffer[index], buffer[index + 5], buffer[index + 10])
		result.append(AABB(center - size * 0.5, size))
	return result
