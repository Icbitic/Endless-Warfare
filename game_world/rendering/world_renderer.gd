class_name WorldRenderer
extends Node2D

var presentation = WorldPresentationState.new()
var environment = WorldClimateController.new()
var weather = preload("res://game_world/rendering/world_weather.gd").new()
@export_enum("clear", "cloudy", "light_rain", "rain", "snowy", "foggy") var weather_preset: String = "clear"

@export_range(16, 1024) var max_cached_chunks: int = 384
@export_range(16, 256) var max_active_chunks: int = 96
@export_range(64, 2048) var max_cached_megabytes: int = 512
@export_range(1, 4) var max_worker_jobs: int = 2
@export var frame_budget_usec: int = 2000
@export var overview_enabled: bool = true
var overview_active = false
var overview_presented = false
var overview_weight = 0.0
var _overview_target = 0.0
var _wide_since_usec = 0
const DESTINATION_PAUSE_USEC = 120000
var _destination_interest = ChunkInterest.new()
var _destination_focus = Vector2i.ZERO
var _destination_since_usec = 0
const DETAIL_RELEASE_USEC = 1000000
var tree_detail = 40
var _overview: LandscapeOverview
@export_range(0,3,1) var leaf_litter_level: int = 2:
	set(value):
		leaf_litter_level = clampi(value,0,3)
		if _visuals:
			_visuals.mesh_objects.leaf_litter_level = leaf_litter_level
			if world: refresh()
@export var island_ground_enabled: bool = true:
	set(value):
		island_ground_enabled = value
		set_presentation_parameter("island_ground_enabled", value)
@export var environmental_animation: bool = true:
	set(value):
		environmental_animation = value
		set_presentation_parameter("environmental_animation", value)
@export var mud_detail_enabled: bool = true:
	set(value):
		mud_detail_enabled = value
		set_presentation_parameter("mud_detail_enabled", value)
@export var procedural_grass: bool = true:
	set(value):
		procedural_grass = value
		if _foliage_pass:
			_foliage_pass.set_grass_enabled(value)
@export var bushes_visible: bool = false:
	set(value):
		bushes_visible = value
		if _foliage_pass:
			_foliage_pass.set_bushes_enabled(value)
@export var foliage_lighting: bool = true:
	set(value):
		foliage_lighting = value
		set_presentation_parameter("foliage_lighting", value)
@export var ambient_occlusion: bool = true:
	set(value):
		ambient_occlusion = value
		set_presentation_parameter("ambient_occlusion", value)
@export_range(0.0, 1.5) var wind_strength: float = 1.0:
	set(value):
		wind_strength = clampf(value, 0.0, 1.5)
		if weather and weather.rain: weather.invalidate()
		else: set_presentation_parameter("wind_strength", wind_strength)
@export var sun_slope = Vector2(-0.7, -0.8):
	set(value):
		sun_slope = value if value.is_finite() else Vector2.ZERO
		presentation.assign_value("object_sun",Vector3(sun_slope.x,1.0,sun_slope.y*FoliageChunkBuilder.GROUND_SCALE).normalized())
		if _foliage_pass:
			_foliage_pass.set_sun(sun_slope)
		set_presentation_parameter("cloud_sun_slope", sun_slope)
		set_presentation_parameter("mud_sun_slope", sun_slope)
@export_group("Sun radiance")
@export var sun_color: Color = Color.WHITE:
	set(value):
		sun_color = value
		apply_sun_radiance()
@export_range(0.0, 3.0) var sun_energy: float = 1.0:
	set(value):
		sun_energy = clampf(value, 0.0, 3.0)
		apply_sun_radiance()
@export_range(0.0, 1.5) var ambient_fill: float = 1.0:
	set(value):
		ambient_fill = clampf(value, 0.0, 1.5)
		var weather_fill = float(weather.values.ambient) if weather and weather.rain else 1.0
		set_presentation_parameter("world_ambient_strength", ambient_fill * weather_fill)
@export_group("Water")
@export var water_effects: bool = true:
	set(value):
		water_effects = value
		set_presentation_parameter("water_effects", value)
@export var water_reflections: bool = true:
	set(value):
		water_reflections = value
		set_presentation_parameter("water_reflections", value)
@export_group("Cloud shadows")
@export var volumetric_lighting: bool = false:
	set(value):
		volumetric_lighting = value
		set_presentation_parameter("volumetric_lighting", value)
@export_range(0.0, 1.5) var atmosphere_strength: float = 0.65:
	set(value):
		atmosphere_strength = clampf(value, 0.0, 1.5)
		set_presentation_parameter("atmosphere_strength", atmosphere_strength)
