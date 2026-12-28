class_name GenerationBudget
extends RefCounted

# Admission is owned by the main thread. No worker blocks waiting for another
# worker, and all generation services share the same cap and FIFO turn queue.
var capacity: int
var active = 0
var peak = 0
var _turns: Array[String] = []
var _completed = 0
var _sum_us = 0
var _max_us = 0
var _queued: Dictionary = {}
var _queue_sum_us = 0
var _queue_max_us = 0

func _init(workers: int = 1, simulation_workers: int = 1):
	capacity = clampi(workers, 1, maxi(1, OS.get_processor_count() - simulation_workers))

func enqueued(owner: String, key: Variant):
	_queued[owner + ":" + str(key)] = Time.get_ticks_usec()

func started(owner: String, key: Variant):
	var id = owner + ":" + str(key)
	var elapsed = Time.get_ticks_usec() - int(_queued.get(id, Time.get_ticks_usec()))
	_queued.erase(id)
	_queue_sum_us += elapsed
	_queue_max_us = maxi(_queue_max_us, elapsed)

func acquire(owner: String) -> bool:
	if not _turns.has(owner):
		_turns.append(owner)
	if active >= capacity or _turns[0] != owner:
		return false
	_turns.pop_front()
	active += 1
	peak = maxi(peak, active)
	return true

func release(started_us: int):
	assert(active > 0)
	active -= 1
	var elapsed = Time.get_ticks_usec() - started_us
	_completed += 1
	_sum_us += elapsed
	_max_us = maxi(_max_us, elapsed)

func drop(owner: String, key: Variant) -> void:
	_queued.erase(owner + ":" + str(key))
	for id in _queued:
		if id.begins_with(owner + ":"):
			return
	_turns.erase(owner)

func cancel(owner: String):
	_turns.erase(owner)
	for key in _queued.keys():
		if key.begins_with(owner + ":"):
			_queued.erase(key)

func stats() -> Dictionary:
	var oldest_us = 0
	for queued_us in _queued.values():
		oldest_us = maxi(oldest_us, Time.get_ticks_usec() - queued_us)
	return {"capacity": capacity, "active": active, "peak": peak, "waiting_services": _turns.size(),
		"queued": _queued.size(), "oldest_queue_us": oldest_us, "queue_sum_us": _queue_sum_us, "queue_max_us": _queue_max_us,
		"completed": _completed, "sum_us": _sum_us, "max_us": _max_us}
