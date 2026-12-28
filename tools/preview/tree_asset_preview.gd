extends SceneTree

# Render the current temperate trees through the production tree and shadow materials.
var library: MeshObjectLibrary
var view: SubViewport
var sun: DirectionalLight3D
var output = "res://builds/tree-asset-preview"

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("Tree asset preview needs a native renderer")
		quit(1)
		return
	var args = OS.get_cmdline_user_args()
	if not args.is_empty(): output = args[0]
	DirAccess.make_dir_recursive_absolute(output)
	library = MeshObjectLibrary.new()
	assert(library.valid and library.presets.has("woodland:tree"))
	view = SubViewport.new()
	view.size = Vector2i(1200, 700)
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	view.msaa_3d = Viewport.MSAA_DISABLED
	root.add_child(view)
	var environment = WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color("24352f")
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color("cad8c5")
	environment.environment.ambient_light_energy = 0.65
	view.add_child(environment)
	var ground = MeshInstance3D.new()
	var plane = PlaneMesh.new()
	plane.size = Vector2(384, 384)
	ground.mesh = plane
	ground.position.y = -0.1
	var material = StandardMaterial3D.new()
	material.albedo_color = Color("6e8554")
	material.roughness = 1.0
	ground.material_override = material
	view.add_child(ground)
	var camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 112.0
	camera.far = 1000.0
	view.add_child(camera)
	var focus = Vector3(0, 29, 0)
	camera.position = focus + Vector3(0, sin(deg_to_rad(55)), cos(deg_to_rad(55))) * 300.0
	camera.look_at(focus)
	sun = DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 500.0
	view.add_child(sun)
	var variants: Array = library.presets["woodland:tree"].variants
	add_tree(variants.front(), Vector3(-36, 0, 0))
	add_tree(variants.back(), Vector3(36, 0, 0))
	var reference: Vector3 = library.lightloom_entries[0].bundle.material.get_shader_parameter("reference_sun")
	var images: Array[Image] = []
	var isolated: Array[Image] = []
	for index in range(3):
		var direction = reference if index != 1 else Vector3(-reference.x, reference.y, -reference.z)
		sun.position = direction * 200.0
		sun.look_at(Vector3.ZERO)
		sun.light_energy = 0.0 if index == 2 else 1.0
		for entry in library.lightloom_entries:
			entry.bundle.material.set_shader_parameter("object_sun", direction)
			entry.bundle.material.set_shader_parameter("environmental_animation", false)
		ground.visible = true
		var shot = await capture()
		images.append(shot)
		if shot.save_png(output.path_join(["daylight", "opposite-sun", "ambient-only"][index] + ".png")) != OK:
			quit(1)
			return
		ground.visible = false
		for entry in library.lightloom_entries:
			entry.bundle.material.set_shader_parameter("lightloom_receive_external_shadows", false)
		isolated.append(await capture())
		for entry in library.lightloom_entries:
			entry.bundle.material.set_shader_parameter("lightloom_receive_external_shadows", true)
	var invariant = isolated[0].get_data() == isolated[1].get_data()
	var ambient = isolated[0].get_data() != isolated[2].get_data()
	var shadows_move = images[0].get_data() != images[1].get_data()
	var okay = invariant and ambient and shadows_move
	print("TREE_ASSET_PREVIEW_RESULT: ", "PASS" if okay else "FAIL", "; single-pose paint=", invariant,
		"; separate ambient=", ambient, "; moving cast shadows=", shadows_move)
	quit(int(not okay))

func capture() -> Image:
	for frame in range(5):
		await process_frame
		RenderingServer.force_draw(false)
	return view.get_texture().get_image()

func add_tree(variant: Dictionary, position: Vector3) -> void:
	for index in variant.parts:
		var part: Dictionary = library.batches[index]
		var instance = MeshInstance3D.new()
		instance.mesh = part.mesh
		instance.material_override = part.material
		instance.cast_shadow = part.shadow
		instance.scale = library.presets["woodland:tree"].presentation_scale
		instance.position = position
		view.add_child(instance)
