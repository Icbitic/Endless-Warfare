extends SceneTree

# The world atlas is resident in a real game, even at island scale.
# Stop page delivery exactly when the camera crosses a chart boundary.
class DelayedPages extends RegionFixture:
	var paused = false
	var basin_reads := 0
	var predicted := 0
	func prefetch(_area: Rect2i, step: int) -> void:
		predicted = step

	func fetch(address: Vector3i, speculative: bool = false, survey: bool = false) -> Variant:
		if address == Vector3i.ZERO: basin_reads += 1
		return super.fetch(address,speculative,survey)

	func collect(area: Rect2i, step: int, output: Dictionary, survey: bool = false) -> bool:
		if paused and step > 0: return false
		return super.collect(area,step,output,survey)

const HARBOR = Vector2i(103644,-15960)
var center = HARBOR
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
	return Rect2i(center-size/2,size)

func frame(width: int) -> void:
	chart.scale = Vector2.ONE * SIZE.x / (width * WorldTypes.CELL_SIZE)
	chart.sync(area(width),center,true,Vector3.UP,Color.WHITE,1.0,1.0,false,width)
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
	var survey = chart._new_job(area(1200),LandscapeOverview.WORLD_STEP)
	survey.depths = pages.fetch(Vector3i.ZERO)
	pages.collect(area(4096),survey.stride,survey.pages)
	survey.build()
	survey.task_id = -1
	chart._survey = survey
	chart._eager = false
	# Magnify the resident atlas while the first island pages are delayed.
	# The shallow channel used to contain a hard rectangular band.
	pages.paused = true
	center = HARBOR + Vector2i(-54,184)
	await frame(860)
	var water = capture("shallows")
	var largest_jump = 0.0
	# The first shoal now has an inked shoreline at (555,196). Check the
	# pen and the water immediately offshore as separate surfaces.
	check(water.get_pixel(555,196).g < 0.45,"the resident coastline is inked at island zoom")
	for sample in [Vector2i(540,187),Vector2i(1057,593),Vector2i(834,739)]:
		for x in range(sample.x-8,sample.x+9):
			for y in range(sample.y-8,sample.y+8):
				largest_jump = maxf(largest_jump,absf(water.get_pixel(x,y).r-water.get_pixel(x,y+1).r))
	check(largest_jump < 0.04,"continuous shallow water on the magnified atlas")
	center = HARBOR
	pages.paused = false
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
		var land = image.get_pixel(690,500)
		var sea = image.get_pixel(1000,550)
		check(land.r > land.b and sea.r < sea.b,"dry shelf and channel survive the handoff")
		# A shallow south-facing beach. Every column must cross one
		# unbroken nib, even halfway through the change of sample scale.
		for x in range(560,582):
			var ink = 0
			var darkest = 1.0
			for y in range(739,761):
				var green = image.get_pixel(x,y).g
				darkest = minf(darkest,green)
				ink += int(green < 0.5)
			check(darkest < 0.42 and ink in [1,2],"single coastline at x=%d" % x)
	await frame(1200)
	check(chart._previous.visible and chart._stride == 2,"cached zoom starts a blend")
	await frame(1440)
	check(chart._stride == 4 and chart._blend > 0.5,"wheel reversal returns directly to the dominant layer")
	await settle(1200)
	var restored = capture("return")
	check(island.get_data() == restored.get_data(),"returning to the initial zoom reproduces the same pixels")
	check(chart._stride == 2,"zoom in restores the island survey")
	await travel_under_load()
	await drag_with_parent()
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
	check(pages.basin_reads == 1,"regional charts reuse the uploaded world depth survey")
	await check_partial_sheet()
	await check_close_chart()
	await check_names(world)
	await cold_connection()
	print("CHART_ZOOM_RESULT: ","PASS" if failures == 0 else "FAIL")
	quit(int(failures>0))

func check_close_chart() -> void:
	# The first chart and the resident atlas use the same paper, even if
	# settlement data or the next survey has not arrived yet.
	center = HARBOR
	for width in [520,210]:
		await settle(width)
		var first = capture("near_%d" % width)
		var districts: Texture2D = chart._material.get_shader_parameter("structures")
		check(districts.get_size() == Vector2.ONE,"close chart uses only the street plan at %d" % width)
		var plan: Texture2D = chart._material.get_shader_parameter("architecture")
		check(plan.get_size().x > 1 and not plan.get_image().is_invisible(),"live settlement plan at %d" % width)
		pages.paused = true
		await frame(width+12)
		await frame(width)
		check(first.get_data() == view.get_texture().get_image().get_data(),"short wheel reversal preserves the close chart")
		pages.paused = false

func check_partial_sheet() -> void:
	# Leave the old island sheet covering only the left 39% of the screen.
	# Exercise both metre and two-metre sheets with the resident chart.
	pages.paused = false
	for step in [1,2]:
		var size = LandscapeOverview.TARGET_SIZE*step
		var margin = LandscapeOverview.island_margin(size,step,LandscapeOverview.ISLAND_MARGIN)
		for x in range(LandscapeOverview.GUARD*step):
			var view_area = Rect2i(Vector2i(x,-x)-margin,size+2*margin)
			var bounds = LandscapeOverview.sample_bounds(view_area,step)
			check(bounds.get_area() <= 1048576*step*step,"island guard fits native raster at every alignment")
	for width in [620,900,1040]:
		center = HARBOR
		await settle(width)
		var edge = chart._cover.end.x
		var detail = chart._display.texture
		chart._completed.clear()
		pages.paused = true
		center.x = edge - width/2 + width/12
		await frame(width)
		var weight: float = chart._material.get_shader_parameter("layer_opacity")
		check(weight == 1.0 and chart._display.texture == detail,"dragging retains island detail")
		center.x = edge + width/9
		await frame(width)
		check(chart._display.texture == detail and chart._backdrop.visible and
			chart._material.get_shader_parameter("layer_opacity") == 1.0,
			"a stalled drag only uses the atlas at the exposed edge")
		var waiting = capture("edge_%d" % width)
		pages.paused = false
		await settle(width)
		var loaded = capture("loaded_%d" % width)
		# Compare the same open channel on both sides of the old sheet edge.
		var error = 0.0
		for x in [445,496,520,650]:
			for y in range(320,480,8):
				var a = waiting.get_pixel(x,y)
				var b = loaded.get_pixel(x,y)
				error += maxf(absf(a.r-b.r),maxf(absf(a.g-b.g),absf(a.b-b.b)))
		check(error/80.0 < 0.045, "no pale water band before detail arrives at %d" % width)
	center = HARBOR

