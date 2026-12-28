extends SceneTree

# Offline art review through the production renderer. No browser or transport.
const NativeCapture = preload("res://tests/support/native_capture.gd")
const PLACES = [["equatorial",8.0,0.0],["subtropical",25.0,-40.0],
	["temperate",45.0,0.0],["cold",61.0,0.0],["polar",77.0,0.0]]
var output = "res://builds/region-style/after"
var records: Array = []
var view: SubViewport
var renderer: WorldRenderer

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	var args = OS.get_cmdline_user_args()
	if not args.is_empty(): output = args[0]
	var survey = args.has("--survey")
	var natural = args.has("--natural")
	var native_scale = args.has("--native")
	var hour = 12.0
	var focus_species = ""
	var fixed_focus = Vector2(INF,INF)
	for arg in args:
		if arg.begins_with("--hour="): hour = clampf(arg.trim_prefix("--hour=").to_float(),0.0,24.0)
		if arg.begins_with("--tree-species="): focus_species = arg.trim_prefix("--tree-species=")
		if arg.begins_with("--focus="):
			var values = arg.trim_prefix("--focus=").split(",")
			assert(values.size() == 2 and values[0].is_valid_float() and values[1].is_valid_float(),"--focus=x,y")
			fixed_focus = Vector2(values[0].to_float(),values[1].to_float())
	DirAccess.make_dir_recursive_absolute(output)
	Engine.max_fps = 60
	view = SubViewport.new()
	view.size = Vector2i(640,400) if native_scale else Vector2i(1280,800)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.cloud_scale = 768.0
	renderer.cloud_spacing = 128
	renderer.cloud_height = 320.0
	for arg in args:
		if arg.begins_with("--cloud-height="): renderer.cloud_height = arg.trim_prefix("--cloud-height=").to_float()
	renderer.cloud_speed = 12.0
	renderer.volumetric_lighting = false
	view.add_child(renderer)
	renderer.cloud_shadows = not args.has("--no-clouds")
	if args.has("--uncached-clouds"):
		renderer.set_presentation_parameter("cloud_cached_deformation",false)
	renderer.set_animation_time(0.0)
	renderer.set_presentation_parameter("prop_motion_enabled",false)
	var places = PLACES if not survey else [["equatorial",8.0,0.0,99],["subtropical-dry",25.0,-40.0,99],
		["subtropical-wet",25.0,0.0,99],["temperate",45.0,0.0,99],["cold",61.0,0.0,99],
		["polar",77.0,0.0,99],["equatorial-south",-8.0,30.0,42],["cold-south",-61.0,0.0,42]]
	var custom_places = []
	for arg in args:
		if arg.begins_with("--place="):
			var values = arg.trim_prefix("--place=").split(",")
			assert(values.size() == 4 and values[1].is_valid_float() and values[2].is_valid_float() and values[3].is_valid_int(),"--place=name,latitude,longitude,seed")
			custom_places.append([values[0],values[1].to_float(),values[2].to_float(),values[3].to_int()])
	if not custom_places.is_empty(): places = custom_places
	var survey_focus = survey or not custom_places.is_empty()
	for arg in args:
		if arg.begins_with("--regions="):
			var selected = arg.trim_prefix("--regions=").split(",")
			places = places.filter(func(place): return place[0] in selected)
	for place in places:
		var seed_value = place[3] if place.size() > 3 else 99
		var fixture = IslandFixture.create_biome(seed_value,place[1],place[2])
		var world: WorldData = fixture.world
		renderer.bind_world(world)
		# Review each hemisphere in its own summer, at the same local hour.
		var season_day = 72.0 if place[1] < 0.0 else 24.0
		if args.has("--winter"): season_day = 96.0-season_day
		renderer.environment.fixed_days = season_day+(hour-place[2]/15.0)/24.0
		var center = _land_center(world) if survey_focus else Vector2(177,201)
		var woodland = _woodland_focus(world,center) if survey_focus else center
		if args.has("--latitude-crossing"):
			center.y = WorldGeography.cell_at(place[2],place[1]).y-world.climate_offset.y
			woodland = _crossing_woodland(world,center)
			center = woodland
		if not focus_species.is_empty():
			var tree_root = _tree_focus(world,center,focus_species)
			if not tree_root.is_finite():
				push_error("Requested tree species is absent from this capture world: "+focus_species)
				quit(1)
				return
			woodland = tree_root+Vector2(0,-3)
		if args.has("--ruin"):
			var bounds: Rect2i = fixture.report.ruins[0].bounds
			center = Vector2(bounds.get_center())
			woodland = center
		if fixed_focus.is_finite():
			center = fixed_focus
			woodland = fixed_focus
		var counts = {}
		for y in range(5,8):
			for x in range(4,7):
				var owner = Vector2i(x,y)
				var snapshot = world.capture_region(owner)
				var habitat = IslandGround.new(snapshot,owner)
				for item in WoodlandDetails.build(snapshot,owner,renderer._visuals,habitat):
					if WorldData.chunk_at(item.cell) != owner: continue
					counts[item.kind] = counts.get(item.kind,0)+1
		var poses = [["clear",160],["clear",60],["rain",60]] if survey else [["clear",80],["clear",40],["rain",40],["snowy",80]]
		if args.has("--weather-matrix"):
			poses = []
			for preset in preload("res://game_world/rendering/world_weather.gd").PRESETS:
				poses.append([preset, 40])
		if natural: poses = [["natural",80],["natural",40]]
		for arg in args:
			if arg.begins_with("--widths="):
				poses = []
				for value in arg.trim_prefix("--widths=").split(","):
					assert(value.is_valid_int() and value.to_int() > 0,"--widths expects positive cell widths")
					poses.append(["natural" if natural else "clear",value.to_int()])
		if args.has("--wide"): poses.append_array([["clear",300],["clear",500]])
		for pose in poses:
			var zoom = float(view.size.x)/(float(pose[1])*WorldTypes.CELL_SIZE)
			renderer.scale = Vector2.ONE*zoom
			var focus = center if pose[1] >= 100 else woodland
			renderer.position = Vector2(view.size)*0.5-focus*WorldTypes.CELL_SIZE*zoom
			if pose[0] == "natural":
				renderer.set_automatic_weather()
				renderer.environment.invalidate()
			else:
				renderer.set_weather(pose[0],0.0)
			renderer.environment.update(renderer)
			for arg in args:
				if arg.begins_with("--shadow-pancake="):
					renderer._foliage_pass.sun.directional_shadow_pancake_size = arg.trim_prefix("--shadow-pancake=").to_float()
			if not await NativeCapture.settle(self,renderer,8):
				push_error("REGION_STYLE: renderer did not settle")
				quit(1)
				return
			for arg in args:
				if arg.begins_with("--shadow-pancake="):
					renderer._foliage_pass.sun.directional_shadow_pancake_size = arg.trim_prefix("--shadow-pancake=").to_float()
					RenderingServer.force_draw(false)
			var frame = view.get_texture().get_image()
			var name = "%s-%s-%d" % [place[0],pose[0],pose[1]]
			frame.save_png(output.path_join(name+".png"))
			records.append({"name":name,"width":frame.get_width(),"height":frame.get_height(),
				"props":counts,"weather":renderer.weather.mode,"sun":renderer.environment.report.solar.elevation,
				"seed":seed_value,"latitude":place[1],"longitude":place[2],"focus":[focus.x,focus.y],
				"focus_latitude":WorldGeography.latitude(focus.y+world.climate_offset.y),
				"focus_longitude":WorldGeography.longitude(focus.x+world.climate_offset.x),
				"native_pixels_per_cell":WorldTypes.CELL_PIXELS,"display_scale":zoom / WorldTypes.PIXELS_PER_UNIT,"snow_cover":renderer.weather.values.snow_cover,
				"focus_tree_species":focus_species,
				"ice_cover":renderer.weather.values.ice,"automatic_weather":renderer.environment.automatic_weather,
				"local_hour":hour,"season_day":season_day,
				"overview":renderer._overview.stats(),
				"shadow_pancake":renderer._foliage_pass.sun.directional_shadow_pancake_size})
			print("REGION_STYLE_FRAME: ",name)
	FileAccess.open(output.path_join("captures.json"),FileAccess.WRITE).store_string(JSON.stringify(records,"\t"))
	print("REGION_STYLE_RESULT: PASS; ",records.size()," native captures")
	quit()

