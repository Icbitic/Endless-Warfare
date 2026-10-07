class_name FoliageViewport
extends Node2D

# A dedicated, native-resolution 3D presentation pass. It knows nothing about
# commands, jobs or network state. Chunk snapshots and a cosmetic sky seed
# provide its geometry; animation stays in the presentation layer.
var viewport: SubViewport
var camera: Camera3D
var sun: DirectionalLight3D
var scene: Node3D
var display: Sprite2D
var chunks: Dictionary = {}
var terrain_material: ShaderMaterial
var grass_material: ShaderMaterial
var caster_material: ShaderMaterial
var shrub_material: ShaderMaterial
var plant_material: ShaderMaterial
var clouds: CloudLayer
var sprite_shadow_materials: Array[ShaderMaterial] = []
var grass_mesh: ArrayMesh
var shrub_mesh: ArrayMesh
var sprite_shadow_mesh: ArrayMesh
var caster_meshes: Array[Mesh] = []
var grass_enabled = true
var _last_rect = Rect2()
var _sun_slope = Vector2(-0.7, -0.8)

func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.msaa_3d = Viewport.MSAA_DISABLED
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	viewport.use_taa = false
	add_child(viewport)
	scene = Node3D.new()
	viewport.add_child(scene)
	camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.near = 1.0
	camera.far = 1000.0
	camera.rotation.x = -deg_to_rad(FoliageChunkBuilder.CAMERA_PITCH)
	scene.add_child(camera)
	camera.current = true
	sun = DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.shadow_bias = 0.025
	sun.shadow_normal_bias = 0.0
	sun.directional_shadow_max_distance = 700.0
	scene.add_child(sun)
	set_sun(Vector2(-0.7, -0.8))
	var environment = WorldEnvironment.new()
	var settings = Environment.new()
	settings.background_mode = Environment.BG_COLOR
	settings.background_color = Color.TRANSPARENT
	settings.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	settings.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	environment.environment = settings
	scene.add_child(environment)
	display = Sprite2D.new()
	# An odd-sized centered Sprite2D rounds its local origin by half a texel
	# under pixel snapping. Keep the render texture's top-left on the world grid
	# so smooth zoom cannot alternate between two different pixel alignments.
	display.centered = false
	display.texture = viewport.get_texture()
	add_child(display)
	terrain_material = ShaderMaterial.new()
	terrain_material.shader = preload("res://core/rendering/terrain_3d.gdshader")
	grass_material = ShaderMaterial.new()
	grass_material.shader = preload("res://core/rendering/volumetric_grass.gdshader")
	caster_material = ShaderMaterial.new()
	caster_material.shader = preload("res://core/rendering/foliage_caster.gdshader")
	shrub_material = ShaderMaterial.new()
	shrub_material.shader = preload("res://core/rendering/shrub.gdshader")
	plant_material = ShaderMaterial.new()
	plant_material.shader = preload("res://core/rendering/plant.gdshader")
	# Terrain's authored alpha layers draw first; receiving cards still depth
	# test against the opaque meadow and write depth for overlapping sprites.
	plant_material.render_priority = 1
	clouds = CloudLayer.new()
	scene.add_child(clouds)
	for animated in [false, true]:
		var material = ShaderMaterial.new()
		material.shader = preload("res://core/rendering/sprite_shadow.gdshader")
		material.set_shader_parameter("animated_sprite", animated)
		sprite_shadow_materials.append(material)
	grass_mesh = _make_tuft()
	shrub_mesh = ShrubMeshBuilder.make_mesh()
	sprite_shadow_mesh = _make_shadow_card()
	var wall = BoxMesh.new()
	wall.size = Vector3.ONE
	var canopy = SphereMesh.new()
	canopy.radius = 0.5
	canopy.height = 1.0
	canopy.radial_segments = 8
	canopy.rings = 5
	caster_meshes = [wall, canopy, shrub_mesh]
	set_sun(_sun_slope)
	sync_camera()

