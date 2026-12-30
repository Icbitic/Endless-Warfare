extends SceneTree

# A room, a junction and four chunk owners in the same shot. Inspect native
# pixels before the UI's fractional zoom filter and compare the same patch of
# world space on consecutive rendered frames, including a viewport resize.
const NativeCapture = preload("res://tests/support/native_capture.gd")

const Art = preload("res://core/world/settlement_art.gd")
const F = preload("res://core/world/settlement_art.gd").Finish
const SIDE = WorldTypes.CELL_PIXELS
const PATCH = Rect2i(26, 27, 13, 13)
const CENTER = Vector2(32, 33)
var renderer: WorldRenderer
var view: SubViewport
var failures = 0

func _initialize() -> void: call_deferred("_run")

func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		if failures < 8: push_error("SETTLEMENT_RENDER: " + message)

func _blank() -> WorldData:
	var world = WorldData.new(96, 819)
	world.notifications_enabled = false
	for y in 3:
		for x in 3:
			var chunk = WorldChunkData.new()
			chunk.terrain.fill(WorldTypes.Tile.LAND)
			world.chunks[Vector2i(x, y)] = chunk
	return world

func _world() -> WorldData:
	var world = _blank()
	for y in range(28,37):
		for x in range(27,38):
			var wall = x in [27,37] or y in [28,36]
			var part = Art.EMPTY
			if Vector2i(x,y) == Vector2i(32,36):
				part = Art.INTERIOR + Art.Part.DOOR
			elif wall:
				world.set_cell(x,y,WorldTypes.Layer.WALL,WorldTypes.Tile.WALL)
			world.set_cell(x,y,WorldTypes.Layer.FLOOR,WorldTypes.Tile.CLEAN_FLOOR)
			var owner = WorldData.chunk_at(Vector2i(x,y))
			world.chunks[owner].decorate(y%32*32+x%32,F.TIMBER,part)
	for x in range(25,40):
		world.set_cell(x,39,WorldTypes.Layer.PATH,WorldTypes.Tile.STONE_ROAD)
		world.chunks[WorldData.chunk_at(Vector2i(x,39))].decorate(7*32+x%32,F.LIMESTONE,0)
	# Pave both sides of the junction, including the approach across x=32.
	for cell in [Vector2i(32,37), Vector2i(30,38), Vector2i(31,38), Vector2i(32,38), Vector2i(32,40)]:
		world.set_cell(cell.x,cell.y,WorldTypes.Layer.PATH,WorldTypes.Tile.STONE_ROAD)
		world.chunks[WorldData.chunk_at(cell)].decorate(cell.y%32*32+cell.x%32,F.LIMESTONE,Art.EMPTY)
	for x in [29,37]:
		world.chunks[WorldData.chunk_at(Vector2i(x,38))].decorate(6*32+x%32,F.NONE,Art.exterior_id("laundry" if x == 29 else "baker-stall"))
	# A road continues past the last decorated village tile.
	for x in range(25, 29):
		world.chunks[Vector2i.DOWN].decorate(7 * WorldTypes.CHUNK_SIZE + x, F.NONE, Art.EMPTY)
	for y in range(28, 37):
		for x in range(27, 38):
			world.set_cell(x, y, WorldTypes.Layer.ROOF, WorldTypes.Tile.ROOF_PANEL)
	# A broken flagged step spans four native floor quarters. Its original
	# cracks and moss chips must survive the same pan as the intact house.
	for x in range(33, 37):
		for y in range(37, 39):
			var local = Vector2i(x, y) - Vector2i.ONE * WorldTypes.CHUNK_SIZE
			if x != 35 or y == 37:
				var tile = WorldTypes.Tile.CRACKED_FLOOR if x % 2 else WorldTypes.Tile.CRACKED_FLOOR2
				world.set_cell(x, y, WorldTypes.Layer.FLOOR, tile)
			world.chunks[Vector2i.ONE].decorate(local.y * WorldTypes.CHUNK_SIZE + local.x, F.LIMESTONE, 0)
	return world

func _pose(focus: Vector2, span: float) -> void:
	var zoom = view.size.x / (span * WorldTypes.CELL_SIZE)
	renderer.scale = Vector2.ONE * zoom
	renderer.position = Vector2(view.size) * 0.5 - focus * WorldTypes.CELL_SIZE * zoom
	renderer.set_animation_time(52.0)

