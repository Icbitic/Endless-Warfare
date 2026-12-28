extends SceneTree
const FloorReference = preload("res://tests/support/floor_reference.gd")

# Check the production composite against a CPU-blitted artwork fixture while
# zooming and gliding. The oracle has no chunk meshes, shaders or camera logic.
var failures := 0
var view: SubViewport
var reference: SubViewport
var camera: WorldCamera
var renderer: WorldRenderer

func _initialize():
	call_deferred("_run")

func check(condition: bool, message: String):
	if not condition:
		failures += 1
		push_error("CAMERA_RENDER: " + message)

func make_view() -> SubViewport:
	var result := SubViewport.new()
	result.size = Vector2i(640, 400)
	result.snap_2d_transforms_to_pixel = true
	result.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(result)
	return result

func make_renderer(parent: SubViewport, world: WorldData) -> WorldRenderer:
	var result: WorldRenderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	result.procedural_grass = false
	result.foliage_lighting = false
	result.environmental_animation = false
	result.water_effects = false # Isolate camera sampling from water styling.
	result.cloud_shadows = false
	result.island_ground_enabled = false
	result.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	parent.add_child(result)
	# The CPU oracle contains atlas terrain only. Habitat decoration and its
	# pigment overrides have separate production-render fixtures.
	result._visuals.mesh_objects.details_enabled = false
	result._visuals.mesh_objects.island_details_enabled = false
	result.bind_world(world)
	# Compare the same authored texels. Meadow shading intentionally replaces
	# grass speckles in the spatial view and is checked in the foliage fixtures.
	result._foliage_pass.set_parameter("meadow_enabled", false)
	return result

