extends SceneTree

var failures = 0
var renderer: WorldRenderer
var viewport: SubViewport
var directory: String
var checks: Array[Dictionary] = []

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	checks.append({"pass": condition, "check": message})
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
	# Procedural habitat paint and cosmetic props have separate integration
	# coverage. Keep them out of exact water-mask and authored-sand fixtures;
	# the explicit shoreline trees, fences and bridge still test reflections.
	renderer.island_ground_enabled = false
	renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	viewport.add_child(renderer)
	renderer._visuals.mesh_objects.details_enabled = false
	_check_texture_budget()
	var world = fixture()
	renderer.bind_world(world)
	await settle()
	var saved = world.snapshot()
	var builds = renderer.meshes_built
	var nodes = get_node_count()
	var first = await capture(0.0)
	first.save_png(directory.path_join("pond-and-ocean.png"))
	var next = await capture(1.0 / 60.0)
	var previous = await capture(WaterVisuals.CYCLE_SECONDS - 1.0 / 60.0)
	_check_open_light(first, next, previous)
	var adjacent_changes = differences(first, next, Rect2i(640, 32, 300, 600))
	check(adjacent_changes > 100, "water moves between adjacent frames instead of holding an eight-fps pose")
	var wrapped_changes = differences(first, previous, Rect2i(640, 32, 300, 600))
	check(wrapped_changes < adjacent_changes * 2, "cycle boundary is an ordinary adjacent frame, not a discontinuity")
	var second = await capture(1.25)
	second.save_png(directory.path_join("waves-and-reflections.png"))
	check(differences(first, second, Rect2i(640, 32, 300, 600)) > 500, "ocean caustics, glints and shore foam animate")
	check(differences(first, second, Rect2i(24 * 8, 23 * 8, 20 * 8, 10 * 8)) > 100, "calm ponds retain subtle animated surface shimmer")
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
	# The mirror uses a smaller power-of-two raster on wide views.
	# The fixture's eastern fifth is open ocean at every mirror resolution.
	var reflected_ink = reflected.get_used_rect()
	check(reflected_ink.has_area() and reflected_ink.end.x < reflected.get_width() * 0.8,
		"the mirror contains scenery and stays transparent across open water")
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
	await _check_water_palette()
	await _check_jess_shore()
	await _check_calm_pool()
	await _check_authored_banks()
	await _check_low_banks()
	await _check_seabed_field()
	await _check_large_pool()
	await _check_rebase(world)
	FileAccess.open(directory.path_join("qa.json"), FileAccess.WRITE).store_string(JSON.stringify({
		"renderer": RenderingServer.get_current_rendering_method(), "failures": failures,
		"isolated_water_fixtures": true, "checks": checks}, "\t") + "\n")
	print("WATER_RENDER_RESULT: ", "PASS" if failures == 0 else "FAIL", "; reflected_pixels=", changed, "; ", directory)
	quit(0 if failures == 0 else 1)

func _check_open_light(start: Image, next: Image, previous: Image) -> void:
	# The fixture coast stops at x = 83. Keep the animated foam, bridge
	# mirror and their changing visibility out of this open-water sample.
	var sample = Rect2i(88 * 8, 9 * 8, 28 * 8, 36 * 8)
	var first = start.get_region(sample).get_data()
	var moving = 0
	var peak = 0
	var spikes = 0
	for side in [next, previous]:
		var frame: PackedByteArray = side.get_region(sample).get_data()
		for i in range(0, first.size(), 4):
			var delta = maxi(absi(frame[i] - first[i]), maxi(absi(frame[i + 1] - first[i + 1]),
				absi(frame[i + 2] - first[i + 2])))
			moving += int(delta > 0)
			spikes += int(delta > 6)
			peak = maxi(peak, delta)
	print("OPEN_WATER_LIGHT ", moving, " moving, ", spikes, " spikes, ", peak, " largest step")
	check(moving > 40 and peak <= 8, "open water light moves without popping at the loop boundary")

