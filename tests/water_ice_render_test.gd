extends SceneTree
const RenderFixture = preload("res://tests/support/render_fixture.gd")

var failures = 0
var checks: Array[Dictionary] = []
var renderer: WorldRenderer
var view: SubViewport
var output: String

func _initialize() -> void: call_deferred("_run")

func check(passed: bool, message: String) -> void:
	checks.append({"passed":passed,"check":message})
	if not passed:
		failures += 1
		push_error("WATER_ICE: " + message)

func capture(name: String, clock: float = 0.0) -> Image:
	renderer.set_animation_time(clock)
	for frame in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	var result = view.get_texture().get_image()
	result.save_png(output.path_join(name + ".png"))
	return result

func changed(a: Image, b: Image, area: Rect2i) -> int:
	var count = 0
	for y in range(area.position.y,area.end.y):
		for x in range(area.position.x,area.end.x): count += int(a.get_pixel(x,y) != b.get_pixel(x,y))
	return count

func covered_water_changes(water: Image, snowy: Image, coverage: Image, area: Rect2i) -> Dictionary:
	var result = {"water_pixels":0,"snow_changes":0}
	for y in range(area.position.y,area.end.y):
		for x in range(area.position.x,area.end.x):
			if coverage.get_pixel(x,y).r < 0.99: continue
			result.water_pixels += 1
			result.snow_changes += int(water.get_pixel(x,y) != snowy.get_pixel(x,y))
	return result

func exposed_bank_changes(water: Image, snowy: Image, coverage: Image, area: Rect2i) -> Dictionary:
	var result = {"bank_pixels":0,"snow_changes":0}
	for y in range(area.position.y,area.end.y):
		for x in range(area.position.x,area.end.x):
			# Debug black identifies an exposed bed with the original water
			# atlas pigment, outside the final water footprint.
			if coverage.get_pixel(x,y).r > 0.01 or coverage.get_pixel(x,y).b > 0.01: continue
			result.bank_pixels += 1
			result.snow_changes += int(water.get_pixel(x,y) != snowy.get_pixel(x,y))
	return result

func raised_bank_changes(water: Image, snowy: Image) -> Dictionary:
	# This straight raised meadow bank has no sand, soil or objects. Its five
	# authored earth colours independently identify vertical pixels in the final
	# native render; horizontal exposed beds are tested separately above.
	var result = {"face_pixels":0,"snow_changes":0,"frosted":0}
	var shades = {}
	for y in range(60*8,63*8):
		for x in range(3*8,30*8):
			if water.get_pixel(x,y) not in RenderFixture.BANK_COLOURS: continue
			result.face_pixels += 1
			var face = snowy.get_pixel(x,y)
			result.snow_changes += int(water.get_pixel(x,y) != face)
			if face.b > face.r and face.g < 0.86:
				result.frosted += 1
				shades[face] = true
	result.shades = shades.size()
	return result

func small_water_holes(water: Image, ice: Image, area: Rect2i) -> int:
	# An unchanged water pixel within the frozen render is an open-water pixel.
	# Count enclosed tiny components, ignoring openings that cross the ROI edge.
	var seen: Dictionary = {}
	var holes = 0
	for y in range(area.position.y,area.end.y):
		for x in range(area.position.x,area.end.x):
			var start = Vector2i(x,y)
			if seen.has(start) or water.get_pixelv(start) != ice.get_pixelv(start): continue
			var pending: Array[Vector2i] = [start]
			seen[start] = true
			var count = 0
			var boundary = false
			while not pending.is_empty():
				var point: Vector2i = pending.pop_back()
				count += 1
				for direction in [Vector2i.LEFT,Vector2i.RIGHT,Vector2i.UP,Vector2i.DOWN]:
					var next: Vector2i = point + direction
					if not area.has_point(next):
						boundary = true
						continue
					if seen.has(next) or water.get_pixelv(next) != ice.get_pixelv(next): continue
					seen[next] = true
					pending.append(next)
			if not boundary and count <= 64: holes += 1
	return holes

func probe_ice(shader_source: String, size: Vector2i, parameters: Dictionary, name: String) -> Image:
	var probe = SubViewport.new()
	probe.size = size
	probe.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(probe)
	var surface = ColorRect.new()
	surface.size = size
	var material = ShaderMaterial.new()
	var shader = Shader.new()
	shader.code = """shader_type canvas_item;
#include "res://core/rendering/weather_surface.gdshaderinc"
#include "res://core/rendering/water_ice.gdshaderinc"
""" + shader_source
	material.shader = shader
	material.set_shader_parameter("weather_ice",0.72)
	for key in parameters: material.set_shader_parameter(key,parameters[key])
	surface.material = material
	probe.add_child(surface)
	for frame in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	var data = probe.get_texture().get_image()
	data.save_png(output.path_join(name + ".png"))
	probe.queue_free()
	return data