@export var cloud_shadows: bool = true:
	set(value):
		cloud_shadows = value
		set_presentation_parameter("cloud_shadows", value)
@export_range(0.0, 1.0) var cloud_coverage: float = 0.42:
	set(value):
		cloud_coverage = clampf(value, 0.0, 1.0)
		if weather and weather.rain: weather.invalidate()
		else: set_presentation_parameter("cloud_coverage", cloud_coverage)
@export_range(32.0, 4096.0) var cloud_scale: float = 1536.0:
	set(value):
		cloud_scale = clampf(value, 32.0, 4096.0)
		set_presentation_parameter("cloud_scale", cloud_scale)
@export_range(64, 512, 64) var cloud_spacing: int = 256:
	set(value):
		cloud_spacing = clampi(value, 64, 512)
		set_presentation_parameter("cloud_spacing", cloud_spacing)
@export_range(0.0, 64.0) var cloud_speed: float = 16.0:
	set(value):
		cloud_speed = clampf(value, 0.0, 64.0)
		set_presentation_parameter("cloud_speed", cloud_speed)
@export var cloud_direction = Vector2(1.0, 0.35):
	set(value):
		cloud_direction = value.normalized() if not value.is_zero_approx() else Vector2.RIGHT
		set_presentation_parameter("cloud_direction", cloud_direction)
@export_range(16.0, 4096.0) var cloud_height: float = 2048.0:
	set(value):
		cloud_height = clampf(value, 16.0, 4096.0)
		set_presentation_parameter("cloud_altitude", cloud_height * FoliageChunkBuilder.HEIGHT_SCALE)
var world: WorldData
var cell_origin = Vector2i.ZERO
var active_chunks: Dictionary[Vector2i, bool] = {}
var _cache: Dictionary = {}
var _cache_bytes = 0
var interest = ChunkInterest.new()
var _desired: Dictionary[Vector2i, int] = {}
var _versions: Dictionary[Vector2i, int] = {}
var _jobs: Dictionary[Vector2i, ChunkMeshJob] = {}
var _ready_jobs: Dictionary[Vector2i, ChunkMeshJob] = {}
var _visuals: TileVisuals
var _foliage_pass: FoliageViewport
var _epoch: int = 0
var _clock: int = 0
var cache_hits: int = 0
var meshes_built: int = 0
var discarded_jobs: int = 0
var last_work_usec: int = 0

func _ready() -> void:
	_visuals = TileVisuals.new()
	if not _visuals.valid:
		push_error("Invalid baked world presentation assets")
		get_tree().quit(1)
		return
	_visuals.mesh_objects.leaf_litter_level = leaf_litter_level
	_overview = LandscapeOverview.new()
	add_child(_overview)
	_foliage_pass = FoliageViewport.new()
	add_child(_foliage_pass)
	# The first camera scale also sets the water material's sampling rate.
	_update_overview_mode()
	_foliage_pass.visible = not overview_active
	# The landscape is a complete base. Native detail is drawn over it during
	# the overlap band, including the camera-relative canvas used offshore.
	_foliage_pass.set_grass_enabled(procedural_grass)
	_foliage_pass.set_bushes_enabled(bushes_visible)
	_foliage_pass.set_sun(sun_slope)
	presentation.assign_value("object_sun",Vector3(sun_slope.x,1.0,sun_slope.y*FoliageChunkBuilder.GROUND_SCALE).normalized())
	apply_sun_radiance()
	set_presentation_parameter("world_ambient_strength", ambient_fill)
	set_presentation_parameter("wind_strength", wind_strength)
	set_presentation_parameter("foliage_lighting", foliage_lighting)
	set_presentation_parameter("island_ground_enabled", island_ground_enabled)
	set_presentation_parameter("ambient_occlusion", ambient_occlusion)
	set_presentation_parameter("environmental_animation", environmental_animation)
	set_presentation_parameter("mud_detail_enabled", mud_detail_enabled)
	set_presentation_parameter("mud_sun_slope", sun_slope)
	set_presentation_parameter("water_effects", water_effects)
	set_presentation_parameter("water_reflections", water_reflections)
	set_presentation_parameter("cloud_shadows", cloud_shadows)
	set_presentation_parameter("volumetric_lighting", volumetric_lighting)
	set_presentation_parameter("atmosphere_strength", atmosphere_strength)
	set_presentation_parameter("cloud_coverage", cloud_coverage)
	set_presentation_parameter("cloud_scale", cloud_scale)
	set_presentation_parameter("cloud_spacing", cloud_spacing)
	set_presentation_parameter("cloud_speed", cloud_speed)
	set_presentation_parameter("cloud_direction", cloud_direction.normalized())
	set_presentation_parameter("cloud_altitude", cloud_height * FoliageChunkBuilder.HEIGHT_SCALE)
	set_presentation_parameter("cloud_sun_slope", sun_slope)
	_set_animation_textures()
	weather.configure(self)
	weather.select(weather_preset,0.0)

