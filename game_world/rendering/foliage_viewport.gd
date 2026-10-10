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
var _screen_layer: CanvasLayer
var chunks: Dictionary = {}
var terrain_material: ShaderMaterial
var grass_material: ShaderMaterial
var caster_material: ShaderMaterial
var shrub_material: ShaderMaterial
var plant_material: ShaderMaterial
var clouds: CloudLayer
var water_reflection_pass: WaterReflectionPass
var water_effects = true
var water_reflections = true
var sprite_shadow_materials: Array[ShaderMaterial] = []
var grass_mesh: ArrayMesh
var shrub_mesh: ArrayMesh
var sprite_shadow_mesh: ArrayMesh
var caster_meshes: Array[Mesh] = []
var grass_enabled = true
var cell_origin = Vector2i.ZERO
var camera_relative = false
var _render_origin = Vector2.ZERO
var _phase_origin = Vector2.ZERO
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
	camera.cull_mask = WaterReflectionPass.WORLD_LAYER
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.near = 1.0
	camera.far = 1000.0
	camera.rotation.x = -deg_to_rad(FoliageChunkBuilder.CAMERA_PITCH)
	scene.add_child(camera)
	camera.current = true
	sun = DirectionalLight3D.new()
	sun.layers = WaterReflectionPass.WORLD_LAYER | WaterReflectionPass.REFLECTION_LAYER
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
	display.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_screen_layer = CanvasLayer.new()
	_screen_layer.layer = 0
	add_child(_screen_layer)
	# An odd-sized centered Sprite2D rounds its local origin by half a texel
	# under pixel snapping. Keep the render texture's top-left on the world grid
	# so smooth zoom cannot alternate between two different pixel alignments.
	display.centered = false
	display.texture = viewport.get_texture()
	add_child(display)
	terrain_material = ShaderMaterial.new()
	terrain_material.shader = preload("res://core/rendering/terrain_3d.gdshader")
	water_reflection_pass = WaterReflectionPass.new()
	add_child(water_reflection_pass)
	water_reflection_pass.configure(viewport)
	terrain_material.set_shader_parameter("water_reflection_texture", water_reflection_pass.viewport.get_texture())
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
	caster_meshes = [wall, canopy, ShrubMeshBuilder.make_shadow_mesh()]
	set_sun(_sun_slope)
	sync_camera()

func configure(visuals: TileVisuals) -> void:
	terrain_material.set_shader_parameter("atlas", visuals.texture)
	terrain_material.set_shader_parameter("terrain_surface_mask", visuals.terrain_surface_mask)
	WaterVisuals.configure(terrain_material, visuals.water_noise, visuals.seabed_atlas)
	terrain_material.set_shader_parameter("water_color", visuals.water_color)
	plant_material.set_shader_parameter("atlas", visuals.texture)
	for material in sprite_shadow_materials:
		material.set_shader_parameter("atlas", visuals.texture)

func set_parameter(key: String, value: Variant) -> void:
	if key == "water_effects":
		water_effects = value
	elif key == "water_reflections":
		water_reflections = value
	if key == "presentation_origin":
		_phase_origin = value
		value = (_phase_origin + _render_origin).posmod(65536.0)
	for material in [terrain_material, grass_material, caster_material, shrub_material, plant_material] + sprite_shadow_materials:
		if material:
			material.set_shader_parameter(key, value)
	for entry in chunks.values():
		entry.terrain_material.set_shader_parameter(key, value)
	if clouds:
		clouds.set_parameter(key, value)
		if key in ["cloud_altitude", "cloud_scale"]:
			_sync_shadow_depth()

func _sync_shadow_depth() -> void:
	if sun and clouds:
		# Extend the light's near range toward high casters without enlarging
		# its ground footprint or moving the presentation camera.
		var light_length = Vector3(_sun_slope.x, 1.0, _sun_slope.y * FoliageChunkBuilder.GROUND_SCALE).length()
		sun.directional_shadow_pancake_size = maxf(20.0, clouds.cast_height() * light_length)

func set_sun(slope: Vector2) -> void:
	_sun_slope = slope
	_sync_shadow_depth()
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

func install(coords: Vector2i, ground: Array, foliage: Dictionary, plants: Array, reflected: Array, water_texture: Texture2D, coast_texture: Texture2D, seabed_texture: Texture2D, has_water: bool) -> void:
	remove_chunk(coords)
	var holder = Node3D.new()
	holder.position = _chunk_position(coords)
	scene.add_child(holder)
	var terrain = MeshInstance3D.new()
	terrain.mesh = _make_surface(ground)
	var surface_material = terrain_material.duplicate() as ShaderMaterial
	surface_material.set_shader_parameter("water_field", water_texture)
	surface_material.set_shader_parameter("water_coast", coast_texture)
	surface_material.set_shader_parameter("water_seabed", seabed_texture)
	terrain.material_override = surface_material
	terrain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(terrain)
	var plant_view = MeshInstance3D.new()
	plant_view.mesh = _make_surface(plants)
	plant_view.material_override = plant_material
	plant_view.layers = WaterReflectionPass.WORLD_LAYER | WaterReflectionPass.REFLECTION_LAYER
	plant_view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(plant_view)
	var grass = _instances(grass_mesh, foliage.grass, grass_material)
	grass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	grass.visible = grass_enabled
	holder.add_child(grass)
	if not foliage.bushes.is_empty():
		var shrubs = _instances(shrub_mesh, foliage.bushes, shrub_material)
		shrubs.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		shrubs.layers = WaterReflectionPass.WORLD_LAYER | WaterReflectionPass.REFLECTION_LAYER
		holder.add_child(shrubs)
	if not reflected.is_empty():
		var structures = MeshInstance3D.new()
		structures.mesh = _make_surface(reflected)
		structures.material_override = plant_material
		structures.layers = WaterReflectionPass.REFLECTION_LAYER
		structures.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(structures)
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
	chunks[coords] = {"node": holder, "grass": grass, "plants": plant_view, "count": foliage.count, "terrain_material": surface_material, "has_water": has_water}

