extends SceneTree

var failures = 0
var game
var renderer: WorldRenderer

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("OCEAN_RENDER: " + message)

func settle() -> void:
	materialize_view(game.session.world, renderer.streaming_cell_rect().grow(WorldTypes.CHUNK_SIZE))
	# View demand updates in node processing, after SceneTree.process_frame.
	await process_frame
	await process_frame
	var deadline = Time.get_ticks_msec() + 60000
	while (not renderer.is_idle()) and Time.get_ticks_msec() < deadline:
		await process_frame
	check(renderer.is_idle(), "terrain and geometry settle after travel")
	await process_frame
	await process_frame
	# Occluded macOS windows can suspend automatic drawing. Force a complete
	# frame before checking pixels rather than waiting for an absent callback.
	RenderingServer.force_draw(false)
	var area = renderer.visible_cell_rect()
	var first = WorldData.chunk_at(area.position)
	var last = WorldData.chunk_at(area.end - Vector2i.ONE)
	var complete = true
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			complete = complete and renderer.active_chunks.has(Vector2i(x, y))
	check(complete, "every visible chunk is rendered, including negative coordinates")
	var image = root.get_texture().get_image()
	var blank = 0
	for y in range(12, image.get_height() - 12, 8):
		for x in range(12, image.get_width() - 12, 8):
			var color = image.get_pixel(x, y)
			blank += int(absf(color.r - color.g) < 0.001 and absf(color.g - color.b) < 0.001)
	check(blank < 12, "settled world has no large blank render regions")