func _check_texture_budget() -> void:
	# Inspect the production terrain shader, including its reflection sampler.
	# Contact shade, native meadow coordinates and island habitats were added
	# after the old ten-sampler budget. Account for those three explicitly;
	# an unexpected extra texture must still fail this allocation guard.
	var expected: Array[String] = ["atlas", "terrain_surface_mask", "surface_atlas", "water_reflection_texture",
		"terrain_patterns", "water_field", "water_coast", "water_noise", "water_seabed", "water_patterns",
		"contact_field", "meadow_coordinates", "island_ground_field"]
	var samplers: Array[String] = []
	for uniform in renderer._foliage_pass.terrain_material.shader.get_shader_uniform_list():
		if uniform.type == TYPE_OBJECT: samplers.append(uniform.name)
	samplers.sort()
	expected.sort()
	check(samplers == expected, "terrain, water and reflections use only the thirteen documented samplers")
	print("WATER_SAMPLERS: ", samplers)
	var patterns = renderer._visuals.terrain_patterns.get_image()
	var bed = renderer._visuals.seabed_atlas.get_image()
	var meadow = load("res://asset/terrain/meadow.png").get_image()
	meadow.convert(Image.FORMAT_RGBA8)
	check(patterns.get_region(Rect2i(Vector2i.ZERO,TerrainPatternAtlas.BED_SIZE)).get_data() == bed.get_data(), "shared pattern atlas preserves every seabed mask byte")
	check(patterns.get_region(Rect2i(0, 144, 256, 256)).get_data() == meadow.get_data(), "shared pattern atlas preserves every native meadow pigment byte")
	var sand = SandSurfaceTexture.texture().get_image()
	sand.convert(Image.FORMAT_RGBA8)
	check(patterns.get_region(Rect2i(0, 400, 256, 256)).get_data() == sand.get_data(), "shared pattern atlas preserves every native sand pigment byte")
	var packed = WaterVisuals.pattern_texture().get_image()
	var caustics = WaterVisuals.CAUSTICS.get_image()
	var highlights = WaterVisuals.HIGHLIGHTS.get_image()
	check(packed.get_format() == Image.FORMAT_RGBA8 and packed.get_size() == caustics.get_size(), "Jess masks and ten shoreline poses share one bounded texture")
	caustics.convert(Image.FORMAT_RGBA8)
	highlights.convert(Image.FORMAT_RGBA8)
	var data = packed.get_data()
	var base = caustics.get_data()
	var bright = highlights.get_data()
	var identical = true
	for index in range(data.size() / 4):
		identical = identical and data[index * 4] == base[index * 4 + 3] and data[index * 4 + 1] == bright[index * 4 + 3]
	check(identical, "packing preserves every authored caustic and highlight mask byte")
	var shores = WaterVisuals.SHORE_TILES.get_image()
	shores.convert(Image.FORMAT_RGBA8)
	var source = shores.get_data()
	var exact_poses = true
	for key in range(WaterVisuals.SHORE_LAYOUT.size()):
		for frame in range(WaterVisuals.SHORE_FRAMES):
			var origin: Vector2i = WaterVisuals.SHORE_LAYOUT[key] * 16
			if key != 0 and key != 15:
				origin.x += frame * 32
			for y in range(16):
				for x in range(16):
					var src = ((origin.y + y) * shores.get_width() + origin.x + x) * 4
					var dst = ((key * 16 + y) * packed.get_width() + frame * 16 + x) * 4
					exact_poses = exact_poses and data[dst + 2] == source[src] and data[dst + 3] == source[src + 3]
	check(exact_poses, "all sixteen corner cases and ten original shoreline poses retain their height and alpha bytes")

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
	var second = await capture(0.7)
	authored.save_png(directory.path_join("authored-coast.png"))
	first.save_png(directory.path_join("wash-start.png"))
	second.save_png(directory.path_join("wash-peak.png"))
	var pattern: Image = load("res://asset/terrain/beach-sand.png").get_image()
	var dry = {}
	for y in range(8):
		for x in range(16):
			dry[pattern.get_pixel(x, y).to_rgba32()] = true
	var moving_lower = 0
	var moving_upper = 0
	var inland_dry = 0
	var affected_inland = 0
	var improved_grain = 0
	# This bare coast has no object/bridge pixels sharing the sand palette.
	for y in range(30 * 8, 42 * 8):
		for x in range(70 * 8, 84 * 8):
			var color = authored.get_pixel(x, y).to_rgba32()
			var cell_y = (y + 0.5) / 8.0
			var coast = (76.0 + sin(cell_y * 0.075) * 5.0 + sin(cell_y * 0.19) * 2.0) * 8.0
			if dry.has(color) and coast - x >= 16.0:
				inland_dry += 1
				affected_inland += int(first.get_pixel(x, y) != second.get_pixel(x, y))
				improved_grain += int(authored.get_pixel(x, y) != first.get_pixel(x, y))
			if first.get_pixel(x, y) != second.get_pixel(x, y):
				moving_lower += int(dry.has(color) and coast - x < 16.0)
				moving_upper += int(dry.has(color) and coast - x >= 16.0)
	check(moving_lower > 0 and moving_upper == 0, "wash animates shoreline sand while the upper beach remains dry")
	check(inland_dry > 20 and affected_inland == 0, "inland sand grain stays stationary and dry outside the wave's reach")
	check(improved_grain > 20, "the sand surface replaces the short spot repeat with finer world-space grain")
	var sand = dry
	# Inspect coverage independently of color: a tint-only treatment cannot pass
	# this check. The actual production shader exposes its water/wet/bed masks.
	renderer.set_presentation_parameter("water_coverage_debug", true)
	var covered = []
	var masks: Array[Image] = []
	var receded_wet = 0
	var exposed_seabed = 0
	var binary = true
	var pose_ticks = [1.5,3.5,4.25,5.0,6.25,8.5,10.5,11.25,12.0,13.25,15.5]
	for frame in range(pose_ticks.size()):
		var mask = await capture(pose_ticks[frame] / 5.6)
		masks.append(mask)
		var count = 0
		for y in range(30 * 8, 42 * 8):
			for x in range(70 * 8, 84 * 8):
				if authored.get_pixel(x, y) == renderer._visuals.water_color and mask.get_pixel(x, y).r < 0.01:
					exposed_seabed += 1
				if not sand.has(authored.get_pixel(x, y).to_rgba32()):
					continue
				var pixel = mask.get_pixel(x, y)
				binary = binary and (pixel.r < 0.01 or pixel.r > 0.99)
				count += int(pixel.r > 0.99)
				if frame > 0:
					receded_wet += int(masks[frame - 1].get_pixel(x, y).r > 0.99 and pixel.r < 0.01 and pixel.g > 0.2)
		covered.append(count)
	check(binary, "shore coverage has crisp pixel edges rather than a blurred alpha fringe")
	check(covered.max() - covered.min() > 20, "authored shoreline poses cover and uncover a measurable area of beach")
	check(receded_wet > 20, "receding waves leave wet sand behind their moving edge")
	check(exposed_seabed > 0, "the authored backwash exposes sediment at the curved waterline")
	masks[3].save_png(directory.path_join("shore-coverage.png"))
	renderer.set_presentation_parameter("water_coverage_debug", false)
	await settle()
	(await capture(2.8)).save_png(directory.path_join("sand-submerged.png"))
	(await capture(4.5)).save_png(directory.path_join("sand-receded.png"))
	print("WATER_SAND: lower_changes=", moving_lower, "; upper_changes=", moving_upper)
	print("WATER_COVERAGE: areas=", covered, "; receded_wet=", receded_wet, "; exposed_seabed=", exposed_seabed)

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

