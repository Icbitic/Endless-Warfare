class_name WorldRenderer
extends Node2D

@export_range(16, 256) var max_cached_chunks: int = 96
@export_range(1, 4) var max_worker_jobs: int = 2
@export var frame_budget_usec: int = 2000
@export var environmental_animation: bool = true:
	set(value):
		environmental_animation = value
		if _atlas_material:
			_atlas_material.set_shader_parameter("environmental_animation", value)
var world: WorldData
var active_chunks: Dictionary[Vector2i, bool] = {}
var _cache: Dictionary = {}
var _desired: Dictionary[Vector2i, bool] = {}
var _versions: Dictionary[Vector2i, int] = {}
var _jobs: Dictionary[Vector2i, ChunkMeshJob] = {}
var _visuals: TileVisuals
var _atlas_material: ShaderMaterial
var _epoch: int = 0
var _clock: int = 0
var _last_rect = Rect2i()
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
	_set_animation_textures()

func _set_animation_textures() -> void:
	_atlas_material.set_shader_parameter("water_frames", _visuals.water_frames)
	_atlas_material.set_shader_parameter("water_color", _visuals.water_color)

func set_animation_time(seconds: float = -1.0) -> void:
	# A fixed presentation clock supports previews and exact pixel regression.
	# Negative selects GPU time; normal gameplay does no per-frame material work.
	_atlas_material.set_shader_parameter("animation_time", seconds)

func bind_world(value: WorldData) -> void:
	if world and world.cells_changed.is_connected(_on_cells_changed):
		world.cells_changed.disconnect(_on_cells_changed)
	_epoch += 1
	world = value
	if _visuals == null or _visuals.registry_fingerprint != world.content.fingerprint():
		_visuals = TileVisuals.new(world.content)
		_set_animation_textures()
	world.cells_changed.connect(_on_cells_changed)
	for entry in _cache.values():
		entry.ground.queue_free()
		entry.plants.queue_free()
	_cache.clear()
	_versions.clear()
	active_chunks.clear()
	_desired.clear()
	_last_rect = Rect2i()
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

func _update_visible_chunks() -> void:
	var inverse = get_global_transform_with_canvas().affine_inverse()
	var first = (inverse * Vector2.ZERO) / WorldTypes.CELL_SIZE
	var last = (inverse * get_viewport_rect().size) / WorldTypes.CELL_SIZE
	var rect = Rect2i(Vector2i(first.floor()), Vector2i((last - first).ceil())).grow(WorldTypes.CHUNK_SIZE * 2)
	rect = rect.intersection(Rect2i(0, 0, world.map_size, world.map_size))
	if not rect.has_area():
		return
	var start = WorldData.chunk_at(rect.position)
	var end = WorldData.chunk_at(rect.end - Vector2i.ONE)
	var chunk_rect = Rect2i(start, end - start + Vector2i.ONE)
	if chunk_rect == _last_rect:
		return
	_last_rect = chunk_rect
	_center = Vector2(start + end) * 0.5
	_desired.clear()
	for y in range(start.y, end.y + 1):
		for x in range(start.x, end.x + 1):
			var coords = Vector2i(x, y)
			_desired[coords] = true
			if _cache.has(coords):
				if not active_chunks.has(coords):
					cache_hits += 1
				_set_visible(coords, true)
	for coords in active_chunks.keys():
		if not _desired.has(coords):
			_set_visible(coords, false)

func _set_visible(coords: Vector2i, value: bool) -> void:
	var entry: Dictionary = _cache[coords]
	entry.ground.visible = value
	entry.plants.visible = value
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
		if not _jobs.has(coords) and (not _cache.has(coords) or _cache[coords].version != _versions.get(coords, 0)):
			pending.append(coords)
	pending.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return Vector2(a).distance_squared_to(_center) < Vector2(b).distance_squared_to(_center))
	for coords in pending:
		if _jobs.size() >= max_worker_jobs:
			break
		var job = ChunkMeshJob.new()
		job.coords = coords
		job.epoch = _epoch
		job.version = _versions.get(coords, 0)
		job.visuals = _visuals
		job.snapshot = world.capture_region(coords)
		_jobs[coords] = job
		job.task_id = WorkerThreadPool.add_task(job.build, false, "Build world chunk")

func _install(job: ChunkMeshJob) -> void:
	var coords = job.coords
	var entry: Dictionary = _cache.get(coords, {})
	if entry.is_empty():
		entry = {"ground": MeshInstance2D.new(), "plants": MeshInstance2D.new()}
		for key in ["ground", "plants"]:
			var view: MeshInstance2D = entry[key]
			view.position = Vector2(coords * WorldTypes.CHUNK_SIZE * WorldTypes.CELL_SIZE)
			view.texture = _visuals.texture
			view.material = _atlas_material
			get_node("Ground" if key == "ground" else "Foliage").add_child(view)
		_cache[coords] = entry
	entry.ground.mesh = _make_mesh(job.ground)
	entry.plants.mesh = _make_mesh(job.plants)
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
		_cache.erase(oldest)

func _on_cells_changed(positions: Array[Vector2i]) -> void:
	var changed: Dictionary[Vector2i, bool] = {}
	for pos in positions:
		for y in range(-1, 2):
			for x in range(-1, 2):
				changed[WorldData.chunk_at(pos + Vector2i(x, y))] = true
	for coords in changed:
		_versions[coords] = _versions.get(coords, 0) + 1

func refresh() -> void:
	for coords in _desired:
		_versions[coords] = _versions.get(coords, 0) + 1

func _exit_tree() -> void:
	for job in _jobs.values():
		WorkerThreadPool.wait_for_task_completion(job.task_id)
