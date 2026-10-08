class_name ModRuntime
extends RefCounted

var _session: WeakRef
var _config: ModConfiguration
var _world: WorldData
var _behaviors: Dictionary = {}
var _systems: Dictionary = {}
var _commands: Dictionary = {}
var _instances: Dictionary = {}
var _groups: Dictionary = {}
var _dirty: Dictionary = {}
var _systems_started: bool = false

func _init(session: GameSession, config: ModConfiguration) -> void:
	_session = weakref(session)
	_config = config
	for id in config.behaviors:
		_behaviors[id] = _create(config.behaviors[id])
		_groups[id] = {}
	for id in config.systems:
		_systems[id] = _create(config.systems[id])
	for id in config.commands:
		_commands[id] = _create(config.commands[id])

func _create(descriptor: Dictionary) -> Dictionary:
	return {"instance": descriptor.script.new(), "interval": descriptor.interval, "context": ModContext.new(_session.get_ref(), descriptor.owner)}

func bind_world(world: WorldData) -> void:
	if _world and _world.cells_changed.is_connected(_cells_changed):
		_world.cells_changed.disconnect(_cells_changed)
		_world.region_loaded.disconnect(_region_loaded)
		_world.region_unloaded.disconnect(_region_unloaded)
	_world = world
	_systems_started = false
	_instances.clear()
	_dirty.clear()
	for group in _groups.values():
		group.clear()
	_world.cells_changed.connect(_cells_changed)
	_world.region_loaded.connect(_region_loaded)
	_world.region_unloaded.connect(_region_unloaded)
	# Scan sparse overlays once. Scripted terrain is deliberately unsupported in v1.
	if not _behaviors.is_empty():
		for coords in world.chunks:
			for local in world.chunks[coords].objects:
				var position: Vector2i = coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)
				_dirty[position] = true
	_sync_instances()
	_start_systems()

func _start_systems() -> void:
	if not _systems_started and _world and _session.get_ref().is_authority():
		_systems_started = true
		for system in _systems.values():
			system.instance.world_ready(system.context)

func _cells_changed(positions: Array[Vector2i]) -> void:
	if _behaviors.is_empty():
		return
	for position in positions:
		_dirty[position] = true

func _region_loaded(coords: Vector2i) -> void:
	if _behaviors.is_empty():
		return
	for chunk_coords in _world.regions[coords].chunks:
		for local in _world.chunks[chunk_coords].objects:
			_dirty[chunk_coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)] = true

func _region_unloaded(coords: Vector2i) -> void:
	# Eviction suspends callbacks. It is not a gameplay removal, and persisted
	# instance state must still be available when the baseline returns.
	for key in _instances.keys():
		var record: Dictionary = _instances[key]
		if ProceduralTerrain.region_at(record.position) == coords:
			_groups[record.behavior].erase(key)
			_instances.erase(key)
	for position in _dirty.keys():
		if ProceduralTerrain.region_at(position) == coords:
			_dirty.erase(position)

func _sync_instances() -> void:
	var positions = _dirty.keys()
	positions.sort_custom(func(a: Vector2i, b: Vector2i): return a.y < b.y or (a.y == b.y and a.x < b.x))
	_dirty.clear()
	for position in positions:
		if not _world.is_area_loaded(Rect2i(position, Vector2i.ONE)):
			continue
		for layer in range(1, 6):
			var key = ModStateStore.thing_key(position, layer)
			var tile = _world.get_cell(position.x, position.y, layer)
			var behavior = _world.content.behavior_for(tile)
			var definition = _world.content.id_for(tile)
			var old: Dictionary = _instances.get(key, {})
			if old.get("definition", "") == definition:
				continue
			if not old.is_empty():
				_groups[old.behavior].erase(key)
				_instances.erase(key)
				if _session.get_ref().is_authority():
					var callback: Dictionary = _behaviors[old.behavior]
					callback.instance.removed(callback.context, old.duplicate(true))
					_world.mod_state.set_value("things", key, null)
			if behavior.is_empty() or not _behaviors.has(behavior):
				continue
			var record = {"position": position, "layer": layer, "definition": definition, "behavior": behavior}
			_instances[key] = record
			_groups[behavior][key] = record
			if _session.get_ref().is_authority() and _world.mod_state.get_value("things", key) == null:
				var callback: Dictionary = _behaviors[behavior]
				callback.instance.created(callback.context, record.duplicate(true))

func tick(tick_value: int) -> void:
	_sync_instances()
	for behavior_id in _behaviors:
		var behavior: Dictionary = _behaviors[behavior_id]
		if tick_value % behavior.interval == 0 and not _groups[behavior_id].is_empty():
			behavior.instance.tick(behavior.context, _groups[behavior_id].values().duplicate(true), tick_value)
	for system in _systems.values():
		if tick_value % system.interval == 0:
			system.instance.tick(system.context, tick_value)
	_sync_instances()

func synchronize() -> void:
	if _world:
		_sync_instances()
		_start_systems() # Also initializes a retained client world after disconnect.

func validate_command(command: Dictionary, actor: int) -> Error:
	var type = command.get("type", "")
	if not _commands.has(type) or command.size() != 2 or not command.get("payload") is Dictionary or not ModData.bounded_value(command.payload):
		return ERR_INVALID_PARAMETER
	var callback: Dictionary = _commands[type]
	return callback.instance.validate(callback.context, command.payload.duplicate(true), actor)

func execute_command(command: Dictionary, actor: int) -> Error:
	var error = validate_command(command, actor)
	if error != OK:
		return error
	var callback: Dictionary = _commands[command.type]
	return callback.instance.execute(callback.context, command.payload.duplicate(true), actor)

func interact(position: Vector2i, layer: int, actor: int) -> Error:
	_sync_instances()
	var record: Dictionary = _instances.get(ModStateStore.thing_key(position, layer), {})
	if record.is_empty():
		return ERR_DOES_NOT_EXIST
	var callback: Dictionary = _behaviors[record.behavior]
	return callback.instance.interact(callback.context, record.duplicate(true), actor)

func shutdown() -> void:
	if _world and _world.cells_changed.is_connected(_cells_changed):
		_world.cells_changed.disconnect(_cells_changed)
		_world.region_loaded.disconnect(_region_loaded)
		_world.region_unloaded.disconnect(_region_unloaded)
	if _systems_started:
		for system in _systems.values():
			system.instance.shutdown(system.context)
	_systems_started = false
	_world = null