func _check_water_palette() -> void:
	var image = await capture(0.0)
	var shallow = _mean(image, Rect2i(81 * 8, 35 * 8, 3 * 8, 6 * 8))
	var deep = _mean(image, Rect2i(113 * 8, 35 * 8, 4 * 8, 6 * 8))
	var pond = _mean(image, Rect2i(27 * 8, 26 * 8, 12 * 8, 8 * 8))
	check(shallow.r > deep.r + 0.04 and deep.b - deep.r > shallow.b - shallow.r + 0.035, "rounded shallows show their seabed beneath Jess's blue ocean body")
	# Sample just inside the banks and well away from the tree reflection.
	var shelf = _mean(image, Rect2i(44 * 8, 27 * 8, 2 * 8, 6 * 8))
	check(shelf.g > pond.g + 0.025 and shelf.r > pond.r + 0.025, "pond shallows lighten toward the bank")
	check(pond.g > pond.b + 0.03, "enclosed ponds retain a quieter green-grey palette")
	print("WATER_COLORS: shallow=", shallow, "; deep=", deep, "; pond=", pond, "; shelf=", shelf)

func _straight_coast(gradient: float) -> WorldData:
	var world = WorldData.new(128, 37)
	for cy in range(4):
		for cx in range(4):
			var chunk = WorldChunkData.new()
			chunk.elevation.resize(1024)
			for y in range(32):
				for x in range(32):
					var cell = cx * 32 + x
					var index = y * 32 + x
					if cell < 64:
						chunk.terrain[index] = WorldTypes.Tile.SAND
						chunk.elevation[index] = 3.0
					else:
						chunk.elevation[index] = -(0.5 + (cell - 64) * gradient)
			world.chunks[Vector2i(cx, cy)] = chunk
	return world

