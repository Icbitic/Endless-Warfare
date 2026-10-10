class_name WaterReflectionPass
extends Node

# One shared, bounded planar reflection pass. Only selected object geometry is
# visible to its camera; water, terrain, grass and cloud casters cannot recurse.
const WORLD_LAYER = 1
const REFLECTION_LAYER = 2
const MAX_SIDE = 1024
var viewport: SubViewport
var camera: Camera3D
var uv_scale = Vector2.ONE
var _last_size = Vector2i.ZERO
var _last_transform = Transform3D()
var _enabled = false

func configure(source: SubViewport) -> void:
	viewport = SubViewport.new()
	viewport.world_3d = source.find_world_3d()
	viewport.transparent_bg = true
	viewport.msaa_3d = Viewport.MSAA_DISABLED
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	viewport.use_taa = false
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(viewport)
	camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.cull_mask = REFLECTION_LAYER
	viewport.add_child(camera)
	camera.current = true

func sync(source: Camera3D, size: Vector2i, enabled: bool) -> bool:
	if enabled != _enabled:
		viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if enabled else SubViewport.UPDATE_DISABLED
		_enabled = enabled
	if not enabled:
		return false
	if size == _last_size and source.transform == _last_transform:
		return false
	_last_size = size
	_last_transform = source.transform
	var factor = maxi(1, ceili(float(maxi(size.x, size.y)) / MAX_SIDE))
	viewport.size = Vector2i(ceili(float(size.x) / factor), ceili(float(size.y) / factor))
	var world_size = Vector2(viewport.size * factor)
	uv_scale = Vector2(size) / world_size
	camera.size = world_size.y
	camera.near = source.near
	camera.far = source.far
	camera.position = source.position * Vector3(1.0, -1.0, 1.0)
	camera.rotation = Vector3(-source.rotation.x, 0.0, 0.0)
	return true
