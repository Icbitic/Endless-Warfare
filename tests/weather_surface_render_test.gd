extends SceneTree

var failures = 0
var checks: Array[Dictionary] = []
var renderer: WorldRenderer
var view: SubViewport
var output: String

func _initialize() -> void: call_deferred("_run")

func check(passed: bool, description: String) -> void:
	checks.append({"passed":passed,"check":description})
	if not passed:
		failures += 1
		push_error("WEATHER_SURFACE: " + description)

func capture(name: String) -> Image:
	for frame in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	var image = view.get_texture().get_image()
	image.save_png(output.path_join(name + ".png"))
	return image

func changed(a: Image, b: Image, area: Rect2i) -> int:
	var count = 0
	for y in range(area.position.y,area.end.y):
		for x in range(area.position.x,area.end.x): count += int(a.get_pixel(x,y) != b.get_pixel(x,y))
	return count

func check_snow_blanket() -> void:
	var probe = SubViewport.new()
	probe.size = Vector2i(256,256)
	probe.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(probe)
	var surface = ColorRect.new()
	surface.size = Vector2(256,256)
	var material = ShaderMaterial.new()
	var shader = Shader.new()
	shader.code = """shader_type canvas_item;
#include "res://core/rendering/weather_surface.gdshaderinc"
void fragment() {
	vec2 point = UV * 128.0;
	vec3 open = vec3(1.0, 0.0, 0.0);
	vec2 sun = vec2(-0.7, -0.8);
	vec4 snow = weather_ground_snow(point, open, sun);
	vec4 wrap_x = weather_ground_snow(point + vec2(65536.0, 0.0), open, sun);
	vec4 wrap_y = weather_ground_snow(point + vec2(0.0, 65536.0), open, sun);
	vec4 comparison = geographic_climate ? weather_snow_surface(point, open, sun) : weather_ground_snow(point, open, -sun);
	float wrap_error = max(length(snow - wrap_x), length(snow - wrap_y));
	COLOR = vec4(snow.a, wrap_error, length(snow.rgb - comparison.rgb) * snow.a, 1.0);
}"""
	material.shader = shader
	material.set_shader_parameter("weather_snow_cover",0.62)
	surface.material = material
	probe.add_child(surface)
	for frame in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	var strong = probe.get_texture().get_image()
	strong.save_png(output.path_join("snow-blanket-data.png"))
	material.set_shader_parameter("weather_snow_cover",0.06)
	for frame in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	var light = probe.get_texture().get_image()
	light.save_png(output.path_join("snow-dusting-data.png"))
	var dusting = light.get_pixel(0,0).r
	var uniform_dusting = dusting > 0.0 and dusting < 1.0
	var periodic = true
	var coverage = 0
	var shaded = 0
	for y in range(256):
		for x in range(256):
			var ink = strong.get_pixel(x,y)
			periodic = periodic and ink.g == 0.0
			uniform_dusting = uniform_dusting and light.get_pixel(x,y).r == dusting
			coverage += int(ink.r == 1.0)
			shaded += int(ink.b > 0.01)
	check(coverage == 256*256,"settled snow covers every exposed horizontal pixel at the default accumulation")
	check(uniform_dusting,"light accumulation gives a coherent thin coat instead of random bare holes")
	check(periodic,"snow pigment and coverage match exactly across the floating-origin world phase")
	check(shaded > 50,"snow depth tones respond to the sun direction")
	material.set_shader_parameter("geographic_climate", true)
	material.set_shader_parameter("climate_snow_drift", 1.0)
	material.set_shader_parameter("weather_snow_cover", 0.62)
	for frame in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	var drift = probe.get_texture().get_image()
	var borrowed_coverage = true
	var drift_periodic = true
	var drift_pixels = 0
	for y in range(256):
		for x in range(256):
			var ink = drift.get_pixel(x, y)
			borrowed_coverage = borrowed_coverage and ink.r == strong.get_pixel(x, y).r
			drift_periodic = drift_periodic and ink.g == 0.0
			drift_pixels += int(ink.b > 0.03)
	check(borrowed_coverage and drift_periodic, "polar wind drifts preserve snow coverage and wrap on both axes")
	check(drift_pixels > 4096, "polar ground develops drift tones separate from the sea ice palette")
	probe.queue_free()

