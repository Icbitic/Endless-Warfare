class_name FoliageViewport
extends Node2D

# A dedicated, world-aligned 3D presentation pass. It knows nothing about
# commands, jobs or network state. Chunk snapshots and a cosmetic sky seed
# provide its geometry; animation stays in the presentation layer.
var viewport: SubViewport
var camera: Camera3D
var sun: DirectionalLight3D
var scene: Node3D
var display: Sprite2D
var chunks: Dictionary = {}
var weather_masks: Dictionary[Vector2i, Image] = {}
var weather_revision = 0
var terrain_material: ShaderMaterial
var grass_material: ShaderMaterial
var caster_material: ShaderMaterial
var shrub_material: ShaderMaterial
var shrub_shadow_material: ShaderMaterial
var plant_material: ShaderMaterial
var clouds: CloudLayer
var ocean_backdrop: NativeOceanBackdrop
var atmosphere: PixelAtmosphere
var water_reflection_pass: WaterReflectionPass
var water_effects = true
var water_reflections = true
var sprite_shadow_material: ShaderMaterial
var grass_mesh: ArrayMesh
var shrub_mesh: ArrayMesh
var sprite_shadow_mesh: ArrayMesh
var caster_meshes: Array[Mesh] = []
var grass_enabled = true
var _blade_fraction = 1.0
var bushes_enabled = false
var cell_origin = Vector2i.ZERO
var camera_relative = false:
	set(value):
		if camera_relative == value: return
		camera_relative = value
		_last_rect = Rect2()
# Keep the native raster's bounds on a small world-space allocation grid.
# Resizing by one texel used to rephase shadow filtering and the fog lattice
# on nearly every frame of an eased zoom. This is overscan, not artwork LOD.
const NATIVE_VIEW_STEP = 16.0
const NATIVE_VIEW_EPSILON = 0.001
# Half steps keep wide views within a quarter of a native texel per
# screen pixel, without letting the raster follow every camera movement.
const ART_STRIDE_STEP = 0.5
# The first two rasters sample at 1 and 2/3 scale. Their midpoint is
# 5/6 on screen, so both fit in targets covering 6/5 of the screen.
const NATIVE_SPAN_LIMIT = 1.2
const SHADOW_RADIUS_STEP = 128.0
# Keep the atlas away from exact light-texel ties on power-of-two frusta.
const SHADOW_RADIUS_OFFSET = 0.25
var stable_zoom_sampling = true
var _render_origin = Vector2.ZERO
var _shadow_casters: Array[ShaderMaterial] = []
var _phase_origin = Vector2.ZERO
var _last_rect = Rect2()
var _art_stride = 1.0
var preparing_wide_view = false
var _shadow_cards: Dictionary[ArrayMesh, ArrayMesh] = {}
var _tree_paint_rect = Rect2()
var _shadow_views: Dictionary[int, MultiMeshInstance3D] = {}
var _sun_slope = Vector2(-0.7, -0.8)
var _shadow_radius = 0.0
var _shadow_view_size = Vector2.ZERO
var mesh_objects: MeshObjectLibrary
var receiver_cache = LightloomReceiverCache.new()
const TreeShadowMeshes = preload("res://core/rendering/tree_shadow_meshes.gd")
var _tree_shadow_meshes = TreeShadowMeshes.new()
var _parameters: Dictionary = {}
var _shared_materials: Dictionary[ShaderMaterial, bool] = {}
var _parameter_revisions: Dictionary = {}
var _parameter_revision = 0
var material_chunk_updates = 0
const CHUNK_REVEAL_SECONDS = 0.16
# FRONTIER_PIXELS in native_detail_composite, in world units.
const REVEAL_REACH = 48
var _output_material: ShaderMaterial
var _chunk_reveal: Dictionary[Vector2i, float] = {}
var _reveal_texture: ImageTexture
var _output_warming = false

# Only the GPU draw list changes. Probe addresses and the neighbour field
# keep the full set of roots, including trees outside the camera.
class RootBatch:
	const STRIDE = FoliageChunkBuilder.INSTANCE_FLOATS
	var main: MultiMesh
	var buffer: PackedFloat32Array
	var draw_count = -1
	var _bounds: Rect2
	var _reach: Vector2
	var _slots = PackedInt32Array()

	func _init(view: MultiMeshInstance3D, source: PackedFloat32Array, painted_reach := Vector2.ZERO) -> void:
		main = view.multimesh
		buffer = source
		var largest = 0.0
		for offset in range(0, source.size(), STRIDE):
			largest = maxf(largest, source[offset])
			var root = Vector2(source[offset + 3], source[offset + 11] / FoliageChunkBuilder.GROUND_SCALE)
			_bounds = Rect2(root, Vector2.ZERO) if offset == 0 else _bounds.expand(root)
		_bounds = _bounds.grow(0.01)
		if painted_reach != Vector2.ZERO:
			_reach = painted_reach
			return
		# Include the projected height on both sides for the reflection.
		var box = main.mesh.get_aabb()
		var extent = box.position.abs().max(box.end.abs()) * largest
		_reach = Vector2(extent.x, extent.z / FoliageChunkBuilder.GROUND_SCALE + extent.y / FoliageChunkBuilder.HEIGHT_SCALE)

	func sync(rect: Rect2) -> void:
		var roots_in_view = Rect2(rect.position - _reach, rect.size + _reach * 2.0)
		if roots_in_view.encloses(_bounds):
			_show_all()
			return
		if not roots_in_view.intersects(_bounds):
			_set_count(0)
			return
		var selection = ChunkMeshBuffer.visible_instances(buffer, roots_in_view, _slots)
		if selection.is_empty():
			_set_count(0)
			return
		if selection.size() > 1:
			_slots = selection[0]
			main.buffer = selection[1]
		_set_count(_slots.size())

	func _show_all() -> void:
		if not _slots.is_empty():
			main.buffer = buffer
			_slots.clear()
		_set_count(-1)

	func _set_count(count: int) -> void:
		if draw_count == count: return
		draw_count = count
		main.visible_instance_count = count

func _process(_delta: float) -> void:
	receiver_cache.advance_daylight()

func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.transparent_bg = true
	# Wait for the first real camera pose. The temporary unit transform
	# would allocate a much wider target and inflate the shadow frustum.
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	viewport.msaa_3d = Viewport.MSAA_DISABLED
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	viewport.use_taa = false
	add_child(viewport)
	scene = Node3D.new()
	viewport.add_child(scene)
	ocean_backdrop = NativeOceanBackdrop.new()
	scene.add_child(ocean_backdrop)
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
	# Closed casters and outward receiver probes permit a small depth bias.
	# A larger offset visibly lifts native root shadows off the ground.
	sun.shadow_bias = 0.0025
	sun.shadow_normal_bias = 0.0
	# Rotated PCF kernels are seeded from render-target coordinates. A native
	# pixel therefore acquired a different shadow when the view was resized.
	# Use the deterministic centre comparison; tree receiving retains its own
	# fitted-volume coverage filter and the raised meadow receivers stay live.
	sun.shadow_blur = 0.0
	sun.directional_shadow_max_distance = 700.0
	sun.directional_shadow_fade_start = 1.0
	sun.directional_shadow_pancake_size = 128.0
	scene.add_child(sun)
	var environment = WorldEnvironment.new()
	var settings = Environment.new()
	settings.background_mode = Environment.BG_COLOR
	settings.background_color = Color.TRANSPARENT
	settings.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	environment.environment = settings
	scene.add_child(environment)
	display = Sprite2D.new()
	# The composite reads exact texels close up and filters only minified views.
	display.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	# An odd-sized centered Sprite2D rounds its local origin by half a texel
	# under pixel snapping. Keep the render texture's top-left on the world grid
	# so smooth zoom cannot alternate between two different pixel alignments.
	display.centered = false
	display.texture = viewport.get_texture()
	_output_material = ShaderMaterial.new()
	_output_material.shader = preload("res://core/rendering/native_detail_composite.gdshader")
	display.material = _output_material
	add_child(display)
	terrain_material = ShaderMaterial.new()
	terrain_material.shader = preload("res://core/rendering/terrain_3d.gdshader")
	water_reflection_pass = WaterReflectionPass.new()
	# Child viewports draw first. Terrain must sample the mirror for this
	# camera, especially on the first frame after resizing either target.
	viewport.add_child(water_reflection_pass)
	water_reflection_pass.configure(viewport)
	# Reflections contain the already-lit object paint. Apply the air only on
	# the main camera's path, rather than fogging reflected objects twice.
	water_reflection_pass.camera.environment = settings.duplicate()
	# Interpolation across transparent mirror texels must not pick up a white matte.
	water_reflection_pass.camera.environment.background_color = Color(0, 0, 0, 0)
	atmosphere = PixelAtmosphere.new()
	atmosphere.configure(scene, settings, sun)
	terrain_material.set_shader_parameter("water_reflection_texture", water_reflection_pass.viewport.get_texture())
	caster_material = ShaderMaterial.new()
	caster_material.shader = preload("res://core/rendering/foliage_caster.gdshader")
	shrub_material = ShaderMaterial.new()
	shrub_material.shader = preload("res://core/rendering/shrub.gdshader")
	shrub_shadow_material = ShaderMaterial.new()
	shrub_shadow_material.shader = preload("res://core/rendering/shrub_shadow.gdshader")
	plant_material = ShaderMaterial.new()
	plant_material.shader = preload("res://core/rendering/plant.gdshader")
	# Terrain's authored alpha layers draw first; receiving cards still depth
	# test against the opaque meadow and write depth for overlapping sprites.
	plant_material.render_priority = 1
	clouds = CloudLayer.new()
	viewport.add_child(clouds)
	_output_material.set_shader_parameter("cloud_shade_mask", clouds.get_texture())
	sprite_shadow_material = ShaderMaterial.new()
	sprite_shadow_material.shader = preload("res://core/rendering/sprite_shadow.gdshader")
	sprite_shadow_mesh = _make_shadow_card()
	var wall = BoxMesh.new()
	wall.size = Vector3.ONE
	caster_meshes = [wall, shrub_mesh]
	# Set the initial direction once the terrain and sprite materials exist.
	# Subsequent updates skip any value that is already cached.
	set_sun(_sun_slope)
	display.visible = false

