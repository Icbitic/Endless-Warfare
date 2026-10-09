class_name GenerationCache
extends RefCounted

# A bounded process-local cache of completed baselines. Concurrent misses for
# the same key share one computation. Builders run on their caller's worker,
# outside the mutex; they must return a result even on failure.
var _capacity: int
var _cost: Callable
var _entries: Dictionary = {}
var _recent: Array[String] = []
var _building: Dictionary = {}
var _used = 0
var _epoch = 0
var _builds = 0
var _hits = 0
var _coalesced = 0
var _mutex = Mutex.new()

func _init(capacity: int, cost: Callable):
	_capacity = capacity
	_cost = cost

func find(key: String) -> Variant:
	_mutex.lock()
	var entry: Dictionary = _entries.get(key, {})
	if not entry.is_empty():
		_touch(key)
		_hits += 1
	_mutex.unlock()
	return entry.get("value")

func get_or_build(key: String, builder: Callable) -> Variant:
	_mutex.lock()
	if _entries.has(key):
		var value: Variant = _entries[key].value
		_touch(key)
		_hits += 1
		_mutex.unlock()
		return value
	if _building.has(key):
		var existing: Dictionary = _building[key]
		existing.waiters += 1
		_coalesced += 1
		_mutex.unlock()
		existing.ready.wait()
		return existing.value
	var flight = {"ready": Semaphore.new(), "waiters": 0, "value": null, "epoch": _epoch}
	_building[key] = flight
	_builds += 1
	_mutex.unlock()
	var value: Variant = builder.call()
	var weight = maxi(1, int(_cost.call(value))) if value != null else 0
	_mutex.lock()
	if value != null and flight.epoch == _epoch and weight <= _capacity:
		while _used + weight > _capacity and not _recent.is_empty():
			var oldest = _recent.pop_front()
			_used -= _entries[oldest].weight
			_entries.erase(oldest)
		_entries[key] = {"value": value, "weight": weight}
		_recent.append(key)
		_used += weight
	flight.value = value
	_building.erase(key)
	for _waiter in range(flight.waiters):
		flight.ready.post()
	_mutex.unlock()
	return value

func clear() -> void:
	_mutex.lock()
	_epoch += 1
	_entries.clear()
	_recent.clear()
	_used = 0
	_builds = 0
	_hits = 0
	_coalesced = 0
	_mutex.unlock()

func stats() -> Dictionary:
	_mutex.lock()
	var result = {"used": _used, "capacity": _capacity, "entries": _entries.size(), "in_flight": _building.size(),
		"builds": _builds, "hits": _hits, "coalesced": _coalesced}
	_mutex.unlock()
	return result

func _touch(key: String) -> void:
	_recent.erase(key)
	_recent.append(key)

static func freeze(value: Variant) -> void:
	# Containers are protected recursively. Packed buffers remain read-only by
	# contract; mutable callers must duplicate them. Never cache mutable Objects.
	if value is Dictionary:
		for item in value.values():
			freeze(item)
		value.make_read_only()
	elif value is Array:
		for item in value:
			freeze(item)
		value.make_read_only()
