extends Node2D

const Survey = preload("res://core/rendering/chart_site_survey.gd")
const Mark = preload("res://core/rendering/chart_mark.gd")
# Chart width in cells. A wider map gradually drops the smallest places.
const FADE = [Vector2(3800,5600),Vector2(6200,8500),Vector2(8400,11200),Vector2(14500,19600)]
var _profile: TerrainGenerationProfile
var _seed: int
var _survey: Survey
var _cover = Rect2i()
var _closest = Survey.Kind.CAMP
var _marks: Array = []
var _waiting = false
var _fading = false
var days = 0.5

func bind_world(world: WorldData) -> void:
	if _survey: _survey.cancel()
	_profile = null
	_cover = Rect2i()
	_clear()
	if world and world.is_ocean() and world.is_procedural() and world.climate_enabled:
		_seed = world.world_seed
		_profile = TerrainGenerationProfile.from_dictionary(world.generation_info.get("profile",{}))

func _clear() -> void:
	for mark in _marks: mark.queue_free()
	_marks.clear()
	_waiting = false
	_fading = false

func _adopt(survey: Survey) -> void:
	_cover = survey.bounds
	_closest = survey.closest
	var previous = {}
	for mark in _marks: previous[mark.cell] = mark
	_marks.clear()
	for place in survey.places:
		var mark = previous.get(place.cell)
		if mark:
			previous.erase(place.cell)
		else:
			mark = Mark.new()
			mark.cell = place.cell
			mark.kind = place.kind
			add_child(mark)
		_marks.append(mark)
	for mark in previous.values(): mark.queue_free()

func sync(cells: Rect2i, origin: Vector2i, width: float, pixels: float, enabled: bool, lighting: bool) -> void:
	visible = enabled and _profile != null and width > 550.0 and width < FADE.back().y
	if _survey:
		if not visible or not _survey.bounds.intersects(cells): _survey.cancel()
		if WorkerThreadPool.is_task_completed(_survey.task_id):
			WorkerThreadPool.wait_for_task_completion(_survey.task_id)
			if not _survey.cancelled(): _adopt(_survey)
			_survey = null
	_waiting = false
	_fading = false
	if not visible: return
	var closest = 0
	while width >= FADE[closest].y: closest += 1
	if _closest > closest or not _cover.encloses(cells):
		_waiting = true
		if not _survey:
			_survey = Survey.new()
			_survey.closest = closest
			_survey.bounds = cells.grow(maxi(112,int(width*0.12)))
			_survey.task_id = WorkerThreadPool.add_task(_survey.build.bind(_seed,_profile),false,"Survey chart sites")
	# Work in physical page pixels so a mark stays upright under rotation
	# and follows the same local cell after an origin rebase.
	var scale_px = clampf(width*pixels/1240.0,1.0,1.68)
	var basis = get_global_transform_with_canvas().affine_inverse().scaled_local(Vector2.ONE*scale_px)
	var occupied: Array[Vector2i] = []
	var entry = smoothstep(550.0,980.0,width)
	var elapsed = minf(0.05,get_process_delta_time())
	var area = cells.grow(ceili(32.0*scale_px/maxf(0.01,pixels)))
	for mark in _marks:
		var fade = FADE[mark.kind]
		mark.visible = width < fade.y and area.has_point(mark.cell)
		if not mark.visible: continue
		var strength = entry * (1.0 - smoothstep(fade.x,fade.y,width))
		for other in occupied:
			var distance = (other - mark.cell).length()*pixels/scale_px
			strength *= smoothstep(15.0,29.0,distance)
			if strength <= 0.001: break
		if strength <= 0.001:
			mark.hide()
			continue
		occupied.append(mark.cell)
		mark.appeared = minf(1.0,mark.appeared+elapsed/LandscapeTransition.BLEND_SECONDS)
		_fading = _fading or mark.appeared < 1.0
		var light = WorldGeography.solar(Vector2(mark.cell),days).energy if lighting else 1.0
		var colour = Color(0.76,0.84,0.91).lerp(Color.WHITE,light)
		colour.a = strength*smoothstep(0.0,1.0,mark.appeared)
		mark.modulate = colour
		basis.origin = (Vector2(mark.cell-origin)+Vector2(0.5,0.5))*WorldTypes.CELL_SIZE
		mark.transform = basis

func is_idle() -> bool:
	return not _waiting and not _fading

func _exit_tree() -> void:
	if _survey:
		_survey.cancel()
		WorkerThreadPool.wait_for_task_completion(_survey.task_id)