func configure(visuals: TileVisuals) -> void:
	mesh_objects = visuals.mesh_objects
	_tree_shadow_meshes.configure(mesh_objects.batches)
	_shadow_casters.assign([caster_material, shrub_shadow_material, sprite_shadow_material, mesh_objects.prop_batch.shadow_material])
	for part in mesh_objects.batches:
		if part.shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY and part.material not in _shadow_casters:
			_shadow_casters.append(part.material)
	grass_mesh = mesh_objects.grass_mesh
	shrub_mesh = mesh_objects.shrub_mesh
	caster_meshes[1] = shrub_mesh
	receiver_cache.configure(mesh_objects,_parameters.get("object_sun",Vector3(-0.447,0.639,-0.624)))
	grass_material = mesh_objects.named_materials.grass
	grass_material.set_shader_parameter("terrain_patterns", visuals.terrain_patterns)
	grass_material.set_shader_parameter("contact_field", visuals.empty_contact)
	terrain_material.set_shader_parameter("terrain_patterns", visuals.terrain_patterns)
	terrain_material.set_shader_parameter("contact_field", visuals.empty_contact)
	for material in [terrain_material, grass_material]:
		material.set_shader_parameter("meadow_coordinates", visuals.meadow_coordinates)
		material.set_shader_parameter("meadow_pigment_offset", visuals.meadow_pattern.pigment_offset)
		material.set_shader_parameter("meadow_pigment_contrast", MeadowPattern.PIGMENT_CONTRAST)
	shrub_material.set_shader_parameter("terrain_patterns", visuals.terrain_patterns)
	plant_material.set_shader_parameter("terrain_patterns", visuals.terrain_patterns)
	_shared_materials.clear()
	for material in mesh_objects.named_materials.values(): _use_material(material)
	_use_material(mesh_objects.prop_batch.material)
	_sync_shadow_grid()
	shrub_material.set_shader_parameter("shrub_atlas", visuals.shrub_texture)
	shrub_material.set_shader_parameter("surface_atlas", visuals.shrub_normals)
	shrub_shadow_material.set_shader_parameter("shrub_atlas", visuals.shrub_texture)
	terrain_material.set_shader_parameter("atlas", visuals.texture)
	terrain_material.set_shader_parameter("surface_atlas", visuals.object_normals)
	terrain_material.set_shader_parameter("terrain_surface_mask", visuals.terrain_surface_mask)
	WaterVisuals.configure(terrain_material, visuals.water_noise)
	terrain_material.set_shader_parameter("water_color", visuals.water_color)
	ocean_backdrop.configure(terrain_material,visuals)
	plant_material.set_shader_parameter("atlas", visuals.texture)
	plant_material.set_shader_parameter("surface_atlas", visuals.object_normals)
	sprite_shadow_material.set_shader_parameter("atlas", visuals.texture)

func _exit_tree() -> void:
	receiver_cache.close()

# Most trees and small props share a batch. Their individual catalogue
# materials only need the scene state if they are drawn on their own.
func _use_material(material: ShaderMaterial) -> void:
	if not material or _shared_materials.has(material): return
	_shared_materials[material] = true
	for key in _parameters:
		material.set_shader_parameter(key, _parameters[key])

# These affect the final ground paint, never the geometry or lighting in the mirror.
static func _terrain_only(key: String) -> bool:
	return key == "water_cell_pixels" or key == "water_detail" or key == "ground_extent"

func set_parameter(key: String, value: Variant) -> void:
	receiver_cache.set_parameter(key,value)
	if key == "lightloom_temporal_budget" and not value and _parameters.has("object_sun"):
		set_parameter("object_sun",_parameters.object_sun)
	if key == "water_effects":
		water_effects = value
	elif key == "water_reflections":
		water_reflections = value
	if key == "presentation_origin":
		_phase_origin = value
		value = (_phase_origin + _render_origin).posmod(65536.0)
	# Replay controller commands such as cloud_trim_pool even if the material
	# value is unchanged. A climate sample often changes just the sun.
	if clouds: clouds.set_parameter(key, value)
	if atmosphere: atmosphere.set_parameter(key, value)
	if _parameters.get(key) == value: return
	var terrain_only = _terrain_only(key)
	if water_reflection_pass and not terrain_only:
		var playback_clock = water_reflection_pass.playback and key in ["animation_time", "prop_motion_time"]
		if not playback_clock:
			water_reflection_pass.invalidate()
	_parameters[key] = value
	if ocean_backdrop: ocean_backdrop.set_parameter(key,value)
	if key == "object_sun":
		# Terrain and low cover share solar elevation. Cast shadows use the live direction.
		var gain = clampf(value.normalized().y / 0.6396883116, 0.0, 1.15)
		if not is_equal_approx(float(_parameters.get("world_daylight_gain",-1.0)),gain):
			set_parameter("world_daylight_gain",gain)
	_parameter_revision += 1
	_parameter_revisions[key] = _parameter_revision
	if terrain_only:
		terrain_material.set_shader_parameter(key, value)
		for entry in chunks.values():
			if not entry.node.visible: continue
			entry.terrain_material.set_shader_parameter(key, value)
			entry.parameter_revision = _parameter_revision
		return
	for material in [terrain_material, caster_material, shrub_material, shrub_shadow_material, plant_material, sprite_shadow_material]:
		if material:
			material.set_shader_parameter(key, value)
	for material in _shared_materials:
		material.set_shader_parameter(key, value)
	for entry in chunks.values():
		if not entry.node.visible: continue
		entry.terrain_material.set_shader_parameter(key, value)
		entry.grass_material.set_shader_parameter(key, value)
		for material: ShaderMaterial in entry.object_materials:
			material.set_shader_parameter(key, value)
		entry.parameter_revision = _parameter_revision
		material_chunk_updates += 1
	if key == "object_sun":
		receiver_cache.set_direction(value)
		_tree_shadow_meshes.set_direction(value)

func set_sun(slope: Vector2) -> void:
	var toward = Vector3(slope.x, 1.0, slope.y * FoliageChunkBuilder.GROUND_SCALE).normalized()
	_apply_sun(toward, slope)

