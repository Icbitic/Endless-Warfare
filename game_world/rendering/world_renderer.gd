class_name WorldRenderer
extends Node2D

@export_range(16, 256) var max_cached_chunks: int = 96
@export_range(1, 4) var max_worker_jobs: int = 4
@export var frame_budget_usec: int = 2000
@export var environmental_animation: bool = true:
	set(value):
		environmental_animation = value
		_set_environment_parameter("environmental_animation", value)
@export var mud_detail_enabled: bool = true:
	set(value):
		mud_detail_enabled = value
		_set_environment_parameter("mud_detail_enabled", value)
@export var volumetric_foliage: bool = true:
	set(value):
		volumetric_foliage = value
		if _foliage_pass:
			_foliage_pass.visible = value
		for coords in _cache:
			_set_visible(coords, active_chunks.has(coords))
		refresh()
@export var procedural_grass: bool = true:
	set(value):
		procedural_grass = value
		if _foliage_pass:
			_foliage_pass.set_grass_enabled(value)
@export var foliage_lighting: bool = true:
	set(value):
		foliage_lighting = value
		_set_environment_parameter("foliage_lighting", value)
@export_range(0.0, 1.5) var wind_strength: float = 1.0:
	set(value):
		wind_strength = clampf(value, 0.0, 1.5)
		_set_environment_parameter("wind_strength", wind_strength)
@export var sun_slope = Vector2(-0.7, -0.8):
	set(value):
		sun_slope = value.clamp(Vector2(-0.95, -0.95), Vector2(0.95, 0.95))
		if _foliage_pass:
			_foliage_pass.set_sun(sun_slope)
		_set_environment_parameter("cloud_sun_slope", sun_slope)
		_set_environment_parameter("mud_sun_slope", sun_slope)
@export_group("Water")
@export var water_effects: bool = true:
	set(value):
		water_effects = value
		_set_environment_parameter("water_effects", value)
@export var water_reflections: bool = true:
	set(value):
		water_reflections = value
		_set_environment_parameter("water_reflections", value)
@export_group("Cloud shadows")
@export var cloud_shadows: bool = true:
	set(value):
		cloud_shadows = value
		_set_environment_parameter("cloud_shadows", value)
@export_range(0.0, 1.0) var cloud_coverage: float = 0.42:
	set(value):
		cloud_coverage = clampf(value, 0.0, 1.0)
		_set_environment_parameter("cloud_coverage", cloud_coverage)
@export_range(32.0, 4096.0) var cloud_scale: float = 1536.0:
	set(value):
		cloud_scale = clampf(value, 32.0, 4096.0)
		_set_environment_parameter("cloud_scale", cloud_scale)
@export_range(0.0, 64.0) var cloud_speed: float = 16.0:
	set(value):
		cloud_speed = clampf(value, 0.0, 64.0)
		_set_environment_parameter("cloud_speed", cloud_speed)
@export var cloud_direction = Vector2(1.0, 0.35):
	set(value):
		cloud_direction = value.normalized() if not value.is_zero_approx() else Vector2.RIGHT
		_set_environment_parameter("cloud_direction", cloud_direction)
@export_range(16.0, 4096.0) var cloud_height: float = 2048.0:
	set(value):
		cloud_height = clampf(value, 16.0, 4096.0)
		_set_environment_parameter("cloud_altitude", cloud_height * FoliageChunkBuilder.HEIGHT_SCALE)
var world: WorldData
var cell_origin = Vector2i.ZERO
var active_chunks: Dictionary[Vector2i, bool] = {}
var _cache: Dictionary = {}
var _desired: Dictionary[Vector2i, bool] = {}
var _versions: Dictionary[Vector2i, int] = {}
var _jobs: Dictionary[Vector2i, ChunkMeshJob] = {}
var _visuals: TileVisuals
var _atlas_material: ShaderMaterial
var _foliage_pass: FoliageViewport
var _epoch: int = 0
var _clock: int = 0
var _last_rect = Rect2i()
var _visible_rect = Rect2i()
var _center = Vector2.ZERO
var cache_hits: int = 0
var meshes_built: int = 0
var discarded_jobs: int = 0
var last_work_usec: int = 0