func set_presentation_parameter(key: String, value: Variant) -> void:
	if not presentation.assign_value(key,value): return
	if _overview: _overview.set_environment_parameter(key, value)
	# Only the atlas computes its own sun and climate per longitude.
	if key in ["world_solar_days", "climate_auto_weather", "climate_seed"]: return
	if _foliage_pass:
		_foliage_pass.set_parameter(key, value)
	if weather: weather.set_parameter(key,value)

func apply_sun_radiance() -> void:
	if _foliage_pass:
		_foliage_pass.set_sun_radiance(sun_color * (weather.values.tint if weather else Color.WHITE), sun_energy * (float(weather.values.sun) if weather else 1.0))
	if weather: weather.update_sun()

func set_solar_direction(direction: Vector3) -> void:
	if _foliage_pass and not _foliage_pass.sun_direction().is_equal_approx(direction):
		_foliage_pass.set_light_direction(direction)

func set_weather(preset: String, transition_seconds: float = 5.0, amount: float = 1.0) -> void:
	environment.automatic_weather = false
	environment.invalidate()
	weather_preset = preset if weather.PRESETS.has(preset) else "clear"
	weather.select(weather_preset,transition_seconds,amount)

func set_automatic_weather(active: bool = true) -> void:
	if environment.automatic_weather == active: return
	environment.automatic_weather = active
	environment.invalidate()

func _set_animation_textures() -> void:
	if _foliage_pass:
		_foliage_pass.configure(_visuals)
	if _overview: _overview.configure(_visuals)

func set_animation_time(seconds: float = -1.0) -> void:
	# A fixed presentation clock supports previews and exact pixel regression.
	# Negative selects GPU time; normal gameplay does no per-frame material work.
	set_presentation_parameter("animation_time", seconds)
	set_presentation_parameter("prop_motion_time", seconds)

func set_foliage_interactors(values: Array[Vector4]) -> void:
	# Map-local native pixels, radius and strength. Future pawn presenters can
	# update this bounded GPU input without modifying cells or rebuilding grass.
	var bounded: Array[Vector4] = []
	for value in values.slice(0, 16):
		bounded.append(Vector4(value.x, value.y, maxf(value.z, 0.01), clampf(value.w, 0.0, 1.0)))
	set_presentation_parameter("interactor_count", bounded.size())
	bounded.resize(16)
	set_presentation_parameter("interactors", bounded)

func chart_progress() -> float:
	return _overview.chart_progress()

func has_overview_image() -> bool:
	return _overview.has_image()

func bind_world(value: WorldData, chart_dir: String = "") -> void:
	_destination_interest.reset()
	_destination_since_usec = 0
	if world and world.cells_changed.is_connected(_on_cells_changed):
		world.cells_changed.disconnect(_on_cells_changed)
		world.chunk_changed.disconnect(_on_chunk_changed)
	_epoch += 1
	for job in _jobs.values():
		job.cancel()
	_ready_jobs.clear()
	interest.reset()
	world = value
	environment.invalidate()
	_overview.bind_world(world,chart_dir)
	_foliage_pass.camera_relative = world.is_ocean()
	_foliage_pass.invalidate_camera()
	set_presentation_parameter("meadow_seed", float(world.world_seed & 65535))
	set_presentation_parameter("mud_seed", float(world.world_seed & 65535))
	set_presentation_parameter("water_seed", float(world.world_seed & 65535))
	set_foliage_interactors([])
	if _visuals == null or _visuals.registry_fingerprint != world.content.fingerprint():
		_visuals = TileVisuals.new(world.content)
		_set_animation_textures()
	_visuals.mesh_objects.leaf_litter_level = leaf_litter_level
	world.cells_changed.connect(_on_cells_changed)
	world.chunk_changed.connect(_on_chunk_changed)
	_cache.clear()
	_cache_bytes = 0
	_foliage_pass.clear()
	_foliage_pass.set_world_bounds(world)
	_foliage_pass.bind_sky_seed(world.world_seed)
	_versions.clear()
	active_chunks.clear()
	_desired.clear()
	overview_weight = 0.0
	overview_presented = false
	_wide_since_usec = 0
	_update_visible_chunks()