func check_shaded_snow(covered: Image) -> void:
	# Inject a known ambient contact field into the actual terrain materials.
	# It must shade settled snow, rather than remove its coverage at AO=0.95.
	var contact = Image.create(258,324,false,Image.FORMAT_R8)
	contact.fill(Color(0.6,0.0,0.0))
	var texture = ImageTexture.create_from_image(contact)
	var originals: Array = []
	for chunk in renderer._foliage_pass.chunks.values():
		var material: ShaderMaterial = chunk.terrain_material
		originals.append([material,material.get_shader_parameter("contact_field")])
		material.set_shader_parameter("contact_field",texture)
	var shaded = await capture("snow-contact-shade")
	# The first three rows contain only ground. Tree crowns overhang the rows
	# below and correctly retain green foliage beneath their irregular caps.
	var area = Rect2i(0,0,512,3*16)
	var snow_pixels = 0
	for y in range(area.position.y,area.end.y):
		for x in range(area.position.x,area.end.x):
			var pigment = shaded.get_pixel(x,y)
			snow_pixels += int(pigment.b > pigment.g * 0.92)
	check(snow_pixels > area.get_area() * 0.95,"ambient shade retains snow instead of cutting bare ground into its shadow footprint")
	check(changed(covered,shaded,area) > 500,"ambient contact shade still darkens accumulated snow")
	for entry in originals: entry[0].set_shader_parameter("contact_field",entry[1])

func check_puddle_contours() -> void:
	# Render the production coverage function as data. The final world captures
	# below separately exercise substrate, reflections, lighting and roof shelter.
	var probe = SubViewport.new()
	probe.size = Vector2i(256,256)
	probe.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(probe)
	var surface = ColorRect.new()
	surface.size = Vector2(256,256)
	var material = ShaderMaterial.new()
	var shader = Shader.new()
	shader.code = """shader_type canvas_item;
#include "res://core/rendering/weather_surface.gdshaderinc"
void fragment() {
	vec2 bank;
	vec4 pool = weather_puddle(UV * 128.0,1.0,0.6,bank);
	COLOR = vec4(pool.x,pool.w,pool.z,1.0);
}"""
	material.shader = shader
	material.set_shader_parameter("weather_rain",0.8)
	surface.material = material
	probe.add_child(surface)
	for frame in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	var strong = probe.get_texture().get_image()
	strong.save_png(output.path_join("puddle-contour-strong.png"))
	material.set_shader_parameter("weather_rain",0.38)
	for frame in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	var light = probe.get_texture().get_image()
	light.save_png(output.path_join("puddle-contour-light.png"))
	var binary = true
	var clustered = true
	var fine_contours = 0
	var nested = true
	var coverage = 0
	for y in range(256):
		for x in range(256):
			var ink = strong.get_pixel(x,y)
			binary = binary and (ink.r == 0.0 or ink.r == 1.0) and (ink.g == 0.0 or ink.g == 1.0)
			clustered = clustered and ink == strong.get_pixel((x/2)*2,(y/2)*2)
			fine_contours += int(ink.r != strong.get_pixel((x/4)*4,(y/4)*4).r)
			nested = nested and light.get_pixel(x,y).r <= ink.r
			coverage += int(ink.r > 0.5)
	check(binary and clustered and fine_contours > 0,"puddle contours resolve two-native-pixel steps at sixteen pixels per cell")
	check(coverage > 512 and coverage < 32768,"puddle hollows leave most freely draining meadow visible")
	check(nested,"stronger rain expands existing puddle hollows without relocating them")
	await check_eaves(probe, material)
	probe.queue_free()