func _ready() -> void:
	_visuals = TileVisuals.new()
	_atlas_material = ShaderMaterial.new()
	_atlas_material.shader = preload("res://core/rendering/tile_atlas.gdshader")
	_atlas_material.set_shader_parameter("environmental_animation", environmental_animation)
	_foliage_pass = FoliageViewport.new()
	add_child(_foliage_pass)
	move_child(_foliage_pass, 0)
	_foliage_pass.visible = volumetric_foliage
	_foliage_pass.set_grass_enabled(procedural_grass)
	_foliage_pass.set_sun(sun_slope)
	_set_environment_parameter("wind_strength", wind_strength)
	_set_environment_parameter("foliage_lighting", foliage_lighting)
	_set_environment_parameter("environmental_animation", environmental_animation)
	_set_environment_parameter("mud_detail_enabled", mud_detail_enabled)
	_set_environment_parameter("mud_sun_slope", sun_slope)
	_set_environment_parameter("water_effects", water_effects)
	_set_environment_parameter("water_reflections", water_reflections)
	_set_environment_parameter("cloud_shadows", cloud_shadows)
	_set_environment_parameter("cloud_coverage", cloud_coverage)
	_set_environment_parameter("cloud_scale", cloud_scale)
	_set_environment_parameter("cloud_speed", cloud_speed)
	_set_environment_parameter("cloud_direction", cloud_direction.normalized())
	_set_environment_parameter("cloud_altitude", cloud_height * FoliageChunkBuilder.HEIGHT_SCALE)
	_set_environment_parameter("cloud_sun_slope", sun_slope)
	_set_animation_textures()

func _set_environment_parameter(key: String, value: Variant) -> void:
	if _atlas_material:
		_atlas_material.set_shader_parameter(key, value)
	for entry in _cache.values():
		entry.ground.material.set_shader_parameter(key, value)
	if _foliage_pass:
		_foliage_pass.set_parameter(key, value)

func _set_animation_textures() -> void:
	WaterVisuals.configure(_atlas_material, _visuals.water_noise, _visuals.seabed_atlas)
	_atlas_material.set_shader_parameter("water_color", _visuals.water_color)
	_atlas_material.set_shader_parameter("terrain_surface_mask", _visuals.terrain_surface_mask)
	if _foliage_pass:
		_foliage_pass.configure(_visuals)

func set_animation_time(seconds: float = -1.0) -> void:
	# A fixed presentation clock supports previews and exact pixel regression.
	# Negative selects GPU time; normal gameplay does no per-frame material work.
	_set_environment_parameter("animation_time", seconds)

func set_foliage_interactors(values: Array[Vector4]) -> void:
	# Map-local native pixels, radius and strength. Future pawn presenters can
	# update this bounded GPU input without modifying cells or rebuilding grass.
	var bounded: Array[Vector4] = []
	for value in values.slice(0, 16):
		bounded.append(Vector4(value.x, value.y, maxf(value.z, 0.01), clampf(value.w, 0.0, 1.0)))
	_set_environment_parameter("interactor_count", bounded.size())
	bounded.resize(16)
	_set_environment_parameter("interactors", bounded)

func bind_world(value: WorldData) -> void:
	if world and world.cells_changed.is_connected(_on_cells_changed):
		world.cells_changed.disconnect(_on_cells_changed)
		world.region_loaded.disconnect(_on_region_changed)
		world.region_unloaded.disconnect(_on_region_changed)
		world.chunk_changed.disconnect(_on_chunk_changed)
	_epoch += 1
	world = value
	_foliage_pass.camera_relative = world.is_ocean()
	_foliage_pass._last_rect = Rect2()
	_set_environment_parameter("meadow_seed", float(world.world_seed & 65535))
	_set_environment_parameter("mud_seed", float(world.world_seed & 65535))
	_set_environment_parameter("water_seed", float(world.world_seed & 65535))
	set_foliage_interactors([])
	if _visuals == null or _visuals.registry_fingerprint != world.content.fingerprint():
		_visuals = TileVisuals.new(world.content)
		_set_animation_textures()
	world.cells_changed.connect(_on_cells_changed)
	world.region_loaded.connect(_on_region_changed)
	world.region_unloaded.connect(_on_region_changed)
	world.chunk_changed.connect(_on_chunk_changed)
	for entry in _cache.values():
		entry.ground.queue_free()
		entry.plants.queue_free()
	_cache.clear()
	_foliage_pass.clear()
	_foliage_pass.clouds.bind_seed(world.world_seed)
	_versions.clear()
	active_chunks.clear()
	_desired.clear()
	_last_rect = Rect2i()
	_visible_rect = Rect2i()
	_update_visible_chunks()