func prepare_wide_view() -> void:
	# Exercise the alternate tree and single-sample terrain pipelines once
	# under the loading screen. Keep the camera and stream interest intact.
	if not _foliage_pass.stable_zoom_sampling or overview_active: return
	await get_tree().process_frame
	_foliage_pass.preparing_wide_view = true
	await get_tree().process_frame
	_foliage_pass.preparing_wide_view = false

func is_idle() -> bool:
	if is_transitioning(): return false
	if overview_active: return interest.terrain.is_empty() and _overview.is_idle(visible_cell_rect())
	if overview_weight > 0.0 and not _overview.is_idle(visible_cell_rect()): return false
	if not has_complete_coverage(): return false
	if _foliage_pass.output_is_warming(): return false
	for coords in _desired:
		if not _cache.has(coords) or _cache[coords].version != _versions.get(coords, 0):
			return false
	return _jobs.is_empty() and _ready_jobs.is_empty() and not _foliage_pass.has_pending_work()

func is_transitioning() -> bool:
	return not is_equal_approx(overview_weight, _presentation_target())

func presentation_frame() -> int:
	# Review transports must observe a processed frame after changing inputs,
	# even when the camera and all cached terrain already cover the view.
	return _clock

func visible_plant_count() -> int:
	var count = 0
	for coords in active_chunks:
		count += _cache[coords].count
	return count

func has_complete_coverage(allow_fallback: bool = true) -> bool:
	if overview_presented:
		if not _overview.has_coverage(visible_cell_rect()): return false
		if allow_fallback or overview_active: return true
	# The launcher should release control only after the local terrain,
	# vegetation and receiving light have finished appearing together.
	if not allow_fallback and _foliage_pass.output_is_warming(): return false
	if not world or _detail_gap_count() > 0 or not _foliage_pass.visible or not _foliage_pass.output_visible(): return false
	# Cached meshes alone are insufficient: the native target must also have
	# adopted this camera before a transport/measurement can publish the view.
	var inverse = _foliage_pass.get_global_transform_with_canvas().affine_inverse()
	var first = inverse * Vector2.ZERO
	var last = inverse * get_viewport_rect().size
	return _foliage_pass.covers_native_rect(Rect2(first,last-first))

func rendered_tile(pos: Vector2i, layer: int) -> int:
	var coords = WorldData.chunk_at(pos)
	if not active_chunks.has(coords):
		return -1
	var local = pos - coords * WorldTypes.CHUNK_SIZE
	return _cache[coords].cells[layer][(local.y + 1) * ChunkMeshJob.STRIDE + local.x + 1]

func _process(delta: float) -> void:
	if world == null:
		return
	var started = Time.get_ticks_usec()
	environment.update(self)
	weather.update(delta)
	_update_overview_mode()
	# Native neighbours and the next wide map share the low priority worker.
	# Old cached islands say nothing about readiness at the new destination.
	_overview.allow_prewarm = active_chunks.size() >= 8 and active_chunks.size() == _desired.size() and _jobs.is_empty() and _ready_jobs.is_empty()
	# Keep relighting the previous native view during a pending handoff. Do
	# not allocate a continent-sized 3D target just to bridge an overview job.
	_foliage_pass.visible = not overview_active or (overview_weight < 1.0 or not _overview.has_coverage(visible_cell_rect())) and _foliage_pass.has_native_view()
	if not overview_active or not _foliage_pass.visible:
		_foliage_pass.sync_camera()
	else:
		_foliage_pass.hold_native_view()
	var cells = visible_cell_rect()
	_overview.sync(cells, cell_origin, overview_enabled and (_overview_target > 0.0 or overview_presented or _detail_gap_count() > 0), _foliage_pass.sun_direction(),
		_foliage_pass.sun_colour(), _foliage_pass.sun_energy(), ambient_fill * float(weather.values.ambient), foliage_lighting, view_width_cells(), _overview_target == 0.0)
	weather.sync_view()
	_clock += 1
	_update_visible_chunks(delta)
	# Completion is separate from GPU installation, so ready uploads do not
	# occupy worker slots or put old prefetch ahead of a newly visible chunk.
	for coords in _jobs.keys():
		var job: ChunkMeshJob = _jobs[coords]
		if not WorkerThreadPool.is_task_completed(job.task_id):
			continue
		WorkerThreadPool.wait_for_task_completion(job.task_id)
		_jobs.erase(coords)
		if _job_current(job):
			_ready_jobs[coords] = job
		else:
			discarded_jobs += 1
	for coords in _ready_jobs.keys():
		if not _job_current(_ready_jobs[coords]):
			_ready_jobs.erase(coords)
			discarded_jobs += 1
	_schedule()
	for coords in interest.meshes:
		if not _ready_jobs.has(coords):
			continue
		_install(_ready_jobs[coords])
		_ready_jobs.erase(coords)
		if Time.get_ticks_usec() - started >= frame_budget_usec:
			break
	_evict()
	_foliage_pass.sync_output(delta, overview_enabled and _overview.has_image(), _detail_gap_count() > 0, cells)
	_sync_presentation(delta)
	last_work_usec = Time.get_ticks_usec() - started

