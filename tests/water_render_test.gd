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
	_check_texture_budget()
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
	await _check_coastal_dynamics()
	await _check_authored_banks()
	await _check_low_banks()
	await _check_seabed_field()
	await _check_large_pool()
	await _check_rebase(world)
	print("WATER_RENDER_RESULT: ", "PASS" if failures == 0 else "FAIL", "; reflected_pixels=", changed, "; ", directory)
	quit(0 if failures == 0 else 1)

func _check_texture_budget() -> void:
	# Compatibility canvas reserves seven texture units plus the built-in atlas.
	# Exceeding the remaining eight silently aliases terrain data on the target Mac.
	var samplers = 0
	for uniform in renderer._atlas_material.shader.get_shader_uniform_list():
		samplers += int(uniform.type == TYPE_OBJECT)
	check(samplers > 0 and samplers <= 8, "canvas water and terrain fit the target Mac's texture-unit budget")
	var packed = WaterVisuals.pattern_texture().get_image()
	var caustics = WaterVisuals.CAUSTICS.get_image()
	var highlights = WaterVisuals.HIGHLIGHTS.get_image()
	check(packed.get_format() == Image.FORMAT_RG8 and packed.get_size() == caustics.get_size(), "shared wave masks use a bounded two-channel texture")
	caustics.convert(Image.FORMAT_RGBA8)
	highlights.convert(Image.FORMAT_RGBA8)
	var data = packed.get_data()
	var base = caustics.get_data()
	var bright = highlights.get_data()
	var identical = true
	for index in range(data.size() / 2):
		identical = identical and data[index * 2] == base[index * 4 + 3] and data[index * 2 + 1] == bright[index * 4 + 3]
	check(identical, "packing preserves every authored caustic and highlight mask byte")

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
			if dry.has(color) and Rect2i(74 * 8, 32 * 8, 4, 3 * 8).has_point(Vector2i(x, y)):
				inland_dry += 1
				affected_inland += int(first.get_pixel(x, y) != second.get_pixel(x, y))
				improved_grain += int(authored.get_pixel(x, y) != first.get_pixel(x, y))
			if first.get_pixel(x, y) != second.get_pixel(x, y):
				var cell_y = (y + 0.5) / 8.0
				var coast = (76.0 + sin(cell_y * 0.075) * 5.0 + sin(cell_y * 0.19) * 2.0) * 8.0
				moving_lower += int(dry.has(color) and coast - x < 16.0)
				moving_upper += int(dry.has(color) and coast - x >= 16.0)
	check(moving_lower > 20 and moving_upper > 20, "swash covers lower and upper parts of one uniformly authored sand material")
	check(inland_dry > 20 and affected_inland == 0, "inland sand grain stays stationary and dry outside the wave's reach")
	check(improved_grain > 20, "the sand surface replaces the short spot repeat with finer world-space grain")
	var sand = dry
	# Inspect coverage independently of color: a tint-only treatment cannot pass
	# this check. The actual production shader exposes its water/wet/bed masks.
	renderer._set_environment_parameter("water_coverage_debug", true)
	var covered = []
	var masks: Array[Image] = []
	var receded_wet = 0
	var exposed_seabed = 0
	var binary = true
	for frame in range(12):
		var mask = await capture(frame * 0.5)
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
	check(covered.max() - covered.min() > 100, "waves cover and uncover a measurable area of beach")
	check(receded_wet > 20, "receding waves leave wet sand behind their moving edge")
	check(exposed_seabed > 20, "backwash uncovers the shallow sandy fringe beyond the old painted waterline")
	masks[3].save_png(directory.path_join("shore-coverage.png"))
	# Both renderers must use the same shoreline, including banks on chunk seams.
	renderer.volumetric_foliage = false
	await settle()
	var fallback = await capture(1.5)
	var mismatch = 0
	for y in range(30 * 8, 42 * 8):
		for x in range(70 * 8, 84 * 8):
			if sand.has(authored.get_pixel(x, y).to_rgba32()):
				mismatch += int(fallback.get_pixel(x, y) != masks[3].get_pixel(x, y))
	check(mismatch == 0, "spatial and fallback renderers agree on every beach coverage pixel")
	renderer._set_environment_parameter("water_coverage_debug", false)
	renderer.volumetric_foliage = true
	await settle()
	(await capture(2.8)).save_png(directory.path_join("sand-submerged.png"))
	(await capture(4.5)).save_png(directory.path_join("sand-receded.png"))
	print("WATER_SAND: lower_changes=", moving_lower, "; upper_changes=", moving_upper)
	print("WATER_COVERAGE: areas=", covered, "; receded_wet=", receded_wet, "; exposed_seabed=", exposed_seabed, "; fallback_mismatches=", mismatch)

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

