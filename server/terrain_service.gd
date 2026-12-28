class_name TerrainService
extends RefCounted

# Demand is chunk-sized. Completed island decoration is independently shared by
# OceanTerrain, so a viewport never waits for an entire storage region.
const MAX_CACHED_CHUNKS = 1024
const MAX_PENDING = 256
const BATCH_LIMIT = 3

class Job extends RefCounted:
	var coords: Array[Vector2i] = []
	var seed_value: int
	var profile: TerrainGenerationProfile
	var content: ContentCatalog
	var task: int
	var started_us: int
	var chunks: Array[WorldChunkData] = []

	func run() -> void:
		for at in coords:
			chunks.append(OceanTerrain.generate_chunk(at, seed_value, profile, content))

var seed_value: int
var profile: TerrainGenerationProfile
var content = ContentCatalog.built_in()
var jobs: Dictionary[Vector2i, Job] = {}
var waiting: Dictionary[Vector2i, Array] = {}
var queue: Array[Vector2i] = []
var cache: Dictionary[Vector2i, WorldChunkData] = {}
var order: Array[Vector2i] = []
var budget: GenerationBudget
var worker_budget: int
var pending = 0
var completed = 0
var _closed = false

func _init(seed_number: int, settings: TerrainGenerationProfile, workers: int = 2, shared_budget: GenerationBudget = null):
	seed_value = seed_number
	profile = settings.copy()
	worker_budget = clampi(workers, 1, 8)
	budget = shared_budget if shared_budget else GenerationBudget.new(worker_budget)

func request(coords: Vector2i, callback: Callable) -> void:
	if _closed:
		callback.call(null)
		return
	if cache.has(coords):
		order.erase(coords)
		order.append(coords)
		callback.call(cache[coords])
		return
	if pending >= MAX_PENDING:
		callback.call(null)
		return
	pending += 1
	if not waiting.has(coords):
		waiting[coords] = []
		budget.enqueued("terrain", coords)
		queue.append(coords)
	waiting[coords].append(callback)

func poll(launch: bool = true) -> void:
	for coords in jobs.keys():
		var job: Job = jobs[coords]
		if not WorkerThreadPool.is_task_completed(job.task):
			continue
		WorkerThreadPool.wait_for_task_completion(job.task)
		budget.release(job.started_us)
		jobs.erase(coords)
		for index in job.coords.size():
			_publish(job.coords[index], job.chunks[index])
			if _closed: return
	if launch:
		dispatch()

func _publish(coords: Vector2i, chunk: WorldChunkData) -> void:
	completed += 1
	if chunk:
		cache[coords] = chunk
		order.erase(coords)
		order.append(coords)
		while order.size() > MAX_CACHED_CHUNKS:
			cache.erase(order.pop_front())
	var callbacks: Array = waiting[coords]
	waiting.erase(coords)
	pending -= callbacks.size()
	for callback: Callable in callbacks:
		callback.call(chunk)

func dispatch() -> void:
	if _closed:
		return
	# The first visible chunk builds the cold region and island caches.
	# Give it the first dispatch alone. Adjacent requests would immediately
	# block on the same build, and can share it as soon as it completes.
	var limit = 1 if completed == 0 else worker_budget
	while jobs.size() < limit and not queue.is_empty():
		if not budget.acquire("terrain"):
			break
		# Neighbours usually need under a millisecond once the shared island
		# is ready. Group a few consecutive requests instead of idling between
		# server ticks. Leave work for the other slots and preserve FIFO.
		var job = Job.new()
		var coords = queue[0]
		var slots = limit - jobs.size()
		var count = mini(BATCH_LIMIT, ceili(float(queue.size()) / slots)) if completed > 0 else 1
		for _i in count:
			var delta = (queue[0] - coords).abs()
			if maxi(delta.x, delta.y) > 2: break
			budget.started("terrain", queue[0])
			job.coords.append(queue.pop_front())
		job.seed_value = seed_value
		job.profile = profile.copy()
		job.content = content
		job.started_us = Time.get_ticks_usec()
		jobs[coords] = job
		# Godot allows only one background task on the two-thread local host.
		# These are requested chunks, already bounded by the generation budget.
		job.task = WorkerThreadPool.add_task(job.run, worker_budget > 1, "Server terrain %s" % coords)

func stats() -> Dictionary:
	var bytes = 0
	for chunk: WorldChunkData in cache.values():
		bytes += chunk.terrain.size() * 4 + chunk.elevation.size() * 4 + chunk.water_bodies.size() + chunk.settlement.size()
	return {"entries": cache.size(), "packed_bytes": bytes, "queued": queue.size(), "active": jobs.size(), "pending": pending, "completed": completed}

func shutdown() -> void:
	_closed = true
	for job: Job in jobs.values():
		WorkerThreadPool.wait_for_task_completion(job.task)
		budget.release(job.started_us)
	jobs.clear()
	budget.cancel("terrain")
	var callbacks = waiting.values()
	waiting.clear()
	queue.clear()
	cache.clear()
	order.clear()
	pending = 0
	for entries in callbacks:
		for callback: Callable in entries:
			callback.call(null)