func _capture() -> Image:
	var foliage = renderer._foliage_pass
	var bounds = foliage.native_view().bounds
	var image = foliage.viewport.get_texture().get_image()
	_check(image.get_size() == Vector2i(bounds.size * WorldTypes.PIXELS_PER_UNIT), "sixteen native pixels per cell")
	var start = PATCH.position * SIDE - Vector2i(bounds.position * WorldTypes.PIXELS_PER_UNIT)
	var crop = Rect2i(start, PATCH.size * SIDE)
	_check(Rect2i(Vector2i.ZERO, image.get_size()).encloses(crop), "building inside native coverage")
	image.convert(Image.FORMAT_RGBA8)
	return image.get_region(crop)

func _inspect(image: Image) -> void:
	var grass = 0
	var blanks = 0
	var green_outside = 0
	for y in image.get_height():
		for x in image.get_width():
			var color = image.get_pixel(x, y)
			# Both shaded and sunlit grass have G > R > B in this meadow.
			# The sage bottles and quilt trim instead have G > B > R.
			var green = color.g > 0.2 and color.g > color.r + 0.03 and color.r > color.b
			if color.a < 0.99 or color.v < 0.02: blanks += 1
			# Exterior wall art can be inset. Its inner lip, all door jambs
			# and every floor pixel in this timber house must be closed.
			if Rect2i(SIDE + 4, SIDE + 4, 11 * SIDE - 8, 9 * SIDE - 8).has_point(Vector2i(x, y)):
				if green: grass += 1
			elif x < SIDE or y < SIDE:
				if green: green_outside += 1
	_check(green_outside > 1500, "green grass around the test house")
	_check(grass == 0, "%d exposed grass pixels inside the house" % grass)
	var join = (Vector2i(32,39) - PATCH.position) * SIDE
	for y in range(-4, 4):
		for x in range(-4, 4):
			var stone = image.get_pixelv(join + Vector2i(x, y))
			_check(stone.r > stone.g and stone.g > stone.b, "solid market paving on the chunk edge")
	_check(blanks == 0, "%d black or transparent pixels near road and walls" % blanks)

func _inspect_cloud_shade() -> void:
	# Hold the cloud density uniform so a moving cloud edge cannot
	# account for the difference between the floor and the grass.
	var image = Image.create(4, 4, false, Image.FORMAT_RGBA8)
	image.fill(Color.RED)
	var blanket = ImageTexture.create_from_image(image)
	var screen = renderer.native_view().composite
	var clouds = screen.get_shader_parameter("cloud_shade_mask")
	renderer.cloud_shadows = true
	for shift in [Vector2.ZERO,Vector2(-3.25, 1.0)]:
		_pose(CENTER + shift, 25)
		_check(await NativeCapture.settle(self, renderer), "cloud footprint settled")
		screen.set_shader_parameter("cloud_shade_mask", blanket)
		screen.set_shader_parameter("cloud_shade_enabled", false)
		RenderingServer.force_draw(false)
		var clear = view.get_texture().get_image()
		screen.set_shader_parameter("cloud_shade_enabled", true)
		RenderingServer.force_draw(false)
		var dim = view.get_texture().get_image()
		var shade: Array[float] = []
		for point in [Vector2(30.5,32.5),Vector2(24.5,32.5)]:
			var p = Vector2i(renderer.position + point * renderer.scale * WorldTypes.CELL_SIZE)
			var before = clear.get_pixelv(p).r
			shade.append((before - dim.get_pixelv(p).r) / maxf(0.001, before))
		_check(shade[1] > 0.09 and shade[0] > 0.01 and shade[0] < shade[1] * 0.55,
			"cloud shade remains visible on the floor but is stronger outside")
	screen.set_shader_parameter("cloud_shade_mask", clouds)
	renderer.cloud_shadows = false
	_pose(CENTER, 35)

func _inspect_windows() -> void:
	# Compare the same interior under bare and obscured sun. The roof
	# keeps the boards dry, isolating the beam and its reflected light.
	var initial = renderer.sun_slope
	var rain = renderer.weather.values.rain
	for side in [-1, 1]:
		renderer.sun_slope = Vector2(side * 2.5, 0.0)
		# force_draw bypasses the SceneTree's deferred transform flush.
		renderer._foliage_pass.sun.force_update_transform()
		RenderingServer.force_draw(false)
		var sunny = _capture()
		renderer.set_presentation_parameter("weather_rain", 1.0)
		RenderingServer.force_draw(false)
		var rainy = _capture()
		renderer.set_presentation_parameter("weather_rain", rain)
		var count = Vector2i.ZERO
		var indirect = 0
		for y in range(2*SIDE, 9*SIDE):
			for x in range(2*SIDE, 11*SIDE):
				var delta = sunny.get_pixel(x,y).r8 - rainy.get_pixel(x,y).r8
				var sunward = (x - 6.5 * SIDE) * side > 0
				if not sunward and delta >= 2: indirect += 1
				if delta < 8: continue
				if sunward: count.x += 1
				else: count.y += 1
		_check(count.x > 60 and count.y == 0, "a low sun enters only through the sunward window")
		_check(indirect > 8 * SIDE * SIDE, "reflected sun reaches the far half without a second beam")
	renderer.sun_slope = initial
	renderer._foliage_pass.sun.force_update_transform()
	RenderingServer.force_draw(false)