func set_light_direction(toward_light: Vector3) -> void:
	# A 2D sun slope always implies positive Y. This explicit vector API also
	# accepts illumination from below a crown, without reversing its azimuth.
	if not toward_light.is_finite() or toward_light.is_zero_approx(): return
	var toward = toward_light.normalized()
	# Keep the solar azimuth and limit the projection of a distant cloud
	# to five times its height. A hard cutoff jerks the whole sky at dawn.
	# Trees and windows still use the actual light direction.
	var horizontal = Vector2(toward.x, toward.z / FoliageChunkBuilder.GROUND_SCALE)
	var up = maxf(0.0, toward.y)
	_apply_sun(toward, horizontal / sqrt(0.04 + 0.96 * up * up))

func _apply_sun(toward: Vector3, slope: Vector2) -> void:
	_sun_slope = slope
	if clouds:
		clouds.set_parameter("cloud_sun_slope", _sun_slope)
	set_parameter("object_sun", toward)
	if sun:
		# Tilt the overhead frame without rolling it around the zenith.
		sun.quaternion = Quaternion(Vector3.UP, toward) * Quaternion(Vector3.RIGHT, -PI / 2.0)
		_sync_shadow_grid()
		var right = Vector2(toward.z, -toward.x).normalized()
		if right.is_zero_approx(): right = Vector2.RIGHT
		sprite_shadow_material.set_shader_parameter("shadow_right", right)
		if shrub_shadow_material:
			shrub_shadow_material.set_shader_parameter("shadow_right", right)

func install(coords: Vector2i, ground: Array, foliage: Dictionary, plants: Array, reflected: Array, water_texture: Texture2D, coast_texture: Texture2D, seabed_texture:Texture2D, contact_texture: Texture2D, water_bounds: Rect2, island_ground: Dictionary = {}) -> void:
	remove_chunk(coords)
	var holder = Node3D.new()
	holder.position = _chunk_position(coords)
	scene.add_child(holder)
	var terrain = MeshInstance3D.new()
	terrain.mesh = _make_surface(ground)
	var surface_material = mesh_objects.copy_material(terrain_material)
	surface_material.set_shader_parameter("water_field", water_texture)
	surface_material.set_shader_parameter("water_coast", coast_texture)
	surface_material.set_shader_parameter("water_seabed", seabed_texture)
	surface_material.set_shader_parameter("contact_field", contact_texture)
	terrain.material_override = surface_material
	terrain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(terrain)
	var plant_view = MeshInstance3D.new()
	plant_view.mesh = _make_surface(plants)
	plant_view.material_override = plant_material
	plant_view.layers = WaterReflectionPass.WORLD_LAYER | WaterReflectionPass.REFLECTION_LAYER
	plant_view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	holder.add_child(plant_view)
	var chunk_grass = mesh_objects.copy_material(grass_material)
	var ground_texture: ImageTexture
	if not island_ground.is_empty():
		surface_material.set_shader_parameter("street_lights", island_ground.get("street_lights",false))
		ground_texture = ImageTexture.create_from_image(Image.create_from_data(island_ground.size.x, island_ground.size.y, false, Image.FORMAT_RGBA8, island_ground.values))
		for material in [surface_material, chunk_grass]:
			material.set_shader_parameter("island_ground_field", ground_texture)
			material.set_shader_parameter("island_ground_available", true)
			material.set_shader_parameter("island_pigments", island_ground.palette)
			material.set_shader_parameter("island_ground_origin", Vector2(holder.position.x, holder.position.z / FoliageChunkBuilder.GROUND_SCALE))
	chunk_grass.set_shader_parameter("map_origin", _render_origin)
	chunk_grass.set_shader_parameter("contact_field", contact_texture)
	chunk_grass.set_shader_parameter("contact_origin", Vector2(holder.position.x, holder.position.z / FoliageChunkBuilder.GROUND_SCALE))
	var grass = _instances(grass_mesh, foliage.grass, chunk_grass)
	grass.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	grass.visible = grass_enabled
	_select_blades(grass.multimesh)
	holder.add_child(grass)
	var bush_views: Array[MultiMeshInstance3D] = []
	var wet_reflection_views: Array[GeometryInstance3D] = []
	var shore_reflection_views: Array[GeometryInstance3D] = []
	var tree_paint: Dictionary[GeometryInstance3D, RootBatch] = {}
	var tree_shadows: Dictionary[int, PackedFloat32Array] = {}
	var tree_batches: Array[RootBatch] = []
	var tree_sources = {}
	var object_materials: Array[ShaderMaterial] = []
	var neighbour_field: Dictionary = foliage.canopy_neighbours
	var neighbour_texture: ImageTexture
	if not neighbour_field.is_empty() and not neighbour_field.values.is_empty():
		neighbour_texture = ImageTexture.create_from_image(Image.create_from_data(neighbour_field.width, neighbour_field.height,
			false, Image.FORMAT_RGBAF, neighbour_field.values))
	var receiver = receiver_cache.create_chunk(foliage.get("receiver",{}),neighbour_texture)
	var visible_buffers: Array[PackedFloat32Array] = foliage.meshes
	var reflected_buffers: Array[PackedFloat32Array] = foliage.mesh_reflections
	var prop_batches: Dictionary = foliage.get("prop_batches", {})
	var handled: Dictionary = prop_batches.get("handled", {})
	var receiver_parts: Dictionary = receiver.get("parts", {})
	for index in foliage.mesh_slots:
		if handled.has(index): continue
		var part: Dictionary = mesh_objects.batches[index]
		if receiver_parts.has(index):
			tree_sources[index] = [visible_buffers[index], reflected_buffers[index]]
			continue
		if part.shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
			_use_material(part.material)
		var object_material: ShaderMaterial = part.material
		if neighbour_texture != null and part.role in ["leaves", "bark"]:
			object_material = mesh_objects.copy_material(part.material)
			object_material.set_shader_parameter("canopy_neighbour_field", neighbour_texture)
			object_materials.append(object_material)
		if TreeShadowMeshes.supports(part, visible_buffers[index]):
			tree_shadows[index] = visible_buffers[index]
			continue
		var view = _instances(part.mesh, visible_buffers[index], object_material)
		view.cast_shadow = part.shadow
		view.layers = WaterReflectionPass.WORLD_LAYER
		holder.add_child(view)
		if part.get("water_reflection", true) and part.shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
			wet_reflection_views.append(view)
			var reflected_instances: PackedFloat32Array = reflected_buffers[index]
			if not reflected_instances.is_empty():
				var mirror = _instances(part.mesh, reflected_instances, object_material)
				mirror.layers = WaterReflectionPass.REFLECTION_LAYER
				mirror.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				holder.add_child(mirror)
				shore_reflection_views.append(mirror)
	if not tree_sources.is_empty():
		var atlas = receiver_cache.paint_atlas
		var tree_material = atlas.make_material()
		for key in _parameters: tree_material.set_shader_parameter(key, _parameters[key])
		receiver_cache.bind_material(receiver.entry, tree_material)
		object_materials.append(tree_material)
		for layer in ["main", "shore"]:
			var roots: PackedFloat32Array = receiver.paint[layer]
			if roots.is_empty(): continue
			var view = _instances(atlas.mesh, roots, tree_material)
			view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			view.layers = WaterReflectionPass.WORLD_LAYER if layer == "main" else WaterReflectionPass.REFLECTION_LAYER
			holder.add_child(view)
			if layer == "main": wet_reflection_views.append(view)
			else: shore_reflection_views.append(view)
			tree_paint[view] = RootBatch.new(view, roots, atlas.reach)
			tree_batches.append(tree_paint[view])
	var prop_views = _install_prop_batches(holder, prop_batches, neighbour_texture, object_materials,
		ground_texture if island_ground.get("street_lights",false) else null)
	wet_reflection_views.append_array(prop_views.visible)
	shore_reflection_views.append_array(prop_views.reflecting)
	if not foliage.bushes.is_empty():
		var shrubs = _instances(shrub_mesh, foliage.bushes, shrub_material)
		shrubs.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		shrubs.layers = WaterReflectionPass.WORLD_LAYER | WaterReflectionPass.REFLECTION_LAYER
		shrubs.visible = bushes_enabled
		holder.add_child(shrubs)
		bush_views.append(shrubs)
	if not reflected.is_empty():
		var structures = MeshInstance3D.new()
		structures.mesh = _make_surface(reflected)
		structures.material_override = plant_material
		structures.layers = WaterReflectionPass.REFLECTION_LAYER
		structures.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(structures)
	for kind in range(caster_meshes.size()):
		if foliage.casters[kind].is_empty():
			continue
		var caster = _instances(caster_meshes[kind], foliage.casters[kind], shrub_shadow_material if kind == 1 else caster_material, foliage.box_bounds if kind == 0 else AABB())
		caster.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		if kind == 1:
			caster.visible = bushes_enabled
			bush_views.append(caster)
		holder.add_child(caster)
	if not foliage.bush_solids.is_empty():
		var contact = _instances(caster_meshes[0], foliage.bush_solids, caster_material, foliage.bush_bounds)
		contact.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		contact.visible = bushes_enabled
		holder.add_child(contact)
		bush_views.append(contact)
	for kind in range(2):
		if not foliage.sprite_casters[kind].is_empty():
			var caster = _instances(sprite_shadow_mesh, foliage.sprite_casters[kind], sprite_shadow_material)
			caster.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			holder.add_child(caster)
	if island_ground.has("falling_weather"):
		weather_masks[coords] = Image.create_from_data(WorldTypes.CHUNK_SIZE, WorldTypes.CHUNK_SIZE,
			false, Image.FORMAT_RG8, island_ground.falling_weather)
		weather_revision += 1
	chunks[coords] = {"node": holder, "receiver_cache":receiver.get("entry"), "grass": grass, "bushes": bush_views, "plants": plant_view, "count": foliage.count, "parameter_revision": _parameter_revision,
		"terrain_material": surface_material, "grass_material": chunk_grass, "object_materials": object_materials, "water_bounds": water_bounds,
		"wet_reflection_views": wet_reflection_views, "shore_reflection_views": shore_reflection_views, "wet_reflections": false,
		"coords": coords, "tree_sources": tree_sources, "live_trees": {},
		"tree_paint": tree_paint, "compact_tree_paint": not tree_paint.is_empty(),
		"tree_shadows": tree_shadows, "tree_batches": tree_batches}
	if not tree_shadows.is_empty(): _tree_shadow_meshes.dirty = true
	_sync_chunk_tree_paint(coords, chunks[coords])
	_sync_chunk_reflections(chunks[coords], _rain_reflections_enabled())
	water_reflection_pass.invalidate()

