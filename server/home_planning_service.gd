class_name HomePlanningService
extends RefCounted

# Home discovery includes regional elevation now. Coalesce bounded region jobs
# on workers; only publication and callbacks touch the gateway thread.
const MAX_PENDING = 256
const MAX_REGIONS = 4
var seed_value: int
var profile: TerrainGenerationProfile
var budget: GenerationBudget
var worker_budget: int
var cache: Dictionary = {}
var recent: Array[int] = []
var jobs: Dictionary = {}
var waiting: Dictionary = {}
var queue: Array[int] = []
var pending = 0
var _closed = false

func _init(seed_number: int, settings: TerrainGenerationProfile, workers: int = 1, shared_budget: GenerationBudget = null):
	seed_value = seed_number
	profile = settings.copy()
	worker_budget = clampi(workers, 1, 8)
	budget = shared_budget if shared_budget else GenerationBudget.new(worker_budget)

func request(region: int, callback: Callable) -> void:
	if _closed or region < 0 or region >= DomainAtlas.HOME_REGION_COUNT:
		callback.call(null)
		return
	if cache.has(region):
		recent.erase(region)
		recent.append(region)
		callback.call(cache[region])
		return
	if pending >= MAX_PENDING or waiting.size() >= MAX_REGIONS and not waiting.has(region):
		callback.call(null)
		return
	if not waiting.has(region):
		waiting[region] = []
		budget.enqueued("homes", region)
		queue.append(region)
	waiting[region].append(callback)
	pending += 1

func poll(launch: bool = true) -> void:
	if _closed:
		return
	for region in jobs.keys():
		var job: Dictionary = jobs[region]
		if not WorkerThreadPool.is_task_completed(job.task):
			continue
		WorkerThreadPool.wait_for_task_completion(job.task)
		budget.release(job.started_us)
		jobs.erase(region)
		cache[region] = job.box.result
		recent.erase(region)
		recent.append(region)
		while recent.size() > MAX_REGIONS:
			cache.erase(recent.pop_front())
		var callbacks: Array = waiting[region]
		waiting.erase(region)
		pending -= callbacks.size()
		for callback in callbacks:
			callback.call(cache[region])
	if launch:
		dispatch()

func dispatch() -> void:
	if _closed:
		return
	while jobs.size() < worker_budget and not queue.is_empty():
		if not budget.acquire("homes"):
			break
		var region = queue.pop_front()
		budget.started("homes", region)
		var settings = profile.copy()
		var number = seed_value
		var box = {"result": []}
		var task = WorkerThreadPool.add_task(func(): box.result = DomainAtlas.new(number, settings).candidate_region(region),
			false, "Discover player islands region %d" % region)
		jobs[region] = {"task": task, "box": box, "started_us": Time.get_ticks_usec()}

func shutdown() -> void:
	_closed = true
	var callbacks = waiting.values()
	for job in jobs.values():
		WorkerThreadPool.wait_for_task_completion(job.task)
		budget.release(job.started_us)
	jobs.clear()
	budget.cancel("homes")
	waiting.clear()
	queue.clear()
	cache.clear()
	recent.clear()
	pending = 0
	for entries in callbacks:
		for callback in entries:
			callback.call(null)