func configure(visuals: TileVisuals) -> void:
	terrain_material.set_shader_parameter("atlas", visuals.texture)
	terrain_material.set_shader_parameter("grass_surface_mask", visuals.grass_surface_mask)
	terrain_material.set_shader_parameter("water_frames", visuals.water_frames)
	terrain_material.set_shader_parameter("water_color", visuals.water_color)
	plant_material.set_shader_parameter("atlas", visuals.texture)
	for material in sprite_shadow_materials:
		material.set_shader_parameter("atlas", visuals.texture)

func set_parameter(key: String, value: Variant) -> void:
	for material in [terrain_material, grass_material, caster_material, shrub_material, plant_material] + sprite_shadow_materials:
		if material:
			material.set_shader_parameter(key, value)
	if clouds:
		clouds.set_parameter(key, value)

func set_sun(slope: Vector2) -> void:
	_sun_slope = slope
	if clouds:
		clouds.set_parameter("cloud_sun_slope", slope)
	if sun:
		# Rays move away from the sun in +map X/Y. An actual directional shadow
		# map therefore intersects moving leaf geometry at its rendered height.
		var direction = Vector3(-slope.x, -1.0, -slope.y * FoliageChunkBuilder.GROUND_SCALE).normalized()
		var up = Vector3.FORWARD if absf(direction.dot(Vector3.UP)) > 0.99 else Vector3.UP
		sun.quaternion = Basis.looking_at(direction, up).get_rotation_quaternion()
		var right = Vector2(-direction.z, direction.x).normalized()
		if right.is_zero_approx():
			right = Vector2.RIGHT
		for material in sprite_shadow_materials:
			material.set_shader_parameter("shadow_right", right)

func install(coords: Vector2i, ground: Array, foliage: Dictionary, plants: Array) -> void:
	remove_chunk(coords)
	var holder = Node3D.new()
	holder.position = Vector3(coords.x * FoliageChunkBuilder.PIXELS, 0, coords.y * FoliageChunkBuilder.PIXELS * FoliageChunkBuilder.GROUND_SCALE)
	scene.add_child(holder)
	var terrain = MeshInstance3D.new()
	terrain.mesh = _make_surface(ground)
	terrain.material_override = terrain_material
	terrain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(terrain)
	var plant_view = MeshInstance3D.new()
	plant_view.mesh = _make_surface(plants)
	plant_view.material_override = plant_material
	plant_view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(plant_view)
	var grass = _instances(grass_mesh, foliage.grass, grass_material)
	grass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	grass.visible = grass_enabled
	holder.add_child(grass)
	if not foliage.bushes.is_empty():
		var shrubs = _instances(shrub_mesh, foliage.bushes, shrub_material)
		shrubs.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(shrubs)
	for kind in range(3):
		if foliage.casters[kind].is_empty():
			continue
		var caster = _instances(caster_meshes[kind], foliage.casters[kind], shrub_material if kind == 2 else caster_material)
		caster.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		holder.add_child(caster)
	for kind in range(2):
		if not foliage.sprite_casters[kind].is_empty():
			var caster = _instances(sprite_shadow_mesh, foliage.sprite_casters[kind], sprite_shadow_materials[kind])
			caster.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			holder.add_child(caster)
	chunks[coords] = {"node": holder, "grass": grass, "plants": plant_view, "count": foliage.count}

func set_chunk_visible(coords: Vector2i, value: bool) -> void:
	if chunks.has(coords):
		chunks[coords].node.visible = value

func set_grass_enabled(value: bool) -> void:
	grass_enabled = value
	terrain_material.set_shader_parameter("meadow_enabled", value)
	for entry in chunks.values():
		entry.grass.visible = value

func remove_chunk(coords: Vector2i) -> void:
	if chunks.has(coords):
		chunks[coords].node.visible = false
		chunks[coords].node.queue_free()
		chunks.erase(coords)