func _run():
	if DisplayServer.get_name() == "headless":
		push_error("Camera pixel checks require a graphical renderer")
		quit(1)
		return
	var world := WorldData.new(64, 17)
	world.notifications_enabled = false
	for y in range(64):
		for x in range(64):
			world.set_cell(x, y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.LAND)
			if (x + y) % 3 != 0:
				world.set_cell(x, y, WorldTypes.Layer.FLOOR, WorldTypes.Tile.CLEAN_FLOOR)
	world.notifications_enabled = true
	view = make_view()
	reference = make_view()
	camera = load("res://game_world/camera.tscn").instantiate()
	view.add_child(camera)
	camera.configure(64)
	camera.set_process(false)
	# Native activation may arrive after the first render and cancel a zoom.
	# This fixture advances the camera explicitly; focus/input cancellation is
	# verified separately in camera_test.gd and desktop_controls_test.gd.
	camera.get_window().focus_exited.disconnect(camera._on_focus_exited)
	camera.get_window().focus_entered.disconnect(camera._on_focus_entered)
	camera.set_process_input(false)
	camera.set_process_unhandled_input(false)
	renderer = make_renderer(view, world)
	var artwork := Sprite2D.new()
	artwork.centered = false
	artwork.scale = Vector2.ONE / WorldTypes.PIXELS_PER_UNIT
	artwork.region_enabled = true
	artwork.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	artwork.texture = ImageTexture.create_from_image(reference_image(world, renderer._visuals))
	# Integrate each painted pixel's overlap with this screen pixel. This
	# independent reference uses nine explicit rectangle intersections, while
	# the production shader combines neighbouring taps using hardware filtering.
	var reference_sampler := Shader.new()
	reference_sampler.code = """shader_type canvas_item;
void fragment() {
	vec2 at = UV * vec2(textureSize(TEXTURE,0));
	vec2 span = fwidth(at);
	// At 2x or closer, a display pixel must carry the original colour.
	if (span.x <= 0.5) {
		COLOR = texelFetch(TEXTURE,ivec2(floor(at + 0.001)),0);
	} else {
		// At the first wheel steps the footprint shrinks quadratically
		// from one whole texel at 1:1 to a single point at 2:1.
		if (span.x < 1.0) {
			vec2 radius = span - 0.5;
			span = max(vec2(0.001), 4.0 * radius * radius);
		}
		vec2 lo = at - span*0.5, hi = at + span*0.5;
		vec4 sum = vec4(0.0);
		for (int y=-1; y<=1; ++y) {
			for (int x=-1; x<=1; ++x) {
				vec2 pixel = floor(at)+vec2(float(x),float(y));
				vec2 width = max(vec2(0.0),min(pixel+1.0,hi)-max(pixel,lo));
				sum += texelFetch(TEXTURE,clamp(ivec2(pixel),ivec2(0),textureSize(TEXTURE,0)-ivec2(1)),0)*width.x*width.y;
			}
		}
		COLOR = sum / (span.x*span.y);
	}
}"""
	var reference_material := ShaderMaterial.new()
	reference_material.shader = reference_sampler
	artwork.material = reference_material
	reference.add_child(artwork)
	var deadline := Time.get_ticks_msec() + 8000
	while not renderer.is_idle():
		await process_frame
		if Time.get_ticks_msec() > deadline:
			check(false, "fixture streaming settles")
			quit(1)
			return
	renderer.set_process(false)
	var odd := 0
	var even := 0
	var compared := 0
	var maximum_mismatches := 0
	var blended := 0
	for phase in range(8):
		# Exercise odd/even output dimensions even though native overscan
		# allocations now stay aligned to the stable world grid.
		view.size = Vector2i(640, 400) + Vector2i.ONE * (phase % 2)
		reference.size = view.size
		if phase < 2:
			camera._request_zoom(pow(1.18, 1.0 if phase == 0 else -1.0), Vector2(389, 227))
		else:
			camera._pan_velocity = Vector2(640, -160) * (1.0 if phase % 2 == 0 else -1.0)
			camera._gliding = true
			if phase >= 6:
				# Non-integer magnification used to soften alternate edges.
				camera.restore_view(camera.position,Vector2.ONE * (4.73 if phase == 6 else 5.44))
				camera._pan_velocity = Vector2(1800,-450) * (1.0 if phase==6 else -1.0)
				camera._gliding = true
			elif phase >= 4:
				camera._request_zoom(pow(1.15, 1.0 if phase == 4 else -1.0), Vector2(389, 227))
		var before := camera.position
		var destination := camera.target_zoom.x
		for frame in range(60 if phase >= 6 else 40):
			# This fixture tests rendering even when desktop automation changes
			# the foreground app; native focus cancellation has its own input tests.
			camera._window_focused = true
			blended += int(camera._gliding and camera.zoom != camera.target_zoom)
			camera._process(1.0 / 60.0)
			renderer._process(0.0)
			reference.canvas_transform = view.canvas_transform
			# Match the composite's crop so the two independently snapped
			# CanvasItem translations cannot introduce a reference-only texel tie.
			# The CPU image still owns every expected world pigment and mask.
			var expected_bounds = renderer._foliage_pass.native_view().bounds
			artwork.position = expected_bounds.position
			artwork.region_rect = Rect2(expected_bounds.position * WorldTypes.PIXELS_PER_UNIT, expected_bounds.size * WorldTypes.PIXELS_PER_UNIT)
			await process_frame
			RenderingServer.force_draw(false)
			var pass_view := renderer._foliage_pass
			var rect: Rect2 = pass_view._last_rect
			var drawn_origin := pass_view.display.position + pass_view.display.get_rect().position
			check(drawn_origin.is_equal_approx(rect.position), "rendered pixel grid remains fixed as viewport dimensions change")
			odd += int(view.size.x % 2 != 0 or view.size.y % 2 != 0)
			even += int(view.size.x % 2 == 0 and view.size.y % 2 == 0)
			var actual := view.get_texture().get_image()
			var expected := reference.get_texture().get_image()
			var inverse := view.canvas_transform.affine_inverse()
			# Pixel snapping rounds the composite and the reference artwork in
			# screen space. Their texel ties can differ by at most half a screen pixel.
			var edge_margin := 0.5 / camera.zoom.x + 0.01
			var mismatches := 0
			for y in range(20, 380, 4):
				for x in range(20, 620, 4):
					var world_point := inverse * (Vector2(x, y) + Vector2(0.5, 0.5))
					var fraction := world_point - world_point.floor()
					# Compare opaque interiors, including the floor checker pattern.
					if fraction.x < edge_margin or fraction.x > 1.0 - edge_margin or fraction.y < edge_margin or fraction.y > 1.0 - edge_margin:
						continue
					compared += 1
					# Metal rounds the linear interpolation weights between texels.
					# Allow only one 8-bit level per colour channel.
					var difference = actual.get_pixel(x,y) - expected.get_pixel(x,y)
					var displaced = maxf(maxf(absf(difference.r),absf(difference.g)),absf(difference.b)) > 1.01/255.0 or difference.a != 0.0
					if displaced and mismatches < 4:
						print("CAMERA_PIXEL ",JSON.stringify({"screen":[x,y],"world":[world_point.x,world_point.y],"fraction":[fraction.x,fraction.y],"margin":edge_margin,"actual":actual.get_pixel(x,y).to_html(),"expected":expected.get_pixel(x,y).to_html()}))
					mismatches += int(displaced)
			maximum_mismatches = maxi(maximum_mismatches, mismatches)
			if mismatches > 0:
				check(false, "camera phase %d frame %d has %d displaced terrain pixels" % [phase, frame, mismatches])
				# One pair is sufficient to diagnose the failure without flooding disk.
				actual.save_png("/tmp/endless-camera-actual.png")
				expected.save_png("/tmp/endless-camera-expected.png")
				break
		check(is_equal_approx(camera.zoom.x, destination), "each rendered zoom sequence reaches its target")
		if phase >= 2:
			check(camera.position.distance_to(before) > 30.0 and camera._pan_velocity.is_zero_approx(), "rendered glide moves across fractional pixels and settles")
	check(odd > 0 and even > 0 and compared > 10000 and blended > 0, "zoom regression includes odd/even viewport sizes, visible terrain and simultaneous gliding")
	await _check_stretched_view()
	print("CAMERA_RENDER_RESULT: ", "PASS" if failures == 0 else "FAIL", "; compared=", compared, "; max_mismatches=", maximum_mismatches, "; odd=", odd, "; even=", even, "; blended=", blended)
	quit(0 if failures == 0 else 1)