# Change the date with sun, camera, wind and paint held fixed. A poleward
# meadow should turn gold, but interior floors must keep their own pigments.
func _inspect_seasons(base: Image) -> void:
	var inside = Rect2i(2*SIDE, 2*SIDE, 9*SIDE, 7*SIDE)
	var room = base.get_region(inside).get_data()
	var autumn: Image
	for sample in [Vector4(1,0,46,0.65), Vector4(-1,0,-46,0.65), Vector4(1,0,8,0.65), Vector4.ZERO]:
		renderer.set_presentation_parameter("world_season",sample)
		RenderingServer.force_draw(false)
		var image = _capture()
		_check(image.get_region(inside).get_data() == room, "seasonal grass leaves interior paint alone")
		if sample.z == 46:
			autumn = image
			var gold = 0
			for y in SIDE:
				for x in image.get_width():
					if image.get_pixel(x,y).r8 - base.get_pixel(x,y).r8 >= 16: gold += 1
			_check(gold > 1000,"autumn warms the meadow")
		elif sample.z == -46:
			_check(image.get_data() == autumn.get_data(), "autumn comes half a year later in the south")
		else:
			_check(image.get_data() == base.get_data(), "equatorial grass and undated scenes keep their pigments")

func _inspect_snow(dry: Image, snow: Image) -> void:
	var inside = Rect2i(2 * SIDE, 2 * SIDE, 9 * SIDE, 7 * SIDE)
	_check(dry.get_region(inside).get_data() == snow.get_region(inside).get_data(), "sheltered rooms stay dry")
	# The three-cell stall sits over the south lane. Inspect the lower
	# slope, the goods and the foot of the timber support separately.
	var canopy = (Vector2i(36,36) - PATCH.position) * SIDE
	var cap = canopy + Vector2i(10,17)
	_check(snow.get_pixelv(cap).b8 > dry.get_pixelv(cap).b8 + 50, "snow follows the sloping awning")
	var bread = Rect2i(canopy + Vector2i(12,32), Vector2i(23,6))
	_check(snow.get_region(bread).get_data() == dry.get_region(bread).get_data(), "the goods beneath the awning stay dry")
	var foot = canopy + Vector2i(10,47)
	_check(snow.get_pixelv(foot) == dry.get_pixelv(foot), "the foot of a sheltered post stays in shadow")
	# The north ledge spans two chunks. Snow varies in depth, stays
	# continuous over the join and leaves the sash and door panels bare.
	var shallow = SIDE
	var deep = 0
	for x in range(inside.position.x, inside.end.x):
		var depth = 0
		for y in range(SIDE + 2, SIDE + 8):
			if snow.get_pixel(x, y).b8 > dry.get_pixel(x, y).b8 + 20: depth += 1
		shallow = mini(shallow, depth)
		deep = maxi(deep, depth)
	_check(shallow > 0 and deep > shallow, "the snow cap follows the entire ledge with varying depth")
	for area in [Rect2i(6 * SIDE + 1, SIDE + 4, 14, 8), Rect2i(6 * SIDE + 1, 9 * SIDE + 5, 14, 9)]:
		_check(snow.get_region(area).get_data() == dry.get_region(area).get_data(), "clear openings at %s" % area)
	var house = inside.grow(SIDE)
	var seam = house.grow(-4)
	var grass = 0
	for y in range(house.position.y - 1, house.end.y + 1):
		for x in range(house.position.x - 1, house.end.x + 1):
			if seam.has_point(Vector2i(x, y)): continue
			var c = snow.get_pixel(x, y)
			grass += int(c.g > 0.2 and c.g > c.r + 0.03 and c.r > c.b)
	_check(grass == 0, "%d grass pixels along snow-covered foundations" % grass)
	# Compare the trodden centre and verge across both sides of a junction.
	var packed = 0
	for x in range(SIDE, snow.get_width() - SIDE):
		var lane = snow.get_pixel(x, 12 * SIDE + 8)
		var verge = snow.get_pixel(x, 11 * SIDE)
		packed += int(lane.b > lane.r and lane.r < verge.r - 0.025)
	_check(packed > 6 * SIDE, "%d cool packed snow pixels along the lane" % packed)
	var outside = 0
	for x in range(2 * SIDE):
		if snow.get_pixel(x,12 * SIDE + 8).r8 + 6 < snow.get_pixel(x,11 * SIDE).r8: outside += 1
	_check(outside > SIDE, "wheel wear continues beyond the last decorated road tile")

