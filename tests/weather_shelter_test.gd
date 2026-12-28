extends SceneTree

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	var world = WorldData.new(96,99)
	world.set_cell(31,31,WorldTypes.Layer.ROOF,WorldTypes.Tile.ROOF_PANEL)
	world.set_cell(32,31,WorldTypes.Layer.ROOF,WorldTypes.Tile.ROOF_RAFTER_EW)
	var saved = world.snapshot()
	var visuals = TileVisuals.new()
	var fields: Array[Dictionary] = []
	for coords in [Vector2i.ZERO,Vector2i.RIGHT]:
		var bytes = PackedByteArray()
		bytes.resize(576 * 612 * 4)
		for i in range(0,bytes.size(),4):
			bytes[i] = 7
			if i >= 576*576*4:
				bytes[i+1] = 11
				bytes[i+2] = 37
				bytes[i+3] = 19
		var field = {"values":bytes,"size":Vector2i(576,612)}
		WeatherShelter.stamp(field, WeatherShelter.footprints(world, coords, visuals))
		for i in range(0,bytes.size(),4):
			assert(field.values[i] == 7,"weather shelter preserves every categorical native material")
			if i >= 576*576*4:
				assert(field.values[i+1] == 11 and field.values[i+2] == 37 and field.values[i+3] == 19,"snow edges preserve the complete relief and pooling strip")
			else:
				assert(field.values[i+1] in [0,255] and field.values[i+3] <= 8,"rain shelter stays binary while snow edge directions remain bounded")
		fields.append(field)
	var panel = 0
	var rafter = 0
	for y in range(16):
		for x in range(16):
			panel += int(fields[0].values[((31 * 16 + 32 + y) * 576 + 31 * 16 + 32 + x) * 4 + 1] > 0)
			rafter += int(fields[1].values[((31 * 16 + 32 + y) * 576 + 32 + x) * 4 + 1] > 0)
	assert(panel == 256 and rafter > 0 and rafter < panel,"the real panel shelters all pixels while a rafter leaves precipitation gaps")
	var rounded = 0
	var directed = 0
	for i in range(0,576*576*4,4):
		rounded += int(fields[0].values[i+1] >= 128) ^ int(fields[0].values[i+2] >= 128)
		directed += int(fields[0].values[i+3] > 0)
	assert(rounded > 0 and directed > 0,"snow shelter rounds corners independently of the exact roof rain footprint")
	for y in range(512):
		for x in range(32):
			var a = ((y + 32) * 576 + 528 + x) * 4 + 1
			var b = ((y + 32) * 576 + 16 + x) * 4 + 1
			for channel in range(4):
				assert(fields[0].values[a-1+channel] == fields[1].values[b-1+channel],"rounded snow, edge direction and rain shelter have no owner chunk seam")
	assert(saved == world.snapshot(),"weather shelter never edits the simulation")
	_check_aperture(visuals)
	print("WEATHER_SHELTER_RESULT: PASS; hard rain shelter, rounded snow, directed rims and chunk seams")
	quit()

# A break centred on a chunk corner sees the same aperture from all
# four owners. Roof panels still catch every raindrop on their own side.
func _check_aperture(visuals: TileVisuals) -> void:
	var world = WorldData.new(96, 99)
	var gap = Rect2i(31, 31, 2, 2)
	for y in range(27, 37):
		for x in range(27, 37):
			world.set_cell(x, y, WorldTypes.Layer.FLOOR, WorldTypes.Tile.CLEAN_FLOOR)
			if not gap.has_point(Vector2i(x, y)):
				world.set_cell(x, y, WorldTypes.Layer.ROOF, WorldTypes.Tile.ROOF_PANEL)
	var pixel = WorldTypes.CELL_PIXELS
	var size = IslandGround.FIELD_SIZE * pixel
	var reference: PackedByteArray
	for coord in [Vector2i.ZERO, Vector2i.DOWN, Vector2i.RIGHT, Vector2i.ONE]:
		var data = PackedByteArray()
		data.resize(4 * size * (size + IslandGround.FIELD_SIZE))
		var field = {"values": data, "size": Vector2i(size, size + IslandGround.FIELD_SIZE)}
		WeatherShelter.stamp(field, WeatherShelter.footprints(world, coord, visuals))
		var center = ((Vector2i.ONE - coord) * WorldTypes.CHUNK_SIZE + Vector2i.ONE * IslandGround.MARGIN) * pixel
		var cross = PackedByteArray()
		var ramp = {}
		for y in range(-pixel, pixel):
			var start = ((center.y + y) * size + center.x - pixel) * 4
			cross.append_array(field.values.slice(start, start + 8 * pixel))
			for x in range(2 * pixel):
				var index = start + x * 4
				assert(field.values[index+1] == 0, "the full aperture remains open to rain")
				if y == 0: ramp[field.values[index+2]] = true
		if reference.is_empty(): reference = cross
		assert(reference == cross, "rain, snow and edge directions agree at the four-way seam")
		assert(ramp.size() >= pixel / 2, "partial shelter changes at native resolution")
		var middle = (center.y * size + center.x) * 4
		assert(field.values[middle+2] == 0, "the centre of a breach is open to snow")
		var inward = -1 if coord.x == 0 else 1
		var rim = middle + inward * pixel * 4
		if inward == -1: rim -= 4
		assert(field.values[rim+1] == 255 and field.values[rim+2] < 230, "the lip blocks rain before loose snow")
		assert(field.values[middle+inward*pixel*12+2] == 255, "the room behind the opening stays dry")
