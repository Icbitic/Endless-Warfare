extends SceneTree

# The sun above a distant longitude belongs to that longitude. Turning the
# band by half a day should only permute the columns, even at the poles.
const Capture = preload("res://tests/support/native_capture.gd")
var view: SubViewport
var renderer: WorldRenderer
var directory = ""
var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error("BAND LIGHT: " + message)

func _run() -> void:
	var args = OS.get_cmdline_user_args()
	if not args.is_empty():
		directory = args[0]
		DirAccess.make_dir_recursive_absolute(directory)
	RenderingServer.render_loop_enabled = false
	view = SubViewport.new()
	view.size = Vector2i(1280,336)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	view.add_child(renderer)
	var world = WorldData.new(0,99)
	world.generation_info = {"version": TerrainGenerationProfile.VERSION,
		"profile": TerrainGenerationProfile.new().snapshot(), "start": [0,0],
		"streaming": ProceduralTerrain.descriptor()}
	world.climate_enabled = true
	renderer.scale = Vector2.ONE * float(view.size.x) / (WorldGeography.CIRCUMFERENCE * WorldTypes.CELL_SIZE)
	renderer.environment.fixed_days = 0.5
	renderer.set_animation_time(12.5)
	renderer.bind_world(world)
	var frames: Array[Image] = []
	for longitude in [0,180]:
		var focus = Vector2(WorldGeography.cell_at(longitude,0))
		renderer.position = Vector2(view.size) * 0.5 - (focus - Vector2(renderer.cell_origin)) * WorldTypes.CELL_SIZE * renderer.scale
		for days in [0.5,0.25,24.5,72.83333]:
			renderer.environment.fixed_days = days
			check(await Capture.settle(self,renderer),"settled view of the band")
			var image = view.get_texture().get_image()
			image.convert(Image.FORMAT_RGBA8)
			if directory:
				image.save_png(directory.path_join("%d-%.2f.png" % [longitude,days]))
			if longitude == 0: frames.append(image)
			else: _compare(frames.pop_front(),image,days)
	print("BAND_LIGHT_RESULT: ", "PASS" if failures == 0 else "FAIL")
	quit(int(failures > 0))

func _compare(first: Image, second: Image, days: float) -> void:
	var width = first.get_width()
	var half = width / 2
	var peak = 0
	var lightest = 0.0
	var darkest = 255.0
	var a = first.get_data()
	var b = second.get_data()
	# Exclude the top and bottom margins outside the band.
	for x in range(0,width,4):
		var level = 0
		for y in range(12,view.size.y-12,4):
			var start = (y*width + x) * 4
			var turned = (y*width + (x+half)%width) * 4
			for channel in 3:
				peak = maxi(peak,absi(a[start+channel] - b[turned+channel]))
			level += a[start+1]
		var average = level * 4.0 / (view.size.y-24)
		lightest = maxf(lightest,average)
		darkest = minf(darkest,average)
	print("BAND_ROTATION day=", days, " max_delta=",peak," green_range=", lightest-darkest)
	check(peak <= 2,"local sky is stable across a half-turn at day %f" % days)
	check(lightest-darkest > 24,"day and night are both visible")
