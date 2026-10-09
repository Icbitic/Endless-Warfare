extends SceneTree

# Terrain-derived charts and production-renderer closeups. No player saves.
func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	Engine.max_fps = 60
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "user://ocean-previews"
	var seed_value = int(args[1]) if args.size() > 1 else 12345
	DirAccess.make_dir_recursive_absolute(directory)
	var profile = TerrainGenerationProfile.new()
	var size = 4096
	var plan = OceanLayoutPlan.create(size, seed_value, profile)
	var chart = Image.create(size, size, false, Image.FORMAT_RGB8)
	chart.fill(Color("527b74"))
	var palette = {WorldTypes.Tile.WATER: Color("527b74"), WorldTypes.Tile.LAND: Color("7b9848"), WorldTypes.Tile.MUD: Color("82724e"),
		WorldTypes.Tile.SAND: Color("e8cc8c"), WorldTypes.Tile.WET_SAND: Color("bba77a")}
	var sites = []
	var ruins = []
	# Generate each complete feature once for the chart and discard its data.
	# The game streams slices of these identical recipes by storage coordinate.
	for recipe in plan.island_groups:
		var source = WorldData.new(recipe.bounds.size.x, recipe.seed)
		var generator = TerrainGenerator.new()
		if generator.generate_island_group(source, recipe, profile) != OK:
			quit(1)
			return
		for y in range(source.map_size):
			for x in range(source.map_size):
				var terrain = source.get_cell(x, y, 0)
				if terrain == WorldTypes.Tile.WATER:
					continue
				var color: Color = palette.get(terrain, Color.MAGENTA)
				if source.has_cell(x, y, 5):
					color = color.darkened(0.16)
				if source.has_cell(x, y, 2):
					color = Color("b4afa2")
				if source.has_cell(x, y, 1):
					color = Color("d4b37b")
				if source.has_cell(x, y, 4):
					color = Color("444451")
				var global_cell = recipe.bounds.position + Vector2i(x, y)
				chart.set_pixel(global_cell.x, global_cell.y, color)
		for ruin in generator.report.ruins:
			ruins.append(recipe.bounds.position + ruin.bounds.get_center())
		sites.append({"id": recipe.id, "archipelago": recipe.archipelago, "center": [recipe.center.x, recipe.center.y], "radius": recipe.radius, "land_cells": generator.report.land_cells})
		print("OCEAN_PREVIEW_GROUP: ", recipe.id, "; land_cells=", generator.report.land_cells)
		await process_frame
	var arch: Dictionary = plan.archipelagos[0]
	var crop = chart.get_region(arch.bounds)
	crop.resize(1024, 1024, Image.INTERPOLATE_NEAREST)
	crop.save_png(directory.path_join("archipelago-overview.png"))
	chart.resize(1536, 1536, Image.INTERPOLATE_NEAREST)
	chart.save_png(directory.path_join("ocean-overview.png"))
	var file = FileAccess.open(directory.path_join("layout.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify({"size": size, "seed": seed_value, "island_groups": sites, "ocean_passage_cells": plan.ocean_passage}, "\t"))
	file.close()
	if DisplayServer.get_name() != "headless":
		var viewport = SubViewport.new()
		viewport.size = Vector2i(1024, 768)
		viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		root.add_child(viewport)
		var renderer: WorldRenderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
		renderer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		viewport.add_child(renderer)
		var world = WorldData.new(size, seed_value)
		world.generation_info = {"version": TerrainGenerationProfile.VERSION, "profile": profile.snapshot(), "start": [plan.start.x, plan.start.y], "streaming": ProceduralTerrain.descriptor()}
		renderer.bind_world(world)
		var focuses = [{"name": "island-landscape", "cell": Vector2(plan.island_groups[0].center), "zoom": 1.0}]
		if not ruins.is_empty():
			focuses.append({"name": "ruins-and-landscape", "cell": Vector2(ruins[0]), "zoom": 2.0})
		for focus in focuses:
			renderer.scale = Vector2.ONE * focus.zoom
			renderer.position = Vector2(viewport.size) * 0.5 - focus.cell * WorldTypes.CELL_SIZE * focus.zoom
			materialize_view(world, renderer.streaming_cell_rect().grow(WorldTypes.CHUNK_SIZE))
			await process_frame
			var deadline = Time.get_ticks_msec() + 30000
			while not renderer.is_idle() and Time.get_ticks_msec() < deadline:
				await process_frame
			if not renderer.is_idle():
				push_error("Ocean preview did not finish streaming")
				quit(1)
				return
			await RenderingServer.frame_post_draw
			RenderingServer.force_draw(false)
			viewport.get_texture().get_image().save_png(directory.path_join(focus.name + ".png"))
	print("OCEAN_PREVIEW: ", directory, "; ", plan.archipelagos.size(), " archipelagos; ", sites.size(), " island groups")
	quit(0)

func materialize_view(world: WorldData, area: Rect2i):
	var first = ProceduralTerrain.region_at(area.position)
	var last = ProceduralTerrain.region_at(area.end - Vector2i.ONE)
	var profile = TerrainGenerationProfile.from_dictionary(world.generation_info.profile)
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var coords = Vector2i(x, y)
			if not world.regions.has(coords):
				world.install_region(coords, ProceduralTerrain.generate_region(coords, world.map_size, world.world_seed, profile, world.content))