func _inspect_cloth() -> void:
	# Hold lights, turf and crowns at one pose. Only advance the prop clock.
	var line = Rect2i(2 * SIDE, 10 * SIDE, 3 * SIDE, 2 * SIDE)
	renderer.environmental_animation = true
	renderer.set_animation_time(3.87)
	renderer.set_presentation_parameter("prop_motion_time", 1.0)
	_check(await NativeCapture.settle(self, renderer), "still laundry")
	var rest = _capture().get_region(line)
	renderer.set_presentation_parameter("prop_motion_time", 3.87)
	_check(await NativeCapture.settle(self, renderer), "gust through laundry")
	var wind = _capture().get_region(line)
	var loose = 0
	var fixed = 0
	for y in line.size.y:
		for x in line.size.x:
			if rest.get_pixel(x, y) == wind.get_pixel(x, y): continue
			if x < 15 or x >= 33 or y < 16 or y >= 29: fixed += 1
			else: loose += 1
	_check(fixed == 0 and loose > 3, "wind only moves the lower cloth (fixed %d, loose %d)" % [fixed, loose])
	renderer.set_presentation_parameter("prop_motion_enabled", false)
	_check(await NativeCapture.settle(self, renderer), "animation off")
	_check(rest.get_data() == _capture().get_region(line).get_data(), "disabled motion restores the original cloth")

func _inspect_pennants() -> void:
	var world = _blank()
	world.climate_enabled = true
	world.climate_seed = 37
	# This sector is an ice expedition. It supplies both a windsock and
	# a flag cairn. A weather station here would supply only a windsock.
	world.climate_offset = WorldGeography.cell_at(0, 76) + Vector2i(-768, 0) - Vector2i.ONE * 32
	var props = {Vector2i(29, 32): "fallen-signal", Vector2i(35, 32): "waystone"}
	for p in props:
		var owner = WorldData.chunk_at(p)
		var local: Vector2i = p - owner * WorldTypes.CHUNK_SIZE
		world.chunks[owner].decorate(local.y * WorldTypes.CHUNK_SIZE + local.x, F.NONE, Art.FIXTURES.find(props[p]))
	renderer.bind_world(world)
	renderer.set_weather("clear", 0.0)
	_pose(CENTER, 24)
	renderer.environment.fixed_days = 32.5
	renderer.cloud_shadows = false
	renderer.environmental_animation = true
	renderer.set_animation_time(3.87)
	renderer.set_presentation_parameter("prop_motion_enabled", false)
	_check(await NativeCapture.settle(self, renderer), "wind markers at rest")
	var rest = _capture()
	renderer.set_presentation_parameter("prop_motion_enabled", true)
	# Each crop includes the pole, its base, and the complete shadow.
	var markers = [Rect2i(42, 33, 27, 67), Rect2i(141, 33, 25, 67)]
	var cloth = [Rect2i(52, 67, 16, 14), Rect2i(153, 73, 8, 8)]
	var moved = [false, false]
	# Include the stronger front that clears a full native pixel on both flags.
	for clock in [4.25, 12.25, 20.0, 20.25]:
		renderer.set_presentation_parameter("prop_motion_time", clock)
		_check(await NativeCapture.settle(self, renderer), "wind through markers")
		var gust = _capture()
		for i in markers.size():
			var patch: Rect2i = markers[i]
			var region: Rect2i = cloth[i]
			if rest.get_region(region).get_data() != gust.get_region(region).get_data(): moved[i] = true
			gust.blit_rect(rest, region, region.position)
			_check(rest.get_region(patch).get_data() == gust.get_region(patch).get_data(), "only the loose end can move")
	_check(moved.all(func(item): return item), "both pennants respond to wind")

enum Room { SEALED, OPEN, NORTH_ENTRY, SOUTH_ENTRY }