func _install_prop_batches(holder: Node3D, prop_batches: Dictionary, neighbour_texture: ImageTexture,
		object_materials: Array[ShaderMaterial], yard: ImageTexture) -> Dictionary:
	var result = {"visible": [], "reflecting": []}
	if prop_batches.is_empty(): return result
	var prop_material = mesh_objects.copy_material(mesh_objects.prop_batch.material)
	if neighbour_texture != null: prop_material.set_shader_parameter("canopy_neighbour_field", neighbour_texture)
	if yard:
		prop_material.set_shader_parameter("street_lights",true)
		prop_material.set_shader_parameter("yard_field",yard)
		prop_material.set_shader_parameter("yard_offset",Vector2i(IslandGround.FIELD_SIZE, yard.get_height() - IslandGround.FIELD_SIZE))
	object_materials.append(prop_material)
	for group in ["visible", "reflecting", "shadow", "shadow_impostors"]:
		var arrays: Array = prop_batches[group]
		if arrays.is_empty(): continue
		var view = MeshInstance3D.new()
		view.mesh = _make_surface(arrays)
		# Cull only the submitted paintings. Offscreen casters can still
		# reach the view under a low sun.
		if group in prop_batches.bounds:
			view.mesh.custom_aabb = prop_batches.bounds[group]
		else:
			view.mesh.custom_aabb = AABB(Vector3(-72, -10, -72 * FoliageChunkBuilder.GROUND_SCALE), Vector3(400, 96, 400 * FoliageChunkBuilder.GROUND_SCALE))
		view.material_override = mesh_objects.prop_batch.shadow_material if group == "shadow_impostors" else (mesh_objects.named_materials.volume_shadow if group == "shadow" else prop_material)
		view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if group in ["shadow","shadow_impostors"] else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		view.layers = WaterReflectionPass.REFLECTION_LAYER if group == "reflecting" else WaterReflectionPass.WORLD_LAYER
		holder.add_child(view)
		if result.has(group): result[group].append(view)
	return result

func _chunk_position(coords: Vector2i) -> Vector3:
	var local = Vector2(coords * WorldTypes.CHUNK_SIZE - cell_origin) * WorldTypes.CELL_SIZE - _render_origin
	return Vector3(local.x, 0.0, local.y * FoliageChunkBuilder.GROUND_SCALE)

func set_origin(value: Vector2i) -> void:
	if cell_origin == value: return
	cell_origin = value
	for coords in chunks:
		if not chunks[coords].node.visible: continue
		chunks[coords].node.position = _chunk_position(coords)
		_sync_contact_origin(chunks[coords])
	_last_rect = Rect2()
	_tree_paint_rect = Rect2()

func set_chunk_visible(coords: Vector2i, value: bool) -> void:
	if not chunks.has(coords): return
	var entry: Dictionary = chunks[coords]
	if entry.node.visible == value: return
	if entry.receiver_cache != null:
		receiver_cache.set_contributing(entry.receiver_cache,value)
	if value:
		# Reconcile the latest uniforms and floating origin once on return,
		# rather than updating every retained chunk throughout a pan or storm.
		entry.node.position = _chunk_position(coords)
		_sync_contact_origin(entry)
		if entry.parameter_revision != _parameter_revision:
			# Compare each revision once per chunk. A return from the map can
			# reactivate an entire forest with just two water uniforms changed.
			for key in _parameters:
				if _parameter_revisions[key] <= entry.parameter_revision: continue
				var latest = _parameters[key]
				entry.terrain_material.set_shader_parameter(key, latest)
				if _terrain_only(key): continue
				entry.grass_material.set_shader_parameter(key, latest)
				for material: ShaderMaterial in entry.object_materials:
					material.set_shader_parameter(key, latest)
			entry.parameter_revision = _parameter_revision
			material_chunk_updates += 1
		entry.terrain_material.set_shader_parameter("water_reflection_scale",water_reflection_pass.uv_scale)
		_select_blades(entry.grass.multimesh)
		_sync_tree_receivers(entry)
		_sync_chunk_tree_paint(coords, entry)
		_sync_chunk_reflections(entry, _rain_reflections_enabled())
	if not entry.tree_shadows.is_empty(): _tree_shadow_meshes.dirty = true
	entry.node.visible = value
	water_reflection_pass.invalidate()

func _select_blades(blades: MultiMesh) -> void:
	blades.visible_instance_count = -1 if _blade_fraction == 1.0 else ceili(blades.instance_count * _blade_fraction)

func _sync_blades(density: float) -> void:
	# Keep all receivers while the camera still draws every native texel.
	# Retain broad blades in wide views.
	var fraction = lerpf(1.0 / 8.0, 1.0, 1.0 - smoothstep(1.0 + ART_STRIDE_STEP * 0.5, 2.75, density))
	if fraction == _blade_fraction: return
	_blade_fraction = fraction
	for entry in chunks.values():
		if entry.node.visible: _select_blades(entry.grass.multimesh)

func set_grass_enabled(value: bool) -> void:
	grass_enabled = value
	for entry in chunks.values():
		entry.grass.visible = value

func set_bushes_enabled(value: bool) -> void:
	if bushes_enabled == value: return
	bushes_enabled = value
	for entry in chunks.values():
		for view in entry.bushes:
			view.visible = value
	if water_reflection_pass: water_reflection_pass.invalidate()

func remove_chunk(coords: Vector2i) -> void:
	_chunk_reveal.erase(coords)
	if chunks.has(coords):
		if chunks[coords].node.visible and not chunks[coords].tree_shadows.is_empty(): _tree_shadow_meshes.dirty = true
		chunks[coords].node.visible = false
		if chunks[coords].receiver_cache != null: receiver_cache.release(chunks[coords].receiver_cache)
		chunks[coords].node.queue_free()
		chunks.erase(coords)
		if weather_masks.erase(coords): weather_revision += 1
		water_reflection_pass.invalidate()