func _job_current(job: ChunkMeshJob) -> bool:
	return not job.is_cancelled() and job.epoch == _epoch and job.version == _versions.get(job.coords, 0) and _desired.has(job.coords)

func visible_cell_rect() -> Rect2i:
	var inverse = get_global_transform_with_canvas().affine_inverse()
	var first = (inverse * Vector2.ZERO) / WorldTypes.CELL_SIZE
	var last = (inverse * get_viewport_rect().size) / WorldTypes.CELL_SIZE
	return Rect2i(cell_origin + Vector2i(first.floor()), Vector2i((last - first).ceil()))

func view_center_cell() -> Vector2i:
	# A coverage rectangle rounds its edges independently. Its integer centre
	# can change while zooming in place. Locate the camera focus directly,
	# resolving transform precision at the native artwork pixel.
	var focus = get_global_transform_with_canvas().affine_inverse() * get_viewport_rect().get_center()
	var pixel = (focus * WorldTypes.PIXELS_PER_UNIT).round()
	return cell_origin + Vector2i((pixel / WorldTypes.CELL_PIXELS).floor())

func view_width_cells() -> float:
	var span = get_viewport_rect().size
	# Canvas transforms use float32. Keep a nominal handoff endpoint from
	# retaining the previous representation through a tiny rounding error.
	return snappedf(maxf(span.x, span.y) / maxf(get_global_transform_with_canvas().x.length() * WorldTypes.CELL_SIZE, 0.00001), 0.001)

func streaming_cell_rect() -> Rect2i:
	# Offline authoring tools materialize the bounding box of this same demand.
	_update_visible_chunks()
	var bounds = Rect2i()
	for coords in interest.meshes:
		var chunk = Rect2i(coords, Vector2i.ONE)
		bounds = chunk if not bounds.has_area() else bounds.merge(chunk)
	return Rect2i(bounds.position * WorldTypes.CHUNK_SIZE, bounds.size * WorldTypes.CHUNK_SIZE)

func terrain_interest() -> ChunkInterest:
	if not overview_active or not world or not world.is_procedural():
		_destination_since_usec = 0
		return interest
	# A paused map destination warms one chunk and its data halo, never its
	# meshes or the whole wide view. Keep network slots free for zoom-in's
	# visible dependencies rather than queuing a large speculative ring.
	var focus = WorldData.chunk_at(view_center_cell())
	var now = Time.get_ticks_usec()
	if _destination_since_usec == 0 or focus != _destination_focus:
		_destination_focus = focus
		_destination_since_usec = now
		_destination_interest.reset()
	if now-_destination_since_usec >= DESTINATION_PAUSE_USEC:
		_destination_interest.update(Rect2i(focus*WorldTypes.CHUNK_SIZE,Vector2i.ONE*WorldTypes.CHUNK_SIZE),world,1,9)
	return _destination_interest

func set_origin(value: Vector2i) -> void:
	cell_origin = value
	set_presentation_parameter("presentation_origin", Vector2(posmod(value.x, 8192) * WorldTypes.CELL_SIZE, posmod(value.y, 8192) * WorldTypes.CELL_SIZE))
	if _foliage_pass:
		_foliage_pass.set_origin(value)