# Put a lamp one tile east of a stool. The floor in its shadow belongs
# to another chunk. Leave the other three arrangements unchanged so we
# can separate cast light, reflected light and ordinary contact shade.
func _lamp_room(lit: bool, stool: bool, layout: Room = Room.SEALED) -> Image:
	var world = _blank()
	for y in range(28,38):
		for x in range(26,39):
			var p = Vector2i(x,y)
			var owner = WorldData.chunk_at(p)
			var local = p - owner * WorldTypes.CHUNK_SIZE
			var wall = x == 26 or x == 38 or y == 28 or y == 37
			var part = 0
			if layout != Room.OPEN:
				world.set_cell(x,y,WorldTypes.Layer.ROOF,WorldTypes.Tile.ROOF_PANEL)
			if (layout == Room.NORTH_ENTRY and p == Vector2i(32,28)) or (layout == Room.SOUTH_ENTRY and p == Vector2i(32,37)):
				wall = false
				part = Art.INTERIOR + Art.Part.DOOR
			if lit and p == Vector2i(33,32): part = Art.INTERIOR + Art.Part.LAMP
			if stool and p == Vector2i(32,32): part = Art.INTERIOR + Art.Part.STOOL
			world.set_cell(x, y, WorldTypes.Layer.WALL if wall else WorldTypes.Layer.FLOOR,
				WorldTypes.Tile.WALL if wall else WorldTypes.Tile.CLEAN_FLOOR)
			world.chunks[owner].decorate(local.y*WorldTypes.CHUNK_SIZE+local.x,F.LIMESTONE,part)
	world.climate_enabled = true
	world.climate_offset = Vector2i(WorldGeography.cell_at(0,24)) - Vector2i(32,32)
	world.climate_seed = 99
	renderer.bind_world(world)
	renderer.set_weather("clear",0.0)
	renderer.environment.fixed_days = 22.0/24.0
	_pose(CENTER, 24)
	_check(await NativeCapture.settle(self, renderer), "night room settled")
	return _capture()

# Compare two patches on the same row of an empty limestone room. At
# summer noon here the sun is almost overhead and misses this window.
func _window_contrast(image: Image) -> float:
	var below = (Vector2i(32,29) - PATCH.position) * SIDE
	var difference = 0
	for y in range(4,12):
		for x in range(4,12):
			var point = below + Vector2i(x,y)
			var flank = point - Vector2i(3 * SIDE,0)
			difference += image.get_pixelv(point).b8 - image.get_pixelv(flank).b8
	return difference / 64.0

func _moon_change(evening: Image, morning: Image, tile: Vector2i) -> float:
	var at = (tile - PATCH.position) * SIDE
	var delta = 0
	for y in SIDE:
		for x in SIDE:
			var p = at + Vector2i(x,y)
			delta += evening.get_pixelv(p).b8 - morning.get_pixelv(p).b8
	return float(delta) / (SIDE * SIDE)

func _inspect_moon() -> void:
	# The same limestone room at equal altitudes on opposite sides of midnight.
	# Compare whole cells so a bright painted detail cannot pass for a beam.
	for weather in ["clear", "rain"]:
		renderer.set_weather(weather, 0.0)
		renderer.environment.fixed_days = 4.0 / 24.0
		_check(await NativeCapture.settle(self,renderer,4), "moon over the west wall")
		var morning = _capture()
		renderer.environment.fixed_days = 20.0 / 24.0
		_check(await NativeCapture.settle(self,renderer,4), "moon over the east wall")
		var evening = _capture()
		var east = _moon_change(evening,morning,Vector2i(36,32))
		var west = _moon_change(evening,morning,Vector2i(28,33))
		if weather == "clear":
			_check(east > 2.0 and west < -2.0, "a moonbeam crosses the floor below the facing window")
			_check(_moon_change(evening,morning,Vector2i(38,32)) > 3.0 and
				_moon_change(evening,morning,Vector2i(26,33)) < -3.0, "the two panes follow the moon")
		else:
			_check(maxf(absf(east),absf(west)) < 1.5, "rain dims directional moonlight")

func _inspect_skylight(night: Image, pane: Vector2i) -> void:
	_check(absf(_window_contrast(night)) < 8.0, "a dark room admits very little night sky")
	renderer.environment.fixed_days = 28.5
	for weather in ["clear", "rain"]:
		renderer.set_weather(weather, 0.0)
		_check(await NativeCapture.settle(self, renderer, 4), "daylight settled")
		var noon = _capture()
		_check(_window_contrast(noon) > 12.0, "indirect daylight reaches the floor by the window in " + weather)
		_check(noon.get_pixelv(pane).b8 > night.get_pixelv(pane).b8 + 40, "glass picks up the daytime sky")

