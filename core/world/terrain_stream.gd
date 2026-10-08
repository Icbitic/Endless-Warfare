class_name TerrainStream
extends Node

# View demand and explicit simulation pins share a bounded baseline cache.
# Edits live in WorldData's independent journal and survive every eviction.
const MAX_JOBS = 2
const MAX_PINNED_REGIONS = 12
var max_cached_regions: int = 12
var prefetch_regions: int = 1
var world: WorldData
var last_error: Error = OK
var generated_regions: int = 0
var unloaded_regions: int = 0
var discarded_results: int = 0
var _epoch: int = 0
var _clock: int = 0
var _focus = Rect2i()
var _pins: Dictionary = {}
var _jobs: Dictionary[Vector2i, TerrainRegionJob] = {}
var _used: Dictionary = {}
var _failed: Dictionary = {}

func bind_world(value: WorldData) -> void:
	_epoch += 1
	world = value
	_focus = Rect2i()
	_pins.clear()
	_used.clear()
	_failed.clear()
	last_error = OK
	for coords in world.regions:
		_used[coords] = _clock

func request_view(area: Rect2i) -> void:
	_focus = area

func pin_area(token: String, area: Rect2i) -> Error:
	if not world or not world.is_procedural():
		return OK
	var requested = _regions(area)
	var combined = requested.duplicate()
	for key in _pins:
		if key != token:
			combined.merge(_pins[key])
	if combined.size() > MAX_PINNED_REGIONS:
		return ERR_BUSY
	_pins[token] = requested
	return OK

func unpin(token: String) -> void:
	_pins.erase(token)

func is_idle() -> bool:
	if not world or not world.is_procedural():
		return _jobs.is_empty()
	for coords in _required(false):
		if not world.regions.has(coords):
			return false
	return _jobs.is_empty()

func _regions(area: Rect2i) -> Dictionary:
	var result = {}
	if not world:
		return result
	area = area.intersection(Rect2i(0, 0, world.map_size, world.map_size))
	if not area.has_area():
		return result
	var first = ProceduralTerrain.region_at(area.position)
	var last = ProceduralTerrain.region_at(area.end - Vector2i.ONE)
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			result[Vector2i(x, y)] = true
	return result

func _required(prefetch: bool) -> Dictionary:
	# Four renderer prefetch chunks plus its one-chunk neighbour snapshot halo.
	var padding = maxi(WorldTypes.CHUNK_SIZE * 5, ProceduralTerrain.REGION_SIZE * prefetch_regions) if prefetch else WorldTypes.CHUNK_SIZE * 5
	var result = _regions(_focus.grow(padding)) if _focus.has_area() else {}
	for pinned in _pins.values():
		result.merge(pinned)
	return result

func _process(_delta: float) -> void:
	_clock += 1
	for coords in _jobs.keys():
		var job = _jobs[coords]
		if not WorkerThreadPool.is_task_completed(job.task_id):
			continue
		WorkerThreadPool.wait_for_task_completion(job.task_id)
		_jobs.erase(coords)
		if job.epoch != _epoch or not world or not world.is_procedural() or not _required(true).has(coords):
			discarded_results += 1
			continue
		if job.result.get("error", FAILED) != OK:
			last_error = job.result.get("error", FAILED)
			_failed[coords] = true
			continue
		world.install_region(coords, job.result)
		_used[coords] = _clock
		generated_regions += 1
	if not world or not world.is_procedural():
		return
	var required = _required(true)
	var urgent = _required(false)
	for coords in required:
		if world.regions.has(coords):
			_used[coords] = _clock
	var candidates = required.keys()
	var center = ProceduralTerrain.region_at(_focus.get_center())
	candidates.sort_custom(func(a: Vector2i, b: Vector2i):
		if urgent.has(a) != urgent.has(b):
			return urgent.has(a)
		var first = a.distance_squared_to(center)
		var second = b.distance_squared_to(center)
		return first < second if first != second else a < b)
	for coords in candidates:
		if _jobs.size() >= MAX_JOBS:
			break
		if world.regions.has(coords) or _jobs.has(coords) or _failed.has(coords):
			continue
		var job = TerrainRegionJob.new()
		job.coords = coords
		job.size = world.map_size
		job.seed_value = world.world_seed
		job.profile = TerrainGenerationProfile.from_dictionary(world.generation_info.profile)
		job.content = world.content
		job.epoch = _epoch
		_jobs[coords] = job
		job.task_id = WorkerThreadPool.add_task(job.run, false, "Generate terrain region")
	# Required camera/simulation regions are protected. Additional cached regions
	# use LRU; actively pinned simulation can exceed the soft cache target.
	var oldest = world.regions.keys()
	oldest.sort_custom(func(a, b): return _used.get(a, 0) < _used.get(b, 0))
	for coords in oldest:
		if world.regions.size() <= maxi(max_cached_regions, required.size()):
			break
		if not required.has(coords):
			world.unload_region(coords)
			_used.erase(coords)
			unloaded_regions += 1

func _exit_tree() -> void:
	for job in _jobs.values():
		WorkerThreadPool.wait_for_task_completion(job.task_id)
