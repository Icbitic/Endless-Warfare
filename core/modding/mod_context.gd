class_name ModContext
extends RefCounted

# Public v1 facade. It avoids scene paths and keeps all instance state serializable.
# This is an API boundary, not a security sandbox for trusted GDScript.
var _session: WeakRef
var owner: String

func _init(session: GameSession, mod_id: String) -> void:
	_session = weakref(session)
	owner = mod_id

func is_authority() -> bool:
	var session = _session.get_ref()
	return session != null and session.is_authority()

func resolve(id: String) -> int:
	var session = _session.get_ref()
	return session.content.resolve(id) if session else -1

func definition(id: String) -> Dictionary:
	var session = _session.get_ref()
	return session.content.definition(resolve(id)) if session else {}

func get_cell(position: Vector2i, layer: int) -> String:
	var session = _session.get_ref()
	return session.content.id_for(session.world.get_cell(position.x, position.y, layer)) if session and session.world else ""

func contains(position: Vector2i) -> bool:
	var session = _session.get_ref()
	return session and session.world and session.world.contains(position)

func place_tile(position: Vector2i, id: String) -> Error:
	var session = _session.get_ref()
	if not is_authority() or not session.world:
		return ERR_UNAUTHORIZED
	return WorldCommands.place_tile(session.world, position, resolve(id))

func request_command(id: String, payload: Dictionary) -> Error:
	var session = _session.get_ref()
	return session.request_command({"type": id, "payload": payload}) if session else ERR_UNAVAILABLE

func get_state(key: String, fallback: Variant = null) -> Variant:
	var session = _session.get_ref()
	return session.world.mod_state.get_value("systems", owner + ":" + key, fallback) if session and session.world else fallback

func set_state(key: String, value: Variant) -> Error:
	var session = _session.get_ref()
	if not is_authority() or not session.world or not ModData.identifier(key):
		return ERR_UNAUTHORIZED
	return session.world.mod_state.set_value("systems", owner + ":" + key, value)

func get_thing_state(instance: Dictionary) -> Dictionary:
	var session = _session.get_ref()
	if not session or not session.world:
		return {}
	var record = session.world.mod_state.get_value("things", ModStateStore.thing_key(instance.position, instance.layer), {})
	return record.get("state", {}) if record.get("definition") == instance.definition else {}

func set_thing_state(instance: Dictionary, state: Dictionary) -> Error:
	var session = _session.get_ref()
	if not is_authority() or not session.world:
		return ERR_UNAUTHORIZED
	var tile = session.world.get_cell(instance.position.x, instance.position.y, instance.layer)
	if session.content.id_for(tile) != instance.definition or not session.content.behavior_for(tile).begins_with(owner + ":"):
		return ERR_UNAUTHORIZED
	var retained = session.world.retain_cell(instance.position, instance.layer)
	if retained != OK:
		return retained
	return session.world.mod_state.set_value("things", ModStateStore.thing_key(instance.position, instance.layer), {"definition": instance.definition, "state": state})

func seeded_random(salt: String, tick: int) -> RandomNumberGenerator:
	var session = _session.get_ref()
	var rng = RandomNumberGenerator.new()
	var seed_value = session.world.world_seed if session and session.world else 0
	# An explicit seed/namespace/tick makes callback scheduling reproducible.
	rng.seed = ("%d:%s:%d:%s" % [seed_value, owner, tick, salt]).sha256_text().substr(0, 15).hex_to_int()
	return rng