func _check_coastal_dynamics() -> void:
	# Control wind energy and foam texture, not the wave implementation. Inspect
	# the production shader through the real streamed meshes and both viewports.
	var constant = Image.create(1, 1, false, Image.FORMAT_RGBA8)
	constant.fill(Color(0.6, 0.6, 0.9, 0.9))
	var steady = ImageTexture.create_from_image(constant)
	renderer.scale = Vector2.ONE
	renderer.position = Vector2.ZERO
	renderer.bind_world(_straight_coast(0.8))
	await settle()
	renderer._set_environment_parameter("water_noise", steady)
	renderer.water_reflections = false
	var transition = await capture(0.0)
	transition.save_png(directory.path_join("sand-to-deep-water.png"))
	# Compare visible seabed, excluding passing foam/shoulders which can rightly
	# change colour over these strips. Average the original sand grain as well.
	var bank_sum = Vector3.ZERO
	var fringe_sum = Vector3.ZERO
	var samples = 0
	for sample_time in [0.0, 4.0, 8.0]:
		var surface = await capture(sample_time)
		renderer._set_environment_parameter("water_wave_debug", true)
		var crests = await capture(sample_time)
		renderer._set_environment_parameter("water_wave_debug", false)
		for y in range(288, 416):
			var clear_bed = true
			for x in range(508, 516):
				var crest = crests.get_pixel(x, y)
				clear_bed = clear_bed and crest.r == 0.0 and crest.g == 0.0 and crest.b > 0.5
			if not clear_bed:
				continue
			for x in range(4):
				var left = surface.get_pixel(508 + x, y)
				var right = surface.get_pixel(512 + x, y)
				bank_sum += Vector3(left.r, left.g, left.b)
				fringe_sum += Vector3(right.r, right.g, right.b)
				samples += 1
	check(samples > 128, "the waterline continuity check includes enough visible submerged sand")
	bank_sum /= maxi(1, samples)
	fringe_sum /= maxi(1, samples)
	var bank = Color(bank_sum.x, bank_sum.y, bank_sum.z)
	var fringe = Color(fringe_sum.x, fringe_sum.y, fringe_sum.z)
	var boundary_gap = Vector3(bank.r - fringe.r, bank.g - fringe.g, bank.b - fringe.b).length()
	check(boundary_gap < 0.055, "the sandy seabed continues across the painted waterline without a color seam")
	var offshore_color = _mean(transition, Rect2i(704, 288, 24, 128))
	check(bank.r > offshore_color.r + 0.10 and offshore_color.b - offshore_color.r > fringe.b - fringe.r + 0.10, "seabed colour is progressively absorbed into blue water with depth")
	print("WATER_TRANSITION: bank=", bank, "; fringe=", fringe, "; boundary_gap=", boundary_gap, "; samples=", samples, "; offshore=", offshore_color)
	renderer.water_reflections = true
	renderer._set_environment_parameter("water_dynamics_debug", true)
	var runups: Array[float] = []
	var flows: Array[float] = []
	var arrival = -1
	var peak = 0
	for frame in range(96):
		var pixel = (await capture(frame * 0.125)).get_pixel(513, 384)
		runups.append(pixel.r * 32.0)
		flows.append((pixel.g - 0.5) * 128.0)
		if arrival < 0 and flows.back() > 6.0:
			arrival = frame
		if runups.back() > runups[peak]:
			peak = frame
	var end = peak
	while end < runups.size() - 1 and runups[end] > 0.5:
		end += 1
	check(arrival >= 0 and peak > arrival, "the arriving wave launches the beach sheet")
	check(runups[peak] > 12.0 and flows.max() > 20.0, "an exposed coast gets a substantial fast initial surge")
	check((peak - arrival) * 0.125 < 2.0 and (end - peak) > (peak - arrival) * 2, "uprush stops quickly and takes longer to drain back")
	check(flows.min() < -4.0 and absf(flows.min()) < flows.max(), "backwash reverses direction with less speed than the incoming surge")
	if arrival >= 0 and peak > arrival + 3:
		check(flows[arrival + 1] > flows[peak - 1] + 8.0, "the uphill surge decelerates before reaching its highest point")
	if end > peak + 6:
		check(flows[peak + 2] > flows[end - 2] + 3.0, "the returning sheet accelerates seaward after turning")
	FileAccess.open(directory.path_join("swash-trajectory.json"), FileAccess.WRITE).store_string(JSON.stringify({"step_seconds": 0.125, "runup_pixels": runups, "flow_pixels_per_second": flows}))
	renderer._set_environment_parameter("water_dynamics_debug", false)
	renderer._set_environment_parameter("water_wave_debug", true)
	if arrival >= 0:
		var area = Rect2i(488, 381, 56, 7)
		var before = await capture(arrival * 0.125 - 0.6)
		var after = await capture(arrival * 0.125 + 0.35)
		var offshore = _crest(before, area)
		var inland = _crest(after, area)
		before.save_png(directory.path_join("arrival-before.png"))
		after.save_png(directory.path_join("arrival-after.png"))
		check(offshore.y > 2.0 and inland.y > 2.0 and offshore.x > inland.x + 4.0, "one visible crest crosses the waterline into the beach surge")
		print("WATER_ARRIVAL: offshore=", offshore, "; inland=", inland)
	renderer._set_environment_parameter("water_wave_debug", false)
	renderer._set_environment_parameter("water_coverage_debug", true)
	# A rounded corner changing its flood state must move the rendered outline
	# through native pixels, rather than replacing an eight-pixel strip at once.
	var previous_edge = -1
	var largest_step = 0
	var first_edge = -1
	for frame in range(61):
		var flood = await capture(arrival * 0.125 + frame / 60.0)
		var edge = 544
		for x in range(472, 544):
			if flood.get_pixel(x, 384).r > 0.99:
				edge = x
				break
		if first_edge < 0:
			first_edge = edge
		if previous_edge >= 0:
			largest_step = maxi(largest_step, absi(edge - previous_edge))
		previous_edge = edge
	check(first_edge - previous_edge > 8 and largest_step <= 3, "rounded beach wash advances in small crisp pixel steps, without whole-tile popping")
	print("WATER_TILE_MOTION: advance=", first_edge - previous_edge, "; largest_frame_step=", largest_step)
	# One strong crest followed by weak sets: the weak waves cannot re-wet the
	# upper footprint. This exercises evaporation, not a perpetually wet coast.
	var pulse = Image.create(512, 1, false, Image.FORMAT_RGBA8)
	var launch_u = 512.0 / 2048.0 + 37.0 / 256.0 - arrival * 0.125 / 240.0
	for x in range(512):
		var strong = absf((x + 0.5) / 512.0 - launch_u) < 0.008
		pulse.set_pixel(x, 0, Color(0.6, 0.6, 0.9 if strong else 0.05, 0.9))
	renderer._set_environment_parameter("water_noise", ImageTexture.create_from_image(pulse))
	var highest = await capture(peak * 0.125)
	var wet_footprint = PackedInt32Array()
	for x in range(480, 508):
		if highest.get_pixel(x, 384).g > 0.99:
			wet_footprint.append(x)
	var retained_wet = 0
	var rollover_wet = 0
	for frame in range(24):
		var edge = await capture(frame * 0.5)
		check(edge.get_pixel(514, 384).r > 0.99, "retreat never invents a dry sand extension beyond the coast")
		if frame in [18, 22]:
			var count = 0
			for x in wet_footprint:
				count += int(edge.get_pixel(x, 384).g > 0.99)
			if frame == 18:
				retained_wet = count
				edge.save_png(directory.path_join("drying-footprint.png"))
			else:
				rollover_wet = count
	check(wet_footprint.size() > 10 and retained_wet >= wet_footprint.size() - 2, "backwash leaves the highest wetted footprint in place while its colour fades")
	check(rollover_wet >= wet_footprint.size() - 2, "the next wave cycle retains the previous crest's damp footprint")
	var lingering = await capture(20.0)
	var evaporated = await capture(36.0)
	var upper = wet_footprint.slice(0, wet_footprint.size() / 3)
	var damp_upper = 0
	var dry_upper = 0
	for x in upper:
		damp_upper += int(lingering.get_pixel(x, 384).g > 0.99)
		dry_upper += int(evaporated.get_pixel(x, 384).g < 0.01)
	check(upper.size() >= 4 and damp_upper == upper.size() and dry_upper == upper.size(), "upper sand remains damp across several swells and eventually dries during a lull")
	lingering.save_png(directory.path_join("sand-damp-after-20-seconds.png"))
	evaporated.save_png(directory.path_join("sand-dry-after-lull.png"))
	print("WATER_DRYING: peak_cells=", wet_footprint.size(), "; retained=", retained_wet, "; rollover=", rollover_wet, "; upper_damp_at_20=", damp_upper, "; upper_dry_at_36=", dry_upper)
	renderer._set_environment_parameter("water_coverage_debug", false)
	renderer.bind_world(_straight_coast(2.4))
	await settle()
	renderer._set_environment_parameter("water_noise", steady)
	renderer._set_environment_parameter("water_dynamics_debug", true)
	var steep = (await capture(2.0)).get_pixel(512, 384)
	check(steep.b > 0.5, "a steep shallow shore can still break strongly")
	renderer._set_environment_parameter("water_dynamics_debug", false)
	# Mixed banks must not turn seabed transmission on at a material threshold.
	# The same steep coast, clock and noise isolate that visible colour change.
	renderer.water_reflections = false
	var bank_colors: Array[Color] = []
	for influence in [0.64, 0.68]:
		var coast = Image.create(1, 1, false, Image.FORMAT_RGBA8)
		coast.fill(Color(1.0, 0.5, 0.9, influence))
		renderer._set_environment_parameter("water_coast", ImageTexture.create_from_image(coast))
		bank_colors.append(_mean(await capture(0.0), Rect2i(520, 320, 4, 64)))
	var patch_jump = Vector3(bank_colors[0].r - bank_colors[1].r, bank_colors[0].g - bank_colors[1].g, bank_colors[0].b - bank_colors[1].b).length()
	check(patch_jump < 0.025, "mixed sandy banks blend continuously instead of switching whole colour patches")
	renderer.water_reflections = true
	renderer._set_environment_parameter("water_noise", WaterVisuals.noise_texture())
	print("WATER_BANK_BLEND: patch_jump=", patch_jump)
	print("WATER_DYNAMICS: runup=", runups[peak], "; arrival_s=", arrival * 0.125, "; peak_s=", peak * 0.125, "; end_s=", end * 0.125, "; flow=", flows.min(), "..", flows.max(), "; steep_breaking=", steep.b)

