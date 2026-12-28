extends SceneTree

const NativeCapture = preload("res://tests/support/native_capture.gd")
const CrownLod = preload("res://tools/art/crown_lod.gd")
var failures = 0
var directory: String
var view: SubViewport
var renderer: WorldRenderer

func _initialize() -> void: call_deferred("_run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("REGIONAL_CANOPY: "+message)

func frame(name: String, target: SubViewport = null) -> Image:
	for index in range(3): RenderingServer.force_draw(false)
	var image = (view if target == null else target).get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	image.save_png(directory.path_join(name+".png"))
	return image

func changed(a: Image, b: Image) -> int:
	var first = a.get_data()
	var second = b.get_data()
	var count = 0
	for index in range(0,first.size(),4):
		var error = 0
		for channel in range(3): error = maxi(error,absi(first[index+channel]-second[index+channel]))
		count += int(error > 2)
	return count

func submission(material: ShaderMaterial, weight: float) -> Dictionary:
	material.set_shader_parameter("crown_summary_weight",weight)
	for index in range(8): RenderingServer.force_draw(false)
	var times = []
	for index in range(24):
		var started = Time.get_ticks_usec()
		RenderingServer.force_draw(false)
		times.append(Time.get_ticks_usec()-started)
	times.sort()
	return {"median_usec":times[times.size()/2],"p95_usec":times[ceili(times.size()*0.95)-1],"samples":times.size()}

func _run() -> void:
	directory = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(directory)
	view = SubViewport.new()
	view.size = Vector2i(960,600)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	renderer = load("res://game_world/rendering/world_renderer.tscn").instantiate()
	renderer.environment.enabled = false
	renderer.environmental_animation = false
	renderer.cloud_shadows = false
	renderer.volumetric_lighting = false
	view.add_child(renderer)
	renderer.set_animation_time(0.0)
	var records = []
	for place in [["tropical",8.0,0.0],["dry",25.0,-40.0],["cold",61.0,0.0],["temperate",45.0,0.0]]:
		var world: WorldData = IslandFixture.create_biome(99,place[1],place[2]).world
		var saved = world.snapshot()
		renderer.bind_world(world)
		# Geographic appearance stays enabled while this fixture owns sunlight.
		# The automatic environment is disabled above to keep the ablations fixed.
		renderer.set_presentation_parameter("geographic_climate",true)
		renderer.set_weather("clear",0.0)
		renderer.sun_color = Color.WHITE
		renderer.sun_energy = 1.0
		renderer.ambient_fill = 1.0
		renderer.sun_slope = Vector2(-0.7,-0.8)
		renderer.scale = Vector2.ONE*0.24
		renderer.position = Vector2(view.size)*0.5-Vector2(177,201)*8.0*0.24
		renderer.set_process(true)
		check(await NativeCapture.settle(self,renderer),"native regional overview settles")
		var material = renderer._overview._material
		check(material.get_shader_parameter("geographic_climate") == true,"manual solar controls retain regional appearance")
		var crowns: Texture2D = material.get_shader_parameter("crown_summary")
		var full_lookup: Texture2D = material.get_shader_parameter("tree_lookup")
		var fields: Texture2D = material.get_shader_parameter("fields")
		var geography = renderer._overview._display.texture.get_image().get_data()
		var labels = crowns.get_image().get_data()
		var builds = renderer._overview.builds
		var weight: float = material.get_shader_parameter("crown_summary_weight")
		check(full_lookup.get_size() == Vector2.ONE,"distant regional crowns allocate no full native tree lookup")
		var crown_uv: Vector4 = material.get_shader_parameter("crown_summary_uv")
		if crowns.get_width() > 1:
			check(absf(crowns.get_width()*crown_uv.x-fields.get_width()*2.0) < .001 and absf(crowns.get_height()*crown_uv.y-fields.get_height()*2.0) < .001,
				"padded crowns keep the same world sampling density as the field")
			var margin = OverviewCrownSummary.shadow_margin(renderer._visuals.mesh_objects.crown_shadows.heights_native,1)
			check(crowns.get_width() <= (fields.get_width()+2*margin)*2,"offscreen crown padding has a physical height bound")
		check(renderer._foliage_pass.viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED,"regional summaries do not wake the native 3D viewport")
		var actual = frame(place[0]+"-summary")
		renderer.set_process(false)
		# Latitude now enters the ground palette in the map job. Repeat that
		# survey at a polar latitude and substitute only its paint. A shader
		# origin change alone would move the weather over the original soil.
		var atlas = renderer._overview
		var polar = atlas._new_job(atlas._cover,atlas._stride,false,false)
		polar.bounds = atlas._cover
		polar.climate_offset = WorldGeography.cell_at(0.0,77.0) - polar.bounds.get_center()
		polar.build()
		var original_paint: Texture2D = material.get_shader_parameter("ground_pigments")
		check(polar.ground_pigments.get_size() == Vector2i(original_paint.get_size()),"polar paint retains the map extent")
		material.set_shader_parameter("ground_pigments",ImageTexture.create_from_image(polar.ground_pigments))
		var ground_delta = changed(actual,frame(place[0]+"-fixed-light-polar-latitude"))
		check(ground_delta > 1000,"changing latitude changes the ground pigments under identical light and weather")
		material.set_shader_parameter("ground_pigments",original_paint)
		material.set_shader_parameter("crown_summary_weight",0.0)
		var broad = frame(place[0]+"-broad")
		var delta = changed(actual,broad)
		check(delta > 0,"the source conifer crowns are visible at every latitude")
		material.set_shader_parameter("crown_summary_weight",weight)
		var shadow_count: int = material.get_shader_parameter("crown_shadow_count")
		var shadow_heights: PackedFloat32Array = material.get_shader_parameter("crown_shadow_heights_native")
		var shadow_groups: PackedFloat32Array = material.get_shader_parameter("crown_shadow_groups")
		check(shadow_count > 0 and shadow_count <= 6 and shadow_groups.size() == CrownLod.SHADOW_ENTRY_LIMIT,
			"source-derived shadow heights keep a fixed shader budget")
		var flat_heights = PackedFloat32Array()
		flat_heights.resize(6)
		flat_heights.fill(24.0)
		var flat_groups = PackedFloat32Array()
		flat_groups.resize(shadow_groups.size())
		material.set_shader_parameter("crown_shadow_count",1)
		material.set_shader_parameter("crown_shadow_heights_native",flat_heights)
		material.set_shader_parameter("crown_shadow_groups",flat_groups)
		var flat_shadow = frame(place[0]+"-three-metre-shadows")
		var height_delta = changed(actual,flat_shadow)
		check(height_delta > 0,
			"physical source heights alter regional shadows while temperate output remains exact")
		material.set_shader_parameter("crown_shadow_count",shadow_count)
		material.set_shader_parameter("crown_shadow_heights_native",shadow_heights)
		material.set_shader_parameter("crown_shadow_groups",shadow_groups)
		check(frame(place[0]+"-restored-heights").get_data() == actual.get_data(),
			"restoring height data restores exact canopy pixels")
		var timing = {"broad":submission(material,0.0),"summary":submission(material,weight)}
		renderer.set_process(true)
		renderer.sun_color = Color("ffd39a")
		renderer.sun_energy = 0.6
		renderer.ambient_fill = 0.45
		renderer.sun_slope = Vector2(0.8,-0.4)
		check(await NativeCapture.settle(self,renderer),"changed sunlight settles")
		var warm = frame(place[0]+"-warm")
		check(changed(actual,warm) > 1000,"tint, direction and energy reach the summary")
		check(renderer._overview.builds == builds and renderer._overview._display.texture.get_image().get_data() == geography and material.get_shader_parameter("crown_summary").get_image().get_data() == labels,"lighting changes never rebuild geography or crown labels")
		renderer.sun_energy = 0.0
		renderer.ambient_fill = 0.0
		check(await NativeCapture.settle(self,renderer),"zero-light view settles")
		var dark = frame(place[0]+"-dark")
		var maximum = 0
		var dark_bytes = dark.get_data()
		for index in range(0,dark_bytes.size(),4):
			for channel in range(3): maximum = maxi(maximum,dark_bytes[index+channel])
		check(maximum <= 2,"canopy summaries obey complete darkness")
		renderer.sun_color = Color.WHITE
		renderer.sun_energy = 1.0
		renderer.ambient_fill = 1.0
		renderer.sun_slope = Vector2(-0.7,-0.8)
		check(await NativeCapture.settle(self,renderer),"reference light restored")
		var before_pan = frame(place[0]+"-before-pan")
		renderer.position.x -= 48.0 # 25 cells at the fixed 0.24 display scale.
		check(await NativeCapture.settle(self,renderer),"panned summary settles")
		var after_pan = frame(place[0]+"-after-pan")
		var pan_error = 0
		for y in range(view.size.y):
			for x in range(view.size.x-48):
				var a = before_pan.get_pixel(x+48,y)
				var b = after_pan.get_pixel(x,y)
				pan_error = maxi(pan_error,roundi(maxf(absf(a.r-b.r),maxf(absf(a.g-b.g),absf(a.b-b.b)))*255.0))
		check(pan_error <= 2,"panning preserves world-locked canopy pixels")
		var weather_changes = {}
		for mode in ["rain","snowy"]:
			renderer.set_weather(mode,0.0)
			check(await NativeCapture.settle(self,renderer),"regional weather view settles")
			var weather_frame = frame(place[0]+"-"+mode)
			weather_changes[mode] = changed(after_pan,weather_frame)
			check(weather_changes[mode] > 1000,"weather reaches distant regional crowns and ground")
			check(material.get_shader_parameter("crown_summary").get_image().get_data() == labels,"weather changes no source crown addresses")
		check(world.snapshot() == saved,"canopy rendering changes no world cells or objects")
		check(renderer._overview.stats().tree_lookup_bytes <= LandscapeOverview.TREE_LOOKUP_CACHE_BYTES,"all retained label maps fit the shared cache budget")
		records.append({"region":place[0],"changed_pixels":delta,"regional_ground_pixels":ground_delta,"height_shadow_pixels":height_delta,"shadow_groups":shadow_count,"crown_size":[crowns.get_width(),crowns.get_height()],"pan_max_error":pan_error,"weather_changes":weather_changes,"submission_only":timing,"overview":renderer._overview.stats()})
	var handoff = await _near_handoff()
	renderer.set_process(false)
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var projection = await _shadow_projection()
	FileAccess.open(directory.path_join("qa.json"),FileAccess.WRITE).store_string(JSON.stringify({"failures":failures,"records":records,"projection":projection,"handoff":handoff,"timing_note":"Synchronous draw submission only, not game FPS or GPU time."},String.chr(9)))
	print("REGIONAL_CANOPY_RESULT: ","PASS" if failures == 0 else "FAIL","; ",JSON.stringify(records))
	renderer.queue_free()
	for index in range(3): await process_frame
	quit(int(failures > 0))

func _near_handoff() -> Array:
	# At this real screen size the native pass has almost faded out. Compare
	# the production result with fully covered source crowns at the SAME zoom,
	# rather than accepting half-visible crowns over broad stand paint.
	view.size = Vector2i(640,400)
	var results = []
	for place in [["tropical",8.0,0.0],["dry",25.0,-40.0],["cold",61.0,0.0],["temperate",45.0,0.0]]:
		renderer.set_process(true)
		renderer.bind_world(IslandFixture.create_biome(99,place[1],place[2]).world)
		renderer.set_presentation_parameter("geographic_climate",true)
		renderer.set_weather("clear",0.0)
		renderer.scale = Vector2.ONE*(640.0/(300.0*8.0))
		renderer.position = Vector2(view.size)*0.5-Vector2(177,201)*8.0*renderer.scale.x
		check(await NativeCapture.settle(self,renderer),"near crown handoff settles")
		check(renderer.overview_weight>0.9,"near handoff exercises mostly overview pixels")
		renderer.set_process(false)
		var actual = frame(place[0]+"-handoff")
		var material = renderer._overview._material
		var labels: Texture2D = material.get_shader_parameter("crown_summary")
		check(labels.get_width()>1,"near handoff has source crown labels")
		material.set_shader_parameter("crown_summary_weight",1.0)
		var full = frame(place[0]+"-handoff-full-crowns")
		var difference = changed(actual,full)
		check(difference==0,"near handoff retains full source-crown opacity")
		results.append({"region":place[0],"changed_pixels":difference,"overview_weight":renderer.overview_weight})
	return results

func _shadow_projection() -> Array:
	# Two isolated squares at3m/9m provide an analytic planar projection
	# oracle, independent of world generation and the native 3D renderer.
	var target = SubViewport.new()
	target.size = Vector2i(256,256)
	target.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(target)
	var material = ShaderMaterial.new()
	material.shader = load("res://core/rendering/landscape_overview.gdshader")
	var land = Image.create(64,64,false,Image.FORMAT_RGBA8)
	land.fill(Color(0,0,0,1))
	var empty = Image.create(1,1,false,Image.FORMAT_RGBA8)
	var labels = Image.create(128,128,false,Image.FORMAT_RGBA8)
	labels.fill_rect(Rect2i(30,30,4,4),Color(0,0,0,1))
	var tall_source = CrownLod.SHADOW_ENTRY_LIMIT - 1
	var tall_label = Color(0,0,tall_source/255.0,1)
	labels.fill_rect(Rect2i(86,30,4,4),tall_label)
	var ink = Image.create(1,tall_source+1,false,Image.FORMAT_RGBA8)
	ink.fill(Color.WHITE)
	var white = Image.create(1,1,false,Image.FORMAT_RGBA8)
	white.fill(Color.WHITE)
	for key in ["structures","native_surface","native_surface_mask","tree_lookup","ground_pigments","ground_normals"]:
		material.set_shader_parameter(key,ImageTexture.create_from_image(empty))
	material.set_shader_parameter("fields",ImageTexture.create_from_image(land))
	material.set_shader_parameter("crown_summary",ImageTexture.create_from_image(labels))
	material.set_shader_parameter("tree_colours",ImageTexture.create_from_image(ink))
	material.set_shader_parameter("tree_palette",ImageTexture.create_from_image(ink))
	material.set_shader_parameter("tree_native_stride",1)
	material.set_shader_parameter("geographic_climate",true)
	material.set_shader_parameter("geography_origin",Vector2(WorldGeography.cell_at(0.0,8.0)))
	material.set_shader_parameter("geography_size",Vector2(64,64))
	material.set_shader_parameter("lighting_enabled",false)
	material.set_shader_parameter("island_ground_enabled",false)
	material.set_shader_parameter("grass_shadow_fringe",false)
	material.set_shader_parameter("water_effects",false)
	material.set_shader_parameter("individual_trees",0.0)
	material.set_shader_parameter("cell_pixels",4.0)
	var heights = PackedFloat32Array([24,72,0,0,0,0])
	var groups = PackedFloat32Array()
	groups.resize(CrownLod.SHADOW_ENTRY_LIMIT)
	groups.fill(-1)
	groups[0] = 0
	groups[tall_source] = 1
	material.set_shader_parameter("crown_shadow_count",2)
	material.set_shader_parameter("crown_shadow_heights_native",heights)
	material.set_shader_parameter("crown_shadow_groups",groups)
	var sprite = Sprite2D.new()
	sprite.texture = ImageTexture.create_from_image(white)
	sprite.centered = false
	sprite.scale = Vector2(256,256)
	sprite.material = material
	target.add_child(sprite)
	await process_frame
	var records = []
	for direction in [Vector3(-1,1,-1).normalized(),Vector3(1,1,-1).normalized()]:
		material.set_shader_parameter("toward_sun",direction)
		material.set_shader_parameter("crown_summary_weight",0.0)
		var base = frame("projection-base-"+str(records.size()),target)
		material.set_shader_parameter("crown_summary_weight",1.0)
		var actual = frame("projection-shadow-"+str(records.size()),target)
		var slope = Vector2(direction.x,direction.z/FoliageChunkBuilder.GROUND_SCALE)/direction.y
		for index in range(2):
			var source = Vector2(64 if index == 0 else 176,64)
			var height = 3.0 if index == 0 else 9.0
			var expected = source-(slope-Vector2(0,cos(deg_to_rad(FoliageChunkBuilder.CAMERA_PITCH))))*height*4.0
			var bounds = Rect2i(Vector2i(expected.round())-Vector2i(7,7),Vector2i(14,14))
			var sum = Vector2.ZERO
			var count = 0
			for y in range(bounds.position.y,bounds.end.y):
				for x in range(bounds.position.x,bounds.end.x):
					if base.get_pixel(x,y).g-actual.get_pixel(x,y).g <= 2.0/255.0: continue
					sum += Vector2(x+.5,y+.5)
					count += 1
			var center = sum/maxi(1,count)
			check(count >= 36 and center.distance_to(expected) <= 1.5,
				"distinct physical heights cast at the analytic sun/camera position")
			records.append({"height_metres":height,"sun":[direction.x,direction.y,direction.z],"expected":[expected.x,expected.y],"actual":[center.x,center.y],"pixels":count})
	# A 9m crown whose screen position is outside the field casts inside it.
	# The large label image represents [-32,-32 .. 96,96] world cells.
	var padded = Image.create(256,256,false,Image.FORMAT_RGBA8)
	padded.fill_rect(Rect2i(222,94,4,4),tall_label)
	material.set_shader_parameter("crown_summary",ImageTexture.create_from_image(padded))
	material.set_shader_parameter("crown_summary_uv",Vector4(.5,.5,.25,.25))
	material.set_shader_parameter("toward_sun",Vector3(1,.2,0).normalized())
	material.set_shader_parameter("crown_summary_weight",0.0)
	var base = frame("offscreen-base",target)
	material.set_shader_parameter("crown_summary_weight",1.0)
	var cast = frame("offscreen-shadow",target)
	var expected = Vector2((80.0-5.0*9.0)*4.0,(16.0+cos(deg_to_rad(FoliageChunkBuilder.CAMERA_PITCH))*9.0)*4.0)
	var total = Vector2.ZERO
	var pixels = 0
	for y in range(256):
		for x in range(256):
			if base.get_pixel(x,y).g-cast.get_pixel(x,y).g <= 2.0/255.0: continue
			total += Vector2(x+.5,y+.5)
			pixels += 1
	var measured = total/maxi(1,pixels)
	check(pixels == 64 and measured.distance_to(expected) <= 1.5,
		"offscreen crown casts its full shadow at the analytic low-sun position")
	records.append({"offscreen":true,"expected":[expected.x,expected.y],"actual":[measured.x,measured.y],"pixels":pixels})
	target.queue_free()
	await process_frame
	return records