func _check_jess_shore() -> void:
	# Actual streamed meshes and the source's authored shoreline poses.
	renderer.scale = Vector2.ONE
	renderer.position = Vector2.ZERO
	renderer.bind_world(_straight_coast(0.8))
	renderer.water_reflections = false
	await settle()
	renderer.set_presentation_parameter("water_coverage_debug", true)
	var edges: Array[int] = []
	var frames: Array[Image] = []
	for frame in range(60):
		var image = await capture(frame / 24.0)
		frames.append(image)
		var edge = 544
		for x in range(496, 544):
			if image.get_pixel(x, 384).r > 0.99:
				edge = x
				break
		edges.append(edge)
	check(edges.max() > edges.min() and edges.max() - edges.min() <= 8,
		"Jess's authored waterline rises and falls inside a single terrain cell")
	var largest_step = 0
	for frame in range(1, edges.size()):
		largest_step = maxi(largest_step, absi(edges[frame] - edges[frame - 1]))
	check(largest_step <= 2, "shoreline poses move native pixels without whole-cell jumps")
	var receded_wet = 0
	for frame in range(1, frames.size()):
		for x in range(504, 516):
			var previous = frames[frame - 1].get_pixel(x, 384)
			var current = frames[frame].get_pixel(x, 384)
			receded_wet += int(previous.r > 0.99 and current.r < 0.01 and current.g > 0.99)
	check(receded_wet > 0, "retreating authored poses leave the recurrent wave footprint damp")
	check(frames[0].get_data() == (await capture(2.5)).get_data(), "the ten-pose shore loop repeats exactly")
	frames[20].save_png(directory.path_join("jess-shore-coverage.png"))
	renderer.set_presentation_parameter("water_coverage_debug", false)
	var styled = await capture(0.7)
	styled.save_png(directory.path_join("jess-sand-shore.png"))
	renderer.water_reflections = true
	await settle()
	print("WATER_JESS_SHORE: edges=", edges.min(), "..", edges.max(), "; largest_step=", largest_step, "; wet_retreats=", receded_wet)

func _check_calm_pool() -> void:
	var world = _straight_coast(0.1)
	for chunk: WorldChunkData in world.chunks.values():
		for index in range(1024):
			if chunk.terrain[index] == WorldTypes.Tile.WATER:
				chunk.water_bodies[index] = WorldTypes.WaterBody.POND
			else:
				chunk.terrain[index] = WorldTypes.Tile.MUD
				chunk.elevation[index] = 0.1
	renderer.bind_world(world)
	renderer.water_reflections = false
	await settle()
	var bank = Rect2i(488, 256, 48, 192)
	renderer.set_presentation_parameter("water_coverage_debug", true)
	var coverage = await capture(0.0)
	var steady = true
	for time in [0.3, 0.7, 1.25, 2.0, 2.5, 5.0, 239.9]:
		steady = steady and differences(coverage, await capture(time), bank) == 0
	check(steady, "pool shorelines and damp bank rims stay fixed throughout the animation cycle")
	renderer.set_presentation_parameter("water_coverage_debug", false)
	renderer.set_presentation_parameter("water_wave_debug", true)
	var no_foam = true
	for time in [0.0, 0.7, 1.25, 2.0]:
		var image = await capture(time)
		for y in range(bank.position.y, bank.end.y):
			for x in range(512, bank.end.x):
				no_foam = no_foam and image.get_pixel(x, y).r < 0.01
	check(no_foam, "sheltered pools have no breaking foam")
	renderer.set_presentation_parameter("water_wave_debug", false)
	var first = await capture(0.0)
	check(differences(first, await capture(1.25), Rect2i(528, 256, 160, 192)) > 100,
		"a fixed pool shoreline retains moving caustics and small glints")
	first.save_png(directory.path_join("calm-pool-shore.png"))
	renderer.water_reflections = true
	print("WATER_CALM_POOL: steady_shore=", steady, "; no_breaking_foam=", no_foam)

