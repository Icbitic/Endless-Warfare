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
var _packed_bytes = 0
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
	var bytes = packed_bytes(value)
	_mutex.lock()
	if value != null and flight.epoch == _epoch and weight <= _capacity:
		while _used + weight > _capacity and not _recent.is_empty():
			var oldest = _recent.pop_front()
			_used -= _entries[oldest].weight
			_packed_bytes -= _entries[oldest].bytes
			_entries.erase(oldest)
		_entries[key] = {"value": value, "weight": weight, "bytes": bytes}
		_recent.append(key)
		_used += weight
		_packed_bytes += bytes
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
	_packed_bytes = 0
	_builds = 0
	_hits = 0
	_coalesced = 0
	_mutex.unlock()

func stats() -> Dictionary:
	_mutex.lock()
	var result = {"packed_bytes": _packed_bytes, "used": _used, "capacity": _capacity, "entries": _entries.size(), "in_flight": _building.size(),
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

# Logical packed-buffer payload bytes; shared buffers may count more than once.
# Container and allocator overhead is excluded.
static func packed_bytes(value: Variant) -> int:
	if value is Dictionary or value is Array:
		var bytes = 0
		for item in value.values() if value is Dictionary else value:
			bytes += packed_bytes(item)
		return bytes
	if value is PackedByteArray:
		return value.size()
	if value is PackedInt32Array or value is PackedFloat32Array:
		return value.size() * 4
	if value is PackedInt64Array or value is PackedFloat64Array or value is PackedVector2Array:
		return value.size() * 8
	if value is PackedVector3Array:
		return value.size() * 12
	if value is PackedColorArray or value is PackedVector4Array:
		return value.size() * 16
	return 0
