extends SceneTree

var failures = 0
var output: String
var view: SubViewport
var surface: ColorRect
var material: ShaderMaterial

func _initialize() -> void: call_deferred("run")
func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("ICE_OVERVIEW: "+message)

func capture(backdrop: bool, name: String) -> Image:
	material.set_shader_parameter("backdrop_only",backdrop)
	for frame in range(3):
		await process_frame
		RenderingServer.force_draw(false)
	var image = view.get_texture().get_image()
	image.save_png(output.path_join(name+".png"))
	return image

func run() -> void:
	output = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(output)
	view = SubViewport.new()
	view.size = Vector2i(256,256)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	surface = ColorRect.new()
	surface.size = view.size
	material = ShaderMaterial.new()
	material.shader = preload("res://core/rendering/landscape_overview.gdshader")
	surface.material = material
	view.add_child(surface)
	var field = Image.create(64,64,false,Image.FORMAT_RGBA8)
	field.fill(Color(0,0,0,0.25))
	var empty = ImageTexture.create_from_image(Image.create(1,1,false,Image.FORMAT_RGBA8))
	material.set_shader_parameter("fields",ImageTexture.create_from_image(field))
	for key in ["structures","architecture","roof_coverage","native_surface","native_surface_mask","ground_pigments","ground_normals","tree_lookup","crown_summary"]:
		material.set_shader_parameter(key,empty)
	material.set_shader_parameter("backdrop_depth",(0.5-field.get_pixel(0,0).a)*512.0)
	material.set_shader_parameter("environmental_animation",false)
	material.set_shader_parameter("geographic_climate",true)
	material.set_shader_parameter("climate_auto_weather",false)
	material.set_shader_parameter("climate_sea_ice",0.72)
	material.set_shader_parameter("weather_ice",0.72)
	material.set_shader_parameter("weather_snow_cover",0.62)
	material.set_shader_parameter("geography_origin",Vector2(-2000,-60000))
	material.set_shader_parameter("field_phase_native",Vector2(-256,-256))
	var records = []
	for stride in [1,64,256]:
		material.set_shader_parameter("cell_stride",float(stride))
		material.set_shader_parameter("cell_pixels",4.0/stride)
		material.set_shader_parameter("geography_size",Vector2.ONE*64*stride)
		material.set_shader_parameter("backdrop_size_native",Vector2.ONE*512*stride)
		for cover in [0.0,0.72,1.0]:
			material.set_shader_parameter("climate_sea_ice",cover)
			material.set_shader_parameter("weather_ice",cover)
			material.set_shader_parameter("weather_snow_cover",0.62 if cover>0.0 else 0.0)
			for sun in [0,1]:
				material.set_shader_parameter("sun_colour",Color.WHITE if sun==0 else Color("ffbd78"))
				material.set_shader_parameter("toward_sun",Vector3(-0.7,0.64,-0.8).normalized() if sun==0 else Vector3(0.7,0.64,0.8).normalized())
				var field_frame = await capture(false,"field-%d-%d-%s" % [stride,sun,cover])
				var backdrop = await capture(true,"backdrop-%d-%d-%s" % [stride,sun,cover])
				var different = 0
				var largest = 0.0
				for y in range(view.size.y):
					for x in range(view.size.x):
						var a = field_frame.get_pixel(x,y)
						var b = backdrop.get_pixel(x,y)
						var error = maxf(absf(a.r-b.r),maxf(absf(a.g-b.g),absf(a.b-b.b)))
						largest = maxf(largest,error)
						different += int(error>1.01/255.0)
				check(different==0,"ice, snow and sun agree between a finished field and its sea backdrop at stride %d" % stride)
				records.append({"stride":stride,"sun":sun,"cover":cover,"pixels_over_one":different,"maximum_error":largest})
	FileAccess.open(output.path_join("qa.json"),FileAccess.WRITE).store_string(JSON.stringify({"failures":failures,"records":records},"\t"))
	print("ICE_OVERVIEW_RESULT: ","PASS" if failures==0 else "FAIL","; ",records)
	quit(int(failures>0))