func ice_field_samples() -> Dictionary:
	# Native depth data at cell centres, including the production one-cell halo.
	var ramp = Image.create(34,34,false,Image.FORMAT_RF)
	var deep = Image.create(34,34,false,Image.FORMAT_RF)
	deep.fill(Color(sqrt(16.0/128.0),0,0))
	for y in range(34):
		for x in range(34):
			ramp.set_pixel(x,y,Color(sqrt((0.3+(y-0.5)*0.32)/128.0),0,0))
	var data = await probe_ice("""
uniform sampler2D ramp : filter_linear,repeat_disable;
uniform sampler2D deep : filter_linear,repeat_disable;
void fragment() {
	vec2 point = floor(UV*256.0)+vec2(0.5);
	vec2 uv = (point/8.0+vec2(1.0))/34.0;
	float ice = step(0.0,water_ice_grid(ramp,uv,point,8.0,false));
	float wrapped = step(0.0,water_ice_grid(ramp,uv,point+vec2(65536.0),8.0,false));
	float ocean = step(0.0,water_ice_grid(deep,uv,point,8.0,false));
	COLOR = vec4(ice,abs(ice-wrapped),ocean,1.0);
}
""",Vector2i(256,256),{"ramp":ImageTexture.create_from_image(ramp),"deep":ImageTexture.create_from_image(deep)},"ice-field-data")
	var result = {"samples":256*256,"phase_mismatches":0,"non_binary":0,"deep_frozen":0,"frozen":0,"edge_rows":{}}
	for x in range(256):
		for y in range(256):
			var ink = data.get_pixel(x,y)
			result.phase_mismatches += int(ink.g > 0.0)
			result.non_binary += int(ink.r != 0.0 and ink.r != 1.0)
			# A gentle bottom ramp should cross every row within a cell.
			# Thresholding the four nodes before interpolation pins the edge
			# to the middle of the ramp and makes near-shore ice look tiled.
			if y > 0 and ink.r != data.get_pixel(x,y-1).r: result.edge_rows[y%8] = true
			result.deep_frozen += int(ink.b > 0.0)
			result.frozen += int(ink.r > 0.5)
	return result

func ice_span_samples() -> Dictionary:
	# Sample the entire periodic domain, including negative and wrapped
	# coordinates. The slow reference always evaluates four node thresholds.
	var data = await probe_ice("""
void fragment() {
	vec2 k = floor(UV*256.0);
	vec2 node = mod(k*vec2(127.0,193.0)+k.yx*vec2(32.0,64.0),8192.0);
	vec2 anchor = node*8.0 - 4.0;
	vec4 raw = vec4(water_ice_pack_field(anchor),water_ice_pack_field(anchor+vec2(8.0,0.0)),
		water_ice_pack_field(anchor+vec2(0.0,8.0)),water_ice_pack_field(anchor+vec2(8.0)));
	vec4 deviation = abs(raw - water_ice_pack_field(anchor+vec2(4.0)))*0.73;
	bool out_of_bounds = any(greaterThan(deviation,vec4(ICE_PACK_BOUND)));
	vec2 offset = mod(k,vec2(16.0))*0.5+0.25;
	vec4 frozen = step(0.18+raw*0.73,vec4(climate_sea_ice));
	float reference = water_ice_corner_distance(offset/8.0,frozen);
	float edge = water_ice_open_sea_grid(anchor+offset);
	COLOR = vec4(float(out_of_bounds),float(abs(reference-edge)>0.001),float(edge>0.0),1.0);
}
""",Vector2i(256,256),{"geographic_climate":true,"climate_sea_ice":0.55},"pack-thresholds")
	var result = {"bounds":0,"errors":0,"frozen":0}
	for y in data.get_height():
		for x in data.get_width():
			var ink = data.get_pixel(x,y)
			result.bounds += int(ink.r > 0.5)
			result.errors += int(ink.g > 0.5)
			result.frozen += int(ink.b > 0.5)
	return result