func _check_authored_banks() -> void:
	# Convex and concave tile corners, grass/mud faces and a four-chunk junction.
	# Source tiles carry warm faces and the ordinary water key. Their water
	# pixels must receive the full basin material, without a separate blue band.
	var world = _straight_coast(1.2)
	for coords in world.chunks:
		var chunk: WorldChunkData = world.chunks[coords]
		for y in range(32):
			for x in range(32):
				var pos: Vector2i = coords * 32 + Vector2i(x, y)
				var index = y * 32 + x
				var land = pos.x < (64 if pos.y >= 48 and pos.y < 64 else 56)
				var ground = WorldTypes.Tile.LAND if pos.y < 56 else WorldTypes.Tile.MUD
				chunk.terrain[index] = ground if land else WorldTypes.Tile.WATER
				chunk.elevation[index] = 3.0 if land else -2.0
	renderer.procedural_grass = false
	renderer.water_reflections = false
	renderer.bind_world(world)
	await settle()
	renderer.set_presentation_parameter("meadow_enabled", false)
	renderer.mud_detail_enabled = false
	renderer.environmental_animation = false
	renderer.water_effects = false
	var authored = await capture(0.0)
	renderer.water_effects = true
	var styled = await capture(0.0)
	authored.save_png(directory.path_join("authored-stepped-banks.png"))
	var area = Rect2i(432, 336, 104, 264)
	var water = renderer._visuals.water_color
	var bank_pixels = 0
	var protected = 0
	var changed = 0
	var edge_water: Array[Vector2i] = []
	var styled_water = 0
	var legacy_blue = 0
	var submerged = [Color8(94, 143, 121), Color8(54, 99, 101), Color8(42, 78, 79), Color8(39, 54, 68)]
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var color = authored.get_pixel(x, y)
			bank_pixels += int(color.r > color.g and color.g > color.b and color.r < 0.6 and color != Color8(108, 79, 64))
			legacy_blue += int(color in submerged)
			if color != water:
				protected += 1
				changed += int(styled.get_pixel(x, y) != color)
			else:
				for offset in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
					var next = Vector2i(x, y) + offset
					if authored.get_pixelv(next) != water:
						edge_water.append(Vector2i(x, y))
						styled_water += int(styled.get_pixel(x, y) != color)
						break
	check(bank_pixels > 50 and changed == 0 and edge_water.size() > 100 and styled_water > 50 and legacy_blue == 0, "warm source bank faces stay unchanged while adjacent water receives the ocean material without a baked blue outline")
	print("WATER_AUTHORED_BANKS: bank_pixels=", bank_pixels, "; protected_pixels=", protected, "; changed=", changed, "; edge_water=", edge_water.size(), "; legacy_blue=", legacy_blue)
	check(differences(authored, styled, Rect2i(400, 400, 24, 96)) == 0, "coast styling leaves inland grass unchanged")
	styled.save_png(directory.path_join("styled-stepped-banks.png"))
	for chunk: WorldChunkData in world.chunks.values():
		for index in range(1024):
			if chunk.terrain[index] == WorldTypes.Tile.WATER:
				chunk.water_bodies[index] = WorldTypes.WaterBody.POND
	renderer.bind_world(world)
	await settle()
	var pond = await capture(0.0)
	var local_palette = 0
	for point in edge_water:
		local_palette += int(pond.get_pixelv(point) != styled.get_pixelv(point))
	check(local_palette > 50, "water touches the bank with the local ocean or pond palette")
	pond.save_png(directory.path_join("pool-stepped-banks.png"))
	renderer.set_presentation_parameter("meadow_enabled", true)
	renderer.mud_detail_enabled = true
	renderer.environmental_animation = true

func _check_rim_steps() -> void:
	# At native size even the last texel of exposed soil is visible.
	# The straight bank sits across x=64 cells, above the profile join.
	renderer.scale = Vector2.ONE * WorldTypes.PIXELS_PER_UNIT
	renderer.position = Vector2(viewport.size) * 0.5 - Vector2(512, 352) * WorldTypes.PIXELS_PER_UNIT
	await settle()
	var smallest = 1000
	var largest = 0
	var tide = 0
	var peak = 0
	for phase in range(10):
		var mask = await capture(phase * .25)
		for y in range(272, 400):
			var width = 0
			var wash = 0
			for x in range(464,496):
				var pixel = mask.get_pixel(x,y)
				if pixel.b > .9:
					width += 1
					wash += int(pixel.r > .9)
			smallest = mini(smallest, width - wash)
			largest = maxi(largest, width)
			tide += wash
			peak = maxi(peak, wash)
	check(tide > 0 and smallest >= 1 and largest <= 4,
		"the last earth pixel stays exposed through every tide phase")
	print("WATER_RIM: dry_min=", smallest, "; width=", largest, "; peak_wash=", peak)
	renderer.scale = Vector2.ONE
	renderer.position = Vector2.ZERO
	await settle()