func check_eaves(probe: SubViewport, material: ShaderMaterial) -> void:
	# Repeat the same open edge across a chunk seam with two clocks.
	# The red channel is the fixed wet patch, green is a moving droplet.
	material.shader.code = """shader_type canvas_item;
#include "res://core/rendering/weather_surface.gdshaderinc"
uniform float clock;
void fragment() {
	vec2 p = UV * 128.0 + vec2(192.0);
	float depth = mod(floor(p.y * 2.0),16.0);
	vec3 edge = vec3(0.0,0.5 - (depth + 0.5) / 22.0,3.0 / 255.0);
	vec2 wet = weather_eave(p,edge,clock);
	vec2 wrap = weather_eave(p + vec2(65536.0),edge,clock);
	edge.x = 1.0;
	vec2 inside = weather_eave(p,edge,clock);
	COLOR = vec4(wet,length(wet - wrap) + length(inside),1.0);
}"""
	material.set_shader_parameter("weather_rain", 1.0)
	var images: Array[Image] = []
	for t in [0.0, 0.25]:
		material.set_shader_parameter("clock", t)
		for i in range(4):
			await process_frame
			RenderingServer.force_draw(false)
		images.append(probe.get_texture().get_image())
	var wet := 0
	var motion := 0
	var errors := 0
	for y in probe.size.y:
		for x in probe.size.x:
			var a := images[0].get_pixel(x, y)
			var b := images[1].get_pixel(x, y)
			wet += int(a.r > 0)
			motion += int(a.g != b.g)
			errors += int(a.r != b.r or a.b > 0 or b.b > 0)
	check(errors == 0, "drip lines stay anchored across the wrap and never reach covered tiles")
	check(wet > 0 and wet < 32768 and motion > 0 and motion < wet / 8, "sparse splashes move over small wet patches")

# A puddle only reveals the part of a tree inside its wet contour. Scale the
# area check with the actual camera footprint of the trees in this fixture.
func canopy_screen_area(world: WorldData) -> float:
	var library = renderer._visuals.mesh_objects
	var preset: Dictionary = library.presets["woodland:tree"]
	var ink = {}
	for entry in library.lightloom_entries:
		var mask: Array = entry.bundle.geometry.receiver_material
		ink[entry.bundle.id] = mask.count(1)
	var samples = 0
	for coord: Vector2i in world.chunks:
		var chunk: WorldChunkData = world.chunks[coord]
		for local: Vector3i in chunk.objects:
			if local.z != WorldTypes.Layer.PLANT or chunk.objects[local] != WorldTypes.Tile.TREE: continue
			var cell = coord*WorldTypes.CHUNK_SIZE+Vector2i(local.x,local.y)
			samples += int(ink[MeshObjectBuilder.variant_for(preset,cell,world.world_seed).art])
	return samples * pow(renderer.scale.x / WorldTypes.PIXELS_PER_UNIT, 2)

func check_sand_puddles() -> int:
	var world = WorldData.new(64,99)
	world.notifications_enabled = false
	for y in range(64):
		for x in range(64): world.set_cell(x,y,WorldTypes.Layer.TERRAIN,WorldTypes.Tile.SAND)
	for y in [18,34]:
		for x in [20,32,44]: world.set_cell(x,y,WorldTypes.Layer.PLANT,WorldTypes.Tile.TREE)
	renderer.scale = Vector2.ONE
	renderer.position = Vector2.ZERO
	renderer.bind_world(world)
	var deadline = Time.get_ticks_msec() + 60000
	while not renderer.is_idle() and Time.get_ticks_msec() < deadline: await process_frame
	check(renderer.is_idle(),"inland sandy hollow fixture settles")
	renderer.set_presentation_parameter("weather_rain",0.8)
	renderer.water_reflections = false
	var matte = await capture("sand-puddles-matte")
	renderer.water_reflections = true
	var reflected = await capture("sand-puddles-reflected")
	var pixels = changed(matte,reflected,Rect2i(0,0,512,512))
	check(pixels > maxf(16,canopy_screen_area(world)*0.05),"inland sand accepts puddles and scenery reflections without a material cutoff")
	return pixels