func ice_pack_samples() -> Dictionary:
	var native = Image.create(1,1,false,Image.FORMAT_RGBAF)
	native.fill(Color(1,0,0,0))
	var overview = Image.create(1,1,false,Image.FORMAT_RGBAF)
	overview.fill(Color(0,0,0,0.25))
	var data = await probe_ice("""
uniform sampler2D native : filter_nearest,repeat_disable;
uniform sampler2D overview : filter_nearest,repeat_disable;
void fragment() {
	vec2 point = (floor(UV*512.0)+vec2(0.5))*8.0-vec2(2048.0);
	float ice = step(0.0,water_ice_grid(native,UV,point,8.0,false));
	float wrapped = step(0.0,water_ice_grid(native,UV,point+vec2(65536.0),8.0,false));
	float far_ice = step(0.0,water_ice_grid(overview,UV,point,8.0,true));
	COLOR = vec4(ice,abs(ice-wrapped),abs(ice-far_ice),1.0);
}
""",Vector2i(512,512),{"native":ImageTexture.create_from_image(native),"overview":ImageTexture.create_from_image(overview),
		"geographic_climate":true,"climate_sea_ice":0.72},"polar-ice-field")
	var result = {"samples":512*512,"phase_mismatches":0,"overview_mismatches":0,"frozen":0}
	for y in range(512):
		for x in range(512):
			var ink = data.get_pixel(x,y)
			result.phase_mismatches += int(ink.g>0.0)
			result.overview_mismatches += int(ink.b>0.0)
			result.frozen += int(ink.r>0.5)
	return result

func ice_corner_samples() -> Dictionary:
	# Fixed eight-pixel drawing reference. Quarter-round corners, their mirrors
	# and complementary concave joins must meet without inset tile outlines.
	var quarter = ["11110000","11110000","11100000","11000000","00000000","00000000","00000000","00000000"]
	var data = await probe_ice("""
void fragment() {
	vec2 pixel = floor(UV*vec2(128.0,8.0));
	int mask = int(pixel.x)/8;
	vec4 corners = vec4(float((mask&1)!=0),float((mask&2)!=0),float((mask&4)!=0),float((mask&8)!=0));
	float edge = water_ice_corner_distance((mod(pixel,vec2(8.0))+vec2(0.5))/8.0,corners);
	COLOR = vec4(vec3(step(0.0,edge)),1.0);
}
""",Vector2i(128,8),{},"ice-corner-masks")
	var result = {"samples":16*64,"mismatches":0}
	for mask in range(16):
		var count = 0
		for bit in range(4): count += int((mask & (1<<bit)) != 0)
		for y in range(8):
			for x in range(8):
				var expected = count == 4
				if mask == 3: expected = y < 4
				elif mask == 12: expected = y >= 4
				elif mask == 5: expected = x < 4
				elif mask == 10: expected = x >= 4
				elif count == 1 or mask == 6 or mask == 9:
					for bit in range(4):
						if (mask & (1<<bit)) != 0:
							expected = expected or quarter[7-y if bit >= 2 else y][7-x if bit%2 else x] == "1"
				elif count == 3:
					for bit in range(4):
						if (mask & (1<<bit)) == 0:
							expected = quarter[7-y if bit >= 2 else y][7-x if bit%2 else x] == "0"
				result.mismatches += int((data.get_pixel(mask*8+x,y).r > 0.5) != expected)
	return result

func ice_chunk_seam() -> Dictionary:
	# Adjacent 32-cell fields share only their ordinary one-cell halo. Compare
	# actual ice masks and rim distances on both sides, with mixed freeze states.
	var textures: Array[ImageTexture] = []
	for owner in range(2):
		var image = Image.create(34,34,false,Image.FORMAT_RF)
		for y in range(34):
			for x in range(34):
				var wx = x-1+owner*32
				var wy = y-1
				var depth = 5.0+3.0*sin(wx*0.37+wy*0.19)+2.0*cos(wy*0.41)
				image.set_pixel(x,y,Color(sqrt(depth/128.0),0,0))
		textures.append(ImageTexture.create_from_image(image))
	var data = await probe_ice("""
uniform sampler2D first : filter_linear,repeat_disable;
uniform sampler2D second : filter_linear,repeat_disable;
void fragment() {
	vec2 point = floor(UV*vec2(8.0,256.0))+vec2(252.5,0.5);
	vec2 a = (point/8.0+vec2(1.0))/34.0;
	vec2 b = ((point-vec2(256.0,0.0))/8.0+vec2(1.0))/34.0;
	float left = water_ice_grid(first,a,point,8.0,false);
	float right = water_ice_grid(second,b,point,8.0,false);
	COLOR = vec4(abs(step(0.0,left)-step(0.0,right)),abs(left-right)/8.0,step(0.0,left),1.0);
}
""",Vector2i(8,256),{"first":textures[0],"second":textures[1]},"ice-chunk-seam")
	var result = {"samples":8*256,"coverage_errors":0,"rim_errors":0,"frozen":0}
	for y in range(256):
		for x in range(8):
			var ink = data.get_pixel(x,y)
			result.coverage_errors += int(ink.r > 0.0)
			result.rim_errors += int(ink.g > 0.004)
			result.frozen += int(ink.b > 0.5)
	return result

