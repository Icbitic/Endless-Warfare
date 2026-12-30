extends Node2D

const Survey = preload("res://core/rendering/chart_site_survey.gd")
const Mark = preload("res://core/rendering/chart_mark.gd")
const Names = preload("res://core/rendering/chart_names.gd")
# Chart width in cells. A wider map gradually drops the smallest places.
const FADE = [Vector2(3800,5600),Vector2(6200,8500),Vector2(8400,11200),Vector2(14500,19600)]
var _source: MapPages
var _survey: Survey
var _cover = Rect2i()
var _closest = Survey.Kind.CAMP
var _marks: Array[Mark] = []
var _waiting = false
var _fading = false
var days = 0.5
var _lettering := LabelSettings.new()

func _init() -> void:
	var face := FontVariation.new()
	face.base_font = preload("res://fonts/Lora-Italic.ttf")
	face.variation_opentype = {"weight": 660}
	_lettering.font = face
	_lettering.font_size = 32
	_lettering.font_color = Color("19333c")
	_lettering.outline_color = Color("fff2d6e8")
	_lettering.outline_size = 6

func bind_world(world: WorldData) -> void:
	_survey = null
	_source = null
	_cover = Rect2i()
	_clear()
	if world and world.is_ocean() and world.is_streamed() and world.climate_enabled:
		_source = world.pages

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
			mark.symbol = place.symbol
			add_child(mark)
			mark.name_place(place.title, _lettering)
		_marks.append(mark)
	for mark in previous.values(): mark.queue_free()

func sync(cells: Rect2i, origin: Vector2i, width: float, pixels: float, enabled: bool, lighting: bool) -> void:
	visible = enabled and _source != null and width > 550.0 and width < FADE.back().y
	# There are just two server catalogues. Keep every permanent place in
	# the regional response and let its ink fade continuously with scale.
	var closest = Survey.Kind.CAMP if width < FADE[0].y else Survey.Kind.RUIN
	if _survey:
		var restored = _survey.closest > closest and _closest == closest and _cover.encloses(cells)
		if not visible or not _survey.bounds.has_point(cells.get_center()) or restored:
			_survey = null
		elif _survey.poll(_source):
			_adopt(_survey)
			_survey = null
	_waiting = false
	_fading = false
	if not visible: return
	if _closest > closest or not _cover.encloses(cells):
		_waiting = true
		if not _survey:
			_survey = Survey.new()
			_survey.closest = closest
			_survey.bounds = cells.grow(maxi(112,int(width*0.12)))
	# Work in physical page pixels so a mark stays upright under rotation
	# and follows the same local cell after an origin rebase.
	var scale_px = clampf(width*pixels/1240.0,1.0,1.68)
	var screen = get_global_transform_with_canvas()
	var basis = screen.affine_inverse().scaled_local(Vector2.ONE*scale_px)
	var occupied: Array[Mark] = []
	var entry = smoothstep(550.0,980.0,width)
	var elapsed = minf(0.05,get_process_delta_time())
	var area = cells.grow(ceili(150.0*scale_px/maxf(0.01,pixels)))
	var page = get_viewport_rect().size / scale_px
	# Trade local names for the names of the groups over the same interval.
	var captions := smoothstep(740.0,1200.0,width) * (1.0 - smoothstep(Names.APPEAR,Names.FULL,width))
	for mark in _marks:
		var fade = FADE[mark.kind]
		mark.visible = width < fade.y and area.has_point(mark.cell)
		if not mark.visible: continue
		basis.origin = (Vector2(mark.cell-origin)+Vector2(0.5,0.5))*WorldTypes.CELL_SIZE
		mark.page_point = (screen * basis.origin) / scale_px
		mark.strength = 1.0 - smoothstep(fade.x,fade.y,width)
		_place(mark, occupied, page, captions)
		if mark.strength <= 0.001:
			mark.hide()
			continue
		occupied.append(mark)
		mark.appeared = minf(1.0,mark.appeared+elapsed/LandscapeTransition.BLEND_SECONDS)
		_fading = _fading or mark.appeared < 1.0
		var light = WorldGeography.solar(Vector2(mark.cell),days).energy if lighting else 1.0
		# Tint the drawing at night but keep the paper around the letters legible.
		mark.self_modulate = Color(0.76,0.84,0.91).lerp(Color.WHITE,light)
		mark.modulate.a = entry*mark.strength*smoothstep(0.0,1.0,mark.appeared)
		mark.transform = basis

# Reserve both ink and lettering in priority order. Fade into the space
# left by a sign as it recedes. A hidden sign must never block its neighbour.
func _place(mark: Mark, occupied: Array[Mark], page: Vector2, opacity: float) -> void:
	var label := Rect2()
	if mark.caption:
		label = mark.caption_box()
		var margin := label.position.min(page-label.end)
		opacity *= smoothstep(0.0,15.0,minf(margin.x,margin.y))
	else:
		opacity = 0.0
	for other in occupied:
		var delta := mark.page_point - other.page_point
		if delta.length_squared() > 180.0*180.0: continue
		# Show repeated signs once per neighbourhood. Distinct trades
		# become legible earlier when approaching a town.
		var same := other.kind == mark.kind and other.symbol == mark.symbol
		var spacing := 76.0 if same else 29.0
		var ink := 1.0 - smoothstep(spacing,spacing+9.0,delta.length())
		mark.strength = minf(mark.strength, 1.0 - ink*other.strength)
		if mark.strength <= 0.001: return
		if opacity > 0.0:
			opacity = minf(opacity, 1.0 - other.strength * _overlap(label,other.page_point))
		if other.caption and other.caption.visible:
			var box := other.caption_box()
			var weight := other.strength * other.caption.modulate.a
			mark.strength = minf(mark.strength, 1.0 - weight * _overlap(box,mark.page_point))
			if opacity > 0.0:
				opacity = minf(opacity, 1.0 - weight * _overlap(box,label.get_center(),label.size*0.5))
	if mark.caption:
		mark.caption.visible = opacity > 0.001
		mark.caption.modulate.a = opacity

func _overlap(box: Rect2, center: Vector2, half_size := Vector2.ZERO) -> float:
	var gap := (box.get_center()-center).abs() - box.size * 0.5 - half_size
	var clearance := 11.0 if half_size == Vector2.ZERO else 2.0
	return 1.0 - smoothstep(clearance,clearance+9.0,maxf(gap.x,gap.y))

func is_idle() -> bool:
	return not _waiting and not _fading
