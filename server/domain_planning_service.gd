class_name DomainPlanningService
extends RefCounted

# Only immutable geography is built on workers. Atlas caches and callbacks
# belong to the server thread, keeping sockets and host leases responsive.
const MAX_PENDING = 256
const MAX_ARCHIPELAGOS = 64

class Job extends RefCounted:
	var site: WorldRegionPlan
	var arch: Dictionary
	var code: int
	var phase: String
	var seed_value: int
	var profile: TerrainGenerationProfile
	var result: Dictionary
	var task: int
	var started_us: int
	var _mutex = Mutex.new()
	var _cancelled = false

	func cancel() -> void:
		_mutex.lock()
		_cancelled = true
		_mutex.unlock()

	func cancelled() -> bool:
		_mutex.lock()
		var stopped = _cancelled
		_mutex.unlock()
		return stopped

	func run() -> void:
		match phase:
			"discovery": result = WorldRegions.materialize(site, seed_value, profile)
			"coast": result = DomainPartition.coastal_claims(arch, code, seed_value, profile)
			"partition": result = DomainPartition.create(arch, seed_value, profile, cancelled)

var atlas: DomainAtlas
var budget: GenerationBudget
var worker_budget: int
var jobs: Dictionary = {}
var waiting: Dictionary = {}
var queue: Array[Dictionary] = []
var pending = 0
var _closed = false

func _init(source: DomainAtlas, workers: int = 1, shared_budget: GenerationBudget = null):
	atlas = source
	worker_budget = clampi(workers, 1, 8)
	budget = shared_budget if shared_budget else GenerationBudget.new(worker_budget)

# False means the caller can read ownership immediately.
# True means the callback owns completion, including bounded-queue rejection.
func prepare(coords: Vector2i, callback: Callable, alive: Callable = Callable()) -> bool:
	if _closed:
		callback.call(false)
		return true
	var candidates = []
	var missing = []
	for site in atlas.ownership_sites(coords):
		var arch = atlas.cached_archipelago(site)
		if not arch.is_empty():
			candidates.append(arch)
		if atlas.cached_partition(site.address).is_empty():
			missing.append({"site": site, "arch": arch})
	# Never put a speculative shelf plan ahead of the next destination.
	if not atlas.known_domain(coords, candidates).is_empty():
		return false
	if missing.is_empty():
		return false
	if pending >= MAX_PENDING:
		callback.call(false)
		return true
	pending += 1
	var request = {"remaining": missing.size(), "ok": true}
	for entry in missing:
		_request(entry, func(ok):
			request.ok = request.ok and ok
			request.remaining -= 1
			if request.remaining == 0:
				pending -= 1
				callback.call(request.ok), coords, alive)
	return true

func _request(entry: Dictionary, callback: Callable, coords: Vector2i, alive: Callable) -> void:
	var address: Vector2i = entry.site.address
	if not waiting.has(address):
		if waiting.size() >= MAX_ARCHIPELAGOS:
			callback.call(false)
			return
		waiting[address] = []
		budget.enqueued("domains", address)
		queue.append(entry)
	waiting[address].append({"callback": callback, "coords": coords, "alive": alive})

func poll(launch: bool = true) -> void:
	if _closed:
		return
	_prune()
	for address in jobs.keys():
		var job: Job = jobs[address]
		if not WorkerThreadPool.is_task_completed(job.task):
			continue
		WorkerThreadPool.wait_for_task_completion(job.task)
		budget.release(job.started_us)
		jobs.erase(address)
		var result = job.result
		if job.cancelled():
			# A fresh request may have arrived while this worker was exiting.
			_resume(job, waiting[address])
			continue
		if job.phase == "coast" or (job.phase == "discovery" and not result.is_empty()):
			if job.phase == "discovery":
				job.arch = result
				atlas.cache_archipelago(address, job.arch)
			else:
				atlas.cache_coast(job.arch, job.code, result)
			var remaining = []
			for entry in waiting[address]:
				if not atlas.known_domain(entry.coords, [job.arch]).is_empty():
					entry.callback.call(true)
				else:
					remaining.append(entry)
			_resume(job, remaining)
			continue
		if not result.is_empty():
			atlas.cache_geography(address, job.arch, result)
		var callbacks: Array = waiting[address]
		waiting.erase(address)
		for entry in callbacks:
			entry.callback.call(not result.is_empty())
	if launch:
		dispatch()

func _resume(job: Job, remaining: Array) -> void:
	var address = job.site.address
	if remaining.is_empty():
		waiting.erase(address)
		return
	waiting[address] = remaining
	budget.enqueued("domains", address)
	queue.append({"site": job.site, "arch": job.arch})

func _prune() -> void:
	var cancelled: Array[Callable] = []
	for address in waiting.keys():
		var retained = []
		for entry in waiting[address]:
			if entry.alive.is_valid() and not entry.alive.call():
				cancelled.append(entry.callback)
			else:
				retained.append(entry)
		waiting[address] = retained
		if not retained.is_empty(): continue
		if not jobs.has(address):
			waiting.erase(address)
			budget.drop("domains", address)
		elif jobs[address].phase == "partition":
			# A shelf survey can visit hundreds of landforms. Stop between
			# islands as soon as the last live subscriber leaves.
			jobs[address].cancel()
	queue = queue.filter(func(entry): return waiting.has(entry.site.address))
	for callback in cancelled:
		callback.call(false)

func dispatch() -> void:
	if _closed:
		return
	while jobs.size() < worker_budget and not queue.is_empty():
		if not budget.acquire("domains"):
			break
		var entry = queue.pop_front()
		budget.started("domains", entry.site.address)
		var job = Job.new()
		job.site = entry.site
		job.arch = entry.arch
		job.profile = atlas.profile.copy()
		job.seed_value = atlas.seed_value
		if not job.arch.is_empty():
			for request in waiting[job.site.address]:
				job.code = atlas.coast_candidate(job.arch, request.coords)
				if job.code: break
		job.phase = "discovery" if job.arch.is_empty() else ("coast" if job.code else "partition")
		job.started_us = Time.get_ticks_usec()
		job.task = WorkerThreadPool.add_task(job.run, false, "Domain %s %s" % [job.phase, job.site.id])
		jobs[job.site.address] = job

func shutdown() -> void:
	_closed = true
	var callbacks = waiting.values()
	for job in jobs.values(): job.cancel()
	for job in jobs.values():
		WorkerThreadPool.wait_for_task_completion(job.task)
		budget.release(job.started_us)
	jobs.clear()
	budget.cancel("domains")
	waiting.clear()
	queue.clear()
	for entries in callbacks:
		for entry in entries:
			entry.callback.call(false)
	pending = 0
