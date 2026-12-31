extends SceneTree

var failures = 0
var view: SubViewport
var renderer: WorldRenderer
var directory = "res://builds/validation/landscape_overview_test"

func _initialize() -> void: call_deferred("_run")
func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("LANDSCAPE_OVERVIEW: " + message)

func settle(name: String) -> void:
	var deadline = Time.get_ticks_msec() + 90000
	var update_at = Time.get_ticks_msec() + 5000
	while not renderer.is_idle() and Time.get_ticks_msec() < deadline:
		await process_frame
		if Time.get_ticks_msec() >= update_at:
			print("OVERVIEW_WAIT ", name, " ", JSON.stringify(renderer.stats()))
			update_at += 5000
	check(renderer.is_idle(), "settled " + name)
	for i in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	check(view.get_texture().get_image().save_png(directory.path_join(name + ".png")) == OK, "native capture " + name)

func show_width(cells: int, focus: Vector2i) -> void:
	var zoom = float(view.size.x) / (cells * WorldTypes.CELL_SIZE)
	renderer.scale = Vector2.ONE * zoom
	renderer.position = Vector2(view.size) * 0.5 - Vector2(focus - renderer.cell_origin) * WorldTypes.CELL_SIZE * zoom
	renderer._update_visible_chunks()

func _run() -> void:
	_check_snapshot_reuse()
	_check_staged_uploads()
	await _check_warm_handoff()
	_check_distant_fields()
	if not OS.get_cmdline_user_args().is_empty(): directory = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(directory)
	view = SubViewport.new()
	view.size = Vector2i(1280, 800)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.environment.enabled = false # This fixture explicitly exercises manual solar controls.
	renderer.environmental_animation = false
	renderer.cloud_shadows = false
	view.add_child(renderer)
	renderer.set_animation_time(0.0)
	var fixture = IslandFixture.woodland_coast()
	renderer.bind_world(fixture.world)
	var records = []
	# At width 600 the visible ocean alone fits stride one. Including the
	# rest of the island needs stride two, which must still report ready.
	for width in [300, 500, 600, 1000]:
		show_width(width, Vector2i(212, 217) if width == 600 else Vector2i(187, 210))
		await settle("island-%d" % width)
		var rect = renderer.visible_cell_rect()
		check(absi(rect.size.x - width) <= 1, "requested width is in logical cells")
		if width >= 500:
			check(renderer.overview_active and renderer.interest.terrain.is_empty(), "overview stops full terrain demand")
			check(renderer._foliage_pass.viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED, "full 3D rendering is disabled")
			var samples: Vector2i = renderer._overview.stats().samples
			check(samples.x <= 768 and samples.y <= 528, "overview texture is bounded by screen coverage")
		records.append({"name": "island-%d" % width, "width_cells": rect.size.x, "stats": renderer.stats()})
	var builds = renderer._overview.builds
	var pigments = renderer._overview._display.texture.get_image().get_data()
	show_width(1000, Vector2i(189, 210))
	await settle("small-pan")
	check(renderer._overview.builds == builds and renderer._overview._display.texture.get_image().get_data() == pigments,
		"small pans reuse the same world-aligned field")
	renderer.sun_color = Color("ffd49a")
	renderer.sun_energy = 0.5
	renderer.sun_slope = Vector2(0.8, -0.2)
	await settle("warm-side")
	check(renderer._overview.builds == builds, "light changes update the shader without a geographic rebuild")
	renderer.sun_energy = 0.0
	renderer.ambient_fill = 0.0
	await settle("no-light")
	var dark = view.get_texture().get_image()
	check(dark.get_pixel(640, 400).r < 0.01, "sun and ambient controls apply to the overview")
	renderer.sun_color = Color.WHITE
	renderer.sun_energy = 1.0
	renderer.ambient_fill = 1.0
	renderer.sun_slope = Vector2(-0.7, -0.8)
	var changed_root = Vector2i.ZERO
	for coords in fixture.world.chunks:
		for local in fixture.world.chunks[coords].objects:
			if fixture.world.chunks[coords].objects[local] == WorldTypes.Tile.TREE:
				changed_root = coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)
				break
		if changed_root != Vector2i.ZERO: break
	var before_edit = renderer._overview._display.texture.get_image().get_data()
	var edit_builds = renderer._overview.builds
	fixture.world.set_cell(changed_root.x, changed_root.y, WorldTypes.Layer.PLANT, -1)
	await settle("edited-tree")
	check(renderer._overview.builds == edit_builds + 1 and renderer._overview._display.texture.get_image().get_data() != before_edit,
		"loaded tree edits invalidate the summary and alter its canopy coverage")
	fixture.world.set_cell(changed_root.x, changed_root.y, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
	var profile = TerrainGenerationProfile.new()
	var ocean = WorldData.new(0, 99)
	ocean.generation_info = {"version": TerrainGenerationProfile.VERSION, "profile": profile.snapshot(),
		"start": [0, 0], "streaming": true}
	ocean.pages = RegionFixture.new(99)
	renderer.bind_world(ocean)
	for width in [3000, 10000]:
		show_width(width, Vector2i.ZERO)
		var coverage_at = Time.get_ticks_msec()
		while not renderer._overview.has_coverage(renderer.visible_cell_rect()) and Time.get_ticks_msec()-coverage_at < 30000: await process_frame
		check(renderer._overview.has_coverage(renderer.visible_cell_rect()),"new ocean has a complete loading surface")
		if renderer._overview._covered_preview:
			check(not renderer.is_idle(),"regional preview is never mistaken for finished exact geography")
			for frame in range(2):
				await process_frame
				RenderingServer.force_draw(false)
			view.get_texture().get_image().save_png(directory.path_join("regional-preview-%d.png" % width))
			var cache_before = renderer._overview.builds
			renderer.sun_energy = 0.0
			renderer.ambient_fill = 0.0
			for frame in range(2):
				await process_frame
				RenderingServer.force_draw(false)
			check(view.get_texture().get_image().get_pixel(640,400).r < 0.01,"dynamic light also applies during regional coverage")
			check(renderer._overview.builds == cache_before,"loading-surface lighting does not rebuild geography")
			renderer.sun_energy = 1.0
			renderer.ambient_fill = 1.0
		await settle("ocean-%d" % width)
		check(not renderer._overview._covered_preview,"regional coverage is replaced by exact final fields")
		check(ocean.chunks.is_empty() and renderer.interest.terrain.is_empty(), "coarse geography does not materialize simulation chunks")
		records.append({"name": "ocean-%d" % width, "width_cells": renderer.visible_cell_rect().size.x, "stats": renderer.stats()})
	var absolute = renderer.visible_cell_rect()
	var texture = renderer._overview._display.texture.get_image().get_data()
	var before_builds = renderer._overview.builds
	var shift = Vector2i(-256, 256)
	renderer.set_origin(shift)
	renderer.position += Vector2(shift) * WorldTypes.CELL_SIZE * renderer.scale.x
	await settle("rebased")
	check(renderer.visible_cell_rect() == absolute and renderer._overview.builds == before_builds and renderer._overview._display.texture.get_image().get_data() == texture,
		"floating-origin changes preserve overview samples and geography")
	renderer.set_origin(Vector2i.ZERO)
	renderer.bind_world(fixture.world)
	show_width(300, Vector2i(187, 210))
	check(not renderer.overview_presented and not renderer._overview.has_image(), "world rebinding discards the previous world's landscape")
	show_width(250, Vector2i(187, 210))
	await settle("return-to-detail")
	check(not renderer.overview_active and not renderer.interest.terrain.is_empty(), "zooming back restores detailed terrain demand")
	check(renderer._foliage_pass.viewport.render_target_update_mode == SubViewport.UPDATE_ALWAYS and renderer.visible_plant_count() > 0,
		"zooming back restores native terrain and tree rendering")
	var cancellations = renderer._overview.discarded
	for width in range(300,1100,20):
		show_width(width,Vector2i(187,210))
		await process_frame
		RenderingServer.force_draw(false)
		check(renderer._cache.size() <= renderer.max_cached_chunks and renderer._overview._completed.size() <= LandscapeOverview.COMPLETED_LIMIT,
			"continuous zoom respects both cache budgets")
		var cache_stats = renderer._overview.stats()
		check(cache_stats.architecture_bytes <= cache_stats.architecture_cache_limit,"cell-scale architecture retention stays bounded")
		if renderer.overview_active and renderer._overview._display.texture:
			check(renderer.overview_presented,"completed overview never blinks off while overscan extends")
		if renderer.is_idle(): check(renderer.stats().complete_coverage,"idle never hides unadmitted visible chunks")
	await settle("continuous-zoom-finished")
	check(renderer._overview.discarded-cancellations <= 2,"smooth zoom retains useful work instead of cancelling at every step")
	await _check_eager_chart(ocean)
	var report = {"failures": failures, "production_renderer": true, "maximum_width_cells": WorldGeography.CIRCUMFERENCE, "records": records}
	FileAccess.open(directory.path_join("qa.json"), FileAccess.WRITE).store_string(JSON.stringify(report, "\t") + "\n")
	print("LANDSCAPE_OVERVIEW_RESULT: ", "PASS" if failures == 0 else "FAIL", " ", JSON.stringify(report))
	quit(0 if failures == 0 else 1)

func _check_eager_chart(ocean: WorldData) -> void:
	# Use the standalone path, including a real on-disk survey. Jump farther
	# than the overscan in a single frame, before local jobs can catch up.
	var layer = renderer._overview
	renderer.bind_world(ocean, directory.path_join("charts"))
	var deadline = Time.get_ticks_msec() + 120000
	var previous = 0.0
	var replaced = false
	while renderer.chart_progress() < 1.0 and Time.get_ticks_msec() < deadline:
		await process_frame
		var progress = renderer.chart_progress()
		check(progress >= previous, "survey progress never moves backwards")
		previous = progress
		if not replaced and progress > 0.0 and progress < 0.9:
			replaced = true
			var old_survey = layer._survey
			renderer.bind_world(ocean, directory.path_join("charts"))
			check(old_survey.cancelled() and layer._charts.is_empty(), "rebinding cancels a partial survey before publication")
			previous = 0.0
	check(renderer.chart_progress() == 1.0 and layer._charts.has(LandscapeOverview.WORLD_STEP) and layer._charts[LandscapeOverview.WORLD_STEP].fields.get_image().get_mipmap_count() >= 2, "resident globe and both coarser scales ready before local play")
	for width in [107000, 232000, 736000, WorldGeography.CIRCUMFERENCE, 79700, 18000, 4600, 107000]:
		for focus in [Vector2i(31000,-66000), Vector2i(783000,-187900), Vector2i(-784000,190500)]:
			renderer.set_origin(focus)
			show_width(width,focus)
			await process_frame
			var cells = renderer.visible_cell_rect()
			check(layer.has_coverage(cells) and not layer._backdrop.visible, "full chart through large jumps across the poles and date line")
			check(not layer._previous.visible or layer._previous_cover.encloses(cells), "no clipped outgoing map during a handoff")
	check(ocean.chunks.is_empty(), "eager charts do not create gameplay terrain")
	renderer.set_origin(Vector2i.ZERO)

func _check_warm_handoff() -> void:
	var layer = LandscapeOverview.new()
	root.add_child(layer)
	layer.bind_world(WorldData.new(0, 12))
	var close = Rect2i(-32,-20,64,40)
	layer.sync(close, Vector2i.ZERO, false, Vector3.UP, Color.WHITE, 1.0, 1.0, true)
	while layer._job:
		await process_frame
		layer._finish_job()
	var ready = layer._display.texture
	check(ready != null and not layer._covered_preview, "detail prewarms a complete chart")
	close.position.x += 80
	layer.sync(close, Vector2i.ZERO, false, Vector3.UP, Color.WHITE, 1.0, 1.0, true)
	check(layer._job == null and layer.is_idle(), "a pan within the warm map starts no new work")
	var wide = Rect2i(-180,-110,360,220)
	layer.sync(wide, Vector2i.ZERO, true, Vector3.UP, Color.WHITE, 1.0, 1.0, true)
	check(layer.is_idle() and layer._display.texture == ready,
		"the first chart view reuses the warmed sheet")
	close.position.x += 160
	layer.sync(close, Vector2i.ZERO, false, Vector3.UP, Color.WHITE, 1.0, 1.0, true)
	check(layer._job != null and layer._job.bounds.encloses(close), "panning out of the warm area prepares a new field")
	layer.free()

func _check_snapshot_reuse() -> void:
	var layer = LandscapeOverview.new()
	root.add_child(layer)
	var world = WorldData.new(64, 12)
	layer.bind_world(world)
	var view_area = Rect2i(0, 0, 64, 32)
	var left = Vector2i.ZERO
	var right = Vector2i.RIGHT
	world.install_chunk(left, WorldChunkData.new())
	world.install_chunk(right, WorldChunkData.new())
	var first = layer._new_job(view_area, 1)
	var wide = layer._new_job(view_area, 2)
	check(is_same(first.chunks[left], wide.chunks[left]), "one immutable chunk supplies both map scales")
	first.chunks.erase(right)
	check(wide.chunks.has(right), "each map worker owns its overlay index")
	world.set_cell(1, 1, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.LAND)
	world.set_cell(1, 1, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
	var changed = layer._new_job(view_area, 1)
	var index = WorldTypes.CHUNK_SIZE + 1
	check(first.chunks[left].terrain[index] == WorldTypes.Tile.WATER and first.chunks[left].objects.is_empty(),
		"live edits leave the earlier map worker unchanged")
	check(changed.chunks[left].terrain[index] == WorldTypes.Tile.LAND and changed.chunks[left].objects.size() == 1
		and is_same(wide.chunks[right], changed.chunks[right]), "only the edited chunk needs a fresh snapshot")
	world.unload_chunk(left)
	world.install_chunk(right, WorldChunkData.new())
	var replaced = layer._new_job(view_area, 1)
	check(not replaced.chunks.has(left) and not is_same(replaced.chunks[right], wide.chunks[right]),
		"unloading drops stale data and an equal-revision replacement gets its own snapshot")
	layer.bind_world(WorldData.new(64, 14))
	check(layer._loaded_snapshot.is_empty(), "switching worlds releases the prior snapshots")
	layer.free()

func _check_staged_uploads() -> void:
	var layer = LandscapeOverview.new()
	root.add_child(layer)
	layer.bind_world(WorldData.new(64, 12))
	var large = Image.create(2048, 1024, false, Image.FORMAT_RGBA8)
	check(large.get_data_size() > LandscapeOverview.UPLOAD_BUDGET, "fixture requires multiple uploads")
	for cancel in [true,false]:
		var job = OverviewMapJob.new()
		job.bounds = Rect2i(0,0,32,32)
		job.stride = 1
		job.chunks = {}
		job.epoch = layer._epoch
		job.task_id = -1 # Already joined by the main thread.
		job.build()
		job.contours = large
		layer._job = job
		layer._finish_job()
		check(layer._pending_textures.size() == 1 and not layer.has_image(), "a partial map is never presented")
		layer._finish_job()
		check(layer._pending_textures.size() == 2 and not layer.has_image(), "one oversized layer can make progress")
		if cancel: layer.bind_world(WorldData.new(64, 13))
		layer._finish_job()
		check(layer._pending_textures.is_empty() and layer._job == null, "finished and cancelled uploads release staging")
		check(layer.has_image() != cancel and layer._completed.size() == int(not cancel), "only a complete map from the current world is visible and cached")
	# A loaded chunk invalidates a cached map, but its already bound
	# textures keep the last visible image intact during the next build.
	var visible = layer._display.texture
	layer.allow_prewarm = false
	layer.world.install_chunk(Vector2i.ZERO, WorldChunkData.new())
	layer.sync(Rect2i(0,0,32,32), Vector2i.ZERO, false, Vector3.UP, Color.WHITE, 1.0, 1.0, true)
	check(layer._completed.is_empty() and layer._display.texture == visible and layer.has_image(),
		"an obsolete map leaves the cache without blanking the view")
	layer.free()

func _check_distant_fields() -> void:
	var source: Dictionary = {}
	var shifted: Dictionary = {}
	var delta = Vector2i(640000000, -640000000)
	for y in range(-1, 1):
		for x in range(-1, 1):
			var chunk = WorldChunkData.new()
			chunk.terrain.fill(WorldTypes.Tile.LAND)
			chunk.objects[Vector3i(31, 15, WorldTypes.Layer.PLANT)] = WorldTypes.Tile.TREE
			chunk.objects[Vector3i(20, 13, WorldTypes.Layer.WALL)] = WorldTypes.Tile.WALL
			var data = {"terrain": chunk.terrain, "objects": chunk.objects}
			source[Vector2i(x, y)] = data
			shifted[Vector2i(x, y) + delta / WorldTypes.CHUNK_SIZE] = data
	for step in [1, 2, 4, 8, 16, 32]:
		var near_job := OverviewMapJob.new()
		near_job.bounds = Rect2i(-32,-32,64,64)
		near_job.stride = step
		near_job.chunks = source
		near_job.build()
		var far_job := OverviewMapJob.new()
		far_job.bounds = Rect2i(near_job.bounds.position+delta,near_job.bounds.size)
		far_job.stride = step
		far_job.chunks = shifted
		far_job.build()
		check(near_job.image.get_data() == far_job.image.get_data()
			and near_job.architecture.get_data() == far_job.architecture.get_data()
			and near_job.structures.get_data() == far_job.structures.get_data(),
			"forest plots and streets retain precision at distant signed coordinates")