func _run() -> void:
	Engine.max_fps = 60
	game = load("res://Main.tscn").instantiate()
	game.auto_start = false
	root.add_child(game)
	var claim: Dictionary = DomainAtlas.new(12345).candidates()[0]
	var world = WorldData.new(0, 12345)
	world.generation_info = {"version": TerrainGenerationProfile.VERSION, "profile": TerrainGenerationProfile.new().snapshot(), "start": claim.center, "streaming": ProceduralTerrain.descriptor()}
	var center = Vector2i(claim.center[0], claim.center[1])
	for y in range(-1, 2):
		for x in range(-1, 2):
			var coords = ProceduralTerrain.region_at(center) + Vector2i(x, y)
			RegionFixture.install(world, OceanTerrain.generate_region(coords, 12345, TerrainGenerationProfile.new(), world.content))
	game.session.world = world
	game.session.world_replaced.emit(world)
	game.session.terrain_stream.set_process(false)
	game.camera.set_process(false)
	renderer = game.map.renderer
	renderer.environment.enabled = false # Fixed manual light isolates floating-origin pixels.
	renderer.set_animation_time(3.125)
	renderer.cloud_shadows = true
	var home = game.camera.focus_cell()
	game.session.world.set_cell(home.x, home.y, 2, WorldTypes.Tile.CLEAN_FLOOR)
	await settle()
	# Initial viewport layout/session callbacks can finish while terrain warms.
	# Rebase the settled current view, rather than the pre-layout focus.
	home = game.camera.focus_cell()
	var before = root.get_texture().get_image()
	before.save_png("/tmp/endless-ocean-before-rebase.png")
	var spatial_before = renderer._foliage_pass.viewport.get_texture().get_image()
	spatial_before.save_png("/tmp/endless-ocean-spatial-before.png")
	await process_frame
	await process_frame
	RenderingServer.force_draw(false)
	check(before.get_data() == root.get_texture().get_image().get_data(), "fixed presentation clock produces stable frames")
	var origin = game.camera.cell_origin
	var shift = Vector2i(256, -256)
	game.camera.restore_view(game.camera.position - Vector2(shift) * 8, game.camera.zoom, origin + shift)
	check(game.camera.focus_cell() == home, "rebasing never moves the viewed world cell")
	await settle()
	var after = root.get_texture().get_image()
	after.save_png("/tmp/endless-ocean-after-rebase.png")
	var spatial_after = renderer._foliage_pass.viewport.get_texture().get_image()
	spatial_after.save_png("/tmp/endless-ocean-spatial-after.png")
	check(spatial_before.get_data() == spatial_after.get_data(), "rebasing preserves the 3D terrain, foliage and cloud shadow image exactly")
	var different = 0
	for y in range(before.get_height()):
		for x in range(before.get_width()):
			var a = before.get_pixel(x, y)
			var b = after.get_pixel(x, y)
			different += int(maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b))) > 0.025)
	# Shadow-map rasterization can choose the adjacent boundary texel when a
	# floating origin changes. Interiors and the pixel grid must stay stable.
	check(different < before.get_width() * before.get_height() * 0.005, "floating origin preserves terrain, foliage and shadow pixels")
	# Overview-sized orthographic views must not clip the lower ground against
	# a camera near plane, even when every terrain/mesh job has finished.
	var saved_zoom = game.camera.zoom
	var saved_overview = renderer.overview_enabled
	# This regression specifically inspects the native 3D viewport. The
	# bounded landscape replacement is exercised in landscape_overview_test.
	renderer.overview_enabled = false
	game.camera.minimum_zoom = 0.4
	renderer.max_cached_chunks = 256
	renderer.max_active_chunks = 256
	game.camera.restore_view(game.camera.position, Vector2.ONE * 0.4, game.camera.cell_origin)
	await settle()
	var foliage = renderer._foliage_pass
	var clipped = foliage.viewport.get_texture().get_image()
	# The target contains a margin for zoom and camera snapping. Check
	# the actual on-screen crop, right out to its last row and column.
	var view = Rect2(Vector2.ZERO, renderer.get_viewport_rect().size)
	var crop = Rect2i(foliage.display.get_global_transform_with_canvas().affine_inverse() * view)
	check(Rect2i(Vector2i.ZERO, clipped.get_size()).encloses(crop), "native paint covers the whole display")
	var holes = 0
	for x in range(crop.position.x, crop.end.x):
		for y in [crop.position.y, crop.end.y - 1]:
			holes += int(clipped.get_pixel(x, y).a < 0.99)
	for y in range(crop.position.y, crop.end.y):
		for x in [crop.position.x, crop.end.x - 1]:
			holes += int(clipped.get_pixel(x, y).a < 0.99)
	check(holes == 0, "all four edges of the displayed ocean are opaque")
	# The overview transition asks the renderer to fill its margin.
	# Check the foreground up to the last submitted chunk. The texture
	# may extend beyond the terrain the renderer asked for.
	foliage.hold_native_view()
	RenderingServer.force_draw(false)
	var overview = foliage.viewport.get_texture().get_image()
	check(overview.get_region(crop).get_data() == clipped.get_region(crop).get_data(), "margin culling preserves the displayed view")
	var sampled_rows = 0
	var missing_rows = 0
	for y in range(crop.end.y - 1, overview.get_height()):
		var point = foliage._last_rect.get_center()
		point.y = foliage._last_rect.position.y + (y + 0.5) / overview.get_height() * foliage._last_rect.size.y
		var cell = foliage.cell_origin + Vector2i((point / WorldTypes.CELL_SIZE).floor())
		if renderer.active_chunks.has(WorldData.chunk_at(cell)):
			sampled_rows += 1
			missing_rows += int(overview.get_pixel(overview.get_width() / 2, y).a < 0.99)
	check(sampled_rows > 0 and missing_rows == 0, "the near plane never clips submitted lower-edge ground")
	game.camera.minimum_zoom = 1.0
	game.camera.restore_view(game.camera.position, saved_zoom, game.camera.cell_origin)
	renderer.overview_enabled = saved_overview
	await settle()
	renderer.max_cached_chunks = 96
	renderer.max_active_chunks = 96
	var arches = ArchipelagoAtlas.query(Rect2i(280000, -60000, 65000, 40000), 12345)
	check(not arches.is_empty(), "distant ocean inside the cylindrical latitude band has local geography")
	if arches.is_empty():
		quit(1)
		return
	var distant: Vector2i = arches[0].islands[0].center
	game.camera.teleport_to_cell(distant)
	await settle()
	check(game.camera.focus_cell() == distant and game.camera.position.length() < 512.0, "distant world retains subcell camera precision")

	check(renderer._cache.size() <= renderer.max_cached_chunks, "mesh cache stays bounded")
	await check_original_water(arches[0].center + Vector2i.ONE * (WorldRegionPlanner.REACH + 512))
	game.camera.teleport_to_cell(home)
	await settle()
	check(game.session.world.get_cell(home.x, home.y, 2) == WorldTypes.Tile.CLEAN_FLOOR, "returning to an unloaded island restores edits")
	# Teleports must show the new climate immediately, even if the island
	# loads in a fraction of the normal four-second weather transition.
	renderer.environment.enabled = true
	renderer.environment.fixed_days = 24.5
	renderer.environment.update(renderer)
	game.camera.teleport_to_cell(WorldGeography.cell_at(0,85))
	renderer.environment.update(renderer)
	check(renderer.weather.duration == 0.0 and renderer.weather.values.snow_cover > 0.5, "arriving in polar snow leaves the previous weather behind")
	renderer.set_weather("rain",0.0)
	game.camera.teleport_to_cell(home)
	renderer.environment.update(renderer)
	check(renderer.weather.mode == "rain" and renderer.weather.values.rain > 0.5, "manual weather survives camera travel")
	# Release the world and join any in-flight chart worker before Godot exits.
	var chunks = game.session.world.chunks.size()
	var survey = renderer._overview._survey
	game.queue_free()
	await process_frame
	check(not is_instance_valid(game), "the game releases its scene before shutdown")
	check(not survey or survey.cancelled(), "leaving an island cancels the unfinished survey")
	print("OCEAN_RENDER_RESULT: ", "PASS" if failures == 0 else "FAIL", "; changed_rebase_pixels=", different, "; fixture_chunks=", chunks)
	quit(0 if failures == 0 else 1)

