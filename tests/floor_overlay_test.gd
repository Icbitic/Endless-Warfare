extends SceneTree
const FloorReference = preload("res://tests/support/floor_reference.gd")
const SIDE = WorldTypes.CELL_PIXELS
const CHUNK_PIXELS = WorldTypes.CHUNK_SIZE * SIDE
var failures = 0

func _initialize() -> void: call_deferred("run")
func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("FLOOR_OVERLAY: " + message)

func coverage(image: Image, rect: Rect2i) -> int:
	var count = 0
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x): count += int(image.get_pixel(x, y).a > .5)
	return count

func raster(world: WorldData, visuals: TileVisuals) -> Image:
	var image = Image.create(world.map_size * SIDE, world.map_size * SIDE, false, Image.FORMAT_RGBA8)
	image.fill(Color.TRANSPARENT)
	var atlas = visuals.texture.get_image()
	for coords: Vector2i in world.chunks:
		var job = ChunkMeshJob.new()
		job.coords = coords
		job.snapshot = world.capture_region(coords)
		job.visuals = visuals
		for layer in range(WorldTypes.LAYER_COUNT): job.cells.append(job._flatten_layer(coords * 32, layer))
		var builder = ChunkMeshBuffer.new()
		builder.configure(visuals.texture_size)
		job._build_floors(builder, coords * 32)
		var arrays = builder.finish()
		if arrays.is_empty(): continue
		var points: PackedVector2Array = arrays[Mesh.ARRAY_VERTEX]
		var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		for first in range(0, points.size(), 4):
			var rect = Rect2i(Vector2i(points[first] * WorldTypes.PIXELS_PER_UNIT), Vector2i((points[first + 2] - points[first]) * WorldTypes.PIXELS_PER_UNIT))
			check(Rect2i(0, 0, CHUNK_PIXELS, CHUNK_PIXELS).encloses(rect), "floor fragments stay inside their owning chunk")
			var source = Vector2i((uv[first] * visuals.texture_size).round())
			image.blit_rect(atlas, Rect2i(source, rect.size), coords * CHUNK_PIXELS + rect.position)
	return image

func run() -> void:
	var visuals = TileVisuals.new()
	var original = load("res://asset/Tiles.png").get_image()
	var compiled = visuals.texture.get_image()
	for tile in [WorldTypes.Tile.CLEAN_FLOOR,WorldTypes.Tile.CRACKED_FLOOR,WorldTypes.Tile.CRACKED_FLOOR2]:
		var source = Rect2i(visuals.tile_region(tile,WorldTypes.Layer.FLOOR,0,Vector2i.ZERO))
		check(source.size == Vector2i.ONE * SIDE, "ruin floors use native 16-pixel drawings")
		check(compiled.get_region(source).get_data() == original.get_region(source).get_data(),
			"floor pigments, contrast and crack pixels retain the original artwork")
	var world = WorldData.new(96, 99)
	world.notifications_enabled = false
	for y in range(96):
		for x in range(96): world.set_cell(x, y, 0, WorldTypes.Tile.LAND)
	# Both the intact interior and its grass hole cross two chunk seams.
	for y in range(24, 42):
		for x in range(24, 42):
			if Rect2i(30, 30, 4, 4).has_point(Vector2i(x, y)): continue
			world.set_cell(x, y, WorldTypes.Layer.FLOOR,
				[WorldTypes.Tile.CLEAN_FLOOR, WorldTypes.Tile.CRACKED_FLOOR, WorldTypes.Tile.CRACKED_FLOOR2][(x + y) % 3])
	for x in range(24, 42): world.set_cell(x, 23, WorldTypes.Layer.WALL, WorldTypes.Tile.WALL)
	world.set_cell(43, 28, WorldTypes.Layer.FLOOR, WorldTypes.Tile.TILLED_SOIL)
	# Exercise every corner configuration independently of chunk boundaries.
	for mask in range(16):
		var anchor = Vector2i(52 + (mask % 4) * 10, 12 + (mask / 4) * 10)
		for bit in range(4):
			if mask & (1 << bit):
				var p = anchor + Vector2i(bit % 2, bit / 2)
				world.set_cell(p.x, p.y, WorldTypes.Layer.FLOOR, WorldTypes.Tile.CLEAN_FLOOR)
	# A missing outer corner must not borrow interior paving diagonally through
	# the two walls. Exercise each turn, including both chunk-seam orientations.
	var outside_corners: Array[Vector2i] = []
	for corner in [[Vector2i(63,55),Vector2i.RIGHT,Vector2i.DOWN],
		[Vector2i(64,72),Vector2i.LEFT,Vector2i.DOWN],
		[Vector2i(55,64),Vector2i.RIGHT,Vector2i.UP],
		[Vector2i(80,64),Vector2i.LEFT,Vector2i.UP]]:
		var inside: Vector2i = corner[0]
		world.set_cell(inside.x,inside.y,WorldTypes.Layer.FLOOR,WorldTypes.Tile.CLEAN_FLOOR)
		for direction: Vector2i in [corner[1],corner[2]]:
			var wall = inside+direction
			world.set_cell(wall.x,wall.y,WorldTypes.Layer.WALL,WorldTypes.Tile.WALL)
		outside_corners.append(inside+corner[1]+corner[2])
	var saved = world.snapshot()
	var atlas = visuals.texture.get_image()
	var actual = raster(world, visuals)
	for outside in outside_corners:
		check(coverage(actual,Rect2i(outside*SIDE,Vector2i(SIDE,SIDE))) == 0,"paving never spreads outside a wall corner at "+str(outside))
	check(actual.get_data() == FloorReference.paint(world, visuals, atlas).get_data(), "floor phases and native corner pixels agree with a whole-map oracle across every chunk seam")
	check(saved == world.snapshot(), "floor edge treatment never changes cells or object placement")
	var opaque = coverage(actual, Rect2i(30 * SIDE, 30 * SIDE, SIDE, SIDE))
	check(opaque > 0 and opaque < SIDE * SIDE, "an inward meadow corner has a stepped paving edge instead of a square cell cut")
	check(coverage(actual, Rect2i(31 * SIDE, 31 * SIDE, SIDE, SIDE)) == 0, "the meadow centre stays exposed")
	check(coverage(actual, Rect2i(43 * SIDE, 28 * SIDE, SIDE, SIDE)) == 0, "cultivated soil remains outside the masonry overlay")
	var tile = world.get_cell(27, 27, WorldTypes.Layer.FLOOR)
	var source = Rect2i(visuals.tile_region(tile, WorldTypes.Layer.FLOOR, 0, Vector2i(27, 27)))
	check(actual.get_region(Rect2i(27 * SIDE, 27 * SIDE, SIDE, SIDE)).get_data() == atlas.get_region(source).get_data(), "intact floor interiors retain their exact artwork")
	world.set_cell(32, 31, WorldTypes.Layer.FLOOR, WorldTypes.Tile.CRACKED_FLOOR)
	var edited = raster(world, visuals)
	check(edited.get_data() != actual.get_data(), "an edit changes the opening")
	check(edited.get_data() == FloorReference.paint(world, visuals, atlas).get_data(), "edited corners rebuild both sides of a chunk seam")
	print("FLOOR_OVERLAY_RESULT: ", "PASS" if failures == 0 else "FAIL", "; failures=", failures)
	quit(int(failures > 0))