func _update_visible_chunks(delta: float = 0.0) -> void:
	var cells = visible_cell_rect()
	_update_overview_mode()
	if overview_active:
		if not _overview.has_coverage(cells) and interest.view.has_area(): return
		# Crossing the endpoint during a wheel gesture must not cancel and then
		# immediately recreate the same bounded native working set.
		if _wide_since_usec == 0: _wide_since_usec = Time.get_ticks_usec()
		if Time.get_ticks_usec()-_wide_since_usec < DETAIL_RELEASE_USEC: return
		cells = Rect2i(cells.get_center(), Vector2i.ZERO)
	else: _wide_since_usec = 0
	# Leave room for recently visited meshes; filling the entire cache with
	# speculative demand would evict every newly hidden chunk on a short pan.
	var visible_count = WorldTypes.chunk_footprint(world.clip_area(cells)).get_area()
	var budget = mini(max_active_chunks,max_cached_chunks)
	var mesh_limit = mini(budget, maxi(visible_count, budget * 3 / 4))
	if not interest.update(cells, world, mesh_limit, TerrainStream.MAX_DESIRED, delta):
		return
	_desired = interest.mesh_set
	for coords in interest.meshes:
		if _cache.has(coords):
			if not active_chunks.has(coords):
				cache_hits += 1
			_set_visible(coords, world.is_area_loaded(world.chunk_rect(coords).grow(WorldTypes.CHUNK_SIZE)))
	for coords in active_chunks.keys():
		if not _desired.has(coords):
			_set_visible(coords, false)
	for coords in _jobs:
		if not _desired.has(coords):
			_jobs[coords].cancel()

func _set_visible(coords: Vector2i, value: bool) -> void:
	var entry: Dictionary = _cache[coords]
	_foliage_pass.set_chunk_visible(coords, value)
	entry.used = _clock
	if value:
		# Speculative chunks must not have the same retention priority as the
		# scene the player actually visited, including its shadow contributors.
		if interest.view.has_point(coords): entry.viewed = _clock
		elif interest.view.grow(1).has_point(coords): entry.nearby = _clock
		active_chunks[coords] = true
	else:
		active_chunks.erase(coords)

func _schedule() -> void:
	if _jobs.size() >= max_worker_jobs or _ready_jobs.size() >= max_worker_jobs * 2:
		return
	for coords in interest.meshes:
		if _jobs.size() >= max_worker_jobs or _ready_jobs.size() + _jobs.size() >= max_worker_jobs * 3:
			break
		if _jobs.has(coords) or _ready_jobs.has(coords) or _cache.has(coords) and _cache[coords].version == _versions.get(coords, 0):
			continue
		# Every admitted mesh has its complete halo in the network demand.
		if not world.is_area_loaded(world.chunk_rect(coords).grow(WorldTypes.CHUNK_SIZE)):
			continue
		var job = ChunkMeshJob.new()
		job.coords = coords
		job.epoch = _epoch
		job.version = _versions.get(coords, 0)
		job.visuals = _visuals
		job.snapshot = world.capture_region(coords)
		_jobs[coords] = job
		# Low-priority work shares a restricted subset of the engine pool with
		# overview prewarming. Visible geometry and its contributing halo need
		# the normal pool; speculative chunks remain background work.
		job.task_id = WorkerThreadPool.add_task(job.build, interest.view.grow(1).has_point(coords), "Build world chunk")

func stats() -> Dictionary:
	var missing = _detail_gap_count()
	var required = WorldTypes.chunk_footprint(world.clip_area(visible_cell_rect())) if world else Rect2i()
	var admitted = 0
	for coords in interest.meshes: admitted += int(required.has_point(coords))
	return {"resident": _cache.size(), "active":active_chunks.size(), "dormant":_cache.size()-active_chunks.size(),
		"estimated_cache_bytes":_cache_bytes, "cache_limit":max_cached_chunks, "active_limit":max_active_chunks,
		"receiver_dispatches":_foliage_pass.receiver_cache.dispatches,"material_chunk_updates":_foliage_pass.material_chunk_updates,
		"workers": _jobs.size(), "ready": _ready_jobs.size(),
		"visible_missing": int(not _overview.is_idle()) if overview_active else missing,
		"visible_required":required.get_area(),"admitted_visible":admitted,"unadmitted_visible":0 if overview_active else required.get_area()-admitted,
		"complete_coverage":has_complete_coverage(),
		"overview_presented":overview_presented,
		"overview_weight":overview_weight,"overview_target":_overview_target,
		"built": meshes_built, "discarded": discarded_jobs, "frame_usec": last_work_usec,
		"mode": "transition" if overview_weight > 0.0 and overview_weight < 1.0 else ("landscape" if overview_active else "detail"), "tree_detail": tree_detail, "overview": _overview.stats()}