func is_idle() -> bool:
	for coords in _desired:
		if not _cache.has(coords) or _cache[coords].version != _versions.get(coords, 0):
			return false
	return _jobs.is_empty()

func visible_plant_count() -> int:
	var count = 0
	for coords in active_chunks:
		count += _cache[coords].count
	return count

func rendered_tile(pos: Vector2i, layer: int) -> int:
	var coords = WorldData.chunk_at(pos)
	if not active_chunks.has(coords):
		return -1
	var local = pos - coords * WorldTypes.CHUNK_SIZE
	return _cache[coords].cells[layer][(local.y + 1) * ChunkMeshJob.STRIDE + local.x + 1]

func _process(_delta: float) -> void:
	if world == null:
		return
	var started = Time.get_ticks_usec()
	_foliage_pass.sync_camera()
	_clock += 1
	_update_visible_chunks()
	# Finished jobs are synchronized before reading their result arrays.
	for coords in _jobs.keys():
		var job: ChunkMeshJob = _jobs[coords]
		if not WorkerThreadPool.is_task_completed(job.task_id):
			continue
		WorkerThreadPool.wait_for_task_completion(job.task_id)
		_jobs.erase(coords)
		if job.epoch != _epoch or job.version != _versions.get(coords, 0) or not _desired.has(coords):
			discarded_jobs += 1
			continue
		_install(job)
		if Time.get_ticks_usec() - started >= frame_budget_usec:
			break
	if Time.get_ticks_usec() - started < frame_budget_usec:
		_schedule()
	_evict()
	last_work_usec = Time.get_ticks_usec() - started

func visible_cell_rect() -> Rect2i:
	var inverse = get_global_transform_with_canvas().affine_inverse()
	var first = (inverse * Vector2.ZERO) / WorldTypes.CELL_SIZE
	var last = (inverse * get_viewport_rect().size) / WorldTypes.CELL_SIZE
	return Rect2i(cell_origin + Vector2i(first.floor()), Vector2i((last - first).ceil()))

func streaming_cell_rect() -> Rect2i:
	# Request the same prefetch footprint that mesh workers consume. The stream
	# adds its one-chunk neighbour halo before admitting network requests.
	_update_visible_chunks()
	return Rect2i(_last_rect.position * WorldTypes.CHUNK_SIZE, _last_rect.size * WorldTypes.CHUNK_SIZE)

func set_origin(value: Vector2i) -> void:
	cell_origin = value
	_set_environment_parameter("presentation_origin", Vector2(posmod(value.x, 8192) * WorldTypes.CELL_SIZE, posmod(value.y, 8192) * WorldTypes.CELL_SIZE))
	for coords in _cache:
		var position_local = Vector2(coords * WorldTypes.CHUNK_SIZE - cell_origin) * WorldTypes.CELL_SIZE
		_cache[coords].ground.position = position_local
		_cache[coords].plants.position = position_local
	if _foliage_pass:
		_foliage_pass.set_origin(value)
	_last_rect = Rect2i()