func _check_low_banks() -> void:
	# Same material on both sides of a profile join: only bank height changes.
	# The join crosses the shared mesh border; no shore-specific overlay is used.
	for material in [WorldTypes.Tile.LAND, WorldTypes.Tile.MUD]:
		var world = _straight_coast(0.3)
		for coords in world.chunks:
			var chunk: WorldChunkData = world.chunks[coords]
			for y in range(32):
				for x in range(32):
					var pos: Vector2i = coords * 32 + Vector2i(x, y)
					if pos.x < 64:
						chunk.terrain[y * 32 + x] = material
						chunk.elevation[y * 32 + x] = 0.25 if pos.y < 64 else 3.0
		renderer.bind_world(world)
		renderer.foliage_lighting = false
		renderer.water_reflections = false
		renderer.procedural_grass = false
		renderer.mud_detail_enabled = false
		await settle()
		renderer.set_presentation_parameter("meadow_enabled", false)
		renderer.water_effects = false
		var authored = await capture(0.0)
		renderer.water_effects = true
		var styled = await capture(3.0)
		styled.save_png(directory.path_join("low-to-raised-%s.png" % ("grass" if material == WorldTypes.Tile.LAND else "mud")))
		renderer.set_presentation_parameter("water_coverage_debug", true)
		var areas: Array[int] = []
		var low_receivers = 0
		var flooded_grass = 0
		var changed_grass = 0
		for frame in range(12):
			var mask = await capture(frame * 0.75)
			var covered = 0
			for y in range(256, 448):
				for x in range(488, 512):
					if authored.get_pixel(x, y) == renderer._visuals.water_color:
						continue
					var pixel = mask.get_pixel(x, y)
					if material == WorldTypes.Tile.LAND and authored.get_pixel(x, y).g > authored.get_pixel(x, y).r and authored.get_pixel(x, y).b < 0.3:
						flooded_grass += int(pixel != authored.get_pixel(x, y))
						changed_grass += int(styled.get_pixel(x, y) != authored.get_pixel(x, y))
					covered += int(pixel.r > 0.9 and pixel.b > 0.9)
					if frame == 0:
						low_receivers += int(pixel.b > 0.9)
			areas.append(covered)
		check(low_receivers > 128 and low_receivers < 768 and areas.max() - areas.min() >= 8, "low banks receive a small moving lap on their narrow exposed rim")
		check(flooded_grass == 0 and changed_grass == 0, "ordinary grass above the low bank remains dry at every sampled wave phase")
		await _check_rim_steps()
		renderer.set_presentation_parameter("water_coverage_debug", false)
		var protected = 0
		var changed = 0
		for y in range(560, 640):
			for x in range(488, 512):
				if authored.get_pixel(x, y) != renderer._visuals.water_color:
					protected += 1
					changed += int(authored.get_pixel(x, y) != styled.get_pixel(x, y))
		check(protected > 128 and changed == 0, "raised banks of the same material remain dry below the profile join")
		print("WATER_LOW_BANK: material=", material, "; receivers=", low_receivers, "; coverage=", areas.min(), "..", areas.max(), "; protected=", protected, "; changed=", changed)
		renderer.environmental_animation = true
		renderer.water_reflections = true
		renderer.mud_detail_enabled = true
		renderer.set_presentation_parameter("meadow_enabled", true)