func _update_overview_mode() -> void:
	var cell_pixels = get_global_transform_with_canvas().x.length() * WorldTypes.CELL_SIZE
	if not is_equal_approx(presentation.water_cell_pixels,cell_pixels):
		set_presentation_parameter("water_cell_pixels",cell_pixels)
	var width = view_width_cells()
	# Narrow views and high-density displays still resolve mirrored scenery.
	# Fade to the map's open water before suspending the extra camera.
	var water_detail = maxf(1.0-smoothstep(200.0,250.0,width),smoothstep(5.25,8.0,cell_pixels))
	if water_detail != presentation.water_detail:
		set_presentation_parameter("water_detail",water_detail)
	var fits = true
	var budget = mini(max_active_chunks,max_cached_chunks)
	if world:
		fits = ChunkInterest.coverage_fits(visible_cell_rect(),world,budget,TerrainStream.MAX_DESIRED)
	var span = get_viewport_rect().size / maxf(cell_pixels, 0.00001)
	_overview_target = LandscapeTransition.weight(cell_pixels, span, budget, TerrainStream.MAX_DESIRED, width) if overview_enabled else 0.0
	if overview_enabled and not fits: _overview_target = 1.0
	overview_active = _overview_target >= 1.0
	# Artwork resolution stays at the original 40px. Zoom only controls whether
	# individual trees or the distant woodland field are visible.
	tree_detail = 0 if width >= LandscapeTransition.TREE_HANDOFF_END else LightloomTreeGeometry.DISPLAY_NATIVE_SIDE
	if _overview: _overview.individual_trees = width < LandscapeTransition.TREE_HANDOFF_END

func _detail_gap_count() -> int:
	if not world: return 0
	var required = WorldTypes.chunk_footprint(world.clip_area(visible_cell_rect()))
	var count = required.get_area()
	for coords in active_chunks:
		if required.has_point(coords): count -= 1
	return count

func _presentation_target() -> float:
	if not _overview.has_image(): return 0.0
	# Scale alone controls this global blend. Native holes are transparent over
	# the completed landscape; new chunks reveal locally when their GPU data is
	# ready. Readiness must never retarget a camera that the player is holding.
	return _overview_target

func _sync_presentation(delta: float) -> void:
	# A completed, padded map remains present during extension. Its valid
	# world-aligned area and quiet sea backdrop must not blink off merely
	# because a fast wheel gesture outran its overscan by a few cells.
	var target = _presentation_target()
	# Camera gestures and delayed worker completion both use the same bounded
	# handoff. No screen-door pattern, sprite resampling or temporal art filter.
	# Real frame time keeps 20–30 FPS handoffs responsive. Discard suspension
	# gaps so a blocked/readback frame cannot skip the entire visual transition.
	overview_weight = move_toward(overview_weight, target, clampf(delta, 0.0, 0.1) / LandscapeTransition.BLEND_SECONDS)
	if is_equal_approx(overview_weight, target): overview_weight = target
	overview_presented = overview_enabled and _overview.has_image() and (overview_weight > 0.0 or _detail_gap_count() > 0 or _foliage_pass.output_is_warming())
	_overview.set_presented(overview_presented)
	_foliage_pass.set_output_weight(1.0 - overview_weight)
	if overview_presented and overview_weight >= 1.0 and overview_active:
		_foliage_pass.visible = false
		_foliage_pass.sync_camera()
	elif _foliage_pass.visible:
		# Build native receiving offscreen while the complete overview remains
		# visible; expose the native image together when it covers the camera.
		_foliage_pass.set_output_visible(overview_weight < 1.0)

func _install(job: ChunkMeshJob) -> void:
	var coords = job.coords
	var entry: Dictionary = _cache.get(coords, {})
	if entry.is_empty():
		_cache[coords] = entry
	var water_texture = ImageTexture.create_from_image(Image.create_from_data(WaterSurfaceBuilder.FIELD_SIZE, WaterSurfaceBuilder.FIELD_SIZE, false, Image.FORMAT_RGBA8, job.water.surface))
	var coast_texture = ImageTexture.create_from_image(Image.create_from_data(WaterSurfaceBuilder.FIELD_SIZE, WaterSurfaceBuilder.FIELD_SIZE, false, Image.FORMAT_RGBA8, job.water.coast))
	var seabed_texture = ImageTexture.create_from_image(Image.create_from_data(SeabedTiles.FIELD_SIZE, SeabedTiles.FIELD_SIZE, false, Image.FORMAT_R8, job.water.seabed))
	var contact_texture = _visuals.empty_contact if job.contact.is_empty() else ImageTexture.create_from_image(
		Image.create_from_data(ContactOcclusion.FIELD_SIZE, ContactOcclusion.FIELD_HEIGHT, false, Image.FORMAT_R8, job.contact))
	_foliage_pass.install(coords, job.ground, job.foliage, job.plants, job.reflections, water_texture, coast_texture, seabed_texture, contact_texture, job.water_bounds, job.island_ground)
	_cache_bytes -= int(entry.get("bytes",0))
	entry.bytes = job.payload_bytes
	var receiver = _foliage_pass.chunks[coords].receiver_cache
	if receiver != null: entry.bytes += receiver.size.x * receiver.size.y * LightloomReceiverCache.BYTES_PER_TEXEL
	_cache_bytes += entry.bytes
	entry.ground_habitats = job.island_ground.get("counts", {})
	entry.detail_items = job.foliage.get("woodland_details", [])
	entry.grass_count = job.foliage.get("count", 0)
	entry.version = job.version
	entry.count = job.plant_count
	entry.cells = job.cells
	meshes_built += 1
	_set_visible(coords, true)

