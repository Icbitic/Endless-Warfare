class_name TerrainService
extends RefCounted

const MAX_CACHED_REGIONS = 8
const MAX_PENDING = 256
var seed_value: int
var profile: TerrainGenerationProfile
var content = ContentCatalog.built_in()
var jobs: Dictionary = {}
var waiting: Dictionary = {}
var queue: Array[Vector2i] = []
var cache: Dictionary = {}
var order: Array[Vector2i] = []
var budget: GenerationBudget
var worker_budget = 2
var pending = 0
var _closed = false

func _init(seed_number: int, settings: TerrainGenerationProfile, workers: int = 2, shared_budget: GenerationBudget = null):
	seed_value = seed_number
	profile = settings
	worker_budget = clampi(workers, 1, 8)
	budget = shared_budget if shared_budget else GenerationBudget.new(worker_budget)

func request(coords: Vector2i, callback: Callable):
	if _closed:
		callback.call(null)
		return
	var region = ProceduralTerrain.region_at(coords * 32)
	if cache.has(region):
		order.erase(region)
		order.append(region)
		callback.call(cache[region].get(coords))
		return
	# Bound callers, not only unique regions: hundreds of clients can wait on
	# one region. Coalescing must not bypass admission control.
	if pending >= MAX_PENDING:
		callback.call(null)
		return
	pending += 1
	if not waiting.has(region):
		waiting[region] = []
		budget.enqueued("terrain", region)
		queue.append(region)
	waiting[region].append({"coords": coords, "callback": callback})

func _generate(region: Vector2i) -> Dictionary:
	return OceanTerrain.generate_region(region, seed_value, profile.copy(), content)

func poll(launch: bool = true):
	for region in jobs.keys():
		if not WorkerThreadPool.is_task_completed(jobs[region].task):
			continue
		WorkerThreadPool.wait_for_task_completion(jobs[region].task)
		var result: Dictionary = jobs[region].box.result
		budget.release(jobs[region].started_us)
		jobs.erase(region)
		if result.get("error") == OK:
			cache[region] = result.chunks
			order.erase(region)
			order.append(region)
			while order.size() > MAX_CACHED_REGIONS:
				cache.erase(order.pop_front())
		var callbacks: Array = waiting.get(region, [])
		waiting.erase(region)
		pending -= callbacks.size()
		for entry in callbacks:
			entry.callback.call(result.get("chunks", {}).get(entry.coords))
	if launch:
		dispatch()

func dispatch() -> void:
	if _closed:
		return
	while jobs.size() < worker_budget and not queue.is_empty():
		if not budget.acquire("terrain"):
			break
		var region = queue.pop_front()
		budget.started("terrain", region)
		var box = {"result": {}}
		var task = WorkerThreadPool.add_task(func(): box.result = _generate(region), false, "Server terrain %s" % region)
		jobs[region] = {"box": box, "task": task, "started_us": Time.get_ticks_usec()}

func shutdown():
	_closed = true
	for entry in jobs.values():
		WorkerThreadPool.wait_for_task_completion(entry.task)
		budget.release(entry.started_us)
	jobs.clear()
	budget.cancel("terrain")
	var callbacks = waiting.values()
	waiting.clear()
	queue.clear()
	cache.clear()
	order.clear()
	pending = 0
	for entries in callbacks:
		for entry in entries:
			entry.callback.call(null)