# Light and snow sample the same relief. The seat can catch a cap
# in an open room, but the front legs are upright.
func _inspect_stool_snow(bare: Image) -> void:
	renderer.set_presentation_parameter("weather_snow_cover", 0.62)
	_check(await NativeCapture.settle(self, renderer), "snow on exposed furniture")
	var covered = _capture()
	var stool = (Vector2i(32,32) - PATCH.position) * SIDE
	var seat = stool + Vector2i(7,4)
	var leg = stool + Vector2i(4,11)
	_check(covered.get_pixelv(seat).b8 > bare.get_pixelv(seat).b8 + 20, "the horizontal seat catches snow")
	_check(covered.get_pixelv(leg) == bare.get_pixelv(leg), "snow leaves the vertical support bare")
	renderer.set_presentation_parameter("weather_snow_cover", 0.0)

# Compare the glow from a lit and a dark room. Subtract the dry result
# so changes in rain colour or the diffuse pool cannot pass as reflections.
func _inspect_wet_pane() -> void:
	var clear: Array[Image] = []
	var rain: Array[Image] = []
	for lamp in [false, true]:
		clear.append(await _lamp_room(lamp, false, Room.NORTH_ENTRY))
		renderer.set_presentation_parameter("weather_rain", 0.8)
		_check(await NativeCapture.settle(self, renderer), "wet sill settled")
		rain.append(_capture())
		renderer.set_presentation_parameter("weather_rain", 0.0)
	var below = (Vector2i(32,38) - PATCH.position) * SIDE
	var glow = PackedInt32Array()
	for x in [-4,4,7,8,11,19]:
		var glint = 0
		for y in range(10):
			var p = below + Vector2i(x,y)
			var dry = clear[1].get_pixelv(p).r8 - clear[0].get_pixelv(p).r8
			var wet = rain[1].get_pixelv(p).r8 - rain[0].get_pixelv(p).r8
			glint += wet - dry
		glow.append(glint)
	var pane = mini(glow[1], glow[4])
	_check(pane > 40 and pane > glow[2] + glow[3], "wet ground reflects both panes with a darker central bar")
	_check(maxi(glow[0], glow[5]) < 20, "wet highlights stay beneath the glass")

func _inspect_lamp(directory: String) -> void:
	renderer.environmental_animation = false
	await _inspect_wet_pane()
	var pane = (Vector2i(32,28) - PATCH.position) * SIDE + Vector2i(4,7)
	var dark = await _lamp_room(false,false,Room.SOUTH_ENTRY)
	await _inspect_skylight(dark, pane)
	await _inspect_moon()
	var amber = await _lamp_room(true,false,Room.SOUTH_ENTRY)
	_check(amber.get_pixelv(pane).r8 > dark.get_pixelv(pane).r8 + 20, "glass borrows warmth from the room")
	var yard = (Vector2i(32,27) - PATCH.position) * SIDE
	var opening = 0
	var behind = 0
	for y in range(6,14):
		for x in range(4,12):
			var at = yard + Vector2i(x,y)
			var wall = at - Vector2i(SIDE * 2,0)
			opening += amber.get_pixelv(at).r8 - dark.get_pixelv(at).r8
			behind += absi(amber.get_pixelv(wall).r8 - dark.get_pixelv(wall).r8)
	_check(opening > 64 * 5 and behind == 0, "only the opening warms the grass, opaque boards remain dark")
	var exposed = await _lamp_room(false,true,Room.OPEN)
	await _inspect_stool_snow(exposed)
	var roofless = await _lamp_room(true,true,Room.OPEN)
	var cold = await _lamp_room(false,false)
	var clear = await _lamp_room(true,false)
	var dim = await _lamp_room(false,true)
	var lit = await _lamp_room(true,true)
	if not directory.is_empty(): lit.save_png(directory.path_join("lamp-room.png"))
	var lamp = (Vector2i(33,32) - PATCH.position) * SIDE
	var flame = lit.get_pixelv(lamp + Vector2i(7,3))
	var board = lit.get_pixelv(lamp + Vector2i(1,3))
	_check(flame.g8 > board.g8 + 18, "the flame is brighter than the floor showing through its tile")
	var corner = (Vector2i(27,36) - PATCH.position) * SIDE + Vector2i(5,5)
	_check(lit.get_pixelv(corner).r8 > dim.get_pixelv(corner).r8 + 20, "light bounces into a distant corner")
	var overhead = lit.get_pixelv(corner).r8 - dim.get_pixelv(corner).r8
	var uncovered = roofless.get_pixelv(corner).r8 - exposed.get_pixelv(corner).r8
	_check(overhead > uncovered + 5 and uncovered > 0, "an open room keeps wall light but loses the return from above")
	var outside = (Vector2i(33,27) - PATCH.position) * SIDE + Vector2i(5,5)
	_check(lit.get_pixelv(outside) == dim.get_pixelv(outside), "the same lamp cannot light the grass behind a wall")
	var blocked = 0
	for y in range(lamp.y,lamp.y+SIDE):
		for x in range(lamp.x-2*SIDE,lamp.x-SIDE):
			var open_light = clear.get_pixel(x,y).r8 - cold.get_pixel(x,y).r8
			var under_seat = lit.get_pixel(x,y).r8 - dim.get_pixel(x,y).r8
			if open_light > under_seat + 10 and under_seat > 20: blocked += 1
	_check(blocked >= 32, "the stool casts a short shadow across the seam without removing reflected light")
	_pose(CENTER + Vector2(0.25,-0.5),31)
	_check(await NativeCapture.settle(self, renderer), "night camera step settled")
	var moved = _capture()
	# A fractional pan makes a minute change to the local solar position.
	var a = lit.get_data()
	var b = moved.get_data()
	var maximum = 0
	for i in a.size(): maximum = maxi(maximum,absi(a[i]-b[i]))
	_check(maximum <= 1, "the same native light samples survive panning and resizing")

	# Sample a moving flame on both sides of the shared edge. The nearby
	# pool should follow it, while bounced light in the corner stays still.
	renderer.environmental_animation = true
	var edge = lamp + Vector2i(-SIDE, 0)
	var samples: Array[Vector2i] = []
	for tick in 13:
		renderer.set_animation_time(tick * 0.125 if tick < 12 else 240.0)
		_check(await NativeCapture.settle(self, renderer, 2), "wick time settled")
		var pulse = _capture()
		_check(pulse.get_pixelv(corner) == moved.get_pixelv(corner), "flicker stays local to direct light")
		var sides = Vector2i.ZERO
		for y in range(edge.y,edge.y+SIDE):
			sides.x += pulse.get_pixel(edge.x-1,y).r8
			sides.y += pulse.get_pixel(edge.x,y).r8
		samples.append(sides)
	_check(samples.front() == samples.back(), "the end of the flame cycle meets the start")
	var low = samples.min()
	var high = samples.max()
	_check(high.x > low.x and high.y > low.y, "the flame varies in phase across the seam")

