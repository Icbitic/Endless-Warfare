extends SceneTree

# The world atlas is resident in a real game, even at island scale.
# Stop page delivery exactly when the camera crosses a chart boundary.
class DelayedPages extends RegionFixture:
	var paused = false
	func collect(area: Rect2i, step: int, output: Dictionary) -> bool:
		if paused and step > 0: return false
		return super.collect(area,step,output)

const CENTER = Vector2i(366300,-51800)
const SIZE = Vector2i(1280,800)
var pages = DelayedPages.new(18)
var chart = LandscapeOverview.new()
var view = SubViewport.new()
var failures = 0
var directory = "res://builds/validation/chart_zoom_test"

func _initialize() -> void: call_deferred("run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("CHART_ZOOM: "+message)

func area(width: int) -> Rect2i:
	var size = Vector2i(width,width*SIZE.y/SIZE.x)
	return Rect2i(CENTER-size/2,size)

func frame(width: int) -> void:
	chart.scale = Vector2.ONE * SIZE.x / (width * WorldTypes.CELL_SIZE)
	chart.sync(area(width),CENTER,true,Vector3.UP,Color.WHITE,1.0,1.0,false,width)
	await process_frame
	RenderingServer.force_draw(false)

func settle(width: int) -> void:
	var deadline = Time.get_ticks_msec()+30000
	await frame(width)
	while not chart.is_idle() and Time.get_ticks_msec() < deadline: await frame(width)
	check(chart.is_idle(),"chart settled at %d" % width)

func capture(label: String) -> Image:
	var image = view.get_texture().get_image()
	image.save_png(directory.path_join(label+".png"))
	print(label," stride=",chart._stride," cover=",chart._cover)
	return image

func run() -> void:
	Engine.max_fps = 60
	if not OS.get_cmdline_user_args().is_empty(): directory = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(directory)
	view.size = SIZE
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	view.add_child(chart)
	chart.position = Vector2(SIZE)/2.0
	var world = WorldData.new(0,18)
	world.generation_info = {"streaming":true}
	world.pages = pages
	chart.bind_world(world)
	chart.set_environment_parameter("geographic_climate",true)
	for material in chart._materials(): WaterVisuals.configure(material,WaterVisuals.noise_texture())
	chart.set_presented(true)
	# Only fetch the atlas page around this coast. The real wrapped texture
	# dimensions and server samples matter when the atlas is magnified.
	chart._eager = true
	var survey = chart._new_job(area(1200),LandscapeOverview.WORLD_STEP,false,false)
	survey.depths = pages.fetch(Vector3i.ZERO)
	pages.collect(area(4096),survey.stride,survey.pages)
	survey.build()
	survey.task_id = -1
	chart._survey = survey
	chart._eager = false
	await settle(1200)
	var island = capture("island")
	var coast = chart._display.texture
	pages.paused = true
	for width in [1280,1360,1440,1520,1440]:
		await frame(width)
		check(chart._display.texture == coast,"zoom lost the island while waiting at %d" % width)
		check(chart.has_coverage(area(width)),"an atlas covers any exposed margins")
		if width > 1280: check(not chart.is_idle(),"partial coverage is never final")
		if width == 1520: check(chart._backdrop.visible,"exercise the exposed edge")
	check(not chart._backdrop.visible,"downloaded outer samples cover the island and its neighbors")
	var waiting = capture("waiting")
	pages.paused = false
	var deadline = Time.get_ticks_msec()+30000
	while chart._stride == 2 and Time.get_ticks_msec() < deadline: await frame(1440)
	check(chart._previous.visible,"adjacent levels blend")
	while chart._blend < 0.45 and Time.get_ticks_msec() < deadline: await frame(1440)
	var middle = capture("blend")
	await settle(1440)
	var refined = capture("refined")
	for image in [waiting,middle,refined]:
		var land = image.get_pixel(899,542)
		var sea = image.get_pixel(426,522)
		check(land.r > land.b and sea.r < sea.b,"dry shelf and channel survive the handoff")
		# A shallow south-facing beach. Every column must cross one
		# unbroken nib, even halfway through the change of sample scale.
		for x in range(870,892):
			var ink = 0
			var darkest = 1.0
			for y in range(678,700):
				var green = image.get_pixel(x,y).g
				darkest = minf(darkest,green)
				ink += int(green < 0.5)
			check(darkest < 0.42 and ink in [1,2],"single coastline at x=%d" % x)
	await settle(1200)
	var restored = capture("return")
	check(island.get_data() == restored.get_data(),"returning to the initial zoom reproduces the same pixels")
	check(chart._stride == 2,"zoom in restores the island survey")
	# Cross island and regional resolutions in both directions. A late
	# response must not replace the finer map after the wheel reverses.
	for width in [2400,4800,6000]:
		await settle(width)
		var current = chart._display.texture
		pages.paused = true
		await frame(width*2)
		check(chart._stride < LandscapeOverview.WORLD_STEP,"no globe substitution when zooming out")
		await frame(width)
		pages.paused = false
		await settle(width)
		check(chart._display.texture == current,"wheel reversal retains the current chart at %d" % width)
	pages.paused = true
	await frame(9000)
	await frame(6000)
	check(chart._job == null,"reversing within a level releases the unused expansion")
	print("CHART_ZOOM_RESULT: ","PASS" if failures == 0 else "FAIL")
	quit(int(failures>0))