func _evict() -> void:
	# Active contributors are protected. The byte budget bounds additional
	# retained payload; shared art and rendering-driver overhead are separate.
	while _cache.size() > max_cached_chunks or _cache_bytes > max_cached_megabytes * 1048576:
		var oldest: Vector2i
		var age = 9223372036854775807
		var seen = 9223372036854775807
		var viewed = 9223372036854775807
		var found = false
		for coords in _cache:
			if active_chunks.has(coords): continue
			var entry: Dictionary = _cache[coords]
			var last_viewed = int(entry.get("viewed",0))
			var last_seen = maxi(last_viewed,int(entry.get("nearby",0)))
			if last_seen < seen or (last_seen == seen and (last_viewed < viewed or (last_viewed == viewed and entry.used < age))):
				oldest = coords
				age = entry.used
				seen = last_seen
				viewed = last_viewed
				found = true
		if not found:
			break
		_cache_bytes -= int(_cache[oldest].get("bytes",0))
		_foliage_pass.remove_chunk(oldest)
		_cache.erase(oldest)
	for coords in _versions.keys():
		if not _cache.has(coords) and not _desired.has(coords) and not _jobs.has(coords) and not _ready_jobs.has(coords):
			_versions.erase(coords)

func _on_chunk_changed(coords: Vector2i) -> void:
	# A received snapshot invalidates its own mesh and the neighbouring halo,
	# rather than rebuilding an entire 512-cell generation region per packet.
	for y in range(coords.y - 1, coords.y + 2):
		for x in range(coords.x - 1, coords.x + 2):
			var affected = Vector2i(x, y)
			if not _desired.has(affected) and not _cache.has(affected) and not _jobs.has(affected):
				continue
			_versions[affected] = _versions.get(affected, 0) + 1
			if _jobs.has(affected):
				_jobs[affected].cancel()
			if _cache.has(affected) and not world.is_area_loaded(world.chunk_rect(affected).grow(WorldTypes.CHUNK_SIZE)):
				_set_visible(affected, false)

func _on_cells_changed(positions: Array[Vector2i]) -> void:
	var changed: Dictionary[Vector2i, bool] = {}
	for pos in positions:
		# A connected neighbour can change its sprite, whose overhang may cross
		# another cell/chunk. Include both dependencies (e.g. tall fence posts).
		var halo = _visuals.foliage_halo.max(_visuals.mesh_objects.canopy_neighbours.halo) + Vector2i.ONE
		# Ground patch centres, pond/coast distances and path-end trails also
		# depend on nearby cells, even while cosmetic props are hidden.
		halo = halo.max(Vector2i.ONE * 24)
		if _visuals.mesh_objects.details_enabled and not _visuals.mesh_objects.detail_kinds.is_empty():
			# A tree/building edit also affects neighbouring understory motifs.
			halo = halo.max(Vector2i.ONE * WoodlandDetails.HALO)
		for y in range(-halo.y, halo.y + 1):
			for x in range(-halo.x, halo.x + 1):
				changed[WorldData.chunk_at(pos + Vector2i(x, y))] = true
	for coords in changed:
		_versions[coords] = _versions.get(coords, 0) + 1
		if _jobs.has(coords):
			_jobs[coords].cancel()

func refresh() -> void:
	for coords in _desired:
		_versions[coords] = _versions.get(coords, 0) + 1
		if _jobs.has(coords):
			_jobs[coords].cancel()

func _exit_tree() -> void:
	for job in _jobs.values():
		job.cancel()
	for job in _jobs.values():
		WorkerThreadPool.wait_for_task_completion(job.task_id)

func native_view() -> NativeViewState:
	var state = _foliage_pass.native_view()
	state.visible = not overview_active and is_visible_in_tree()
	return state

func attach_weather_effect(effect: Node3D) -> void:
	_foliage_pass.attach_effect(effect)