# Centre one pane across a chunk seam in either axis. Roof or floor
# removal must not fill the opening. A return wall really does close it.
func _casement_world(kind: String, outward: Vector2i, opening: Vector2i) -> WorldData:
	var world = _blank()
	for v in range(-4, 5):
		if v == -4 and kind != "roof": continue
		for u in range(-4, 5):
			var p = opening + (v - 4) * outward + u * Vector2i(-outward.y, outward.x)
			var owner = WorldData.chunk_at(p)
			var wall = absi(u) == 4 or absi(v) == 4 or (kind == "return" and v == 3 and u == 0)
			var index = p.y % 32 * 32 + p.x % 32
			if kind == "earth" and not wall:
				# Bare earth keeps foreground plants out of the measurement.
				world.chunks[owner].decorate(index, F.TIMBER, Art.YARD)
				continue
			var part = Art.CASEMENT if p == opening and kind != "solid" else Art.EMPTY
			world.set_cell(p.x, p.y, WorldTypes.Layer.WALL if wall else WorldTypes.Layer.FLOOR,
				WorldTypes.Tile.WALL if wall else WorldTypes.Tile.CLEAN_FLOOR)
			if kind == "roof":
				world.set_cell(p.x, p.y, WorldTypes.Layer.ROOF, WorldTypes.Tile.ROOF_PANEL)
			world.chunks[owner].decorate(index, F.TIMBER, part)
	if kind == "blocked":
		# Separate outside wall, with a cell of air between.
		var blocker = opening + 2 * outward
		world.set_cell(blocker.x, blocker.y, WorldTypes.Layer.WALL, WorldTypes.Tile.WALL)
	return world