func clear() -> void:
	for view in _shadow_views.values():
		view.visible = false
		view.queue_free()
	_shadow_views.clear()
	for coords in chunks.keys():
		remove_chunk(coords)
	if clouds:
		clouds.clear()
	_chunk_reveal.clear()
	_output_warming = false

func set_world_bounds(world: WorldData) -> void:
	ocean_backdrop.set_world(world)
	_output_material.set_shader_parameter("finite_world_size",float(world.map_size*WorldTypes.CELL_SIZE))

func sync_camera() -> void:
	if camera == null:
		return
	if not is_visible_in_tree():
		if clouds:
			clouds.presentation_active = false
			clouds.render_target_update_mode = SubViewport.UPDATE_DISABLED
		viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		display.visible = false
		if water_reflection_pass: water_reflection_pass.suspend()
		return
	if clouds: clouds.presentation_active = true
	if _parameters.get("directional_shadows_enabled", true) != sun.shadow_enabled:
		set_parameter("directional_shadows_enabled", sun.shadow_enabled)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if is_visible_in_tree() else SubViewport.UPDATE_DISABLED
	var inverse = get_global_transform_with_canvas().affine_inverse()
	var view_size = get_viewport_rect().size
	var first = inverse * Vector2.ZERO
	# Compute the span from scale alone. Subtracting translated corners
	# can cross a stride threshold on alternate frames of a fixed-zoom pan.
	var span = inverse.basis_xform(view_size)
	var last = first + span
	var art_pixels_per_screen_pixel = span * WorldTypes.PIXELS_PER_UNIT / view_size.max(Vector2.ONE)
	var density = minf(art_pixels_per_screen_pixel.x, art_pixels_per_screen_pixel.y) if stable_zoom_sampling else 1.0
	_sync_blades(density + NATIVE_VIEW_EPSILON)
	var stride = 1.0
	if density > 2.0:
		# Round up once a screen pixel covers multiple source texels.
		stride = ceilf((density - NATIVE_VIEW_EPSILON) / ART_STRIDE_STEP) * ART_STRIDE_STEP
	elif density > NATIVE_SPAN_LIMIT + NATIVE_VIEW_EPSILON:
		stride = maxf(1.0 + ART_STRIDE_STEP, snappedf(density + NATIVE_VIEW_EPSILON, ART_STRIDE_STEP))
	if preparing_wide_view: stride = 1.0 + ART_STRIDE_STEP
	# Snap the render grid in WORLD coordinates, never screen coordinates.
	# Panning moves the image smoothly without making leaf pixels crawl.
	var rect = Rect2(first.floor(), (last.ceil() - first.floor()).max(Vector2.ONE))
	var mirror_span = 0
	if stable_zoom_sampling:
		# Grow opposite sides together. Moving only one side during a zoom
		# shifts the middle of the directional light frustum.
		# Eased zoom can straddle an exact half-step in float32 even when the
		# camera focus holds still. Give ties a consistent side.
		var step = NATIVE_VIEW_STEP
		var phase = Vector2.ZERO
		var period = int(stride) if stride == floorf(stride) else int(2.0 * stride)
		if period >= 3:
			# Keep each allocation divisible by the raster stride and anchored
			# to world cells, including when the simulation origin moves.
			step = WorldTypes.CELL_SIZE * float(period)
			phase = -Vector2(posmod(cell_origin.x, period), posmod(cell_origin.y, period)) * WorldTypes.CELL_SIZE
		var center = ((first + span * 0.5 - phase + Vector2.ONE * NATIVE_VIEW_EPSILON) / step).round() * step + phase
		# Allocate for the upper end of each zoom band, including room
		# for the snapped centre to travel half a step. Wider views share
		# the same targets across strides, avoiding GPU reallocations.
		var band = ART_STRIDE_STEP * 0.5
		var coverage = ((art_pixels_per_screen_pixel - Vector2.ONE * NATIVE_VIEW_EPSILON) / band).ceil().max(Vector2.ONE) * band
		if stride == 1.0 + ART_STRIDE_STEP:
			# This band starts and ends at the largest target. Retain it
			# through the change in sampling instead of shrinking and then
			# re-allocating both the scene and mirror in a few frames.
			coverage = Vector2.ONE * NATIVE_SPAN_LIMIT
		elif stride == 1.0 and density > 2.0 * band + NATIVE_VIEW_EPSILON:
			# The native allocation includes spare rows from rounding.
			# Use them for small reversals around 1:1, keeping half
			# a camera step on either side for the snapped centre.
			var near_span = NATIVE_SPAN_LIMIT / (1.0 + ART_STRIDE_STEP)
			var pixel_fit = minf(get_viewport().get_stretch_transform().x.x, NATIVE_SPAN_LIMIT)
			var available = 2.0 * _raster_reach(view_size, Vector2.ONE) - Vector2.ONE * NATIVE_VIEW_STEP
			if density <= near_span + NATIVE_VIEW_EPSILON:
				coverage = Vector2.ONE * near_span
			elif span.x <= available.x and span.y <= available.y:
				coverage = Vector2.ONE
			elif density <= pixel_fit + NATIVE_VIEW_EPSILON:
				# Reserve a crop for physical 1:1 only where the window
				# stretch puts that scale outside the logical 1:1 target.
				coverage = Vector2.ONE * pixel_fit
			else:
				coverage = Vector2.ONE * NATIVE_SPAN_LIMIT
		else:
			coverage = coverage.min(Vector2.ONE)
		if stride == 1.0:
			# The mirror keeps one sample grid across all native crops.
			var full = _raster_reach(view_size, Vector2.ONE * NATIVE_SPAN_LIMIT)
			mirror_span = roundi(maxf(full.x, full.y) * 2.0 * WorldTypes.PIXELS_PER_UNIT)
		var reach = _raster_reach(view_size, coverage) * stride
		rect = Rect2(center - reach, reach * 2.0)
	water_reflection_pass.sampling_span = mirror_span
	var shadow_blur = 0.0 if stable_zoom_sampling else 1.0
	if sun.shadow_blur != shadow_blur: sun.shadow_blur = shadow_blur
	var changed = rect != _last_rect or stride != _art_stride or view_size != _shadow_view_size
	_art_stride = stride
	var distance = _shadow_camera_distance(rect.size) if changed else 0.0
	# Keep one half-step for the snapped centre and two samples for
	# interpolation. Quantize unused space so panning never revises materials.
	var support = span * 0.5 + Vector2.ONE * (0.5 * NATIVE_VIEW_STEP + 2.0) * stride
	var extent = ((support / rect.size * 128.0).ceil() / 128.0).min(Vector2.ONE * 0.5)
	set_parameter("ground_extent", extent)
	_set_display_rect(rect)
	display.visible = is_visible_in_tree()
	# Keep the 3D scene, lighting and wind anchored during a centred zoom.
	# Resizing the raster alone need not reposition any chunk.
	var render_origin = rect.get_center() if camera_relative else Vector2.ZERO
	if clouds:
		var phase = Vector2(fposmod(float(cell_origin.x * WorldTypes.CELL_SIZE), clouds.period()), fposmod(float(cell_origin.y * WorldTypes.CELL_SIZE), clouds.period())) if camera_relative else Vector2.ZERO
		clouds.set_render_origin(render_origin + phase)
		clouds.sync_region(Rect2(rect.position + phase, rect.size))
	ocean_backdrop.sync_view(rect, Rect2(first, span), cell_origin, render_origin)
	if not changed:
		if atmosphere: atmosphere.sync(camera, _phase_origin + _render_origin)
		_sync_cloud_shade()
		_sync_water_reflections()
		return
	_last_rect = rect
	# Keep ocean GPU transforms close to the view while retaining the light's
	# world-space texel phase across coarse simulation-origin changes.
	if _render_origin != render_origin:
		_render_origin = render_origin
		_tree_shadow_meshes.dirty = true
		set_parameter("presentation_origin", _phase_origin)
		for coords in chunks:
			if not chunks[coords].node.visible: continue
			chunks[coords].node.position = _chunk_position(coords)
			_sync_contact_origin(chunks[coords])
	_sync_shadow_grid()
	viewport.size = Vector2i((Vector2(_art_size()) / _art_stride).round())
	_output_material.set_shader_parameter("art_stride", float(_art_stride))
	camera.size = rect.size.y
	var center = rect.get_center() - _render_origin
	# Even strides put every sample on a corner shared by four painted
	# texels. A tiny bend can then flip an entire row of leaves. Pick the
	# centre of a native texel, as the odd strides already do.
	if fmod(stride, 2.0) == 0.0:
		center += Vector2.ONE * (0.5 / WorldTypes.PIXELS_PER_UNIT)
	var pitch = deg_to_rad(FoliageChunkBuilder.CAMERA_PITCH)
	camera.position = Vector3(center.x, distance * sin(pitch), center.y * FoliageChunkBuilder.GROUND_SCALE + distance * cos(pitch))
	# For every view in this stride, keep the largest visible span and
	# its snap margin. A wheel gesture only needs a new root list when
	# the camera moves to a new raster.
	var paint_size = rect.size
	if stride > 1.0:
		var width = view_size * (stride + ART_STRIDE_STEP * 0.5) / WorldTypes.PIXELS_PER_UNIT
		paint_size = rect.size.min(width + Vector2.ONE * (NATIVE_VIEW_STEP + 4.0) * stride)
	_sync_tree_paint(Rect2(rect.get_center() - 0.5 * paint_size, paint_size))
	if atmosphere: atmosphere.sync(camera, _phase_origin + _render_origin)
	_sync_cloud_shade()
	_sync_water_reflections()

