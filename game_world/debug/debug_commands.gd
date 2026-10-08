extends Node

# Optional developer interface; no world system depends on the console.
var game
var _listed_islands: Array = []
var _listed_world: int = 0
var _names: Array[String] = []

func bind_game(value):
	game = value
	_register("savegame", "_save", "Save the host world.")
	_register("saveas", "_save_as", "Save into a new user:// directory and use it for this session.", [["directory", TYPE_STRING]])
	_register("loadgame", "_load", "Load a validated host save.")
	_register("newworld", "_new_world", "Host: replace the current world with a new map.", [["size", TYPE_INT], ["seed", TYPE_INT]])
	_register("newocean", "_new_ocean", "Host: generate an unbounded ocean with home islands.", [["seed", TYPE_INT]])
	_register("home", "_home", "Move the camera to your home island.")
	_register("depth", "_depth", "Show baseline elevation and depth at a world cell.", [["x", TYPE_INT], ["y", TYPE_INT]])
	_register("updatemap", "_refresh", "Refresh visible chunks.")
	_register("penu", "_pen_up", "Stop painting terrain.")
	_register("pend", "_pen_down", "Start painting terrain.")
	_register("pent", "_pen_tile", "Select a stable tile ID.", [["tile", TYPE_INT]])
	_register("setc", "_set_cell", "Place a tile through the host.", [["x", TYPE_INT], ["y", TYPE_INT], ["layer", TYPE_INT], ["tile", TYPE_INT]])
	_register("setdef", "_set_definition", "Place content using its namespaced ID.", [["x", TYPE_INT], ["y", TYPE_INT], ["id", TYPE_STRING]])
	_register("interact", "_interact", "Interact with a scripted thing through the host.", [["x", TYPE_INT], ["y", TYPE_INT], ["layer", TYPE_INT]])
	_register("modcmd", "_mod_command", "Send a registered mod command with a quoted JSON payload.", [["type", TYPE_STRING], ["payload", TYPE_STRING]])
	for entry in [["sett", "_terrain"], ["setpa", "_path"], ["setfl", "_floor"], ["setfe", "_fence"], ["setw", "_wall"], ["setpl", "_plant"]]:
		_register(entry[0], entry[1], "Place a tile through the host.", [["x", TYPE_INT], ["y", TYPE_INT], ["tile", TYPE_INT]])
	_register("host", "_host", "Host a cooperative session (UDP port).", [["port", TYPE_INT]])
	_register("join", "_join", "Join a host by address and port.", [["address", TYPE_STRING], ["port", TYPE_INT]])
	_register("disconnect", "_disconnect", "Leave co-op and retain the local snapshot.")
	_register("pauseworld", "_pause", "Host: pause or resume the simulation.", [["paused", TYPE_BOOL]])
	_register("worldstats", "_stats", "Show world and streaming statistics.")
	_register("islands", "_islands", "List geographic island groups grouped by archipelago, with camera coordinates.")
	_register("tpisland", "_island", "Move the camera to an island group.", [["id", TYPE_INT]])
	_register("listmods", "_listmods", "List loaded mods.")
	_register("osinfo", "_osinfo", "Show engine and OS information.")
	_register("listmapping", "_mapping", "List stable tile IDs.")
	_register("tp", "_teleport", "Move camera to a world cell.", [["x", TYPE_INT], ["y", TYPE_INT]])
	_register("tpd", "_destination", "Move camera to mid.", [["name", TYPE_STRING]])
	game.session.command_finished.connect(_command_finished)

func _register(command: String, method: String, description: String, args: Array = []):
	Console.register_command(command, Callable(self, method), description, args)
	_names.append(command)

func _exit_tree():
	for command in _names:
		Console.remove_command(command)

func _report(error):
	Console.write_line("OK" if error == OK else "Error " + str(error))

func _save():
	_report(await game.save_game_async())

func _save_as(directory: String):
	_report(await game.save_as(directory))

func _load():
	_report(await game.load_game_async())

func _new_world(size: int, seed_value: int):
	if game._busy or game._closing:
		_report(ERR_BUSY)
		return
	game._busy = true
	var error = await game.session.new_world(size, seed_value)
	game._busy = false
	_report(error)

func _new_ocean(seed_value: int) -> void:
	await _new_world(0, seed_value)

func _home() -> void:
	game.camera.center_on_world()

func _depth(x: int, y: int) -> void:
	var world: WorldData = game.session.world
	if not world or not world.is_area_loaded(Rect2i(x, y, 1, 1)):
		Console.write_line("This terrain is not loaded.")
		return
	var height = world.elevation_at(Vector2i(x, y))
	Console.write_line("Elevation %.1f; water depth %.1f" % [height, maxf(0.0, -height)])

func _refresh():
	game.map.renderer.refresh()

func _pen_up():
	game.map.is_pen_down = false

func _pen_down():
	game.map.is_pen_down = true

func _pen_tile(tile):
	if game.session.content.is_valid(tile):
		game.map.pen_tile = tile
		Console.write_line(game.session.content.name_for(tile))

func _set_cell(x, y, layer, tile):
	if game.session.content.layer_for(tile) != layer:
		_report(ERR_INVALID_PARAMETER)
		return
	_report(game.map.set_cell(x, y, tile))