func _inspect_casements() -> void:
	renderer.environmental_animation = false
	for outward: Vector2i in [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]:
		var tangent = Vector2i(absi(outward.y), absi(outward.x))
		var opening = Vector2i(32, 32) + 4 * outward
		var origin = (opening - PATCH.position) * SIDE + outward.abs() * (SIDE >> 1)
		for kind in ["roof", "open", "earth", "solid", "blocked", "return"]:
			renderer.bind_world(_casement_world(kind, outward, opening))
			renderer.set_weather("clear", 0.0)
			_pose(CENTER, 35)
			renderer.sun_slope = Vector2(outward) * 4.0
			renderer.set_presentation_parameter("environment_debug", 1)
			_check(await NativeCapture.settle(self, renderer), "settled casement " + kind)
			var image = _capture()
			var wrong = 0
			for row in SIDE:
				var through = kind in ["roof", "open", "earth"] and (row in range(2,7) or row in range(9,14))
				for step in range(31,44):
					var lit = image.get_pixelv(origin + row * tangent - step * outward).r8 < 128
					if lit != through: wrong += 1
			_check(wrong == 0, "%s window facing %s has %d wrong pixels" % [kind, outward, wrong])
			if kind == "roof":
				# With a high sun, a gap behind the lintel would project a
				# full-width strip just beyond the two short patches.
				renderer.sun_slope = Vector2(outward) * 0.55
				_check(await NativeCapture.settle(self, renderer, 2), "sun above the lintel")
				image = _capture()
				var lit_rows = 0
				var leaks = 0
				for row in SIDE:
					var p = origin + row * tangent
					if image.get_pixelv(p - 11 * outward).r8 < 128: lit_rows += 1
					if image.get_pixelv(p - 17 * outward).r8 < 128: leaks += 1
				_check(lit_rows == 10 and leaks == 0, "roof joins the window facing %s" % outward)
			if kind == "roof" or kind == "open":
				# Follow the diagonal edges of both panes across a resize.
				# Compare the world-space patch, excluding display resampling.
				renderer.sun_slope = Vector2(outward) * 2.5 + Vector2(tangent) * 0.625
				_check(await NativeCapture.settle(self, renderer, 2), "oblique sunlight")
				var reference := _capture().get_data()
				for span in [24.0, 29.5, 35.0]:
					_pose(CENTER + Vector2(outward) * 0.375 - Vector2(tangent) * 0.625, span)
					await process_frame
					renderer._update_visible_chunks()
					RenderingServer.force_draw(false)
					_check(reference == _capture().get_data(),
						"%s pane facing %s stays still at width %s" % [kind, outward, span])
	renderer.set_presentation_parameter("environment_debug", 0)

func _run() -> void:
	OS.low_processor_usage_mode = false
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	view = SubViewport.new()
	view.size = Vector2i(640, 480)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.cloud_shadows = false
	renderer.environmental_animation = false
	view.add_child(renderer)
	renderer.environment.automatic_weather = false
	renderer.bind_world(_world())
	renderer.set_weather("clear", 0.0)
	renderer._foliage_pass.camera_relative = true
	_pose(CENTER, 35)
	_check(await NativeCapture.settle(self, renderer), "initial capture")
	var base = _capture()
	_inspect(base)
	var args = OS.get_cmdline_user_args()
	if not args.is_empty():
		DirAccess.make_dir_recursive_absolute(args[0])
		base.save_png(args[0].path_join("room.png"))
	var moving = 0
	RenderingServer.render_loop_enabled = false
	_inspect_windows()
	_inspect_seasons(base)
	var scales = {}
	# Traverse the original zoom sweep, then cross the close-up allocation
	# boundary and return. The same native pixels must survive both changes.
	for step in 26:
		var cycle = float(mini(step, 23)) / 23.0 * TAU
		var span = 19.5 if step == 24 else 28.5 + 5.5 * cos(cycle)
		_pose(CENTER + Vector2(sin(cycle) * 1.25, cos(cycle) * 0.5), span)
		await process_frame
		renderer._update_visible_chunks()
		RenderingServer.force_draw(false)
		var now = _capture()
		scales[renderer._foliage_pass.viewport.size] = true
		if base.get_data() != now.get_data():
			if moving == 0 and not args.is_empty(): now.save_png(args[0].path_join("moved.png"))
			moving += 1
	_check(scales.size() >= 3, "native raster resized during the move")
	_check(moving == 0, "%d frames changed under fixed sun and clock" % moving)
	_pose(CENTER, 35)
	renderer.set_presentation_parameter("weather_snow_cover", 0.62)
	_check(await NativeCapture.settle(self, renderer), "winter capture")
	var winter = _capture()
	if not args.is_empty(): winter.save_png(args[0].path_join("winter.png"))
	_inspect_snow(base, winter)
	renderer.set_presentation_parameter("weather_snow_cover", 0.0)
	await _inspect_cloud_shade()
	await _inspect_cloth()
	await _inspect_lamp("" if args.is_empty() else args[0])
	await _inspect_pennants()
	await _inspect_casements()
	print("SETTLEMENT_RENDER_RESULT: ", "PASS" if not failures else "FAIL", " viewport_sizes=", scales.size(),
		" changed_frames=", moving, " failures=", failures)
	quit(int(failures > 0))