func _check_authored_banks() -> void:
	# Convex and concave tile corners, grass/mud faces and a four-chunk junction.
	# Water styling must not replace their authored height, palette or silhouette.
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
	renderer._set_environment_parameter("meadow_enabled", false)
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
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var color = authored.get_pixel(x, y)
			bank_pixels += int(color.r > color.g and color.g > color.b and color.r < 0.6 and color != Color8(108, 79, 64))
			if color != water:
				protected += 1
				changed += int(styled.get_pixel(x, y) != color)
	check(bank_pixels > 50 and changed == 0, "water styling preserves every authored bank face and rounded block corner in grass and mud")
	print("WATER_AUTHORED_BANKS: bank_pixels=", bank_pixels, "; protected_pixels=", protected, "; changed=", changed)
	check(differences(authored, styled, Rect2i(400, 400, 24, 96)) == 0, "coast styling leaves inland grass unchanged")
	styled.save_png(directory.path_join("styled-stepped-banks.png"))
	renderer.volumetric_foliage = false
	await settle()
	var fallback = await capture(0.0)
	fallback.save_png(directory.path_join("styled-stepped-banks-fallback.png"))
	var mismatch = differences(styled, fallback, area)
	var maximum_error = 0.0
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var a = styled.get_pixel(x, y)
			var b = fallback.get_pixel(x, y)
			maximum_error = maxf(maximum_error, maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b))))
	# Spatial palette conversion and the canvas pass can round smooth water
	# tones to opposite bytes. An edge/material disagreement is much larger.
	check(maximum_error <= 1.01 / 255.0, "both render paths retain authored banks and agree on water colour within one colour byte")
	print("WATER_AUTHORED_BANKS: fallback_mismatches=", mismatch, "; maximum_error=", maximum_error)
	renderer.volumetric_foliage = true
	await settle()
	renderer._set_environment_parameter("meadow_enabled", true)
	renderer.mud_detail_enabled = true
	renderer.environmental_animation = true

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
		renderer._set_environment_parameter("meadow_enabled", false)
		renderer.water_effects = false
		var authored = await capture(0.0)
		renderer.water_effects = true
		var styled = await capture(3.0)
		styled.save_png(directory.path_join("low-to-raised-%s.png" % ("grass" if material == WorldTypes.Tile.LAND else "mud")))
		renderer._set_environment_parameter("water_coverage_debug", true)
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
					if material == WorldTypes.Tile.LAND and authored.get_pixel(x, y).g > authored.get_pixel(x, y).r:
						flooded_grass += int(pixel != authored.get_pixel(x, y))
						changed_grass += int(styled.get_pixel(x, y) != authored.get_pixel(x, y))
					covered += int(pixel.r > 0.9 and pixel.b > 0.9)
					if frame == 0:
						low_receivers += int(pixel.b > 0.9)
			areas.append(covered)
		check(low_receivers > 128 and low_receivers < 768 and areas.max() - areas.min() >= 8, "low banks receive a small moving lap on their narrow exposed rim")
		check(flooded_grass == 0 and changed_grass == 0, "ordinary grass above the low bank remains dry at every sampled wave phase")
		renderer._set_environment_parameter("water_coverage_debug", false)
		renderer._set_environment_parameter("water_dynamics_debug", true)
		var dynamics = await capture(2.25)
		var runup = 0.0
		for y in range(256, 448):
			for x in range(488, 512):
				var pixel = dynamics.get_pixel(x, y)
				if pixel != authored.get_pixel(x, y) and authored.get_pixel(x, y) != renderer._visuals.water_color:
					runup = maxf(runup, pixel.r * 32.0)
		check(runup <= 1.5 + 32.0 / 255.0, "bare grass/mud rims cannot acquire the beach's long swash")
		renderer._set_environment_parameter("water_dynamics_debug", false)
		var protected = 0
		var changed = 0
		for y in range(560, 640):
			for x in range(488, 512):
				if authored.get_pixel(x, y) != renderer._visuals.water_color:
					protected += 1
					changed += int(authored.get_pixel(x, y) != styled.get_pixel(x, y))
		check(protected > 128 and changed == 0, "raised banks of the same material remain dry below the profile join")
		# Canvas grass has authored wind poses; the 3D path has a meadow. Compare
		# static native pixels here, while moving bank coverage is checked above.
		renderer.environmental_animation = false
		styled = await capture(0.0)
		renderer.volumetric_foliage = false
		await settle()
		var fallback = await capture(0.0)
		var maximum_error = 0.0
		for y in range(256, 640):
			for x in range(480, 528):
				var a = styled.get_pixel(x, y)
				var b = fallback.get_pixel(x, y)
				maximum_error = maxf(maximum_error, maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b))))
		check(maximum_error <= 1.01 / 255.0, "both render paths agree at low/raised joins across a four-chunk junction")
		print("WATER_LOW_BANK: material=", material, "; receivers=", low_receivers, "; coverage=", areas.min(), "..", areas.max(), "; protected=", protected, "; changed=", changed, "; fallback_error=", maximum_error)
		renderer.volumetric_foliage = true
		await settle()
		renderer.environmental_animation = true
		renderer.water_reflections = true
		renderer.mud_detail_enabled = true
		renderer._set_environment_parameter("meadow_enabled", true)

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
	renderer._set_environment_parameter("water_bed_debug", true)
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
	renderer._set_environment_parameter("water_bed_debug", true)
	check(differences(shallow, await capture(0.0), area) == 0, "changing dry shore materials cannot recolour the underwater sediment field")
	for chunk: WorldChunkData in world.chunks.values():
		for index in range(1024):
			if chunk.terrain[index] == WorldTypes.Tile.WATER:
				chunk.elevation[index] = -48.0
	renderer.bind_world(world)
	await settle()
	renderer._set_environment_parameter("water_bed_debug", true)
	var deeper = await capture(0.0)
	var mean = _mean(deeper, area)
	check(mean.b > 0.99 and mean.r < 0.01, "deepening the same channel selects a discrete stone bed without changing the coast")
	renderer._set_environment_parameter("water_bed_debug", false)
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
	renderer._set_environment_parameter("water_bed_debug", true)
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
					var material = roundi(atlas.get_pixel(key % 9 * 8 + px, key / 9 * 8 + py).r * 2.0)
					tile_shapes = tile_shapes and rounded.get_pixel(x + px, y + py) == colors[material]
	check(discrete and tile_shapes and mixed_tiles > 4 and rounded.get_pixelv(patch.get_center() * 8) == Color.RED,
		"a filtered shallow patch retains rounded native tiles and broad depth transitions across a four-chunk junction")
	check(differences(rounded, await capture(17.5), bed_area) == 0, "rounded seabed outlines stay fixed while waves animate")
	renderer.volumetric_foliage = false
	await settle()
	check(differences(rounded, await capture(0.0), bed_area) == 0, "both render paths select identical rounded seabed pixels")
	renderer.volumetric_foliage = true
	await settle()
	renderer.refresh()
	await settle()
	check(differences(rounded, await capture(0.0), bed_area) == 0, "rounded seabed pixels survive chunk rebuilding")
	renderer._set_environment_parameter("water_bed_debug", false)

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
	TerrainRegionAssembler.copy_island(world.chunks, {"world": source, "heights": heights}, {"bounds": bounds, "code": 7}, bounds, composed.features)
	renderer.scale = Vector2.ONE * 0.6
	renderer.position = Vector2(480, 336) - Vector2(512, 512) * 0.6
	renderer.bind_world(world)
	await settle()
	renderer._set_environment_parameter("water_coast_debug", true)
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
	renderer._set_environment_parameter("water_coast_debug", false)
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