func _art_size() -> Vector2i:
	return Vector2i(_last_rect.size * WorldTypes.PIXELS_PER_UNIT)

func _sync_cloud_shade() -> void:
	if not clouds: return
	clouds.sync_camera(camera, viewport.size)
	var shade_visible = clouds.shade_visible()
	_output_material.set_shader_parameter("cloud_shade_enabled", shade_visible)
	_output_material.set_shader_parameter("cloud_shade_scale", clouds.mask_scale)
	if shade_visible:
		_output_material.set_shader_parameter("cloud_shade_axes", clouds.shade_edge_axes())
		var projected_slope = _sun_slope * Vector2(1.0, FoliageChunkBuilder.GROUND_SCALE)
		_output_material.set_shader_parameter("cloud_ray_scale", sqrt(1.0 + projected_slope.length_squared()))
		# Only the direct irradiance on horizontal ground can be intercepted.
		var direct = sun.light_energy * maxf(0.0, sun_direction().y)
		var sky_fill = 0.85 * float(_parameters.get("world_ambient_strength", 1.0))
		_output_material.set_shader_parameter("cloud_shade_strength", direct / maxf(direct + sky_fill, 0.001))
	_output_material.set_shader_parameter("environment_debug", _parameters.get("environment_debug", 0))

func _sync_contact_origin(entry: Dictionary) -> void:
	var point: Vector3 = entry.node.position
	# Only the grass interactor compares positions in the unshifted map.
	entry.grass_material.set_shader_parameter("map_origin", _render_origin)
	entry.grass_material.set_shader_parameter("contact_origin", Vector2(point.x, point.z / FoliageChunkBuilder.GROUND_SCALE))
	for material in [entry.terrain_material, entry.grass_material]:
		material.set_shader_parameter("island_ground_origin", Vector2(point.x, point.z / FoliageChunkBuilder.GROUND_SCALE))

func _shadow_camera_distance(size: Vector2) -> float:
	# Godot fits directional shadows to the bounding sphere of this frustum.
	# Keep that sphere's radius constant through zoom by trading unused depth
	# for width/height. The native render target can still shrink when zoomed in.
	# Its centre lies on the ground, rather than drifting as the depth changes.
	var view_size = get_viewport_rect().size
	var pitch = deg_to_rad(FoliageChunkBuilder.CAMERA_PITCH)
	var ground_depth = size.y * 0.5 / tan(pitch)
	var required_radius = Vector3(size.x * 0.5, size.y * 0.5, ground_depth + 128.0).length()
	if view_size != _shadow_view_size:
		_shadow_view_size = view_size
		var base_depth = view_size.y * 0.5 / tan(pitch) + 128.0
		_shadow_radius = ceilf(Vector3(view_size.x * 0.5, view_size.y * 0.5, base_depth).length() / SHADOW_RADIUS_STEP) * SHADOW_RADIUS_STEP + SHADOW_RADIUS_OFFSET
	_shadow_radius = maxf(_shadow_radius, ceilf(required_radius / SHADOW_RADIUS_STEP) * SHADOW_RADIUS_STEP + SHADOW_RADIUS_OFFSET)
	var half_depth = sqrt(_shadow_radius * _shadow_radius - size.length_squared() * 0.25)
	camera.far = camera.near + half_depth * 2.0
	sun.directional_shadow_max_distance = camera.far
	return camera.near + half_depth

func _sync_shadow_grid() -> void:
	if not _last_rect.has_area(): return
	var projection = Transform3D.IDENTITY
	var shadow_extent = Vector4.ZERO
	var ground_ray = Vector4.ZERO
	var light = sun.basis
	var toward = light.z
	if stable_zoom_sampling and toward.y > 0.05:
		# Write each sun ray to the texel at its ground intersection. Keep
		# its real light-space depth, so raised receivers still occlude.
		var resolution = float(ProjectSettings.get_setting_with_override("rendering/lights_and_shadows/directional_shadow/size"))
		var texel = _shadow_radius * 2.0 / (resolution - 2.0)
		var longest_side = maxf(_last_rect.size.x, _last_rect.size.y) * WorldTypes.PIXELS_PER_UNIT
		var stride = maxf(_art_stride, ceilf(longest_side / (resolution - 2.0)))
		var samples = WorldTypes.PIXELS_PER_UNIT / stride
		var sx = texel * samples
		var sz = sx / FoliageChunkBuilder.GROUND_SCALE
		var clip_texel = 2.0 / resolution
		ground_ray = Vector4(toward.x / toward.y, toward.z / toward.y, samples * clip_texel, clip_texel)
		# All ground receivers lie in the image. Higher probes reach out
		# along the sun ray by the difference in projection slopes.
		var slope = Vector2(toward.x, toward.z / FoliageChunkBuilder.GROUND_SCALE) / toward.y
		slope.y -= 1.0 / FoliageChunkBuilder.HEIGHT_SCALE
		# Include two cells around the image and a cell below ground
		# for submerged roots and the fitted probes on sloping faces.
		slope = slope.abs()
		var margin = (Vector2.ONE * 2.0 + slope) * WorldTypes.CELL_SIZE
		var half_size = (_last_rect.size * 0.5 + margin) * sx
		shadow_extent = Vector4(half_size.x, half_size.y, slope.x * sx, slope.y * sx)
		var grid = Basis(Vector3(sx, 0.0, toward.x),
			Vector3(-sx * toward.x / toward.y, sz * toward.z / toward.y, toward.y),
			Vector3(0.0, -sz, toward.z))
		# Godot snaps its orthographic light camera in whole texels. Align
		# the centre of our integer ground grid to that same lattice.
		var middle = _last_rect.get_center() - _render_origin
		var pivot = Vector3(middle.x, 0.0, middle.y * FoliageChunkBuilder.GROUND_SCALE)
		var origin = light.transposed() * pivot
		origin.x = snappedf(origin.x, texel)
		origin.y = snappedf(origin.y, texel)
		projection = Transform3D(light * grid, light * (origin - grid * pivot))
	# ShaderMaterial duplicates must receive a mat4 (Projection), including
	# chunks that arrive after the last light update.
	if mesh_objects and mesh_objects.prop_batch.shadow_material:
		mesh_objects.prop_batch.shadow_material.set_shader_parameter("shadow_extent", shadow_extent)
	var grid_matrix = Projection(projection)
	set_parameter("shadow_grid", grid_matrix)
	for material in _shadow_casters:
		if not material: continue
		material.set_shader_parameter("shadow_grid", grid_matrix)
		material.set_shader_parameter("ground_ray", ground_ray)

func _rain_reflections_enabled() -> bool:
	return water_effects and water_reflections and float(_parameters.get("weather_rain",0.0)) >= 0.15