func _run() -> void:
	output = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(output)
	Engine.max_fps = 60
	await check_puddle_contours()
	await check_snow_blanket()
	# Surround the reviewed 32-cell region with actual dry land. Map edges
	# are draining coasts now, so an inland reflection fixture needs a margin.
	var margin = Vector2i(32,32)
	var world = WorldData.new(96,99)
	world.notifications_enabled = false
	for y in range(96):
		for x in range(96):
			world.set_cell(x,y,WorldTypes.Layer.TERRAIN,WorldTypes.Tile.LAND)
			if x >= 34 and x < 62 and y >= 43 and y < 62:
				world.set_cell(x,y,WorldTypes.Layer.FLOOR,WorldTypes.Tile.CLEAN_FLOOR)
	for x in [6,10,14,18,22,26]: world.set_cell(x+margin.x,9+margin.y,WorldTypes.Layer.PLANT,WorldTypes.Tile.TREE)
	# This all-land fixture also exercises inland scenery that is excluded from
	# the ordinary shore-only reflection batches.
	for x in [14,20,26]: world.set_cell(x+margin.x,18+margin.y,WorldTypes.Layer.PLANT,WorldTypes.Tile.TREE)
	for y in range(19,23):
		for x in range(4,10): world.set_cell(x+margin.x,y+margin.y,WorldTypes.Layer.ROOF,WorldTypes.Tile.ROOF_PANEL)
	# Two raised walks on dry ground keep this an inland puddle fixture.
	for i in range(-2,3):
		for p in [Vector2i(8+i,28),Vector2i(13,26+i)]:
			world.set_cell(margin.x+p.x,margin.y+p.y,WorldTypes.Layer.FLOOR,-1)
			world.set_cell(margin.x+p.x,margin.y+p.y,WorldTypes.Layer.PATH,WorldTypes.Tile.BRIDGE)
	var snapshot = world.snapshot()
	view = SubViewport.new()
	view.size = Vector2i(512,512)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.scale = Vector2.ONE * 2.0
	renderer.position = -Vector2(margin) * 16.0
	renderer.cloud_shadows = false
	renderer.procedural_grass = false
	renderer.wind_strength = 0.0
	view.add_child(renderer)
	# Keep the open-ground coverage probe free of automatically scattered
	# upright details, whose vertical sides legitimately retain their pigment.
	renderer._visuals.mesh_objects.details_enabled = false
	renderer.set_animation_time(0.0)
	renderer.bind_world(world)
	var deadline = Time.get_ticks_msec() + 60000
	while not renderer.is_idle() and Time.get_ticks_msec() < deadline: await process_frame
	check(renderer.is_idle(),"weather surface fixture settles")
	var builds = renderer.meshes_built
	var sheltered = Rect2i(5*16,20*16,4*16,2*16)
	var exposed = Rect2i(16*16,14*16,12*16,14*16)
	renderer.set_weather("snowy",0.0)
	renderer.weather.snow.set_amount(0.0)
	renderer.set_presentation_parameter("weather_snow_cover",0.0)
	var bare = await capture("snow-bare")
	renderer.set_presentation_parameter("weather_snow_cover",0.62)
	var settled = await capture("snow-settled")
	var exposed_meadow = Rect2i(0,0,512,3*16)
	var snow_pixels = 0
	for y in range(exposed_meadow.end.y):
		for x in range(exposed_meadow.end.x):
			var pigment = settled.get_pixel(x,y)
			snow_pixels += int(pigment.b > pigment.g * 0.92)
	check(snow_pixels == exposed_meadow.get_area(),"default settled snow leaves no exposed green holes in open meadow")
	var green_foliage = 0
	var snow_caps = 0
	for y in range(4*16,10*16):
		for x in range(4*16,29*16):
			var pigment = settled.get_pixel(x,y)
			var original = bare.get_pixel(x,y)
			green_foliage += int(pigment.g > pigment.r * 1.1 and pigment.g > pigment.b * 1.2)
			if original.g > original.r * 1.1 and original.g > original.b * 1.2:
				snow_caps += int(pigment.b > pigment.g * 0.92)
	check(green_foliage > 100 and snow_caps > 100,"snow caps crowns while upright and sheltered foliage keeps its green pigment")
	renderer.set_presentation_parameter("weather_snow_cover",1.0)
	var covered = await capture("snow-covered")
	var walks = [Rect2i(7*16,28*16+2,48,10),Rect2i(13*16+2,25*16,10,48)]
	for walk in walks:
		check(changed(bare,covered,walk) > walk.get_area()*0.9,"snow covers the plank tops in either direction")
	var fascia = Rect2i(7*16,28*16+14,48,2)
	check(changed(bare,covered,fascia) == 0,"the upright edge of the timber walk stays clear of snow")
	check(changed(bare,covered,sheltered) == 0,"intact invisible roofs keep their floor free of snow")
	check(changed(bare,covered,exposed) > exposed.get_area() / 2,"snow settles across exposed floor")
	await check_shaded_snow(covered)
	renderer.sun_color = Color("ffbb77")
	var sunset = await capture("snow-warm")
	check(changed(covered,sunset,exposed) > 1000,"settled snow follows the live sun colour")
	renderer.sun_color = Color.WHITE
	renderer.set_weather("rain",0.0)
	renderer.weather.rain.set_amount(0.0)
	renderer.set_presentation_parameter("weather_rain",0.0)
	var dry = await capture("rain-dry")
	renderer.set_presentation_parameter("weather_rain",0.8)
	renderer.water_reflections = false
	var matte = await capture("rain-matte")
	for walk in walks:
		check(changed(dry,matte,walk) > walk.get_area()*0.9,"rain darkens both orientations of planking")
	renderer.water_reflections = true
	var reflected = await capture("rain-reflected")
	check(changed(dry,reflected,sheltered) == 0,"intact roofs shelter floors from rain, puddles and splashes")
	check(changed(dry,matte,exposed) > 1000,"exposed floors gain wetness and puddles")
	var reflections = changed(matte,reflected,Rect2i(0,0,512,512))
	check(reflections > maxf(64,canopy_screen_area(world)*0.05),"inland puddles reflect whole trees even without nearby open water")
	check(changed(dry,matte,Rect2i(0,0,512,8*16)) > 500,"standing water also collects on exposed meadow")
	renderer.set_animation_time(0.25)
	var moving = await capture("rain-moving")
	check(changed(reflected,moving,exposed) > 100,"puddle rims, ripples and refracted reflections animate without falling particles")
	renderer.set_animation_time(0.0)
	check(reflected.get_data() == (await capture("rain-rewound")).get_data(),"puddle optics rewind to the exact frozen-clock render")
	renderer.set_presentation_parameter("weather_rain",0.0)
	check(dry.get_data() == (await capture("rain-restored")).get_data(),"dry weather restores the original reflection batches and surface exactly")
	check(renderer.meshes_built == builds,"rain reuses existing terrain and scenery geometry")
	check(world.snapshot() == snapshot,"surface weather leaves game state and original artwork untouched")
	var sand_reflections = await check_sand_puddles()
	FileAccess.open(output.path_join("qa.json"),FileAccess.WRITE).store_string(JSON.stringify({"passed":failures == 0,"checks":checks,"reflection_pixels":reflections,"sand_reflection_pixels":sand_reflections},"\t"))
	print("WEATHER_SURFACE_RESULT: ","PASS" if failures == 0 else "FAIL","; reflection pixels=",reflections)
	quit(failures)