func _update_visible_chunks() -> void:
	var visible_rect = visible_cell_rect()
	var visible_area = world.clip_area(visible_rect)
	if not visible_area.has_area():
		return
	var first_visible = WorldData.chunk_at(visible_area.position)
	var last_visible = WorldData.chunk_at(visible_area.end - Vector2i.ONE)
	_visible_rect = Rect2i(first_visible, last_visible - first_visible + Vector2i.ONE)
	_center = Vector2(visible_rect.get_center()) / WorldTypes.CHUNK_SIZE
	var start: Vector2i
	var end: Vector2i
	var chunk_rect: Rect2i
	# Deeper prefetch keeps expensive foliage ahead of fast pans, but must fit
	# an explicitly smaller cache (and shrink at wide zooms) rather than pinning
	# more desired chunks than the cache can evict.
	for padding in range(4, -1, -1):
		var rect = world.clip_area(visible_rect.grow(WorldTypes.CHUNK_SIZE * padding))
		if not rect.has_area():
			return
		start = WorldData.chunk_at(rect.position)
		end = WorldData.chunk_at(rect.end - Vector2i.ONE)
		chunk_rect = Rect2i(start, end - start + Vector2i.ONE)
		if chunk_rect.get_area() <= max_cached_chunks and chunk_rect.grow(1).get_area() <= TerrainStream.MAX_CHUNKS:
			break
	if chunk_rect == _last_rect:
		return
	_last_rect = chunk_rect
	_desired.clear()
	for y in range(start.y, end.y + 1):
		for x in range(start.x, end.x + 1):
			var coords = Vector2i(x, y)
			_desired[coords] = true
			if _cache.has(coords):
				if not active_chunks.has(coords):
					cache_hits += 1
				_set_visible(coords, world.is_area_loaded(world.chunk_rect(coords).grow(WorldTypes.CHUNK_SIZE)))
	for coords in active_chunks.keys():
		if not _desired.has(coords):
			_set_visible(coords, false)

func _set_visible(coords: Vector2i, value: bool) -> void:
	var entry: Dictionary = _cache[coords]
	entry.ground.visible = value and not volumetric_foliage
	entry.plants.visible = value and not volumetric_foliage
	_foliage_pass.set_chunk_visible(coords, value)
	entry.used = _clock
	if value:
		active_chunks[coords] = true
	else:
		active_chunks.erase(coords)

func _schedule() -> void:
	if _jobs.size() >= max_worker_jobs:
		return
	var pending: Array[Vector2i] = []
	for coords in _desired:
		# Unknown terrain is not water. Wait for the baseline and the neighbour
		# halo before building autotiles or foliage that overlap a region border.
		if not world.is_area_loaded(world.chunk_rect(coords).grow(WorldTypes.CHUNK_SIZE)):
			continue
		if not _jobs.has(coords) and (not _cache.has(coords) or _cache[coords].version != _versions.get(coords, 0)):
			pending.append(coords)
	# Cover the entire viewport before spending workers on distant prefetch.
	# Center-only ordering starves visible corners when dense foliage is costly.
	pending.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var first = _distance_to_view(a)
		var second = _distance_to_view(b)
		if first != second:
			return first < second
		return Vector2(a).distance_squared_to(_center) < Vector2(b).distance_squared_to(_center))
	for coords in pending:
		if _jobs.size() >= max_worker_jobs:
			break
		var job = ChunkMeshJob.new()
		job.coords = coords
		job.epoch = _epoch
		job.version = _versions.get(coords, 0)
		job.visuals = _visuals
		job.build_foliage = volumetric_foliage
		job.snapshot = world.capture_region(coords)
		_jobs[coords] = job
		job.task_id = WorkerThreadPool.add_task(job.build, false, "Build world chunk")

func _distance_to_view(coords: Vector2i) -> int:
	var nearest = coords.clamp(_visible_rect.position, _visible_rect.end - Vector2i.ONE)
	return coords.distance_squared_to(nearest)