func _run() -> void:
	output = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(output)
	Engine.max_fps = 60
	view = SubViewport.new()
	view.size = Vector2i(768,512)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.cloud_shadows = false
	renderer.island_ground_enabled = false
	renderer.procedural_grass = false
	renderer.wind_strength = 0.0
	renderer.water_reflections = false
	view.add_child(renderer)
	renderer._visuals.mesh_objects.details_enabled = false
	var world = fixture()
	var snapshot = world.snapshot()
	renderer.bind_world(world)
	var deadline = Time.get_ticks_msec() + 60000
	while not renderer.is_idle() and Time.get_ticks_msec() < deadline: await process_frame
	check(renderer.is_idle(),"pond, coast and deep water settle")
	var foliage = renderer._foliage_pass
	var initial_sun = foliage.terrain_material.get_shader_parameter("object_sun")
	check(initial_sun is Vector3 and initial_sun.is_equal_approx(foliage.sun_direction()),
		"new shoreline materials start with the actual direction of the sun")
	var builds = renderer.meshes_built
	var pond = Rect2i(16*8,21*8,8*8,6*8)
	var ocean = Rect2i(60*8,4*8,30*8,48*8)
	var meadow = Rect2i(4*8,20*8,4*8,20*8)
	var water = await capture("unfrozen")
	# Use the final shoreline composition, not just an isolated contour helper.
	# Sand quads contain water too: ground snow must not stop at their borders
	# or overwrite the water pass's snow-on-ice treatment.
	renderer.set_presentation_parameter("water_coverage_debug",true)
	var coverage = await capture("shore-coverage")
	renderer.set_presentation_parameter("water_coverage_debug",false)
	renderer.set_presentation_parameter("weather_snow_cover",0.8)
	var snow_only = await capture("snow-without-ice")
	var shore_snow = covered_water_changes(water,snow_only,coverage,Rect2i(38*8,36*8,6*8,20*8))
	check(shore_snow.water_pixels > 500 and shore_snow.snow_changes == 0,
		"ground snow cannot paint open water inside mixed shoreline quads")
	check(changed(water,snow_only,Rect2i(35*8,36*8,3*8,20*8)) > 100,
		"exposed sand still receives ground snow beside the protected water")
	renderer.set_presentation_parameter("weather_snow_cover",1.0)
	# The curved lower pond edge exposes water-colour bank pixels; the
	# straight sandy coast above tests coverage but has no such exposed ink.
	var full_shore_snow = await capture("full-shore-snow")
	var bank_snow = exposed_bank_changes(water,full_shore_snow,coverage,Rect2i(8*8,24*8,25*8,11*8))
	check(bank_snow.bank_pixels > 20 and bank_snow.snow_changes == bank_snow.bank_pixels,
		"exposed shoreline snow does not stop at the original water-colour atlas boundary")
	var raised_bank = raised_bank_changes(water,full_shore_snow)
	check(raised_bank.face_pixels > 100 and raised_bank.snow_changes == 0,
		"snow preserves exposed vertical bank faces between raised island ground and lower water")
	renderer.set_presentation_parameter("weather_snow_cover",0.0)
	renderer.set_presentation_parameter("weather_ice",0.72)
	var partial = await capture("partially-frozen")
	check(small_water_holes(water,partial,pond) == 0,"connected frozen sheets have no repeated isolated pinholes")
	var ice_field = await ice_field_samples()
	check(ice_field.phase_mismatches == 0 and ice_field.non_binary == 0 and ice_field.deep_frozen == 0,
		"ice is crisp, excludes deep water and closes exactly across the floating-origin phase")
	check(ice_field.frozen > 100 and ice_field.frozen < ice_field.samples-100,"cell freeze field contains substantial frozen and open regions")
	check(ice_field.edge_rows.size() == 8,"shallow ice follows the seabed gradient between cell centres")
	var span = await ice_span_samples()
	check(span.bounds == 0 and span.errors == 0 and span.frozen > 100 and span.frozen < 65436,
		"open sea and all rounded ice rims agree with the full four-corner field at partial freeze")
	var pack = await ice_pack_samples()
	check(pack.phase_mismatches==0 and pack.overview_mismatches==0,"polar pack ice closes across the world phase and agrees between native and overview depths")
	check(pack.frozen>100 and pack.frozen<pack.samples-100,"polar pack contains both connected ice and open water")
	var corners = await ice_corner_samples()
	check(corners.mismatches == 0,"all sixteen ice masks match the eight-pixel grid with rounded exposed corners and filled joins")
	var chunk_seam = await ice_chunk_seam()
	check(chunk_seam.coverage_errors == 0 and chunk_seam.rim_errors == 0 and chunk_seam.frozen > 100 and chunk_seam.frozen < chunk_seam.samples-100,
		"connected ice coverage and pale rims agree across real chunk halos")
	renderer.set_presentation_parameter("weather_ice",1.0)
	var ice = await capture("frozen")
	check(changed(water,ice,pond) > pond.get_area()/2,"shallow pond gains visible ice sheets")
	check(changed(water,ice,ocean) == 0,"deep ocean keeps the exact unfrozen water appearance")
	check(changed(water,ice,meadow) == 0,"ice does not recolour inland meadow")
	var later = await capture("frozen-later",0.75)
	check(changed(ice,later,pond) == 0,"frozen sheet has no moving caustics, glints or ripples")
	check(changed(ice,later,ocean) > 100,"open ocean continues animating beside ice")
	check(ice.get_data() == (await capture("rewound")).get_data(),"ice and remaining water rewind exactly")
	renderer.water_reflections = true
	var reflective = await capture("ice-reflections")
	check(changed(ice,reflective,Rect2i(8*8,14*8,25*8,20*8)) > 10,"clear ice retains restrained reflections of shoreline trees")
	renderer.water_reflections = false
	renderer.set_presentation_parameter("weather_snow_cover",0.8)
	var snowy = await capture("snow-on-ice")
	check(changed(ice,snowy,pond) > 100,"settled snow blankets ice")
	var ledge = raised_bank_changes(water,snowy)
	check(ledge.frosted == raised_bank.face_pixels and ledge.shades >= 3,
		"frozen banks have distinct stepped shades below the snow cap")
	renderer.sun_color = Color("ffbb77")
	check(changed(snowy,await capture("warm-ice"),pond) > 100,"ice and snow follow the live sun colour")
	renderer.sun_color = Color.WHITE
	renderer.sun_slope = Vector2(0.7,0.8)
	check(changed(snowy,await capture("opposite-sun"),Rect2i(0,0,40*8,50*8)) > 100,"winter surfaces retain directional cast shadows")
	renderer.sun_slope = Vector2(-0.7,-0.8)
	renderer.set_presentation_parameter("weather_ice",0.0)
	renderer.set_presentation_parameter("weather_snow_cover",0.0)
	check(water.get_data() == (await capture("thawed")).get_data(),"disabling ice restores exact original water and land")
	check(renderer.meshes_built == builds and world.snapshot() == snapshot,"ice changes no terrain, navigation, objects or meshes")
	FileAccess.open(output.path_join("qa.json"),FileAccess.WRITE).store_string(JSON.stringify({"passed":failures == 0,"checks":checks,"ice_field":ice_field,"polar_pack":pack,"pack_threshold":span,"corners":corners,"chunk_seam":chunk_seam,"shore_snow":shore_snow,"bank_snow":bank_snow,"raised_bank":raised_bank},"\t"))
	print("WATER_ICE_RESULT: ","PASS" if failures == 0 else "FAIL")
	quit(failures)

