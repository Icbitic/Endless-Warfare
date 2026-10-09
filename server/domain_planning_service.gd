class_name DomainPlanningService
extends RefCounted

# Only immutable geography is built on workers. Atlas caches and callbacks
# belong to the server thread, keeping sockets and host leases responsive.
const MAX_PENDING = 256
const MAX_ARCHIPELAGOS = 64
var atlas: DomainAtlas
var worker_budget: int
var jobs: Dictionary = {}
var waiting: Dictionary = {}
var queue: Array[Dictionary] = []
var pending = 0

func _init(source: DomainAtlas, workers: int = 1):
	atlas = source
	worker_budget = clampi(workers, 1, 8)

# False means the caller can read ownership immediately.
# True means the callback owns completion, including bounded-queue rejection.
func prepare(coords: Vector2i, callback: Callable) -> bool:
	var candidates = []
	var missing = []
	for site in atlas.ownership_sites(coords):
		var arch = atlas.cached_archipelago(site)
		if not arch.is_empty():
			candidates.append(arch)
		if atlas.cached_partition(site.address).is_empty():
			missing.append({"site": site, "arch": arch})
	if not DomainAtlas.reserved_domain(coords, candidates).is_empty():
		# Serve known island footprints immediately and warm their water plan in
		# the background. First terrain and home commands need no global wait.
		for entry in missing:
			if not waiting.has(entry.site.address):
				_request(entry, func(_ok): pass)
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
				callback.call(request.ok), coords)
	return true

func _request(entry: Dictionary, callback: Callable, coords: Variant = null) -> void:
	var address: Vector2i = entry.site.address
	if not waiting.has(address):
		if waiting.size() >= MAX_ARCHIPELAGOS:
			callback.call(false)
			return
		waiting[address] = []
		queue.append(entry)
	waiting[address].append({"callback": callback, "coords": coords})

func poll() -> void:
	for address in jobs.keys():
		var job: Dictionary = jobs[address]
		if not WorkerThreadPool.is_task_completed(job.task):
			continue
		WorkerThreadPool.wait_for_task_completion(job.task)
		jobs.erase(address)
		var result: Dictionary = job.box.result
		if job.phase == "discovery" and not result.is_empty():
			atlas.cache_archipelago(address, result)
			var remaining = []
			for entry in waiting[address]:
				if entry.coords != null and not DomainAtlas.reserved_domain(entry.coords, [result]).is_empty():
					entry.callback.call(true)
				else:
					remaining.append(entry)
			waiting[address] = remaining
			queue.append({"site": job.site, "arch": result})
			continue
		if not result.is_empty():
			atlas.cache_geography(address, job.box.arch, result)
		var callbacks: Array = waiting[address]
		waiting.erase(address)
		for entry in callbacks:
			entry.callback.call(not result.is_empty())
	while jobs.size() < worker_budget and not queue.is_empty():
		var entry = queue.pop_front()
		var site: WorldRegionPlan = entry.site
		var arch: Dictionary = entry.arch
		var profile = atlas.profile.copy()
		var seed_value = atlas.seed_value
		var discovery = arch.is_empty()
		var box = {"result": {}, "arch": arch}
		var task = WorkerThreadPool.add_task(func():
			box.result = WorldRegions.materialize(site, seed_value, profile) if discovery else DomainPartition.create(arch, seed_value, profile),
			false, "Discover geography %s" % site.id if discovery else "Plan island domains %s" % site.id)
		jobs[site.address] = {"task": task, "box": box, "site": site, "phase": "discovery" if discovery else "partition"}

func shutdown() -> void:
	for job in jobs.values():
		WorkerThreadPool.wait_for_task_completion(job.task)
	jobs.clear()
	waiting.clear()
	queue.clear()
	pending = 0