func _install(job: ChunkMeshJob) -> void:
	var coords = job.coords
	var entry: Dictionary = _cache.get(coords, {})
	if entry.is_empty():
		entry = {"ground": MeshInstance2D.new(), "plants": MeshInstance2D.new()}
		for key in ["ground", "plants"]:
			var view: MeshInstance2D = entry[key]
			view.position = Vector2(coords * WorldTypes.CHUNK_SIZE - cell_origin) * WorldTypes.CELL_SIZE
			view.texture = _visuals.texture
			view.material = _atlas_material
			get_node("Ground" if key == "ground" else "Foliage").add_child(view)
		_cache[coords] = entry
	entry.ground.mesh = null if job.build_foliage else _make_mesh(job.ground)
	entry.plants.mesh = null if job.build_foliage else _make_mesh(job.plants)
	var water_texture = ImageTexture.create_from_image(Image.create_from_data(WaterSurfaceBuilder.FIELD_SIZE, WaterSurfaceBuilder.FIELD_SIZE, false, Image.FORMAT_RGBA8, job.water.surface))
	var coast_texture = ImageTexture.create_from_image(Image.create_from_data(WaterSurfaceBuilder.FIELD_SIZE, WaterSurfaceBuilder.FIELD_SIZE, false, Image.FORMAT_RGBA8, job.water.coast))
	var seabed_texture = ImageTexture.create_from_image(Image.create_from_data(SeabedTiles.FIELD_SIZE, SeabedTiles.FIELD_SIZE, false, Image.FORMAT_R8, job.water.seabed))
	var ground_material = _atlas_material.duplicate() as ShaderMaterial
	ground_material.set_shader_parameter("water_field", water_texture)
	ground_material.set_shader_parameter("water_coast", coast_texture)
	ground_material.set_shader_parameter("water_seabed", seabed_texture)
	entry.ground.material = ground_material
	if not job.foliage.is_empty():
		_foliage_pass.install(coords, job.ground_3d, job.foliage, job.plants_3d, job.reflections_3d, water_texture, coast_texture, seabed_texture, job.cells[0].has(WorldTypes.Tile.WATER))
	entry.grass_count = job.foliage.get("count", 0)
	entry.version = job.version
	entry.count = job.plant_count
	entry.cells = job.cells
	meshes_built += 1
	_set_visible(coords, true)

func _make_mesh(arrays: Array) -> ArrayMesh:
	if arrays.is_empty():
		return null
	var mesh = ArrayMesh.new()
	var flags = Mesh.ARRAY_FLAG_USE_2D_VERTICES | (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) | (Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
	return mesh

func _evict() -> void:
	while _cache.size() > max_cached_chunks:
		var oldest: Vector2i
		var age = 9223372036854775807
		var found = false
		for coords in _cache:
			if not active_chunks.has(coords) and _cache[coords].used < age:
				oldest = coords
				age = _cache[coords].used
				found = true
		if not found:
			break
		_cache[oldest].ground.queue_free()
		_cache[oldest].plants.queue_free()
		_foliage_pass.remove_chunk(oldest)
		_cache.erase(oldest)
	for coords in _versions.keys():
		if not _cache.has(coords) and not _desired.has(coords) and not _jobs.has(coords):
			_versions.erase(coords)

func _on_chunk_changed(coords: Vector2i) -> void:
	# A received snapshot invalidates its own mesh and the neighbouring halo,
	# rather than rebuilding an entire 512-cell generation region per packet.
	for y in range(coords.y - 1, coords.y + 2):
		for x in range(coords.x - 1, coords.x + 2):
			var affected = Vector2i(x, y)
			_versions[affected] = _versions.get(affected, 0) + 1
			if _cache.has(affected) and not world.is_area_loaded(world.chunk_rect(affected).grow(WorldTypes.CHUNK_SIZE)):
				_set_visible(affected, false)

func _on_cells_changed(positions: Array[Vector2i]) -> void:
	var changed: Dictionary[Vector2i, bool] = {}
	for pos in positions:
		var halo = _visuals.foliage_halo.max(Vector2i.ONE)
		for y in range(-halo.y, halo.y + 1):
			for x in range(-halo.x, halo.x + 1):
				changed[WorldData.chunk_at(pos + Vector2i(x, y))] = true
	for coords in changed:
		_versions[coords] = _versions.get(coords, 0) + 1

func _on_region_changed(region: Vector2i) -> void:
	var area = ProceduralTerrain.region_rect(region).grow(WorldTypes.CHUNK_SIZE)
	var first = WorldData.chunk_at(area.position)
	var last = WorldData.chunk_at(area.end - Vector2i.ONE)
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var coords = Vector2i(x, y)
			_versions[coords] = _versions.get(coords, 0) + 1
			if _cache.has(coords) and not world.is_area_loaded(world.chunk_rect(coords).grow(WorldTypes.CHUNK_SIZE)):
				_set_visible(coords, false)

func refresh() -> void:
	for coords in _desired:
		_versions[coords] = _versions.get(coords, 0) + 1

func _exit_tree() -> void:
	for job in _jobs.values():
		WorkerThreadPool.wait_for_task_completion(job.task_id)
