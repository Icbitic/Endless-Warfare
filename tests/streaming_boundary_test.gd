extends SceneTree

# Exercise the real composite shader at unresolved edge/corner pixels, then
# move the production camera through a deliberately delayed upload frontier.
# Holding uploads makes the intermediate frames reproducible across machines.
var failures = 0
var directory = "res://builds/validation/streaming_boundary_test"
var view: SubViewport
var renderer: WorldRenderer
var max_edge_step = 0.0
var samples = []

func _initialize() -> void: call_deferred("run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("STREAMING_BOUNDARY: "+message)

func draw() -> void:
	await process_frame
	RenderingServer.force_draw(false)

func capture(name: String) -> Image:
	await draw()
	var image = view.get_texture().get_image()
	image.save_png(directory.path_join(name+".png"))
	return image

func mask_regression() -> void:
	view = SubViewport.new()
	view.size = Vector2i(512,512)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var background = ColorRect.new()
	background.color = Color.BLACK
	background.size = Vector2(512,512)
	view.add_child(background)
	var white = Image.create(512,512,false,Image.FORMAT_RGBA8)
	white.fill(Color.WHITE)
	var sprite = Sprite2D.new()
	sprite.centered = false
	sprite.texture = ImageTexture.create_from_image(white)
	var material = ShaderMaterial.new()
	material.shader = preload("res://core/rendering/native_detail_composite.gdshader")
	material.set_shader_parameter("native_size",Vector2(512,512))
	material.set_shader_parameter("coverage_offset",Vector2(256,256))
	var ready = Image.create(4,4,false,Image.FORMAT_R8)
	ready.fill(Color.WHITE)
	ready.set_pixel(2,2,Color.BLACK)
	var texture = ImageTexture.create_from_image(ready)
	material.set_shader_parameter("chunk_reveal",texture)
	material.set_shader_parameter("reveal_enabled",true)
	sprite.material = material
	view.add_child(sprite)
	var image = await capture("frontier-mask")
	# A diagonal missing chunk meets two complete edges at (256,256). There
	# must be no visible one-pixel jump into the square hole at that junction.
	for y in range(200,265):
		for x in range(200,265):
			var value = image.get_pixel(x,y).r
			max_edge_step = maxf(max_edge_step,maxf(absf(value-image.get_pixel(x+1,y).r),absf(value-image.get_pixel(x,y+1).r)))
	check(image.get_pixel(255,255).r<0.02,"diagonal gaps cannot expose a hard loaded corner")
	check(max_edge_step<0.04,"native-pixel changes across unresolved edges stay gradual")
	check(image.get_pixel(128,128).r>0.99,"complete terrain away from the frontier retains full opacity")
	check(image.get_pixel(300,300).r<0.01,"unresolved terrain remains covered by the backdrop")
	var previous = image
	for progress in [0.25,0.5,0.75,1.0]:
		ready.set_pixel(2,2,Color(progress,0,0))
		texture.update(ready)
		await draw()
		image = view.get_texture().get_image()
		var decreases = 0
		for y in range(128,384,4):
			for x in range(128,384,4):
				decreases += int(image.get_pixel(x,y).r+0.005<previous.get_pixel(x,y).r)
		check(decreases==0,"new uploads reveal monotonically instead of pulsing completed neighbours")
		previous = image
	material.set_shader_parameter("reveal_enabled",false)
	await draw()
	check(view.get_texture().get_image().get_pixel(256,256).r>0.99,"settled composition bypasses the loading mask")
	view.queue_free()
	await process_frame

func focus(point: Vector2) -> void:
	var zoom = view.size.x/(80.0*8.0)
	renderer.scale = Vector2.ONE*zoom
	renderer.position = Vector2(view.size)*0.5-point*8.0*zoom

func sync_frontier(delta: float, gaps: bool) -> void:
	renderer._foliage_pass.sync_camera()
	renderer._overview.sync(renderer.visible_cell_rect(),renderer.cell_origin,true,renderer._foliage_pass.sun_direction(),
		renderer._foliage_pass.sun_colour(),renderer._foliage_pass.sun_energy(),renderer.ambient_fill,true,80.0)
	renderer._foliage_pass.sync_output(delta,true,gaps,renderer.visible_cell_rect())
	renderer._sync_presentation(delta)

func game_regression() -> void:
	view = SubViewport.new()
	view.size = Vector2i(1280,800)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.environmental_animation = false
	renderer.cloud_shadows = false
	view.add_child(renderer)
	renderer.set_animation_time(0)
	focus(Vector2(192,192))
	renderer.bind_world(IslandFixture.create(99,null,true).world)
	var deadline = Time.get_ticks_msec()+45000
	while not renderer.is_idle() and Time.get_ticks_msec()<deadline: await draw()
	check(renderer.is_idle(),"production fixture settles")
	check(renderer.has_complete_coverage(false), "launcher accepts a settled native view")
	var complete = await capture("complete")
	var original = renderer.active_chunks.keys()
	renderer.set_process(false)
	# In a centred 80-cell view the first outside column is 24
	# cells away. At 18 cells of travel its edge enters the fade.
	var pass_view = renderer._foliage_pass
	var fringe = Vector2i(8,6)
	check(fringe in original, "frontier fixture includes an offscreen neighbour")
	pass_view._chunk_reveal[fringe] = 0.0
	sync_frontier(0.01, false)
	check(pass_view._chunk_reveal[fringe] > 0.0 and not pass_view.output_is_warming(),
		"offscreen chunks warm without drawing a hidden landscape")
	focus(Vector2(211,192))
	sync_frontier(0.0, false)
	check(pass_view.output_is_warming(), "a neighbour inside the six-cell fade still reveals")
	focus(Vector2(192,192))
	sync_frontier(1.0, false)
	# Scheduling is held only in this fixture: the same GPU nodes/materials
	# and chunk reveal path are used during actual network/worker delays.
	for coords in original:
		if coords.x>=6: renderer._set_visible(coords,false)
	sync_frontier(0,true)
	var gap = await capture("loading-frontier")
	check(renderer.has_complete_coverage(), "moving camera can use the landscape behind a gap")
	check(not renderer.has_complete_coverage(false), "launcher holds control over an unresolved frontier")
	check(gap.get_data()!=complete.get_data(),"fixture exercises a real differing unresolved area")
	renderer.sun_color = Color("ffbf85")
	renderer.sun_energy = 0.55
	sync_frontier(0,true)
	var warm = await capture("loading-warm-sun")
	check(warm.get_pixel(1000,160)!=gap.get_pixel(1000,160),"backdrop retains dynamic sun colour and strength")
	check(warm.get_pixel(200,600)!=gap.get_pixel(200,600),"completed native terrain retains dynamic sunlight beside a gap")
	renderer.sun_color = Color.WHITE
	renderer.sun_energy = 1.0
	var resumed = false
	for frame in range(32):
		focus(Vector2(180+frame*1.1,192+frame*0.25))
		if frame==8:
			for coords in original:
				if coords.x>=6:
					renderer._foliage_pass._chunk_reveal[coords] = 0.0
					renderer._set_visible(coords,true)
			resumed = true
		sync_frontier(1.0/60.0,not resumed)
		await draw()
		if frame == 8: check(not renderer.has_complete_coverage(false), "a first upload still needs light and reveal")
		samples.append({"frame":frame,"weight":renderer.overview_weight,"warming":renderer._foliage_pass.output_is_warming()})
		if frame%2==0: view.get_texture().get_image().save_png(directory.path_join("pan-%02d.png" % frame))
		check(renderer.overview_weight==0.0,"loading cannot retarget the whole close view into landscape mode")
	focus(Vector2(192,192))
	sync_frontier(1.0,false)
	var restored = await capture("restored")
	check(renderer.has_complete_coverage(false), "launcher can release control when detail returns")
	check(restored.get_data()==complete.get_data(),"settled artwork and shadows return pixel-exactly after the reveal")
	check(renderer._cache.size()<=renderer.max_cached_chunks,"streaming does not enlarge mesh residency")
	view.queue_free()
	await process_frame

func run() -> void:
	if not OS.get_cmdline_user_args().is_empty(): directory = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(directory)
	Engine.max_fps = 60
	await mask_regression()
	await game_regression()
	var report = {"failures":failures,"maximum_native_edge_step":max_edge_step,"production_renderer":true,
		"held_upload_fixture":true,"original_tree_pixels":40,"cell_pixels": WorldTypes.CELL_PIXELS,"samples":samples}
	FileAccess.open(directory.path_join("qa.json"),FileAccess.WRITE).store_string(JSON.stringify(report,"\t")+"\n")
	print("STREAMING_BOUNDARY_RESULT: ","PASS" if failures==0 else "FAIL","; largest_pixel_step=",max_edge_step," failures=",failures)
	quit(int(failures>0))
