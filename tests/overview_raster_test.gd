extends SceneTree
const Reference = preload("res://tests/reference/overview_reference.gd")
var failures = 0
var samples = 0
func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("OVERVIEW_RASTER: " + message)
func _initialize() -> void:
	var rng = RandomNumberGenerator.new()
	rng.seed = 17391
	var terrain := PackedInt32Array()
	terrain.resize(1024)
	var chunks := {}
	for y in range(-5,6):
		for x in range(-5,6):
			var objects := {}
			for i in range(1024):
				terrain[i] = [WorldTypes.Tile.WATER,WorldTypes.Tile.SAND,WorldTypes.Tile.LAND][rng.randi()%3]
				var roll := rng.randi()%8
				if roll == 0: objects[Vector3i(i%32,i/32,WorldTypes.Layer.PLANT)] = WorldTypes.Tile.TREE
				if roll == 1: objects[Vector3i(i%32,i/32,WorldTypes.Layer.WALL)] = WorldTypes.Tile.WALL
			chunks[Vector2i(x,y)] = {"terrain":terrain.duplicate(),"objects":objects}
	var known := OverviewLandscape.levels(chunks,64)
	var kernel = RenderKernel.new()
	check(kernel.has_method("overview_raster"),"native raster is registered")
	_check_sea_level(kernel, known)
	_check_island_survey(kernel)
	for stride in [1,2,4,8,16,64]:
		for procedural in [false,true]:
			var size = Vector2i(97,71)
			var origin = Vector2i(-83,-59)
			var heights = PackedFloat32Array()
			for i in range(size.x * size.y): heights.append(rng.randf_range(-320.0,320.0))
			var regions = PackedByteArray()
			# A hand-painted map has no survey. Only streamed maps pass one
			# height per screen sample, finite surveys carry the whole island.
			var grid = heights if procedural else PackedFloat32Array()
			var native: Dictionary = kernel.call("overview_raster",origin,size,stride,known,chunks,regions,grid,procedural)
			check(not native.is_empty(), "raster accepts the source height grid")
			if native.is_empty(): continue
			var planes = []
			check(native.structures.is_empty() == (stride <= 2),"only district zooms need structure coverage")
			for name in (["fields","structures"] if stride > 2 else ["fields"]):
				var pixels: PackedColorArray = native[name]
				var img = Image.create_from_data(size.x,size.y,false,Image.FORMAT_RGBAF,pixels.to_byte_array())
				img.convert(Image.FORMAT_RGBA8)
				planes.append(img)
			var expected = []
			for i in range(planes.size()): expected.append(Image.create(size.x,size.y,false,Image.FORMAT_RGBA8))
			for y in range(size.y):
				for x in range(size.x):
					var i = y * size.x + x
					var point = origin + Vector2i(x,y) * stride
					var paint = []
					var height = heights[i] if procedural else -32.0
					var chunk: Dictionary = chunks.get(WorldData.chunk_at(point),{})
					for c in planes.size():
						paint.append(Reference.sample_levels(known,point,stride,c*64) if chunk else Color(0,0,0,0))
					if chunk:
						var tile = chunk.terrain[posmod(point.y,32)*32+posmod(point.x,32)]
						height = maxf(height,1.0) if tile != WorldTypes.Tile.WATER else minf(height,-1.0)
					if not procedural and native.heights[i] != height:
						check(false,"finite contours follow edited terrain")
						return
					var height_channel = 0.5 + clampf(height / 256.0,-1,1) * 0.5
					# The two central byte values straddle the shoreline.
					if height > 0.0: height_channel = maxf(height_channel, 128.0 / 255.0)
					else: height_channel = minf(height_channel, 127.0 / 255.0)
					paint[0] = Color(clampf(paint[0].r,0,1),paint[0].g,paint[0].b,height_channel)
					for c in range(planes.size()): expected[c].set_pixel(x,y,paint[c])
			for c in range(planes.size()):
				check(planes[c].get_data() == expected[c].get_data(),"exact RGBA8 plane %d at stride %d procedural=%s" % [c,stride,procedural])
				samples += size.x * size.y
	print("OVERVIEW_RASTER ","PASS" if failures == 0 else "FAIL"," samples=",samples)
	quit(0 if failures == 0 else 1)

func _check_sea_level(kernel: RenderKernel, known: Array) -> void:
	var heights = PackedFloat32Array([-1.0, -0.000001, 0.0, 0.000001, 1.0])
	var image_size = Vector2i(heights.size(), 1)
	var result: Dictionary = kernel.call("overview_raster", Vector2i.ZERO, image_size, 1, known, {}, PackedByteArray(), heights, true)
	var image = Image.create_from_data(heights.size(), 1, false, Image.FORMAT_RGBAF, result.fields.to_byte_array())
	image.convert(Image.FORMAT_RGBA8)
	var bytes = image.get_data()
	for i in heights.size():
		check(bytes[4 * i + 3] == (128 if heights[i] > 0.0 else 127),
			"height %s keeps its side of the shoreline in the map texture" % heights[i])

func _check_island_survey(kernel: RenderKernel) -> void:
	var heights = PackedFloat32Array()
	heights.resize(16 * 16)
	heights.fill(-4.0)
	heights[8 * 16 + 8] = 16.0
	heights[8 * 16] = 2.0
	var size = Vector2i(11, 1)
	var origin = Vector2i(-2, 8)
	var result: Dictionary = kernel.call("overview_raster", origin, size, 2, [], {}, PackedByteArray(), heights, false)
	check(not result.is_empty(), "finite map uses the full survey at a different raster resolution")
	if result.is_empty(): return
	for i in size.x:
		var x = origin.x + i * 2
		var height = -128.0 if x < 0 or x >= 16 else heights[8 * 16 + x]
		# One cell into a two-cell margin, submerged ground is halfway
		# to the open sea. The positive edge sample at x=0 stays above it.
		if x == 14: height = lerpf(-128.0, height, 0.5)
		check(is_equal_approx(result.fields[i].a, 0.5 + height / 512.0), "island relief survives striding at x=" + str(x))
	heights.resize(255)
	check(kernel.call("overview_raster", origin, size, 2, [], {}, PackedByteArray(), heights, false).is_empty(),
		"reject a truncated finite survey")
