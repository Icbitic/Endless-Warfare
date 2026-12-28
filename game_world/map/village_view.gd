extends CanvasLayer

# A local camera destination for the sky panel. Reuse one renderer and
# its normal terrain, light, weather and sound paths. The session keeps
# its original world, stream subscriptions and player location throughout.
signal entered(success: bool)

const MILL_COURT := 2
# Each focus is in the unrotated plan. Sites without one show the whole
# settlement. No map objects are added by the camera.
const PLACES := [
	{"name":"Indigo Yard", "region":"Equatorial", "seed":18, "island":7, "latitude":8,
		"site":"indigo_yard", "focus":Vector2i(16,16), "width":64},
	{"name":"Fruit Press", "region":"Subtropical", "seed":18, "island":5, "latitude":25,
		"site":"fruit_press", "focus":Vector2i(16,15), "width":60},
	{"name":"Mill Court", "region":"Temperate", "seed":18, "island":2, "latitude":45,
		"site":"mill_court", "focus":Vector2i(7,24), "width":32},
	{"name":"Timber Post", "region":"Subpolar", "seed":18, "island":7, "latitude":61,
		"site":"timber_post", "focus":Vector2i(17,13), "width":56},
	{"name":"Storm Watch", "region":"Polar", "seed":41, "island":9, "latitude":76,
		"site":"storm_watch", "focus":Vector2i(13,12), "width":48},
	{"name":"Orchard Row", "region":"Equatorial", "seed":1, "island":15, "latitude":8,
		"site":"orchard_row", "width":90},
	{"name":"Potters Gate", "region":"Subtropical", "seed":1, "island":15, "latitude":27,
		"site":"potters_gate", "width":90},
	{"name":"Bread Market", "region":"Temperate", "seed":10, "island":3, "latitude":45,
		"site":"bread_market", "width":90},
	{"name":"Lantern Row", "region":"Subpolar", "seed":1, "island":15, "latitude":60,
		"site":"lantern_row", "width":90},
	{"name":"Chart Camp", "region":"Subtropical", "seed":1, "island":1, "latitude":27,
		"site":"chart_camp", "width":32},
]

class Visit extends RefCounted:
	var index: int
	var island: WorldData
	var focus: Vector2i
	var span: int

	func build(place: Dictionary) -> void:
		var profile := TerrainGenerationProfile.new()
		var arch := ArchipelagoAtlas.archipelago(Vector2i.ZERO, place.seed, profile)
		if arch.get("islands", []).size() <= place.island: return
		var recipe: Dictionary = arch.islands[place.island].duplicate(true)
		recipe.habitat_origin = WorldGeography.cell_at(0.0, place.latitude) - recipe.bounds.size / 2
		var result := IslandTerrainGenerator.generate(recipe, place.seed, profile, ContentCatalog.built_in(), arch)
		for site in result.report.ruins:
			if site.blueprint != place.site: continue
			var area: Rect2i = site.bounds
			if place.has("focus"):
				var size = area.size
				if site.rotation % 2: size = Vector2i(size.y, size.x)
				# The camera points to a grid intersection. A row of N cells
				# has N + 1 intersections, including both of its edges.
				focus = area.position + RuinBlueprints.rotate_cell(place.focus, size + Vector2i.ONE, site.rotation)
			else:
				focus = area.get_center()
				span = area.size.y
			island = result.world
			island.island_survey = result.heights
			island.climate_enabled = true
			return

var current := -1
var _requested := -1
var _job: Visit

var _renderer: WorldRenderer
var _camera: WorldCamera
var _saved: Dictionary
var _cover := ColorRect.new()
var _wait := 0.0
var _task := -1
var _island: WorldData

func _init(renderer: WorldRenderer, camera: WorldCamera) -> void:
	_renderer = renderer
	_camera = camera
	layer = 5
	_cover.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cover.color = Color("10212b")
	_cover.modulate.a = 0.0
	_cover.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_cover)
	hide()
	set_process(false)

func enter(index: int = MILL_COURT) -> void:
	_requested = index
	if _task >= 0 or current == index: return
	_job = Visit.new()
	_job.index = index
	_task = WorkerThreadPool.add_task(_job.build.bind(PLACES[index]), true, "Visit " + PLACES[index].name)
	set_process(true)

func _longitude() -> float:
	return WorldGeography.longitude((_renderer.view_center_cell() + _renderer.world.climate_offset).x)

func _arrive(visit: Visit) -> void:
	var previous := _renderer.world
	if _saved.is_empty():
		_saved = {"world":previous, "position":_camera.position, "origin":_camera.cell_origin,
			"zoom":_camera.zoom, "home":_camera.home_cell, "span":_camera.maximum_view_cells}
	var switching := current >= 0
	var longitude := _longitude()
	current = visit.index
	_island = visit.island
	_camera.maximum_view_cells = _island.map_size
	_camera.configure(_island.map_size)
	_camera.home_cell = visit.focus
	var frame := _camera.get_viewport_rect().size
	var scale := minf(frame.x, frame.y * 1.6) / (float(PLACES[current].width) * WorldTypes.CELL_SIZE)
	if visit.span > 0:
		# Keep the entire stop between the top choices and the sky panel.
		var clear_height := maxf(160, frame.y - 280)
		scale = minf(scale, clear_height / float((visit.span + 2) * WorldTypes.CELL_SIZE))
	_camera.restore_view(Vector2(visit.focus) * WorldTypes.CELL_SIZE - _camera.offset, Vector2.ONE * scale)
	_present(_island)
	if switching:
		# Keep the same local minute for direct light comparisons.
		var env: WorldClimateController = _renderer.environment
		env.fixed_days += (longitude - _longitude()) / 360.0
		if env.fixed_days < 0.0: env.fixed_days += WorldGeography.YEAR_DAYS
	entered.emit(true)

func leave() -> void:
	_requested = -1
	current = -1
	if _saved.is_empty(): return
	_camera.maximum_view_cells = _saved.span
	# A real world change takes priority over returning to an old view.
	if _renderer.world == _island:
		_camera.configure(_saved.world.map_size)
		_camera.home_cell = _saved.home
		_camera.restore_view(_saved.position, _saved.zoom, _saved.origin)
		_present(_saved.world)
	_saved.clear()
	_island = null

func _present(world: WorldData) -> void:
	_renderer.bind_world(world)
	_wait = 0.0
	_cover.modulate.a = 1.0
	show()
	set_process(true)

func _process(delta: float) -> void:
	if _task >= 0 and WorkerThreadPool.is_task_completed(_task):
		# Fade the live scene only when the next destination is ready.
		# Superseded jobs never dim the screen or change the camera.
		if _requested == _job.index and _job.island:
			show()
			_cover.modulate.a = minf(1.0, _cover.modulate.a + delta * 9.0)
			if _cover.modulate.a < 1.0: return
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		# A quick sequence of choices runs at most one job at a time.
		# Drop superseded results without binding the wrong island.
		var done := _job
		_job = null
		if _requested != done.index:
			if _requested >= 0: enter(_requested)
		elif done.island:
			_arrive(done)
		else:
			entered.emit(false)
	if visible:
		_wait += delta
		if _cover.modulate.a < 1.0 or _wait > 2.0 or _renderer.has_complete_coverage(false):
			_cover.modulate.a = maxf(0.0,_cover.modulate.a - delta * 6.0)
			if _cover.modulate.a == 0.0: hide()
	if _task < 0 and not visible: set_process(false)

func _exit_tree() -> void:
	if _task >= 0: WorkerThreadPool.wait_for_task_completion(_task)