func _check_stretched_view() -> void:
	# This reproduces 1440 x 900 over a 1280 x 800 canvas at half size.
	# Move one physical pixel per frame. Rounding before the 9/8 stretch
	# changes the colour of an edge as it crosses a monitor pixel.
	var pass_view := renderer._foliage_pass
	view.size_2d_override = Vector2i(640,400)
	view.size_2d_override_stretch = true
	view.size = Vector2i(720,450)
	pass_view.camera_relative = true
	await process_frame
	var stretch := view.get_final_transform().get_scale().x
	check(is_equal_approx(stretch, 1.125), "fractional display stretch")
	camera.restore_view(Vector2(256,256), Vector2.ONE * 3.23)
	camera.fit_art_pixels()
	var fitted := camera.target_zoom
	check(is_equal_approx(fitted.x * stretch, 4.0), "whole-pixel command accounts for the window")
	var first: Image
	var changed := 0
	for step in range(9):
		var focus := Vector2(256,256) - camera.offset + Vector2(step,-step) / 4.0
		camera.restore_view(focus, fitted)
		camera.force_update_scroll()
		renderer._process(0.0)
		await process_frame
		RenderingServer.force_draw(false)
		var frame := view.get_texture().get_image()
		if step == 0:
			first = frame
			continue
		for y in range(96,354,3):
			for x in range(96,624,3):
				var delta := first.get_pixel(x,y) - frame.get_pixel(x-step,y+step)
				if maxf(absf(delta.r),maxf(absf(delta.g),absf(delta.b))) > 1.01 / 255.0:
					changed += 1
	check(changed == 0, "artwork stays sharp during a stretched pan (%d changed samples)" % changed)

	# A far camera on a half-pixel tie used to move a whole pixel when the
	# ocean changed local origin. Keep the transformed crop exactly fixed.
	camera.configure(0)
	var distant := Vector2i(314784, -50528)
	var distant_focus := Vector2(0.25, 127.625)
	var crop := Rect2(-128,-64,256,256)
	for scale_factor: float in [3.0, 1.0, 1.593]:
		var level := Vector2.ONE * (WorldTypes.PIXELS_PER_UNIT * scale_factor / stretch)
		var before: Vector4
		for shift: Vector2i in [Vector2i.ZERO, Vector2i(256,-256)]:
			var movement := Vector2(shift) * WorldTypes.CELL_SIZE
			camera.restore_view(distant_focus - movement, level, distant + shift)
			pass_view.set_origin(camera.cell_origin)
			pass_view._set_display_rect(Rect2(crop.position - movement, crop.size))
			var raster: Vector4 = pass_view._output_material.get_shader_parameter("raster")
			if shift == Vector2i.ZERO:
				before = raster
			else:
				check(raster == before, "floating origin preserves the display grid at " + str(scale_factor))

func reference_image(world: WorldData, visuals: TileVisuals) -> Image:
	var image := Image.create(world.map_size * WorldTypes.CELL_PIXELS, world.map_size * WorldTypes.CELL_PIXELS, false, Image.FORMAT_RGBA8)
	var atlas := visuals.texture.get_image()
	var bounds := Rect2i(Vector2i.ZERO, image.get_size())
	for y in range(-1, world.map_size):
		for x in range(-1, world.map_size):
			var mask := 0
			for bit in range(4):
				mask |= int(world.contains(Vector2i(x + bit % 2, y + bit / 2))) << bit
			var rect := Rect2i(Vector2i(x,y) * WorldTypes.CELL_PIXELS + Vector2i.ONE * (WorldTypes.CELL_PIXELS / 2),Vector2i.ONE * WorldTypes.CELL_PIXELS)
			var clipped := rect.intersection(bounds)
			var source := Rect2i(visuals.terrain_region(mask, Vector2i(x, y)))
			image.blit_rect(atlas, Rect2i(source.position + clipped.position - rect.position, clipped.size), clipped.position)
	var floors = FloorReference.paint(world,visuals,atlas)
	image.blend_rect(floors,bounds,Vector2i.ZERO)
	return image