func _check_seabed_field() -> void:
	# Opposing grassy/sandy shores share a flat submerged channel. Its middle
	# crosses both chunk seams and the saturated shoreline-distance belt.
	var world = _straight_coast(0.8)
	for coords: Vector2i in world.chunks:
		var chunk: WorldChunkData = world.chunks[coords]
		for index in range(1024):
			var x = coords.x * 32 + index % 32
			if x >= 110:
				chunk.terrain[index] = WorldTypes.Tile.LAND
				chunk.elevation[index] = 3.0
			elif x >= 64:
				chunk.elevation[index] = -4.0
	renderer.scale = Vector2.ONE
	renderer.position = Vector2.ZERO
	renderer.bind_world(world)
	await settle()
	renderer.set_presentation_parameter("water_bed_debug", true)
	var shallow = await capture(0.0)
	shallow.save_png(directory.path_join("channel-seabed.png"))
	var area = Rect2i(70 * 8, 32 * 8, 35 * 8, 24 * 8)
	var same = true
	var reference = shallow.get_pixel(area.position.x, area.position.y)
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			same = same and shallow.get_pixel(x, y) == reference
	check(same and reference.r > 0.99 and reference.g < 0.01 and reference.b < 0.01, "a flat shallow channel stays sand across different banks, distance limits and chunk seams")
	check(differences(shallow, await capture(17.5), area) == 0, "seabed tile geometry stays stationary beneath animated waves")
	for chunk: WorldChunkData in world.chunks.values():
		for index in range(1024):
			if chunk.terrain[index] == WorldTypes.Tile.WATER:
				continue
			chunk.terrain[index] = WorldTypes.Tile.LAND if chunk.terrain[index] == WorldTypes.Tile.SAND else WorldTypes.Tile.SAND
	renderer.bind_world(world)
	await settle()
	renderer.set_presentation_parameter("water_bed_debug", true)
	check(differences(shallow, await capture(0.0), area) == 0, "changing dry shore materials cannot recolour the underwater sediment field")
	for chunk: WorldChunkData in world.chunks.values():
		for index in range(1024):
			if chunk.terrain[index] == WorldTypes.Tile.WATER:
				chunk.elevation[index] = -48.0
	renderer.bind_world(world)
	await settle()
	renderer.set_presentation_parameter("water_bed_debug", true)
	var deeper = await capture(0.0)
	var mean = _mean(deeper, area)
	check(mean.b > 0.99 and mean.r < 0.01, "deepening the same channel selects a discrete stone bed without changing the coast")
	renderer.set_presentation_parameter("water_bed_debug", false)
	(await capture(10.0)).save_png(directory.path_join("channel-depth-water.png"))
	print("WATER_SEABED: shallow=", reference, "; deeper=", mean)
	# A shallow rectangle crosses a four-chunk junction. Its material outline
	# must have rounded tile corners and stay fixed underneath moving patterns.
	var patch = Rect2i(88, 56, 16, 16)
	for coords: Vector2i in world.chunks:
		var chunk: WorldChunkData = world.chunks[coords]
		for index in range(1024):
			var cell = coords * 32 + Vector2i(index % 32, index / 32)
			if patch.has_point(cell):
				chunk.elevation[index] = -2.0
	renderer.bind_world(world)
	await settle()
	renderer.set_presentation_parameter("water_bed_debug", true)
	var rounded = await capture(0.0)
	rounded.save_png(directory.path_join("rounded-seabed.png"))
	var bed_area = Rect2i((patch.position - Vector2i.ONE * 2) * 8, (patch.size + Vector2i.ONE * 4) * 8)
	var discrete = true
	for y in range(bed_area.position.y, bed_area.end.y):
		for x in range(bed_area.position.x, bed_area.end.x):
			var pixel = rounded.get_pixel(x, y)
			discrete = discrete and pixel in [Color.RED, Color.GREEN, Color.BLUE]
	var tile_shapes = true
	var mixed_tiles = 0
	var atlas = renderer._visuals.seabed_atlas.get_image()
	var colors = [Color.RED, Color.GREEN, Color.BLUE]
	for y in range(bed_area.position.y + 4, bed_area.end.y - 8, 8):
		for x in range(bed_area.position.x + 4, bed_area.end.x - 8, 8):
			var a = colors.find(rounded.get_pixel(x, y))
			var b = colors.find(rounded.get_pixel(x + 7, y))
			var c = colors.find(rounded.get_pixel(x, y + 7))
			var d = colors.find(rounded.get_pixel(x + 7, y + 7))
			if mini(mini(a, b), mini(c, d)) < 0:
				tile_shapes = false
				continue
			var key = SeabedTiles.key(a, b, c, d)
			mixed_tiles += int(a != b or a != c or a != d)
			for py in range(8):
				for px in range(8):
					var side = WorldTypes.CELL_PIXELS
					var texel = Vector2i(key % SeabedTiles.ATLAS_COLUMNS, key / SeabedTiles.ATLAS_COLUMNS) * side
					texel += Vector2i(px,py) * int(WorldTypes.PIXELS_PER_UNIT) + Vector2i.ONE
					var material = roundi(atlas.get_pixelv(texel).r * 2.0)
					tile_shapes = tile_shapes and rounded.get_pixel(x + px, y + py) == colors[material]
	check(discrete and tile_shapes and mixed_tiles > 4 and rounded.get_pixelv(patch.get_center() * 8) == Color.RED,
		"a filtered shallow patch retains rounded native tiles and broad depth transitions across a four-chunk junction")
	check(differences(rounded, await capture(17.5), bed_area) == 0, "rounded seabed outlines stay fixed while waves animate")
	renderer.refresh()
	await settle()
	check(differences(rounded, await capture(0.0), bed_area) == 0, "rounded seabed pixels survive chunk rebuilding")
	renderer.set_presentation_parameter("water_bed_debug", false)
	var styled = await capture(0.0)
	var saved_lighting = renderer.foliage_lighting
	var saved_colour = renderer.sun_color
	var saved_energy = renderer.sun_energy
	renderer.set_presentation_parameter("water_bed_debug", true)
	renderer.foliage_lighting = true
	renderer.sun_color = Color("ffbb77")
	renderer.sun_energy = 0.25
	check(differences(rounded, await capture(0.0), bed_area) == 0,
		"diagnostic material IDs stay exact under coloured, dim sunlight")
	renderer.foliage_lighting = saved_lighting
	renderer.sun_color = saved_colour
	renderer.sun_energy = saved_energy
	renderer.set_presentation_parameter("water_bed_debug", false)
	check(styled.get_data() == (await capture(0.0)).get_data(),
		"disabling diagnostics restores every ordinary water pixel")

