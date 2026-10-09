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
			world.install_region(coords, ProceduralTerrain.generate_region(coords, 12345, TerrainGenerationProfile.new(), world.content))
	game.session.world = world
	game.session.world_replaced.emit(world)
	game.session.terrain_stream.set_process(false)
	game.camera.set_process(false)
	renderer = game.map.renderer
	renderer.set_animation_time(3.125)
	renderer.cloud_shadows = true
	var home = game.camera.focus_cell()
	game.session.world.set_cell(home.x, home.y, 2, WorldTypes.Tile.CLEAN_FLOOR)
	await settle()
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
	game.camera.minimum_zoom = 0.4
	renderer.max_cached_chunks = 256
	game.camera.restore_view(game.camera.position, Vector2.ONE * 0.4, game.camera.cell_origin)
	await settle()
	var overview = renderer._foliage_pass.viewport.get_texture().get_image()
	check(overview.get_pixel(overview.get_width() / 2, overview.get_height() - 8).a > 0.99, "whole-island overview retains opaque ground at the lower view edge")
	game.camera.minimum_zoom = 1.0
	game.camera.restore_view(game.camera.position, saved_zoom, game.camera.cell_origin)
	await settle()
	renderer.max_cached_chunks = 96
	var arches = ArchipelagoAtlas.query(Rect2i(-700000000, 500000000, 100000, 100000), 12345)
	check(not arches.is_empty(), "distant ocean has local geography")
	var distant: Vector2i = arches[0].islands[0].center
	game.camera.teleport_to_cell(distant)
	await settle()
	check(game.camera.focus_cell() == distant and game.camera.position.length() < 512.0, "distant world retains subcell camera precision")

	check(renderer._cache.size() <= renderer.max_cached_chunks, "mesh cache stays bounded")
	await check_original_water(arches[0].center + Vector2i.ONE * (WorldRegionPlanner.REACH + 512))
	game.camera.teleport_to_cell(home)
	await settle()
	check(game.session.world.get_cell(home.x, home.y, 2) == WorldTypes.Tile.CLEAN_FLOOR, "returning to an unloaded island restores edits")
	print("OCEAN_RENDER_RESULT: ", "PASS" if failures == 0 else "FAIL", "; changed_rebase_pixels=", different, "; fixture_chunks=", game.session.world.chunks.size())
	quit(0 if failures == 0 else 1)

func check_original_water(cell: Vector2i) -> void:
	# Beyond all island shelves, depth must never repaint the original atlas.
	# Disable cosmetic light/animation only while comparing authored base pixels.
	game.camera.teleport_to_cell(cell)
	renderer.environmental_animation = false
	renderer.foliage_lighting = false
	renderer.cloud_shadows = false
	var atlas: Texture2D = load("res://asset/Tiles.png")
	var expected = atlas.get_image().get_pixel(64, 24)
	for spatial in [true, false]:
		renderer.volumetric_foliage = spatial
		await settle()
		var image = root.get_texture().get_image()
		var mismatched = 0
		for y in range(100, image.get_height() - 100, 16):
			for x in range(100, image.get_width() - 100, 16):
				var actual = image.get_pixel(x, y)
				mismatched += int(maxf(absf(actual.r - expected.r), maxf(absf(actual.g - expected.g), absf(actual.b - expected.b))) > 0.004)
		check(mismatched == 0, "original water palette survives distant deep ocean in " + ("3D" if spatial else "2D") + " rendering")
		print("OCEAN_WATER_ART spatial=", spatial, "; mismatched_pixels=", mismatched)
	renderer.volumetric_foliage = true
	renderer.environmental_animation = true
	renderer.foliage_lighting = true
	renderer.cloud_shadows = true

func materialize_view(world: WorldData, area: Rect2i):
	var first = ProceduralTerrain.region_at(area.position)
	var last = ProceduralTerrain.region_at(area.end - Vector2i.ONE)
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var coords = Vector2i(x, y)
			if not world.regions.has(coords):
				world.install_region(coords, ProceduralTerrain.generate_region(coords, world.world_seed, TerrainGenerationProfile.new(), world.content))
