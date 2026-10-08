extends SceneTree

# Test-only interception at real transaction boundaries. Production code has no
# environment-controlled kill switches or artificial sleeps.
class InterruptedStore extends SaveDatabase:
	var stage: String
	var marker: String
	var pending_checkpoint = false
	var committed_checkpoint = false
	func _query(statement: String, bindings: Array = []) -> bool:
		if statement.begins_with("INSERT INTO checkpoints"):
			pending_checkpoint = true
		if pending_checkpoint and ((stage == "before_commit" and statement == "COMMIT") or (stage == "after_chunks" and statement.begins_with("UPDATE checkpoints SET manifest"))):
			stop_at_boundary()
		if committed_checkpoint and stage == "before_backup" and statement == "BEGIN IMMEDIATE":
			stop_at_boundary()
		var success = super._query(statement, bindings)
		if success and pending_checkpoint and statement == "COMMIT":
			committed_checkpoint = true
			if stage == "after_commit":
				stop_at_boundary()
		return success
	func stop_at_boundary():
		var file = FileAccess.open(marker, FileAccess.WRITE)
		file.store_string(stage)
		file.close()
		while true:
			OS.delay_msec(10)

func _initialize():
	call_deferred("_run")

func _run():
	var args = OS.get_cmdline_user_args()
	var mode = args[0]
	var directory = args[1]
	if mode == "seed":
		var world = WorldData.new(65, 17)
		world.set_cell(1, 1, 0, WorldTypes.Tile.LAND)
		world.set_cell(64, 64, 0, WorldTypes.Tile.LAND)
		var store = SaveDatabase.new()
		var result = store.write(directory, SaveCapture.new().capture(world, {}, 1, true), {})
		respond(result)
		return
	var loaded = SaveService.load_game(directory)
	if loaded.error != OK:
		respond(loaded)
		return
	if mode == "read":
		respond(loaded)
		return
	var tick = int(args[2])
	var world: WorldData = loaded.world
	world.set_cell(2, 3, 0, WorldTypes.Tile.LAND)
	var store = InterruptedStore.new()
	if mode == "interrupt":
		store.stage = args[3]
		store.marker = args[4]
	elif mode == "contender":
		var marker = FileAccess.open(args[3], FileAccess.WRITE)
		marker.store_string(JSON.stringify(loaded.token))
		marker.close()
		var deadline = Time.get_ticks_msec() + 15000
		while not FileAccess.file_exists(args[4]) and Time.get_ticks_msec() < deadline:
			OS.delay_msec(10)
		if not FileAccess.file_exists(args[4]):
			respond(SaveService.failure(ERR_TIMEOUT, "Contender barrier timed out"))
			return
	var result = store.write(directory, SaveCapture.new().capture(world, {}, tick, true), loaded.token)
	respond(result)

func respond(result: Dictionary):
	var output = {"error": result.error, "tick": result.get("tick", -1), "checkpoint": result.get("checkpoint", -1), "recovered": result.get("recovered", false), "message": result.get("message", "")}
	if result.error == OK and result.has("world"):
		output.edited_cell = result.world.get_cell(2, 3, 0)
	output.expected_conflict = result.error in [ERR_ALREADY_IN_USE, ERR_BUSY]
	print("PERSISTENCE_PEER: ", JSON.stringify(output))
	quit(0 if result.error == OK or output.expected_conflict else 1)
