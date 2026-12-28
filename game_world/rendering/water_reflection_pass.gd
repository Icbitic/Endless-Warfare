class_name WaterReflectionPass
extends Node

# One shared, bounded planar reflection pass. Only selected object geometry is
# visible to its camera; water, terrain, grass and cloud casters cannot recurse.
const WORLD_LAYER = 1
const REFLECTION_LAYER = 2
# The reflection budget is independent of the main scene overscan.
const MAX_SIDE = 1280
# Budget only the reflected scenery. Ripples and the water surface are
# shaded at display cadence. A new view, light or object refreshes at once.
const WIDE_REFRESH_USEC = 50000
const DISTANT_REFRESH_USEC = 100000
var viewport: SubViewport
var camera: Camera3D
# Largest raster in the current zoom band. A smaller crop uses the
# same number of samples per world cell as the larger crop.
var sampling_span: int = 0:
	set(value):
		if value == sampling_span: return
		sampling_span = value
		_last_raster = Vector2i.ZERO
var uv_scale = Vector2.ONE
var playback = false
var _last_size = Vector2i.ZERO
var _last_raster = Vector2i.ZERO
var _last_transform = Transform3D()
var _last_world_height = 0.0
var _enabled = false
var _paced = false
var _dirty = true
var _next_refresh_usec = 0
var _refresh_interval_usec = WIDE_REFRESH_USEC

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
	RenderingServer.frame_post_draw.connect(_finish_frame)

func invalidate() -> void:
	_dirty = true
	if _enabled and _paced:
		# Chunk uploads can arrive after the camera sync for this frame.
		# The child viewport must refresh before the parent samples it.
		_request_frame(Time.get_ticks_usec())

func suspend() -> void:
	_enabled = false
	_dirty = true
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED

func _request_frame(now: int) -> void:
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_next_refresh_usec = now + _refresh_interval_usec
	_dirty = false

func _finish_frame() -> void:
	# The renderer consumes UPDATE_ONCE internally. Clear the node's mode
	# too, so the next request can explicitly arm another draw.
	if _paced and viewport.render_target_update_mode == SubViewport.UPDATE_ONCE:
		viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED

func sync(source: Camera3D, size: Vector2i, enabled: bool, animated: bool) -> bool:
	if not enabled:
		if _enabled: suspend()
		return false
	var raster = source.get_viewport().size
	var changed = size != _last_size or raster != _last_raster or source.transform != _last_transform or source.size != _last_world_height
	if changed:
		_last_size = size
		_place_camera(source, raster)
	# The mirror holds the planted pose at every scale. Reuse it while
	# the main pass animates the waves, including at close range.
	var paced = animated
	# Keep distant scenery on the slower cadence as the camera pulls away.
	var interval = DISTANT_REFRESH_USEC if maxi(size.x, size.y) > MAX_SIDE * 2 else WIDE_REFRESH_USEC
	var cadence_changed = paced != _paced or interval != _refresh_interval_usec
	_paced = paced
	_refresh_interval_usec = interval
	if _paced:
		# The moving ripples and refracted samples still draw every frame in
		# the terrain pass. Only reuse the reflected scenery between updates.
		var now = Time.get_ticks_usec()
		if changed or cadence_changed or _dirty or not _enabled or now >= _next_refresh_usec:
			_request_frame(now)
	elif viewport.render_target_update_mode != SubViewport.UPDATE_ALWAYS:
		viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_enabled = true
	return changed

func _place_camera(source: Camera3D, size: Vector2i) -> void:
	_last_raster = size
	_last_transform = source.transform
	_last_world_height = source.size
	# The camera tracks in 32-texel steps. Both three-quarter and half
	# sampling keep every step on an exact mirror texel, even during a pan.
	var side = maxi(maxi(size.x, size.y), sampling_span)
	var scale = 1.0
	while side * scale > MAX_SIDE:
		if side * scale * 0.75 <= MAX_SIDE:
			scale *= 0.75
			break
		scale *= 0.5
	viewport.size = Vector2i((Vector2(size) * scale).ceil())
	uv_scale = Vector2(size) * scale / Vector2(viewport.size)
	camera.size = source.size / uv_scale.y
	camera.near = source.near
	camera.far = source.far
	camera.position = source.position * Vector3(1.0, -1.0, 1.0)
	camera.rotation = Vector3(-source.rotation.x, 0.0, 0.0)