func _sync_tree_paint(rect: Rect2) -> void:
	# Update at cell boundaries. The extra cell contains the padded reflection
	# viewport, including its refracted samples at the edge of the main view.
	var cell = float(WorldTypes.CELL_SIZE)
	var guard = rect.grow(cell)
	var start = (guard.position / cell).floor() * cell
	var finish = (guard.end / cell).ceil() * cell
	var coverage = Rect2(start, finish - start)
	if _tree_paint_rect == coverage: return
	_tree_paint_rect = coverage
	water_reflection_pass.invalidate()
	_tree_shadow_meshes.dirty = true
	for coords in chunks:
		if chunks[coords].node.visible: _sync_chunk_tree_paint(coords, chunks[coords])

func _sync_chunk_tree_paint(coords: Vector2i, entry: Dictionary) -> void:
	if not _tree_paint_rect.has_area(): return
	var rect = _tree_paint_rect
	rect.position -= Vector2(coords * WorldTypes.CHUNK_SIZE - cell_origin) * WorldTypes.CELL_SIZE
	for batch: RootBatch in entry.tree_batches: batch.sync(rect)

func _tree_shadow(part: Dictionary) -> Dictionary:
	# Choose the mesh before uploading the instance buffer. Switching meshes
	# immediately afterwards makes the rendering backend rebuild the batch.
	var wood = part.role == "trunk_shadow" and mesh_objects.prop_batch.analytic_shadows
	if wood and part.has("impostor_arrays"):
		if not _shadow_cards.has(part.mesh):
			_shadow_cards[part.mesh] = _make_surface(part.impostor_arrays)
		return {"mesh": _shadow_cards[part.mesh], "material": mesh_objects.prop_batch.shadow_material}
	return {"mesh": _tree_shadow_meshes.facing_mesh(part), "material": part.material}

# A crown type can occur in dozens of chunks. Draw it once with the
# current sun-facing mesh, using roots relative to the same camera origin.
func _sync_tree_shadows() -> void:
	if not _tree_shadow_meshes.dirty or not is_visible_in_tree(): return
	var window = Rect2(_tree_paint_rect.position - _render_origin, _tree_paint_rect.size)
	var roots = _tree_shadow_meshes.collect(chunks, window)
	for index in _shadow_views:
		if not roots.has(index): _shadow_views[index].visible = false
	# A shadow-only batch can affect any part of this receiver window,
	# including when all of its source trees are outside the camera.
	var bounds = AABB(Vector3(window.position.x, 0, window.position.y * FoliageChunkBuilder.GROUND_SCALE),
		Vector3(window.size.x, 96, window.size.y * FoliageChunkBuilder.GROUND_SCALE))
	for index in roots:
		var source: PackedFloat32Array = roots[index]
		var shadow = _tree_shadow(mesh_objects.batches[index])
		var view: MultiMeshInstance3D = _shadow_views.get(index)
		if not view:
			view = _instances(shadow.mesh, PackedFloat32Array(), shadow.material, bounds)
			view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
			view.layers = WaterReflectionPass.WORLD_LAYER
			scene.add_child(view)
			_shadow_views[index] = view
		var batch = view.multimesh
		if batch.mesh != shadow.mesh: batch.mesh = shadow.mesh
		var count = source.size() / FoliageChunkBuilder.INSTANCE_FLOATS
		# Grow geometrically. Reuse the allocation through pans and return
		# zooms, without reading transforms back from the GPU at sunset.
		if batch.instance_count < count:
			batch.instance_count = nearest_po2(count)
			batch.get_instance_transform(0)
		batch.custom_aabb = bounds
		source.resize(batch.instance_count * FoliageChunkBuilder.INSTANCE_FLOATS)
		batch.buffer = source
		batch.visible_instance_count = count
		view.visible = true

# The native per-pixel shader can draw independently while probe textures
# are pending or when the live lighting controls disable cached receiving.
func _set_compact_paint(entry: Dictionary, compact: bool) -> void:
	if entry.compact_tree_paint == compact: return
	# Leave the layer mask and caller's visibility alone. The mirror
	# and world may be independently hidden while a field is renewed.
	for view in entry.tree_paint:
		view.multimesh = entry.tree_paint[view].main if compact else null
	entry.compact_tree_paint = compact
	if compact:
		for instance: MultiMeshInstance3D in entry.live_trees:
			entry.tree_batches.erase(entry.live_trees[instance])
			entry.object_materials.erase(instance.material_override)
			entry.wet_reflection_views.erase(instance)
			entry.shore_reflection_views.erase(instance)
			instance.free()
		entry.live_trees.clear()
		return
	var field: LightloomReceiverCache.Entry = entry.receiver_cache
	var cached = field.ready and receiver_cache.enabled and receiver_cache.settings_allow_receiving()
	for index in entry.tree_sources:
		var part: Dictionary = mesh_objects.batches[index]
		var shader: Shader = receiver_cache.CachedShader if cached else part.material.shader
		_use_material(part.material)
		var material = mesh_objects.copy_material(part.material, shader)
		material.set_shader_parameter("canopy_neighbour_field", field.neighbour_texture)
		if cached: receiver_cache.bind_material(field, material)
		entry.object_materials.append(material)
		for side in 2:
			var roots: PackedFloat32Array = entry.tree_sources[index][side]
			if roots.is_empty(): continue
			var view = _instances(part.mesh, roots, material)
			view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			if side == 0:
				entry.wet_reflection_views.append(view)
				view.layers = WaterReflectionPass.WORLD_LAYER | (WaterReflectionPass.REFLECTION_LAYER if entry.wet_reflections else 0)
			else:
				entry.shore_reflection_views.append(view)
				view.layers = WaterReflectionPass.REFLECTION_LAYER
				view.visible = not entry.wet_reflections
			entry.node.add_child(view)
			view.force_update_transform()
			entry.live_trees[view] = RootBatch.new(view, roots)
			entry.tree_batches.append(entry.live_trees[view])
	_sync_chunk_tree_paint(entry.coords, entry)

func _sync_tree_receivers(entry: Dictionary) -> void:
	if entry.tree_paint.is_empty(): return
	var compact = entry.receiver_cache.ready and receiver_cache.enabled and receiver_cache.settings_allow_receiving()
	if entry.compact_tree_paint == compact: return
	_set_compact_paint(entry, compact)
	water_reflection_pass.invalidate()

func _sync_chunk_reflections(entry: Dictionary, wet: bool) -> void:
	if entry.wet_reflections == wet: return
	for view in entry.wet_reflection_views:
		view.layers = WaterReflectionPass.WORLD_LAYER | (WaterReflectionPass.REFLECTION_LAYER if wet else 0)
	for view in entry.shore_reflection_views:
		view.visible = not wet
	entry.wet_reflections = wet
	water_reflection_pass.invalidate()

func _raster_reach(view_size: Vector2, coverage: Vector2) -> Vector2:
	var allocated = (coverage + Vector2.ONE * (2.0 * NATIVE_VIEW_EPSILON)) * view_size / WorldTypes.PIXELS_PER_UNIT
	return ((allocated / NATIVE_VIEW_STEP + Vector2.ONE) * 0.5).ceil() * NATIVE_VIEW_STEP

func _sync_water_reflections() -> void:
	# Rain puddles use the same bounded reflection camera even on an all-land
	# view. Falling particles never enter its reflection-only layer.
	var visible_water = float(_parameters.get("weather_rain",0.0)) >= 0.15
	visible_water = visible_water or ocean_backdrop.visible
	var wet = _rain_reflections_enabled()
	for coords in chunks:
		var entry: Dictionary = chunks[coords]
		if not entry.node.visible: continue
		_sync_tree_receivers(entry)
		_sync_chunk_reflections(entry, wet)
		if not visible_water and entry.water_bounds.has_area():
			var bounds: Rect2 = entry.water_bounds
			bounds.position += Vector2(coords * WorldTypes.CHUNK_SIZE - cell_origin) * WorldTypes.CELL_SIZE
			visible_water = _last_rect.intersects(bounds)
	var enabled = water_effects and water_reflections and visible_water and is_visible_in_tree() \
		and float(_parameters.get("water_detail",1.0)) > 0.0
	var animated = bool(_parameters.get("environmental_animation", true)) \
		and (float(_parameters.get("animation_time", -1.0)) < 0.0 or water_reflection_pass.playback)
	if water_reflection_pass.sync(camera, _art_size(), enabled, animated):
		var materials: Array[ShaderMaterial] = [terrain_material]
		for entry in chunks.values():
			if entry.node.visible: materials.append(entry.terrain_material)
		for material in materials:
			material.set_shader_parameter("water_reflection_scale", water_reflection_pass.uv_scale)
		ocean_backdrop.set_parameter("water_reflection_scale",water_reflection_pass.uv_scale)