func _set_definition(x: int, y: int, id: String) -> void:
	_report(game.map.set_cell(x, y, game.session.content.resolve(id)))

func _interact(x: int, y: int, layer: int) -> void:
	_report(game.session.request_command({"type": "interact", "position": [x, y], "layer": layer}))

func _mod_command(type: String, payload: String) -> void:
	var data: Variant = JSON.parse_string(payload)
	if not data is Dictionary:
		_report(ERR_INVALID_PARAMETER)
		return
	_report(game.session.request_command({"type": type, "payload": data}))

func _terrain(x, y, tile):
	_set_cell(x, y, WorldTypes.Layer.TERRAIN, tile)
func _path(x, y, tile):
	_set_cell(x, y, WorldTypes.Layer.PATH, tile)
func _floor(x, y, tile):
	_set_cell(x, y, WorldTypes.Layer.FLOOR, tile)
func _fence(x, y, tile):
	_set_cell(x, y, WorldTypes.Layer.FENCE, tile)
func _wall(x, y, tile):
	_set_cell(x, y, WorldTypes.Layer.WALL, tile)
func _plant(x, y, tile):
	_set_cell(x, y, WorldTypes.Layer.PLANT, tile)

func _host(port):
	_report(game.session.network.host(port))
func _join(address, port):
	_report(game.session.network.join_game(address, port))
func _disconnect():
	game.session.network.disconnect_game()
func _pause(value):
	_report(game.session.request_command({"type": "pause", "paused": value}))
func _stats():
	if game.session.world:
		var world = game.session.world
		Console.write_line("World: %s; seed: %s; generator: %s; data chunks: %s; active view chunks: %s; visible plants: %s; tick: %s" % ["open ocean" if world.is_ocean() else "%d cells per side" % world.map_size, world.world_seed, world.generation_info.get("version", "legacy"), world.chunks.size(), game.map.renderer.active_chunks.size(), game.map.renderer.visible_plant_count(), game.session.tick])
		if world.is_ocean():
			Console.write_line("Home islands: %d; focus: %s; resident regions: %d" % [world.claims.homes.size(), game.camera.focus_cell(), world.regions.size()])
func _listmods():
	Console.write_line(game.mod_manager.list_mods())

func _island_sites() -> Array:
	var world: WorldData = game.session.world
	if world.is_ocean():
		var result = []
		var cell: Vector2i = game.camera.focus_cell()
		for arch in OceanAtlas.query(Rect2i(cell - Vector2i.ONE * 12000, Vector2i.ONE * 24000), world.world_seed, world.generation_info.profile.ocean_density, world.generation_info.profile.get("ocean_island_scale", 1.0), world.generation_info.profile.get("ocean_cluster_layout", 0)):
			result.append_array(arch.islands)
		result.sort_custom(func(a, b): return Vector2(a.center - cell).length_squared() < Vector2(b.center - cell).length_squared())
		return result
	if world.is_procedural():
		var profile = TerrainGenerationProfile.from_dictionary(world.generation_info.profile)
		return OceanLayoutPlan.create(world.map_size, world.world_seed, profile).island_groups
	return world.generation_info.get("geography", {}).get("island_groups", [])

func _islands() -> void:
	if not game.session.world:
		return
	var sites = _island_sites()
	_listed_islands = sites
	_listed_world = game.session.world.get_instance_id()
	if sites.is_empty():
		Console.write_line("No nearby islands. Use home to return." if game.session.world.is_ocean() else "This is a compact map. Create an open ocean with newocean 12345.")
		return
	Console.write_line("Nearby islands; small islands start unclaimed. Only nearby terrain is loaded.")
	for index in range(sites.size()):
		var site: Dictionary = sites[index]
		var start = site.center if site.has("center") else Vector2i(site.start[0], site.start[1])
		var owner = "unclaimed"
		for claim in game.session.world.claims.homes.values():
			if claim.island == site.id:
				owner = "yours" if claim.player == game.session.local_player_id() else "occupied"
		Console.write_line("Archipelago %s / island %s: %d, %d; %s; tpisland %d" % [site.archipelago, site.id, start.x, start.y, owner, index])

func _island(id: int) -> void:
	if not game.session.world:
		return
	var sites = _listed_islands if _listed_world == game.session.world.get_instance_id() and not _listed_islands.is_empty() else _island_sites()
	if id < 0 or id >= sites.size():
		_report(ERR_INVALID_PARAMETER)
		return
	var site: Dictionary = sites[id]
	var start = site.center if site.has("center") else Vector2i(site.start[0], site.start[1])
	game.camera.teleport_to_cell(start)

func _osinfo():
	Console.write_line("Godot %s | %s | %s" % [Engine.get_version_info().string, OS.get_name(), OS.get_model_name()])
func _command_finished(_actor, _sequence, error):
	if error != OK:
		_report(error)

func _mapping() -> void:
	for id in range(game.session.content.count()):
		Console.write_line("%d: %s (layer %d)" % [id, game.session.content.id_for(id), game.session.content.layer_for(id)])

func _teleport(x: int, y: int) -> void:
	game.camera.teleport_to_cell(Vector2i(x, y))

func _destination(name: String) -> void:
	if name == "mid":
		game.camera.center_on_world()
	else:
		Console.write_line("Unknown destination: " + name)
