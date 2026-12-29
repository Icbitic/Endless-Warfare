extends Node

# Optional developer interface; no world system depends on the console.
var game
var _listed_islands: Array = []
var _listed_world: int = 0
var _names: Array[String] = []

func bind_game(value):
	game = value
	_register("home", "_home", "Move the camera to your home island.")
	_register("depth", "_depth", "Show baseline elevation and depth at a world cell.", [["x", TYPE_INT], ["y", TYPE_INT]])
	_register("updatemap", "_refresh", "Refresh visible chunks.")
	_register("penu", "_pen_up", "Stop painting terrain.")
	_register("pend", "_pen_down", "Start painting terrain.")
	_register("pent", "_pen_tile", "Select a stable tile ID.", [["tile", TYPE_INT]])
	_register("setc", "_set_cell", "Place a tile through the host.", [["x", TYPE_INT], ["y", TYPE_INT], ["layer", TYPE_INT], ["tile", TYPE_INT]])
	_register("setdef", "_set_definition", "Place content using its namespaced ID.", [["x", TYPE_INT], ["y", TYPE_INT], ["id", TYPE_STRING]])
	for entry in [["sett", "_terrain"], ["setpa", "_path"], ["setfl", "_floor"], ["setfe", "_fence"], ["setw", "_wall"], ["setpl", "_plant"]]:
		_register(entry[0], entry[1], "Place a tile through the host.", [["x", TYPE_INT], ["y", TYPE_INT], ["tile", TYPE_INT]])
	_register("join", "_join", "Join a host by address and port.", [["address", TYPE_STRING], ["port", TYPE_INT]])
	_register("disconnect", "_disconnect", "Disconnect from the gateway.")
	_register("worldstats", "_stats", "Show world and streaming statistics.")
	_register("islands", "_islands", "List geographic island groups grouped by archipelago, with camera coordinates.")
	_register("tpisland", "_island", "Move the camera to an island group.", [["id", TYPE_INT]])
	_register("osinfo", "_osinfo", "Show engine and OS information.")
	_register("listmapping", "_mapping", "List stable tile IDs.")
	_register("tp", "_teleport", "Move camera to a world cell.", [["x", TYPE_INT], ["y", TYPE_INT]])
	game.session.command_finished.connect(_command_finished)

func _register(command: String, method: String, description: String, args: Array = []):
	Console.register_command(command, Callable(self, method), description, args)
	_names.append(command)

func _exit_tree():
	for command in _names:
		Console.remove_command(command)

func _report(error):
	Console.write_line("OK" if error == OK else "Error " + str(error))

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

func _join(address, port):
	_report(game.session.connect_to_server(address, port))
func _disconnect():
	game.session.network.disconnect_game()
func _stats():
	if game.session.world:
		var world = game.session.world
		Console.write_line("World: %s; seed: %s; generator: %s; data chunks: %s; active view chunks: %s; visible plants: %s; tick: %s" % ["open ocean" if world.is_ocean() else "%d cells per side" % world.map_size, world.world_seed, world.generation_info.get("version", "hand-authored"), world.chunks.size(), game.map.renderer.active_chunks.size(), game.map.renderer.visible_plant_count(), 0])
		if world.is_ocean():
			Console.write_line("Home: %s; focus: %s; loaded chunks: %d" % [game.session.home.get("island", ""), game.camera.focus_cell(), world.chunks.size()])
func _island_sites() -> Array:
	var world: WorldData = game.session.world
	if world.is_ocean():
		var result = []
		var cell: Vector2i = game.camera.focus_cell()
		var area = Rect2i(cell-Vector2i.ONE*12000,Vector2i.ONE*24000)
		var pages = {}
		var deadline = Time.get_ticks_msec()+15000
		while not world.pages.collect(area,MapPages.ISLANDS,pages):
			if game.session.world != world or Time.get_ticks_msec() >= deadline: return []
			await get_tree().process_frame
		for coords in pages:
			var rows: PackedInt32Array = pages[coords].to_int32_array()
			for i in range(0,rows.size(),5):
				var center = coords*8192+Vector2i(rows[i],rows[i+1])
				if not area.has_point(center): continue
				var arch = "%d:%d" % [rows[i+2],rows[i+3]]
				result.append({"center":center,"archipelago":arch,"id":arch+"/"+str(rows[i+4])})
		result.sort_custom(func(a, b): return Vector2(a.center - cell).length_squared() < Vector2(b.center - cell).length_squared())
		return result
	return []

func _islands() -> void:
	if not game.session.world:
		return
	var sites = await _island_sites()
	_listed_islands = sites
	_listed_world = game.session.world.get_instance_id()
	if sites.is_empty():
		Console.write_line("No nearby islands. Use home to return.")
		return
	Console.write_line("Nearby islands; small islands start unclaimed. Only nearby terrain is loaded.")
	for index in range(sites.size()):
		var site: Dictionary = sites[index]
		var start = site.center if site.has("center") else Vector2i(site.start[0], site.start[1])
		var owner = "unclaimed"
		if game.session.home.get("island") == site.id:
			owner = "yours"
		Console.write_line("Archipelago %s / island %s: %d, %d; %s; tpisland %d" % [site.archipelago, site.id, start.x, start.y, owner, index])

func _island(id: int) -> void:
	if not game.session.world:
		return
	var sites = _listed_islands if _listed_world == game.session.world.get_instance_id() and not _listed_islands.is_empty() else await _island_sites()
	if id < 0 or id >= sites.size():
		_report(ERR_INVALID_PARAMETER)
		return
	var site: Dictionary = sites[id]
	var start = site.center if site.has("center") else Vector2i(site.start[0], site.start[1])
	game.camera.teleport_to_cell(start)

func _osinfo():
	Console.write_line("Godot %s | %s | %s" % [Engine.get_version_info().string, OS.get_name(), OS.get_model_name()])
func _command_finished(_id: String, result: Dictionary):
	if not result.get("ok", false):
		Console.write_line(result.get("error", "Command rejected"))

func _mapping() -> void:
	for id in range(game.session.content.count()):
		Console.write_line("%d: %s (layer %d)" % [id, game.session.content.id_for(id), game.session.content.layer_for(id)])

func _teleport(x: int, y: int) -> void:
	game.camera.teleport_to_cell(Vector2i(x, y))