func clear() -> void:
	for coords in chunks.keys():
		remove_chunk(coords)
	if clouds:
		clouds.clear()

func sync_camera() -> void:
	if camera == null:
		return
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if is_visible_in_tree() else SubViewport.UPDATE_DISABLED
	var inverse = get_global_transform_with_canvas().affine_inverse()
	var first = inverse * Vector2.ZERO
	var last = inverse * get_viewport_rect().size
	# Snap the render grid in WORLD coordinates, never screen coordinates.
	# Panning moves the image smoothly without making leaf pixels crawl.
	var rect = Rect2(first.floor(), (last.ceil() - first.floor()).max(Vector2.ONE))
	if clouds:
		clouds.sync_region(rect)
	if rect == _last_rect:
		return
	_last_rect = rect
	viewport.size = Vector2i(rect.size)
	camera.size = rect.size.y
	var center = rect.get_center()
	var pitch = deg_to_rad(FoliageChunkBuilder.CAMERA_PITCH)
	camera.position = Vector3(center.x, 350.0 * sin(pitch), center.y * FoliageChunkBuilder.GROUND_SCALE + 350.0 * cos(pitch))
	display.position = rect.position

func _instances(mesh: Mesh, buffer: PackedFloat32Array, material: Material) -> MultiMeshInstance3D:
	var instances = MultiMesh.new()
	instances.transform_format = MultiMesh.TRANSFORM_3D
	instances.use_custom_data = true
	instances.mesh = mesh
	instances.instance_count = buffer.size() / FoliageChunkBuilder.INSTANCE_FLOATS
	instances.buffer = buffer
	# Mod foliage may be 64 pixels wide, including an overhang beyond its cell.
	instances.custom_aabb = AABB(Vector3(-72, -10, -72 * FoliageChunkBuilder.GROUND_SCALE), Vector3(400, 96, 400 * FoliageChunkBuilder.GROUND_SCALE))
	var view = MultiMeshInstance3D.new()
	view.multimesh = instances
	view.material_override = material
	return view

func _make_surface(arrays: Array) -> ArrayMesh:
	if arrays.is_empty():
		return null
	var mesh = ArrayMesh.new()
	var flags = (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) | (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
	return mesh

func _make_tuft() -> ArrayMesh:
	# Broad almond leaves face the fixed presentation camera. One coherent
	# silhouette replaces the old crossed needles, without importing new art.
	var vertices = PackedVector3Array()
	var normals = PackedVector3Array()
	var uvs = PackedVector2Array()
	var indices = PackedInt32Array()
	var starts = [Vector2(0.0, 0.32), Vector2(0.0, 0.34), Vector2(-0.12, 0.0)]
	var ends = [Vector2(-0.72, 0.82), Vector2(0.68, 1.0), Vector2(0.10, 0.49)]
	for blade in range(3):
		var axis: Vector2 = ends[blade] - starts[blade]
		var side = Vector2(axis.y, -axis.x).normalized()
		var start = vertices.size()
		for section in range(6):
			var t = section / 5.0
			var width = sin(t * PI) * 0.36
			var center: Vector2 = starts[blade].lerp(ends[blade], t)
			for sign_value in [-1.0, 1.0]:
				var point = center + side * width * sign_value
				vertices.append(Vector3(point.x, maxf(point.y, 0.0), 0.0))
				normals.append(Vector3.UP)
				uvs.append(Vector2((sign_value + 1.0) * 0.5, maxf(point.y, 0.0)))
		for section in range(5):
			var offset = start + section * 2
			indices.append_array(PackedInt32Array([offset, offset + 1, offset + 2, offset + 1, offset + 3, offset + 2]))
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _make_shadow_card() -> ArrayMesh:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-0.5, 1, 0), Vector3(0.5, 1, 0), Vector3(0.5, 0, 0), Vector3(-0.5, 0, 0)])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK, Vector3.BACK])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
