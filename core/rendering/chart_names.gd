extends Node2D

# The server orders the gazetteer by geographic separation. Use one prefix
# everywhere at a given scale, including just beyond each edge of the view.
# Sliding the camera can never displace an existing name with a new one.
const ADDRESS = Vector3i(0, 0, MapPages.NAMES)
const PERIOD = WorldGeography.CIRCUMFERENCE
const RECORD = MapPages.NAME_BYTES
const APPEAR = 9200.0
const FULL = 16300.0
const INK = Color("123543")
const PAPER = Color("fff1c3")
var _face := FontVariation.new()
var _source: MapPages
var _tried_archive := false
var _records := PackedInt32Array()
var _bytes := PackedByteArray()
var _text := {}
var _cells: Rect2i
var _origin: Vector2i
var _width: float
var _pixels: float
var _basis: Transform2D

func _init() -> void:
	_face.base_font = preload("res://fonts/Lora-Italic.ttf")
	_face.variation_opentype = {"weight": 630}
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR

func bind_world(world: WorldData) -> void:
	_source = null
	_tried_archive = false
	_records.clear()
	_bytes = PackedByteArray()
	_text.clear()
	hide()
	if world and world.is_ocean() and world.is_streamed() and world.climate_enabled:
		_source = world.pages

func _read() -> bool:
	var page
	if not _tried_archive:
		_tried_archive = true
		page = _source.archived(ADDRESS)
	if page == null: page = _source.fetch(ADDRESS)
	if page == null or page.is_empty(): return false
	_bytes = page
	_records = _bytes.to_int32_array()
	return true

func sync(cells: Rect2i, origin: Vector2i, width: float, pixels: float, enabled: bool) -> void:
	if not enabled or width <= APPEAR or not _source or (_records.is_empty() and not _read()):
		hide()
		return
	var basis := get_global_transform_with_canvas().affine_inverse()
	basis.origin = Vector2.ZERO
	if visible and _cells == cells and _origin == origin and _basis == basis and _pixels == pixels and _width == width:
		return
	_width = width
	_pixels = pixels
	_cells = cells
	_origin = origin
	_basis = basis
	show()
	queue_redraw()

func _draw() -> void:
	var size := clampi(roundi(15.0 * sqrt(_width * _pixels / 1280.0)), 14, 24)
	var factor := _pixels / size
	var fade := smoothstep(APPEAR, FULL, _width)
	var area := _cells.grow(ceili(10.0/factor))
	var viewport := get_viewport_rect().size
	var screen := get_global_transform_with_canvas()
	for i in range(0, _records.size(), RECORD/4):
		var gap: float = _records[i+2]*factor
		if gap <= 11.0: break
		var offset := _records[i+3]
		var y := _records[i+1] + offset
		if y < area.position.y or y >= area.end.y: continue
		var x := area.position.x + posmod(_records[i]-area.position.x, PERIOD)
		if x >= area.end.x: continue
		if not _text.has(i): _text[i] = _bytes.slice(i*4+16, i*4+RECORD).get_string_from_ascii()
		var title: String = _text[i]
		var span := _face.get_string_size(title,HORIZONTAL_ALIGNMENT_LEFT,-1,size).x
		var alpha := fade * smoothstep(11.0,14.0,gap)
		# Switch inks over the pale polar wash, also legible at night.
		var polar := absi(y) > WorldGeography.HALF_HEIGHT*0.79
		var rim := Color(PAPER,0.81) if polar else INK
		var fill := INK if polar else PAPER
		var pen := Vector2(-span*0.5, size*(1.36 if offset >= 0 else -0.7))
		while x < area.end.x:
			var basis := _basis
			basis.origin = Vector2(Vector2i(x,y)-_origin)*WorldTypes.CELL_SIZE
			var top_left := screen*basis.origin + pen - Vector2(0,size)
			var room := (viewport - top_left - Vector2(span,size*1.3)).min(top_left)
			var opacity := alpha * smoothstep(0.0, size*1.2, minf(room.x,room.y))
			if opacity > 0.0:
				draw_set_transform_matrix(basis)
				draw_string_outline(_face,pen,title,HORIZONTAL_ALIGNMENT_LEFT,-1,size,3,Color(rim,opacity*rim.a))
				draw_string(_face,pen,title,HORIZONTAL_ALIGNMENT_LEFT,-1,size,Color(fill,opacity))
			x += PERIOD
