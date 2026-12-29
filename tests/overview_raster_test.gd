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
	var fields = {}
	for y in range(-5,6):
		for x in range(-5,6):
			var data = PackedColorArray()
			for i in range(256): data.append(Color(rng.randf(),rng.randf(),rng.randf(),rng.randf()))
			fields[Vector2i(x,y)] = data
	var known = OverviewLandscape.mip_chain(fields)
	var kernel = RenderKernel.new()
	check(kernel.has_method("overview_raster"),"native raster is registered")
	_check_sea_level(kernel, known)
	_check_island_survey(kernel)
	_check_terrain_bins()
	for stride in [1,2,4,8,16,64]:
		for procedural in [false,true]:
			var size = Vector2i(97,71)
			var origin = Vector2i(-83,-59)
			var heights = PackedFloat32Array()
			for i in range(size.x * size.y): heights.append(rng.randf_range(-320.0,320.0))
			var regions = PackedByteArray()
			var terrain = PackedInt32Array()
			for i in range(1024): terrain.append(i % 2)
			var chunks = {Vector2i(-1,-1):{"terrain":terrain}} if procedural else {}
			# A hand-painted map has no survey. Only streamed maps pass one
			# height per screen sample, finite surveys carry the whole island.
			var grid = heights if procedural else PackedFloat32Array()
			var native: Dictionary = kernel.call("overview_raster",origin,size,stride,known,chunks,regions,grid,procedural)
			check(not native.is_empty(), "raster accepts the source height grid")
			if native.is_empty(): continue
			var planes = []
			for name in ["fields","structures","pigments","normals"]:
				var pixels: PackedColorArray = native[name]
				var img = Image.create_from_data(size.x,size.y,false,Image.FORMAT_RGBAF,pixels.to_byte_array())
				img.convert(Image.FORMAT_RGBA8)
				planes.append(img)
			var expected = []
			for i in range(4): expected.append(Image.create(size.x,size.y,false,Image.FORMAT_RGBA8))
			for y in range(size.y):
				for x in range(size.x):
					var i = y * size.x + x
					var point = origin + Vector2i(x,y) * stride
					var paint = []
					var height = heights[i] if procedural else -128.0
					for offset in [0,64,128,192]: paint.append(OverviewLandscape.sample_levels(known,point,stride,offset) if not procedural else Color(0,0,0,0))
					if not procedural: height = (paint[0].a - 0.5) * 64.0
					if procedural and chunks.has(WorldData.chunk_at(point)):
						for c in range(4): paint[c] = OverviewLandscape.sample_levels(known,point,stride,c * 64)
						var tile = terrain[posmod(point.y,32) * 32 + posmod(point.x,32)]
						height = maxf(height,1.0) if tile != 1 else minf(height,-1.0)
					var height_channel = 0.5 + clampf(height / 256.0,-1,1) * 0.5
					# The two central byte values straddle the shoreline.
					if height > 0.0: height_channel = maxf(height_channel, 128.0 / 255.0)
					else: height_channel = minf(height_channel, 127.0 / 255.0)
					paint[0] = Color(clampf(paint[0].r,0,1),paint[0].g,paint[0].b,height_channel)
					for c in range(4): expected[c].set_pixel(x,y,paint[c])
			for c in range(4):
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

# A zoom step can replace a whole island with its chart summary. Compare
# every channel from a cold chart build against the full ground used on foot.
func _check_terrain_bins() -> void:
	var kernel := RenderKernel.new()
	var world: WorldData = IslandFixture.create_biome(99,45).world
	var land_cells := 0
	var sandy := 0
	var chunks := {}
	for coords in world.chunks:
		var source: WorldChunkData = world.chunks[coords]
		chunks[coords] = {"terrain":source.terrain,"objects":source.objects,"elevation":source.elevation,"landform_height":source.landform_height,
			"water_bodies":source.water_bodies,"settlement":source.settlement}
	var chart = OverviewLandscape.from_chunks(chunks, world.world_seed,
		{"size":world.map_size,"enabled":world.climate_enabled,"offset":world.climate_offset,"seed":world.climate_seed})
	for coords in world.chunks:
		var data: WorldChunkData = world.chunks[coords]
		var samples = OverviewLandscape._base_chunk(world,coords,{"terrain":data.terrain, "objects":data.objects})
		check(not samples.is_empty(), "complete chart planes")
		if samples.is_empty(): continue
		check(samples.slice(OverviewLandscape.GROUND) == chart[coords].slice(OverviewLandscape.GROUND),
			"chart snapshot keeps terrain and settlement lanes at " + str(coords))
		# Move alternate chunks across zero to exercise both signs of the cell index.
		var address: Vector2i = coords - Vector2i(7,7)
		var raster := kernel.overview_raster(address*32,Vector2i(32,32),1,
			[{address:samples}],{},PackedByteArray(),PackedFloat32Array(),false)
		var far := kernel.overview_raster(address*32+Vector2i.ONE,Vector2i(16,16),2,
			[{address:samples}],{},PackedByteArray(),PackedFloat32Array(),false)
		var exact := true
		var ground = IslandGround.new(world,coords)
		var expected := PackedColorArray()
		expected.resize(OverviewLandscape.OBJECTS*OverviewLandscape.CHANNELS)
		expected.fill(Color(0,0,0,0))
		for y in WorldTypes.CHUNK_SIZE:
			for x in WorldTypes.CHUNK_SIZE:
				var index = (y / OverviewLandscape.STRIDE) * OverviewLandscape.GRID + x / OverviewLandscape.STRIDE
				var cell := y*WorldTypes.CHUNK_SIZE+x
				var tile = data.terrain[cell]
				if tile == WorldTypes.Tile.SAND:
					expected[index] += Color(0,0,1,1)/16.0
					exact = exact and raster.fields[cell].b == 1.0
					sandy += 1
					continue
				if tile not in [WorldTypes.Tile.LAND,WorldTypes.Tile.MUD]: continue
				land_cells += 1
				expected[index] += Color(0,float(tile==WorldTypes.Tile.MUD),0,1)/16.0
				var pair = ground.sample(coords*WorldTypes.CHUNK_SIZE+Vector2i(x,y))
				var kind := IslandGround.kind(pair)
				var ink: Color = ground.palette[kind]
				exact = exact and raster.pigments[cell] == ink and raster.fields[cell].b == 0.0
				exact = exact and is_equal_approx(raster.normals[cell].a,Reference.RESPONSE[kind]/1.12)
				if x%2 == 1 and y%2 == 1:
					exact = exact and far.pigments[(y/2)*16+x/2] == ink
				expected[OverviewLandscape.GROUND+index] += ink/16.0
				var v: Vector4 = pair[1]
				var n = Vector3(v.z,1.0,v.w/FoliageChunkBuilder.GROUND_SCALE).normalized()
				expected[OverviewLandscape.GROUND_NORMAL+index] += Color(n.x*.5+.5,n.y*.5+.5,n.z*.5+.5,
					Reference.RESPONSE[IslandGround.kind(pair)] / 1.12)/16.0
		check(exact, "chart keeps each surveyed cell's pigment, seasonal response and beach at " + str(coords))
		# Structures occupy a separate chart plane added by the caller.
		for offset in [0,OverviewLandscape.GROUND,OverviewLandscape.GROUND_NORMAL]:
			check(samples.slice(offset,offset+OverviewLandscape.OBJECTS) == expected.slice(offset,offset+OverviewLandscape.OBJECTS),
				"walk and chart agree at %s plane %d" % [coords,offset])
	check(land_cells > 1024 and sandy > 64,"comparison covers inland and beach")
