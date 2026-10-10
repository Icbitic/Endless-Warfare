extends SceneTree

var failures = 0
var renderer: WorldRenderer
var viewport: SubViewport
var directory: String

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("WATER_RENDER: " + message)

func settle() -> void:
	var deadline = Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if renderer.is_idle():
			await capture(0.0)
			return
	check(false, "water streaming settles")

func capture(time: float) -> Image:
	renderer.set_animation_time(time)
	# A reflection viewport is a dependency of the terrain viewport.
	for frame in range(2):
		await process_frame
		RenderingServer.force_draw(false)
	var image = viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	return image

func differences(a: Image, b: Image, rect: Rect2i) -> int:
	var changed = 0
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			changed += int(a.get_pixel(x, y) != b.get_pixel(x, y))
	return changed

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("Water pixel checks require a graphical renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	directory = args[0] if not args.is_empty() else "user://water-pixels"
	DirAccess.make_dir_recursive_absolute(directory)
	viewport = SubViewport.new()
	viewport.size = Vector2i(960, 672)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.cloud_shadows = false
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	viewport.add_child(renderer)
	var world = fixture()
	renderer.bind_world(world)
	await settle()
	var saved = world.snapshot()
	var builds = renderer.meshes_built
	var nodes = get_node_count()
	var first = await capture(0.0)
	first.save_png(directory.path_join("pond-and-ocean.png"))
	var adjacent_changes = differences(first, await capture(1.0 / 60.0), Rect2i(640, 32, 300, 600))
	check(adjacent_changes > 100, "water moves between adjacent frames instead of holding an eight-fps pose")
	var wrapped_changes = differences(first, await capture(WaterVisuals.CYCLE_SECONDS - 1.0 / 60.0), Rect2i(640, 32, 300, 600))
	check(wrapped_changes < adjacent_changes * 2, "cycle boundary is an ordinary adjacent frame, not a discontinuity")
	var second = await capture(1.25)
	second.save_png(directory.path_join("waves-and-reflections.png"))
	check(differences(first, second, Rect2i(640, 32, 300, 600)) > 500, "ocean swells and shore foam animate")
	check(differences(first, second, Rect2i(24 * 8, 23 * 8, 20 * 8, 10 * 8)) > 100, "pond ripples animate independently")
	renderer.water_reflections = false
	var bare = await capture(0.0)
	bare.save_png(directory.path_join("without-reflections.png"))
	var changed = differences(first, bare, Rect2i(20 * 8, 18 * 8, 30 * 8, 16 * 8))
	check(changed > 20, "actual shoreline objects appear in the pond reflection")
	check(renderer._foliage_pass.water_reflection_pass.viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED, "disabled reflections stop rendering the extra viewport")
	renderer.water_reflections = true
	check(first.get_data() == (await capture(WaterVisuals.CYCLE_SECONDS)).get_data(), "water and object reflections close their long cycle exactly")
	check(world.snapshot() == saved and renderer.meshes_built == builds and get_node_count() == nodes, "water playback changes no state, meshes or node count")
	var reflected = renderer._foliage_pass.water_reflection_pass.viewport.get_texture().get_image()
	reflected.save_png(directory.path_join("reflection-pass.png"))
	check(reflected.get_pixel(900, 500).a < 0.01, "reflection pass excludes the ocean and terrain")
	var colored = 0
	for y in range(reflected.get_height()):
		for x in range(reflected.get_width()):
			var pixel = reflected.get_pixel(x, y)
			colored += int(pixel.a > 0.9 and maxf(pixel.r, maxf(pixel.g, pixel.b)) > 0.1)
	check(colored > 100, "reflection objects retain their lit colors")
	for zoom in [0.7, 1.3, 2.4]:
		renderer.scale = Vector2.ONE * zoom
		renderer.position = Vector2(480.3, 336.7) - Vector2(36 * 8, 28 * 8) * zoom
		await settle()
		var before = await capture(2.0)
		renderer.refresh()
		await settle()
		check(before.get_data() == (await capture(2.0)).get_data(), "water and reflection pixels survive chunk rebuilding at zoom " + str(zoom))
		var reflection_size = renderer._foliage_pass.water_reflection_pass.viewport.size
		check(maxi(reflection_size.x, reflection_size.y) <= WaterReflectionPass.MAX_SIDE, "reflection allocation stays bounded when zoomed out")
		if zoom == 2.4:
			before.save_png(directory.path_join("pond-detail.png"))
	renderer.position = Vector2(480.3, 336.7) - Vector2(76 * 8, 48 * 8) * 2.4
	await settle()
	(await capture(1.25)).save_png(directory.path_join("shore-detail.png"))
	await _check_sand_wash()
	await _check_breakers(world)
	await _check_wave_sets()
	await _check_rebase(world)
	print("WATER_RENDER_RESULT: ", "PASS" if failures == 0 else "FAIL", "; reflected_pixels=", changed, "; ", directory)
	quit(0 if failures == 0 else 1)

func _check_sand_wash() -> void:
	renderer.scale = Vector2.ONE
	renderer.position = Vector2.ZERO
	renderer.foliage_lighting = false # Isolate swash from moving object shadows.
	renderer.procedural_grass = false # Wind-bent tips can overlap the dry sand.
	renderer.water_effects = false
	await settle()
	var authored = await capture(0.0)
	renderer.water_effects = true
	var first = await capture(0.0)
	var second = await capture(2.8)
	authored.save_png(directory.path_join("authored-coast.png"))
	first.save_png(directory.path_join("wash-start.png"))
	second.save_png(directory.path_join("wash-peak.png"))
	var pattern: Image = load("res://asset/terrain/beach-sand.png").get_image()
	var wet = {}
	var dry = {}
	for y in range(8):
		for x in range(16):
			dry[pattern.get_pixel(x, y).to_rgba32()] = true
			wet[pattern.get_pixel(x + 16, y).to_rgba32()] = true
	var moving_wet = 0
	var moving_dry = 0
	# This bare coast has no object/bridge pixels sharing the sand palette.
	for y in range(30 * 8, 42 * 8):
		for x in range(70 * 8, 84 * 8):
			var color = authored.get_pixel(x, y).to_rgba32()
			if first.get_pixel(x, y) != second.get_pixel(x, y):
				moving_wet += int(wet.has(color))
				moving_dry += int(dry.has(color))
	check(moving_wet > 20 and moving_dry == 0, "swash advances over wet sand while dry sand stays fixed")
	# Inspect coverage independently of color: a tint-only treatment cannot pass
	# this check. The actual production shader exposes its water/wet/bed masks.
	renderer._set_environment_parameter("water_coverage_debug", true)
	var covered = []
	var masks: Array[Image] = []
	var receded_wet = 0
	var binary = true
	for frame in range(12):
		var mask = await capture(frame * 0.5)
		masks.append(mask)
		var count = 0
		for y in range(30 * 8, 42 * 8):
			for x in range(70 * 8, 84 * 8):
				if not wet.has(authored.get_pixel(x, y).to_rgba32()):
					continue
				var pixel = mask.get_pixel(x, y)
				binary = binary and (pixel.r < 0.01 or pixel.r > 0.99)
				count += int(pixel.r > 0.99)
				if frame > 0:
					receded_wet += int(masks[frame - 1].get_pixel(x, y).r > 0.99 and pixel.r < 0.01 and pixel.g > 0.99)
		covered.append(count)
	check(binary, "shore coverage has crisp pixel edges rather than a blurred alpha fringe")
	check(covered.max() - covered.min() > 100, "waves cover and uncover a measurable area of beach")
	check(receded_wet > 20, "receding waves leave wet sand behind their moving edge")
	masks[3].save_png(directory.path_join("shore-coverage.png"))
	# Both renderers must use the same shoreline, including banks on chunk seams.
	renderer.volumetric_foliage = false
	await settle()
	var fallback = await capture(1.5)
	var mismatch = 0
	for y in range(30 * 8, 42 * 8):
		for x in range(70 * 8, 84 * 8):
			if wet.has(authored.get_pixel(x, y).to_rgba32()):
				mismatch += int(fallback.get_pixel(x, y) != masks[3].get_pixel(x, y))
	check(mismatch == 0, "spatial and fallback renderers agree on every beach coverage pixel")
	renderer._set_environment_parameter("water_coverage_debug", false)
	renderer.volumetric_foliage = true
	await settle()
	(await capture(2.8)).save_png(directory.path_join("sand-submerged.png"))
	(await capture(4.5)).save_png(directory.path_join("sand-receded.png"))
	print("WATER_SAND: wet_changes=", moving_wet, "; dry_changes=", moving_dry)
	print("WATER_COVERAGE: areas=", covered, "; receded_wet=", receded_wet, "; fallback_mismatches=", mismatch)

func _crest(image: Image, area: Rect2i) -> Vector2:
	var weight = 0.0
	var moment = 0.0
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var pixel = image.get_pixel(x, y)
			# The debug blue channel identifies water, excluding authored land.
			if pixel.b > 0.99 and pixel.r > 0.1:
				weight += pixel.r
				moment += x * pixel.r
	return Vector2(moment / maxf(1.0, weight), weight)

func _check_breakers(world: WorldData) -> void:
	renderer._set_environment_parameter("water_wave_debug", true)
	var coast = Rect2i(76 * 8, 30 * 8, 18 * 8, 12 * 8)
	var pond = Rect2i(24 * 8, 23 * 8, 20 * 8, 10 * 8)
	var centers: Array[float] = []
	var weights: Array[float] = []
	var inward_steps = 0
	var longest_approach = 0
	var sample_time = 0.0
	var best_weight = 0.0
	for frame in range(48):
		var time = frame * 0.25
		var image = await capture(time)
		var crest = _crest(image, coast)
		if not centers.is_empty() and crest.y > 8.0 and weights.back() > 8.0 and centers.back() > crest.x + 1.5:
			inward_steps += 1
		else:
			inward_steps = 0
		longest_approach = maxi(longest_approach, inward_steps)
		if crest.y > best_weight:
			best_weight = crest.y
			sample_time = time
		centers.append(crest.x)
		weights.append(crest.y)
		check(_crest(image, pond).y == 0.0, "sheltered ponds have no ocean breakers")
		if frame % 8 == 0:
			image.save_png(directory.path_join("breaker-%.1f.png" % time))
	check(best_weight > 20.0, "incoming ocean wave has a measurable broken crest")
	check(longest_approach >= 2, "breaking crests travel toward the east-facing beach before run-up")
	var spatial = await capture(sample_time)
	renderer.volumetric_foliage = false
	await settle()
	var fallback = await capture(sample_time)
	fallback.save_png(directory.path_join("breaker-fallback.png"))
	spatial.save_png(directory.path_join("breaker-spatial.png"))
	check(differences(spatial, fallback, coast) == 0, "both render paths agree on every incoming wave pixel across the chunk seam")
	renderer.volumetric_foliage = true
	# A steep submerged coast must not manufacture a shallow-water surf ring.
	var steep = fixture()
	for chunk: WorldChunkData in steep.chunks.values():
		for index in range(chunk.terrain.size()):
			if chunk.terrain[index] == WorldTypes.Tile.WATER and chunk.water_bodies[index] == WorldTypes.WaterBody.OCEAN:
				chunk.elevation[index] = -128.0
	renderer.bind_world(steep)
	await settle()
	check(_crest(await capture(sample_time), coast).y == 0.0, "depth suppresses breakers over a steep deep-water coast")
	renderer.bind_world(world)
	await settle()
	renderer._set_environment_parameter("water_wave_debug", false)
	print("WATER_BREAKERS: longest_approach=", longest_approach, "; peak_weight=", best_weight, "; sample_time=", sample_time)

func _mean(image: Image, area: Rect2i) -> Color:
	var sum = Vector3.ZERO
	var count = 0
	for y in range(area.position.y, area.end.y, 4):
		for x in range(area.position.x, area.end.x, 4):
			var pixel = image.get_pixel(x, y)
			sum += Vector3(pixel.r, pixel.g, pixel.b)
			count += 1
	sum /= count
	return Color(sum.x, sum.y, sum.z)

func _check_wave_sets() -> void:
	var ocean = Rect2i(880, 48, 64, 496)
	var pond = Rect2i(27 * 8, 26 * 8, 12 * 8, 8 * 8)
	renderer._set_environment_parameter("water_energy_debug", true)
	var energies: Array[float] = []
	var pond_energy = 0.0
	for frame in range(16):
		var image = await capture(frame * 4.0)
		energies.append(_mean(image, ocean).r)
		pond_energy = maxf(pond_energy, _mean(image, pond).r)
	check(energies.max() - energies.min() > 0.15, "open-ocean wave sets alternate between stronger groups and quieter lulls")
	check(pond_energy < energies.min() * 0.25, "pond energy stays below even the calmest open-ocean wave set")
	renderer._set_environment_parameter("water_energy_debug", false)
	var image = await capture(0.0)
	var shallow = _mean(image, Rect2i(81 * 8, 35 * 8, 3 * 8, 6 * 8))
	var deep = _mean(image, Rect2i(113 * 8, 35 * 8, 4 * 8, 6 * 8))
	var pond_color = _mean(image, pond)
	check(shallow.g > deep.g + 0.08 and deep.b - deep.r > shallow.b - shallow.r + 0.035, "shallow turquoise and deeper blue water have distinct value and hue")
	check(pond_color.g > pond_color.b + 0.03, "enclosed ponds retain a greener palette than ocean water")
	print("WATER_SETS: energy_range=", energies.min(), "..", energies.max(), "; pond_max=", pond_energy)
	print("WATER_COLORS: shallow=", shallow, "; deep=", deep, "; pond=", pond_color)

func _check_rebase(world: WorldData) -> void:
	# Reuse the known shoreline in an unbounded address space, so this compares
	# actual waves and reflected objects rather than an inland camera position.
	world.map_size = 0
	renderer.position = Vector2.ZERO
	renderer.foliage_lighting = true
	renderer.procedural_grass = true
	renderer.bind_world(world)
	await settle()
	var first = await capture(1.25)
	var reflection = renderer._foliage_pass.water_reflection_pass.viewport.get_texture().get_image().get_data()
	var shift = Vector2i(256, -256)
	renderer.set_origin(shift)
	renderer.position = Vector2(shift * WorldTypes.CELL_SIZE)
	await settle()
	check(first.get_data() == (await capture(1.25)).get_data(), "floating origin preserves every wave, foam and reflection pixel")
	check(reflection == renderer._foliage_pass.water_reflection_pass.viewport.get_texture().get_image().get_data(), "mirrored camera remains identical after a world-origin shift")

func fixture() -> WorldData:
	var world = WorldData.new(128, 37)
	world.notifications_enabled = false
	for cy in range(4):
		for cx in range(4):
			var chunk = WorldChunkData.new()
			chunk.elevation.resize(1024)
			world.chunks[Vector2i(cx, cy)] = chunk
	for y in range(128):
		var coast = 76.0 + sin(y * 0.075) * 5.0 + sin(y * 0.19) * 2.0
		for x in range(128):
			var pond = pow((x - 34.0) / 14.0, 2.0) + pow((y - 30.0) / 10.0, 2.0)
			var land = x > 4 and x < coast and y > 4 and y < 81 and pond >= 1.0
			var coords = Vector2i(x / 32, y / 32)
			var index = (y % 32) * 32 + x % 32
			var chunk: WorldChunkData = world.chunks[coords]
			if land:
				var sand = x > coast - 5.0 or y > 77
				chunk.terrain[index] = (WorldTypes.Tile.WET_SAND if x > coast - 2.5 or y > 79 else WorldTypes.Tile.SAND) if sand else WorldTypes.Tile.LAND
				chunk.elevation[index] = 3.0
			elif pond < 1.0:
				chunk.water_bodies[index] = WorldTypes.WaterBody.POND
				chunk.elevation[index] = -(0.5 + (1.0 - pond) * 3.0)
			else:
				chunk.elevation[index] = -(0.5 + maxf(0.0, x - coast) * 0.85)
	for point in [Vector2i(27, 21), Vector2i(34, 19), Vector2i(41, 21), Vector2i(19, 28), Vector2i(51, 24), Vector2i(59, 42), Vector2i(60, 12), Vector2i(65, 68), Vector2i(12, 52)]:
		world.set_cell(point.x, point.y, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
	for point in [Vector2i(31, 19), Vector2i(44, 23), Vector2i(49, 38), Vector2i(68, 30), Vector2i(57, 58)]:
		world.set_cell(point.x, point.y, WorldTypes.Layer.PLANT, WorldTypes.Tile.BUSH)
	world.set_cell(39, 19, WorldTypes.Layer.PLANT, WorldTypes.Tile.DEAD_TREE)
	for x in range(57, 69):
		world.set_cell(x, 48, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
	for y in range(49, 61):
		world.set_cell(57, y, WorldTypes.Layer.FENCE, WorldTypes.Tile.FENCE)
	for x in range(66, 89):
		world.set_cell(x, 58, WorldTypes.Layer.PATH, WorldTypes.Tile.BRIDGE if world.get_cell(x, 58, 0) == WorldTypes.Tile.WATER else WorldTypes.Tile.DIRT_ROAD)
	return world
