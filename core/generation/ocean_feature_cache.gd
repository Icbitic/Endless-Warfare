class_name OceanFeatureCache
extends RefCounted

# Shared immutable feature baselines; generation happens outside the lock.
# Regions copy the data. Gameplay edits and region residency have other owners.
const CAPACITY_CELLS = 1500000
static var _features: Dictionary = {}
static var _recent: Array[String] = []
static var _cached_cells: int = 0
static var _mutex = Mutex.new()

static func clear_cache() -> void:
	_mutex.lock()
	_features.clear()
	_recent.clear()
	_cached_cells = 0
	_mutex.unlock()

static func find(key: String) -> Dictionary:
	_mutex.lock()
	var feature: Dictionary = _features.get(key, {})
	if not feature.is_empty():
		_recent.erase(key)
		_recent.append(key)
	_mutex.unlock()
	return feature

static func store(key: String, feature: Dictionary) -> void:
	var cells: int = feature.heights.size()
	_mutex.lock()
	if not _features.has(key) and cells <= CAPACITY_CELLS:
		while _cached_cells + cells > CAPACITY_CELLS and not _recent.is_empty():
			var oldest = _recent.pop_front()
			_cached_cells -= _features[oldest].heights.size()
			_features.erase(oldest)
		_features[key] = feature
		_recent.append(key)
		_cached_cells += cells
	_mutex.unlock()

static func stats() -> Dictionary:
	_mutex.lock()
	var result = {"cells": _cached_cells, "features": _features.size(), "capacity": CAPACITY_CELLS}
	_mutex.unlock()
	return result
