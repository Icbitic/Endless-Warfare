extends SceneTree

var failures = 0
func _initialize() -> void: call_deferred("run")
func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("OVERVIEW_ARCHITECTURE: "+message)

func run() -> void:
	_check_chart()
	print("OVERVIEW_ARCHITECTURE_RESULT: ","PASS" if failures==0 else "FAIL","")
	quit(int(failures>0))

func _check_chart() -> void:
	var layers = WorldTypes.Layer
	var chunk = WorldChunkData.new()
	chunk.terrain.fill(WorldTypes.Tile.LAND)
	chunk.terrain[0] = WorldTypes.Tile.SAND
	chunk.objects[Vector3i(31,0,layers.PLANT)] = WorldTypes.Tile.TREE
	chunk.objects[Vector3i(0,0,layers.PATH)] = WorldTypes.Tile.DIRT_ROAD
	chunk.objects[Vector3i(1,0,layers.FLOOR)] = WorldTypes.Tile.CLEAN_FLOOR
	chunk.objects[Vector3i(1,0,layers.WALL)] = WorldTypes.Tile.WALL
	chunk.objects[Vector3i(1,0,layers.ROOF)] = WorldTypes.Tile.ROOF_PANEL
	var chunks = {
		Vector2i.LEFT: {"terrain":chunk.terrain, "objects":chunk.objects},
		Vector2i.ZERO: {"terrain":chunk.terrain, "objects":{}}
	}
	var area = Rect2i(-32,0,64,32)
	var marks := OverviewArchitecture.collect(chunks,area)
	var plan = OverviewArchitecture.chart_plan(area,marks)
	check(plan.get_pixel(0,0)==Color(1,0,0,0),"surveyed path has its own ink")
	check(plan.get_pixel(1,0)==Color(0,1,1,1),"overlapping storeys retain their footprints")
	check(plan.get_pixel(31,0)==Color(0,0,0,0),"trees leave all four settlement channels empty")
	var plots = OverviewLandscape.chart_fields(chunks)
	check(plots[Vector2i.LEFT][0].b == 1.0/16.0,"sand is measured over the whole plot")
	check(plots[Vector2i.LEFT][7].r > 0.0 and plots[Vector2i.ZERO][0].r > 0.0,
		"forest ink crosses chunk boundaries")

	# Local revisions must replace every part of a plan, including an empty
	# chunk. Check the actual cropped textures and shader transform.
	for step in [1,2,4,8]:
		var job = OverviewMapJob.new()
		job.bounds = area
		job.stride = step
		job.chunks = chunks
		job.build()
		check(job.image.get_size() == area.size/step,"sample size follows chart scale")
		if step <= 2:
			var transform: Vector4 = job.architecture_uv
			var uv := Vector2(1.5,0.5)/Vector2(area.size)
			var pos := uv*Vector2(transform.x,transform.y)+Vector2(transform.z,transform.w)
			check(job.architecture.get_pixelv(Vector2i(pos*Vector2(job.architecture.get_size()))) == Color(0,1,1,1),
				"the plan stays on its world cell at both scales")
			check(job.structures.get_size() == Vector2i.ONE,"near surveys skip district uploads")
		else:
			check(job.structures.get_pixel(0,0).r > 0.0,"regional sheets count the wall")
			check(job.architecture.get_size() == Vector2i.ONE,"districts skip the street plan")
		var erased := OverviewMapJob.new()
		erased.bounds = area
		erased.stride = step
		erased.chunks = {Vector2i.LEFT:chunks[Vector2i.ZERO]}
		erased.build()
		check(erased.architecture.is_invisible() and erased.structures.get_pixel(0,0).r == 0.0,
			"removed buildings disappear at every zoom")