func _instances(mesh: Mesh, buffer: PackedFloat32Array, material: Material, bounds: AABB = AABB()) -> MultiMeshInstance3D:
	var instances = MultiMesh.new()
	instances.transform_format = MultiMesh.TRANSFORM_3D
	instances.use_custom_data = true
	instances.mesh = mesh
	instances.instance_count = buffer.size() / FoliageChunkBuilder.INSTANCE_FLOATS
	instances.buffer = buffer
	# Solid profiles supply their actual aggregate bounds, including connected
	# arms outside the owner cell.
	instances.custom_aabb = bounds if bounds.has_volume() else AABB(Vector3(-72, -10, -72 * FoliageChunkBuilder.GROUND_SCALE), Vector3(400, 96, 400 * FoliageChunkBuilder.GROUND_SCALE))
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

# Public presentation contract. Callers do not inspect cache/camera internals.
func invalidate_camera() -> void:
	_last_rect = Rect2()

func has_native_view() -> bool:
	return _last_rect.has_area()

func covers_native_rect(rect: Rect2) -> bool:
	# Coverage uses the same tolerance as allocation. At an exact edge,
	# inverse canvas transforms can differ by a fraction of a native texel.
	return _last_rect.has_area() and _last_rect.grow(NATIVE_VIEW_EPSILON).encloses(rect)

# The local origin cancels only after rounding the camera. Keep both
# terms in scalar (double) precision until the large coordinates cancel.
static func _raster_axis(focus: float, crop: float, cell: int, zoom: float) -> float:
	var base := cell * WorldTypes.CELL_SIZE
	return (base + crop) * zoom - roundf((base + focus) * zoom)

func _set_display_rect(rect: Rect2) -> void:
	var pitch: float = _art_stride / WorldTypes.PIXELS_PER_UNIT
	display.transform = Transform2D(0.0, rect.position).scaled_local(Vector2.ONE * pitch)
	var stretch := get_viewport().get_stretch_transform()
	var eye := get_viewport().get_camera_2d() as WorldCamera
	var start: Vector2
	var factor: Vector2
	if eye:
		# Use one pitch for both axes even when the letterbox rounds one
		# dimension. Resolve float zoom error before multiplying by distance.
		var zoom := eye.zoom.x * stretch.x.x
		if is_equal_approx(zoom, roundf(zoom)): zoom = roundf(zoom)
		var focus := eye.global_position + eye.offset
		var crop := get_global_transform() * rect.position
		var center := stretch * get_viewport_rect().get_center()
		start = center.round() + Vector2(
			_raster_axis(focus.x, crop.x, cell_origin.x, zoom),
			_raster_axis(focus.y, crop.y, cell_origin.y, zoom))
		factor = get_global_transform().get_scale() * zoom
	else:
		# Directly positioned previews retain their fractional pan.
		var view := stretch * get_global_transform_with_canvas()
		start = view * rect.position
		factor = view.get_scale()
	var span := Vector2.ONE / (factor * pitch)
	_output_material.set_shader_parameter("raster", Vector4(start.x, start.y, span.x, span.y))

func hold_native_view() -> void:
	set_parameter("ground_extent", Vector2.ONE * 0.5)
	_sync_tree_paint(_last_rect)
	_set_display_rect(_last_rect)

func output_visible() -> bool:
	return display.visible

func set_output_visible(value: bool) -> void:
	display.visible = value

func set_output_weight(value: float) -> void:
	display.modulate.a = clampf(value, 0.0, 1.0)

func sync_output(delta: float, fallback_available: bool, has_gaps: bool = false, visible_cells: Rect2i = Rect2i()) -> void:
	_sync_tree_shadows()
	# Advance all uploads, but a distant arrival cannot affect the
	# composition. Include the frontier and one partially visible cell.
	var reveal_area = Rect2i()
	if visible_cells.has_area():
		reveal_area = WorldTypes.chunk_footprint(visible_cells.grow(1 + ceili(float(REVEAL_REACH) / WorldTypes.CELL_SIZE)))
	var bounds = Rect2i()
	_output_warming = false
	for coords in _chunk_reveal.keys():
		# A hidden resident chunk retains its completed reveal and live receiver
		# bindings. Only replacement/removal should make it a fresh upload.
		if not chunks.has(coords): _chunk_reveal.erase(coords)
	for coords in chunks:
		var entry: Dictionary = chunks[coords]
		if not entry.node.visible: continue
		var ready = entry.receiver_cache == null or entry.receiver_cache.ready or not receiver_cache.supported
		var value: float = _chunk_reveal.get(coords,0.0)
		if ready: value = move_toward(value,1.0,maxf(delta,0.0)/CHUNK_REVEAL_SECONDS)
		_chunk_reveal[coords] = value
		if reveal_area.has_area() and not reveal_area.has_point(coords): continue
		_output_warming = _output_warming or value < 1.0
		var chunk = Rect2i(coords,Vector2i.ONE)
		bounds = bounds.merge(chunk) if bounds.has_area() else chunk
	var enabled = fallback_available and (_output_warming or has_gaps) and bounds.has_area()
	_output_material.set_shader_parameter("reveal_enabled",enabled)
	if not enabled: return
	var image = Image.create(bounds.size.x,bounds.size.y,false,Image.FORMAT_R8)
	for coords in _chunk_reveal:
		if not bounds.has_point(coords) or not chunks[coords].node.visible: continue
		var point = coords-bounds.position
		image.set_pixel(point.x,point.y,Color(_chunk_reveal[coords],0,0))
	if _reveal_texture == null or _reveal_texture.get_size() != Vector2(bounds.size):
		_reveal_texture = ImageTexture.create_from_image(image)
		_output_material.set_shader_parameter("chunk_reveal",_reveal_texture)
	else: _reveal_texture.update(image)
	# Subtract integer chunk coordinates before converting the floating origin.
	_output_material.set_shader_parameter("coverage_offset",_last_rect.position + Vector2(cell_origin-bounds.position*WorldTypes.CHUNK_SIZE)*WorldTypes.CELL_SIZE)
	_output_material.set_shader_parameter("native_size",_last_rect.size)
	_output_material.set_shader_parameter("finite_view_origin",_last_rect.position+Vector2(cell_origin)*WorldTypes.CELL_SIZE)
	_output_material.set_shader_parameter("finite_reveal_origin",Vector2(bounds.position*WorldTypes.CHUNK_SIZE)*WorldTypes.CELL_SIZE)

func output_is_warming() -> bool:
	return _output_warming

func has_pending_work() -> bool:
	return receiver_cache.pending > 0 or clouds.pose_cache != null and clouds.pose_cache.pending

func bind_sky_seed(seed_value: int) -> void:
	clouds.bind_seed(seed_value)

func sun_direction() -> Vector3:
	return sun.global_basis.z.normalized()

func sun_colour() -> Color:
	return sun.light_color

func sun_energy() -> float:
	return sun.light_energy

func set_sun_radiance(colour: Color, energy: float) -> void:
	# Light3D stores energy as float32. Reapplying the same weather factor
	# (e.g. 0.56) must not trigger another reflection on every camera step.
	if sun and (sun.light_color != colour or not is_equal_approx(sun.light_energy, energy)):
		sun.light_color = colour
		sun.light_energy = energy
		if water_reflection_pass: water_reflection_pass.invalidate()

func attach_effect(effect: Node3D) -> void:
	scene.add_child(effect)

func native_view() -> NativeViewState:
	var state = NativeViewState.new()
	state.bounds = _last_rect
	state.cell_origin = cell_origin
	state.pixel_offset = _render_origin
	state.visible = visible
	state.composite = _output_material
	state.weather_masks = weather_masks
	state.weather_revision = weather_revision
	return state
