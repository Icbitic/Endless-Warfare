class_name HomePlanningService
extends RefCounted

# Home discovery includes regional elevation now. Coalesce bounded page jobs
# on workers; only publication and callbacks touch the gateway thread.
const MAX_PENDING = 256
const MAX_PAGES = 4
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

func request(page: int, callback: Callable) -> void:
	if _closed:
		callback.call(null)
		return
	if cache.has(page):
		recent.erase(page)
		recent.append(page)
		callback.call(cache[page])
		return
	if page < 0 or pending >= MAX_PENDING or waiting.size() >= MAX_PAGES and not waiting.has(page):
		callback.call(null)
		return
	if not waiting.has(page):
		waiting[page] = []
		budget.enqueued("homes", page)
		queue.append(page)
	waiting[page].append(callback)
	pending += 1

func poll(launch: bool = true) -> void:
	if _closed:
		return
	for page in jobs.keys():
		var job: Dictionary = jobs[page]
		if not WorkerThreadPool.is_task_completed(job.task):
			continue
		WorkerThreadPool.wait_for_task_completion(job.task)
		budget.release(job.started_us)
		jobs.erase(page)
		cache[page] = job.box.result
		recent.erase(page)
		recent.append(page)
		while recent.size() > MAX_PAGES:
			cache.erase(recent.pop_front())
		var callbacks: Array = waiting[page]
		waiting.erase(page)
		pending -= callbacks.size()
		for callback in callbacks:
			callback.call(cache[page])
	if launch:
		dispatch()

func dispatch() -> void:
	if _closed:
		return
	while jobs.size() < worker_budget and not queue.is_empty():
		if not budget.acquire("homes"):
			break
		var page = queue.pop_front()
		budget.started("homes", page)
		var settings = profile.copy()
		var number = seed_value
		var box = {"result": []}
		var task = WorkerThreadPool.add_task(func(): box.result = DomainAtlas.new(number, settings).candidate_page(page),
			false, "Discover player islands page %d" % page)
		jobs[page] = {"task": task, "box": box, "started_us": Time.get_ticks_usec()}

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
