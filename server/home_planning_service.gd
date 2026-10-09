class_name HomePlanningService
extends RefCounted

# Home discovery includes regional elevation now. Coalesce bounded page jobs
# on workers; only publication and callbacks touch the gateway thread.
const MAX_PENDING = 256
const MAX_PAGES = 4
var seed_value: int
var profile: TerrainGenerationProfile
var worker_budget: int
var cache: Dictionary = {}
var recent: Array[int] = []
var jobs: Dictionary = {}
var waiting: Dictionary = {}
var queue: Array[int] = []
var pending = 0

func _init(seed_number: int, settings: TerrainGenerationProfile, workers: int = 1):
	seed_value = seed_number
	profile = settings.copy()
	worker_budget = clampi(workers, 1, 8)

func request(page: int, callback: Callable) -> void:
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
		queue.append(page)
	waiting[page].append(callback)
	pending += 1

func poll() -> void:
	for page in jobs.keys():
		var job: Dictionary = jobs[page]
		if not WorkerThreadPool.is_task_completed(job.task):
			continue
		WorkerThreadPool.wait_for_task_completion(job.task)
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
	while jobs.size() < worker_budget and not queue.is_empty():
		var page = queue.pop_front()
		var settings = profile.copy()
		var number = seed_value
		var box = {"result": []}
		var task = WorkerThreadPool.add_task(func(): box.result = DomainAtlas.new(number, settings).candidate_page(page),
			false, "Discover player islands page %d" % page)
		jobs[page] = {"task": task, "box": box}

func shutdown() -> void:
	for job in jobs.values():
		WorkerThreadPool.wait_for_task_completion(job.task)
	jobs.clear()
	waiting.clear()
	queue.clear()