func check_names(world: WorldData) -> void:
	# Test the lettering separately. The fixture only carries a small
	# region of the global backing survey, but it has the full gazetteer.
	var names := preload("res://core/rendering/chart_names.gd").new()
	view.add_child(names)
	chart.hide()
	names.position = Vector2(SIZE)*0.5
	names.bind_world(world)
	const PERIOD = WorldGeography.CIRCUMFERENCE
	const WIDTH = 196608
	names.scale = Vector2.ONE * SIZE.x / (WIDTH * WorldTypes.CELL_SIZE)
	var reference: PackedByteArray
	for x in [PERIOD/2,-PERIOD/2]:
		center = Vector2i(x,0)
		names.sync(area(WIDTH),center,WIDTH,float(SIZE.x)/WIDTH,true)
		await process_frame
		RenderingServer.force_draw(false)
		var image = view.get_texture().get_image().get_data()
		if reference.is_empty(): reference = image
		else: check(reference == image,"names are identical across a longitude rebase")
	check(names.visible and names._text.size() > 2, "world survey supplied readable names")
	var page: PackedByteArray = pages.fetch(names.ADDRESS)
	var bytes := page.size()
	names.bind_world(null)
	await process_frame
	RenderingServer.force_draw(false)
	check(view.get_texture().get_image().get_data() != reference, "chart names leave visible ink")
	check(bytes > 0 and pages.fetch(names.ADDRESS).size() == bytes,"rebinding leaves the cached survey intact")
	names.queue_free()
	chart.show()
	center = HARBOR

func cold_connection() -> void:
	# No archive and no replies yet. Keep the foreground independent of
	# the background atlas, even after a reconnect in the middle of a pan.
	var ocean = WorldData.new(0,12345)
	ocean.generation_info = {"streaming":true}
	ocean.pages = MapPages.new()
	chart.bind_world(ocean)
	chart._eager = true
	await frame(120000)
	var survey = chart._survey
	check(survey and survey.wrapped and chart._job and not chart._job.wrapped,
		"a regional view streams without waiting for a full circuit of the world")
	await frame(WorldGeography.CIRCUMFERENCE)
	check(chart._job == null and chart._survey == survey, "only one job fetches the global survey")
	center = Vector2i(5051,784)
	var sheet = chart._new_job(area(1200),2)
	center.x += 113
	check(sheet.bounds.encloses(area(1550)), "pan and zoom retain the coast during first load")
	chart.bind_world(ocean)
	check(survey.cancelled(),"a disconnected survey cannot publish into the new session")

func drag_with_parent() -> void:
	# A coarser cached sheet covers the whole viewport as the detailed
	# one slips a single cell short. Only the new margin needs a fallback.
	await settle(3400)
	var outer = chart._cover
	pages.predicted = 0
	await frame(2800)
	check(pages.predicted == 4,"approaching an island prepares the finer sheet")
	await settle(1440)
	var detailed = chart._display.texture
	center.x = chart._cover.end.x - 720 + 1
	check(outer.encloses(area(1440)), "cached parent covers the drag")
	pages.paused = true
	for i in 8:
		await frame(1440)
		check(chart._backdrop.visible and chart._display.texture == detailed and not chart._previous.visible,
			"waiting at a page edge keeps the detailed sheet")
	center = HARBOR
	pages.paused = false
	await settle(1440)
	for width in [2540,2562,2559,2590,2550]:
		check(chart._requested_stride(area(width).size) == 4,"small reversals stay on the same scale")
	check(chart._requested_stride(area(2700).size) == 8,"deliberate zoom changes scale")

func travel_under_load() -> void:
	await settle(1440)
	var reference = capture("harbor")
	pages.paused = true
	for cold in [false,true]:
		if cold: chart._completed.clear()
		center = HARBOR + Vector2i(3900,0)
		await frame(1440)
		center = HARBOR
		for width in [85000,25000,5500,1440]:
			await frame(width)
		# Check the first frame as well as the end of the blend. A stale
		# outgoing chart can hide a perfectly good incoming one.
		for i in 20:
			if i in [0,4,19]:
				var image = capture("return_%d_%d" % [int(cold),i])
				var dry = 0
				var kept = 0
				for y in range(8,SIZE.y,6):
					for x in range(8,SIZE.x,6):
						var a = reference.get_pixel(x,y)
						var b = image.get_pixel(x,y)
						if a.r > a.b+0.025:
							dry += 1
							kept += int(b.r>b.b)
				check(dry > 1500 and kept > 0.81*dry,"mainland and off-lying islets survive fast travel")
				var sea = image.get_pixel(1000,550)
				check(sea.r < sea.b,"the adjoining channel stays water")
			await frame(1440)
		pages.paused = false
		await settle(1440)
		pages.paused = true
	pages.paused = false