func _check_large_pool() -> void:
	# Reproduce the reported patchwork lake: a complete basin covers several
	# chunks and extends beyond the coarse feature-ID footprint. Feed it through
	# the real native compositor and storage assembler before drawing.
	var context = TerrainGenerationContext.new(128, 42, TerrainGenerationProfile.new())
	for y in range(4, 124):
		for x in range(4, 124):
			if pow((x - 64.0) / 40.0, 2) + pow((y - 64.0) / 50.0, 2) >= 1.0:
				context.land[y * 128 + x] = 1
	var source = WorldData.new(128, 42)
	TerrainDecorationPipeline.new()._materialize(source, context)
	var heights = PackedFloat32Array()
	heights.resize(128 * 128)
	for cell in range(heights.size()):
		heights[cell] = 3.0 if context.land[cell] != 0 else -3.0
	var identities = PackedInt32Array()
	identities.resize(heights.size())
	for y in range(32, 96):
		for x in range(48, 80):
			identities[y * 128 + x] = 7
	var bounds = Rect2i(0, 0, 128, 128)
	var composed = TerrainKernel.new().compose_island_grid(Vector2i.ZERO, bounds.size, heights, identities, bounds, 7, heights, context.ocean_water())
	var world = WorldData.new(128, 42)
	world.chunks.assign(TerrainRegionAssembler.from_heights(bounds, composed.heights))
	TerrainRegionAssembler.copy_island(world.chunks, {"chunks": source.chunks}, {"bounds": bounds, "code": 7}, bounds, composed.features)
	renderer.scale = Vector2.ONE * 0.6
	renderer.position = Vector2(480, 336) - Vector2(512, 512) * 0.6
	renderer.bind_world(world)
	await settle()
	renderer.set_presentation_parameter("water_coast_debug", true)
	var debug = await capture(10.0)
	var checked = 0
	var correct = true
	for y in range(32, 96):
		for x in range(36, 92):
			var pixel = debug.get_pixelv(Vector2i(renderer.position + (Vector2(x, y) * 8.0 + Vector2(4, 4)) * renderer.scale))
			correct = correct and pixel.b > 0.99 and pixel.r < 0.01 and pixel.g < 0.01
			checked += 1
	check(correct, "a large pool retains pond styling across every chunk and coarse-ID boundary")
	debug.save_png(directory.path_join("large-pool-identity.png"))
	renderer.set_presentation_parameter("water_coast_debug", false)
	(await capture(10.0)).save_png(directory.path_join("large-pool.png"))
	print("WATER_LARGE_POOL: verified_pixels=", checked)

func _check_rebase(world: WorldData) -> void:
	# Reuse the known shoreline in an unbounded address space, so this compares
	# actual waves and reflected objects rather than an inland camera position.
	world.map_size = 0
	renderer.scale = Vector2.ONE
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
				chunk.terrain[index] = WorldTypes.Tile.SAND if sand else WorldTypes.Tile.LAND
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