func fixture() -> WorldData:
	var world = WorldData.new(96,37)
	world.notifications_enabled = false
	for cy in range(3):
		for cx in range(3):
			var chunk = WorldChunkData.new()
			chunk.elevation.resize(1024)
			world.chunks[Vector2i(cx,cy)] = chunk
	for y in range(96):
		for x in range(96):
			var radius = pow((x-20.0)/11.0,2.0) + pow((y-24.0)/9.0,2.0)
			var land = x >= 2 and x < 40 and y >= 2 and y < 62 and radius >= 1.0
			var chunk: WorldChunkData = world.chunks[Vector2i(x/32,y/32)]
			var index = (y%32)*32 + x%32
			if land:
				chunk.terrain[index] = WorldTypes.Tile.SAND if x >= 34 and y >= 34 else WorldTypes.Tile.LAND
				chunk.elevation[index] = 3.0
			elif radius < 1.0:
				chunk.water_bodies[index] = WorldTypes.WaterBody.POND
				chunk.elevation[index] = -(0.5 + (1.0-radius)*3.0)
			else:
				chunk.elevation[index] = -(0.5 + maxf(0.0,x-40.0)*1.5)
	for point in [Vector2i(17,14),Vector2i(23,14),Vector2i(30,18),Vector2i(39,22)]:
		world.set_cell(point.x,point.y,WorldTypes.Layer.PLANT,WorldTypes.Tile.TREE)
	return world