func check_original_water(cell: Vector2i) -> void:
	# Disabling presentation effects restores the unchanged authored water.
	game.camera.teleport_to_cell(cell)
	renderer.environmental_animation = false
	renderer.water_effects = false
	renderer.foliage_lighting = false
	renderer.cloud_shadows = false
	var terrain: TileSet = load("res://tilesets/terrain.tres")
	var water: TileSetAtlasSource = terrain.get_source(1)
	var tile := water.get_tile_texture_region(Vector2i.ZERO)
	var expected := water.texture.get_image().get_pixelv(tile.position)
	check(expected.a == 1.0, "authored open water is opaque")
	await settle()
	var image = root.get_texture().get_image()
	var mismatched = 0
	for y in range(100, image.get_height() - 100, 16):
		for x in range(100, image.get_width() - 100, 16):
			var actual = image.get_pixel(x, y)
			mismatched += int(maxf(absf(actual.r - expected.r), maxf(absf(actual.g - expected.g), absf(actual.b - expected.b))) > 0.004)
	check(mismatched == 0, "original water palette survives distant deep ocean")
	print("OCEAN_WATER_ART: mismatched_pixels=", mismatched)
	renderer.environmental_animation = true
	renderer.water_effects = true
	renderer.foliage_lighting = true
	renderer.cloud_shadows = true

func materialize_view(world: WorldData, area: Rect2i):
	var first = ProceduralTerrain.region_at(area.position)
	var last = ProceduralTerrain.region_at(area.end - Vector2i.ONE)
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var coords = Vector2i(x, y)
			if not world.is_area_loaded(ProceduralTerrain.region_rect(coords)):
				RegionFixture.install(world, OceanTerrain.generate_region(coords, world.world_seed, TerrainGenerationProfile.new(), world.content))