func _chunk_position(coords: Vector2i) -> Vector3:
	var local = Vector2(coords * WorldTypes.CHUNK_SIZE - cell_origin) * WorldTypes.CELL_SIZE - _render_origin
	return Vector3(local.x, 0.0, local.y * FoliageChunkBuilder.GROUND_SCALE)

func set_origin(value: Vector2i) -> void:
	cell_origin = value
	for coords in chunks:
		chunks[coords].node.position = _chunk_position(coords)
	_last_rect = Rect2()

func set_chunk_visible(coords: Vector2i, value: bool) -> void:
	if chunks.has(coords):
		chunks[coords].node.visible = value

func set_grass_enabled(value: bool) -> void:
	grass_enabled = value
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
	if camera_relative:
		if display.get_parent() != _screen_layer:
			display.reparent(_screen_layer, false)
		# Compose the final texture near screen zero too. Large opposite canvas
		# and sprite translations otherwise change nearest-texel ties under
		# Retina/window stretching, even when the 3D image is byte-identical.
		display.transform = get_global_transform_with_canvas() * Transform2D(0.0, rect.position)
	else:
		if display.get_parent() != self:
			display.reparent(self, false)
		display.transform = Transform2D(0.0, rect.position)
	display.visible = is_visible_in_tree()
	var render_origin = rect.position if camera_relative else Vector2.ZERO
	if clouds:
		var phase = Vector2(fposmod(float(cell_origin.x * WorldTypes.CELL_SIZE), clouds.period()), fposmod(float(cell_origin.y * WorldTypes.CELL_SIZE), clouds.period())) if camera_relative else Vector2.ZERO
		clouds.set_render_origin(render_origin + phase)
		clouds.sync_region(Rect2(rect.position + phase, rect.size))
	if rect == _last_rect:
		_sync_water_reflections()
		return
	_last_rect = rect
	# Ocean scenes keep GPU transforms relative to the snapped view, as well as
	# the coarse integer world origin. Rebase then produces identical matrices,
	# avoiding float cancellation at tiny leaf and shadow rasterization edges.
	_render_origin = render_origin
	set_parameter("presentation_origin", _phase_origin)
	grass_material.set_shader_parameter("map_origin", _render_origin)
	for coords in chunks:
		chunks[coords].node.position = _chunk_position(coords)
	viewport.size = Vector2i(rect.size)
	camera.size = rect.size.y
	var center = rect.get_center() - _render_origin
	var pitch = deg_to_rad(FoliageChunkBuilder.CAMERA_PITCH)
	# An orthographic view still has near/far clipping planes. Wide or tall views
	# need more camera distance to keep the entire ground and sprite height in
	# front of the near plane; the old fixed distance cut off the bottom edge.
	var ground_depth = rect.size.y * 0.5 / tan(pitch)
	var distance = maxf(350.0, ground_depth + 128.0)
	camera.far = maxf(1000.0, distance + ground_depth + 128.0)
	sun.directional_shadow_max_distance = maxf(700.0, distance + ground_depth + 128.0)
	camera.position = Vector3(center.x, distance * sin(pitch), center.y * FoliageChunkBuilder.GROUND_SCALE + distance * cos(pitch))
	_sync_water_reflections()

func _sync_water_reflections() -> void:
	var visible_water = false
	for entry in chunks.values():
		if entry.node.visible and entry.has_water:
			visible_water = true
			break
	if water_reflection_pass.sync(camera, viewport.size, water_effects and water_reflections and visible_water and is_visible_in_tree()):
		for material in [terrain_material] + chunks.values().map(func(entry): return entry.terrain_material):
			material.set_shader_parameter("water_reflection_scale", water_reflection_pass.uv_scale)
			material.set_shader_parameter("water_view_size", Vector2(viewport.size))

func _instances(mesh: Mesh, buffer: PackedFloat32Array, material: Material) -> MultiMeshInstance3D:
	var instances = MultiMesh.new()
	instances.transform_format = MultiMesh.TRANSFORM_3D
	instances.use_custom_data = true
	instances.mesh = mesh
	instances.instance_count = buffer.size() / FoliageChunkBuilder.INSTANCE_FLOATS
	instances.buffer = buffer
	# Bounds include foliage that overhangs its owning cell.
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
