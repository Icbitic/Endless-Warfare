class_name NativeOceanBackdrop
extends MeshInstance3D

# Finite authoring maps already have sea beyond their data rectangle. Keep
# that sea in the ordinary native water/light pass so sky shadows do not stop
# at the map's edge. This owns no terrain cells, jobs or additional viewport.
var _paint: ShaderMaterial
var _world_size = 0
var _island_survey = PackedFloat32Array()

func _init() -> void:
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	layers = WaterReflectionPass.WORLD_LAYER
	visible = false

static func _quad(uv: Vector2, region: Vector4) -> ArrayMesh:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-0.5,0,-0.5),Vector3(0.5,0,-0.5),Vector3(0.5,0,0.5),Vector3(-0.5,0,0.5)])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP,Vector3.UP,Vector3.UP,Vector3.UP])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([uv,uv,uv,uv])
	arrays[Mesh.ARRAY_TEX_UV2] = PackedVector2Array([Vector2.ZERO,Vector2.RIGHT,Vector2.ONE,Vector2.DOWN])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0,2,1,0,3,2])
	var bounds = PackedFloat32Array()
	var motion = PackedFloat32Array()
	for index in range(4):
		bounds.append_array(PackedFloat32Array([region.x,region.y,region.z,region.w]))
		motion.append_array(PackedFloat32Array([0,0,0,1]))
	arrays[Mesh.ARRAY_CUSTOM0] = bounds
	arrays[Mesh.ARRAY_CUSTOM1] = motion
	var surface = ArrayMesh.new()
	surface.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays,[],{},
		(Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) | (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT))
	return surface

func configure(source: ShaderMaterial, visuals: TileVisuals) -> void:
	# Match ordinary chunk installation. Rebuilding uniforms through get/set
	# reinterprets Color values and changes the water key's colour space.
	_paint = source.duplicate() as ShaderMaterial
	_paint.set_shader_parameter("water_backdrop",true)
	_paint.set_shader_parameter("water_backdrop_extent",float(_world_size*WorldTypes.CELL_SIZE))
	# Sample the real full-water tile and its compiled receiver masks, using
	# exactly the same colour-space and material path as ordinary native cells.
	var water_tile = visuals.material_region(visuals.terrain_key(WorldTypes.Tile.WATER,WorldTypes.Tile.WATER,WorldTypes.Tile.WATER,WorldTypes.Tile.WATER),Vector2i.ZERO)
	var size = Vector2(visuals.texture.get_size())
	mesh = _quad((water_tile.position+Vector2.ONE*0.5)/size,
		Vector4(water_tile.position.x/size.x,water_tile.position.y/size.y,water_tile.end.x/size.x,water_tile.end.y/size.y))
	_paint.set_shader_parameter("island_ground_available",false)
	material_override = _paint
	_set_offshore()

func _set_offshore() -> void:
	# A tile beyond the survey has exactly the depth and substrate of its
	# outside edge. Uncharted maps continue to use ordinary unsurveyed sea.
	var water = TerrainKernel.new().water_fields(Vector2i(-2,-2),[],_island_survey)
	assert(not water.is_empty(),"Native offshore field assembly failed")
	_paint.set_shader_parameter("water_field",ImageTexture.create_from_image(Image.create_from_data(34,34,false,Image.FORMAT_RGBA8,water.surface)))
	_paint.set_shader_parameter("water_coast",ImageTexture.create_from_image(Image.create_from_data(34,34,false,Image.FORMAT_RGBA8,water.coast)))
	_paint.set_shader_parameter("water_seabed",ImageTexture.create_from_image(Image.create_from_data(33,33,false,Image.FORMAT_R8,water.seabed)))

func set_world(world: WorldData) -> void:
	_world_size = world.map_size
	visible = false
	var changed_depth = _island_survey.is_empty() != world.island_survey.is_empty()
	_island_survey = world.island_survey
	if changed_depth and _paint: _set_offshore()
	set_parameter("water_backdrop_extent",float(_world_size*WorldTypes.CELL_SIZE))

func set_parameter(key: String, value: Variant) -> void:
	if _paint: _paint.set_shader_parameter(key,value)

func sync_view(rect: Rect2, view: Rect2, origin: Vector2i, render_origin: Vector2) -> void:
	var offset = Vector2(origin)*WorldTypes.CELL_SIZE
	# Camera overscan stabilises the shadow lattice but is never presented.
	# Test the visible footprint, keeping the quad on the snapped raster.
	var actual = Rect2(rect.position+offset,rect.size)
	var world = Rect2(Vector2.ZERO,Vector2.ONE*_world_size*WorldTypes.CELL_SIZE)
	visible = _world_size > 0 and not world.encloses(Rect2(view.position+offset,view.size))
	if not visible or not _paint: return
	var center = rect.get_center() - render_origin
	position = Vector3(center.x,0,center.y*FoliageChunkBuilder.GROUND_SCALE)
	scale = Vector3(rect.size.x,1,rect.size.y*FoliageChunkBuilder.GROUND_SCALE)
	_paint.set_shader_parameter("water_backdrop_rect",Vector4(actual.position.x,actual.position.y,actual.size.x,actual.size.y))