func _land_center(world: WorldData) -> Vector2:
	var total = Vector2.ZERO
	var count = 0
	for owner: Vector2i in world.chunks:
		var chunk: WorldChunkData = world.chunks[owner]
		for y in range(0,32,4):
			for x in range(0,32,4):
				if chunk.terrain[y*32+x] == WorldTypes.Tile.WATER: continue
				total += Vector2(owner*32+Vector2i(x,y))
				count += 1
	return total/maxi(count,1)

func _woodland_focus(world: WorldData, center: Vector2) -> Vector2:
	var closest = center
	var distance = INF
	for owner: Vector2i in world.chunks:
		for local: Vector3i in world.chunks[owner].objects:
			if world.chunks[owner].objects[local] != WorldTypes.Tile.TREE: continue
			var cell = Vector2(owner*32+Vector2i(local.x,local.y))
			if cell.distance_squared_to(center) < distance:
				closest = cell
				distance = cell.distance_squared_to(center)
	return closest

func _tree_focus(world: WorldData, center: Vector2, species: String) -> Vector2:
	var closest = center
	var distance = INF
	for owner: Vector2i in world.chunks:
		for local: Vector3i in world.chunks[owner].objects:
			if world.chunks[owner].objects[local] != WorldTypes.Tile.TREE: continue
			var cell = owner*32+Vector2i(local.x,local.y)
			if WorldClimate.tree_species(world,cell) != species: continue
			if Vector2(cell).distance_squared_to(center) < distance:
				closest = Vector2(cell)
				distance = closest.distance_squared_to(center)
	return closest if is_finite(distance) else Vector2.INF

func _crossing_woodland(world: WorldData, center: Vector2) -> Vector2:
	var roots: Array[Vector2] = []
	for owner: Vector2i in world.chunks:
		for local: Vector3i in world.chunks[owner].objects:
			if world.chunks[owner].objects[local] != WorldTypes.Tile.TREE: continue
			var cell = Vector2(owner*32+Vector2i(local.x,local.y))
			if absf(cell.y-center.y) <= 16.0: roots.append(cell)
	var best = center
	var score = -INF
	for x in range(8,world.map_size-8,4):
		if world.get_cell(x,roundi(center.y),0) == WorldTypes.Tile.WATER: continue
		var north = 0
		var south = 0
		for cell in roots:
			if absf(cell.x-x) > 24.0: continue
			if cell.y < center.y: north += 1
			else: south += 1
		var candidate = mini(north,south)*4.0+north+south-absf(x-center.x)*0.001
		if candidate > score:
			score = candidate
			best.x = x
	return best
