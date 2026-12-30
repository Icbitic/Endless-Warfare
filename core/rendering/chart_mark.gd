extends Node2D

# Small pen drawings in page coordinates. Godot retains the draw list, so
# panning the chart only changes their transforms.
const Survey = preload("res://core/rendering/chart_site_survey.gd")
const INK = Color("453a2c")
const LIME = Color("ffedbd")
const SHADE = Color("d6ae78")
const TILE = Color("b65b39")
const STONE = Color("a39c7e")
var cell: Vector2i
var kind: int
var symbol: int
var appeared: float = 0.0
var page_point: Vector2
var strength: float
var caption: Label

func name_place(title: String, style: LabelSettings) -> void:
	if title.is_empty(): return
	caption = Label.new()
	caption.label_settings = style
	caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	caption.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	caption.text = title
	add_child(caption)
	caption.reset_size()
	# Draw from a double-size glyph cache at both ordinary and HiDPI zoom.
	caption.scale = Vector2.ONE * 0.5
	caption.position = Vector2(-caption.size.x * 0.25, 7)

func caption_box() -> Rect2:
	return Rect2(page_point + caption.position,caption.size * caption.scale)

func _stroke(path: Array, width: float = 1.1, colour: Color = INK) -> void:
	draw_polyline(PackedVector2Array(path), colour, width, true)

func _shape(path: Array, paint: Color) -> void:
	draw_colored_polygon(PackedVector2Array(path),paint)
	_stroke(path + [path[0]])

func _house(x: int, bottom: int, w: int, h: int) -> void:
	var eave = bottom-h
	_shape([Vector2(x,eave),Vector2(x+w,eave),Vector2(x+w,bottom),Vector2(x,bottom)],LIME)
	_shape([Vector2(x-0.9,eave),Vector2(x+2,eave-3.4),Vector2(x+w-1.7,eave-3.4),
		Vector2(x+w+0.9,eave)],TILE)
	_stroke([Vector2(x+w-2,bottom-2.6),Vector2(x+w-2,bottom)],1.6)

func _base() -> void:
	match kind:
		Survey.Kind.CAMP:
			_stroke([Vector2(-9,5),Vector2(9,5)],1.1)
			_shape([Vector2(-7,4.5),Vector2(-2,-5),Vector2(3,-5),Vector2(7,4.5)],SHADE)
			_shape([Vector2(-7,4.5),Vector2(-2,-5),Vector2(2.5,4.5)],LIME)
			draw_colored_polygon(PackedVector2Array([Vector2(-4,4),Vector2(-2,0),Vector2(0,4)]),INK)
			_stroke([Vector2(-3.2,-6.5),Vector2(-2,-5),Vector2(-1,-6.5)],0.95)
		Survey.Kind.RUIN:
			_stroke([Vector2(-8,5),Vector2(7,5)])
			_shape([Vector2(-6,4.5),Vector2(-6,-6),Vector2(-3,-6),Vector2(-3,-4),Vector2(-1,-4),
				Vector2(-1,-1),Vector2(2,-1),Vector2(2,-3),Vector2(5,-3),Vector2(5,4.5)],STONE)
			_stroke([Vector2(-5,-4.7),Vector2(-5,3.8)],1.25,LIME)
			draw_arc(Vector2(0,2.2),1.8,PI,TAU,8,INK,1.1,true)
			draw_rect(Rect2(-1.8,2,3.6,3),INK)
			_stroke([Vector2(-8,2),Vector2(-7.5,1)])
		Survey.Kind.WORKSHOP:
			_shape([Vector2(1,-1),Vector2(1,-6),Vector2(3,-6),Vector2(3,-1)],SHADE)
			_house(-5,4,10,5)
			_stroke([Vector2(-7,4.5),Vector2(7,4.5)])
			draw_rect(Rect2(-3,1,1.6,1.6),INK)
		Survey.Kind.VILLAGE:
			_shape([Vector2(-3,3),Vector2(-3,-5),Vector2(1,-5),Vector2(1,3)],LIME)
			_shape([Vector2(-4,-5),Vector2(-1,-10),Vector2(2,-5)],TILE)
			_stroke([Vector2(-1,-3.8),Vector2(-1,-2)],1.25)
			_house(1,4,7,5)
			_house(-9,5,7,4)
			_stroke([Vector2(-11,5.4),Vector2(10,5.4)])

func _draw() -> void:
	match symbol:
		Survey.Sign.WHARF:
			_house(-7,1,11,5)
			_stroke([Vector2(-10,1.6),Vector2(9,1.6)],1.6)
			for x in [-7, 1, 7]:
				_stroke([Vector2(x,2),Vector2(x,5.5)],1.5)
			_stroke([Vector2(-10,5),Vector2(-5,4),Vector2(0,5),Vector2(5,4),Vector2(10,5)],1.4,LIME)
			_stroke([Vector2(-5,7),Vector2(0,8),Vector2(5,7)],1.0)
		Survey.Sign.FARM:
			_stroke([Vector2(-10,5),Vector2(10,5)])
			for p in [Vector2(-6,-2), Vector2(-1,-4)]:
				_stroke([p,Vector2(p.x,5)],1.6)
				draw_circle(p,3.8,INK,true,-1,true)
				draw_circle(p,2.6,Color("9fa95c"),true,-1,true)
				draw_circle(p-Vector2(0.8,1.0),1.1,LIME,true,-1,true)
			_house(1,5,7,4)
		Survey.Sign.WELL:
			_stroke([Vector2(-9,5),Vector2(9,5)])
			for x in [-5,5]:
				_stroke([Vector2(x,-4),Vector2(x,4)],1.8)
			_shape([Vector2(-8,-4),Vector2(0,-9),Vector2(8,-4)],TILE)
			_stroke([Vector2(0,-4),Vector2(0,1)])
			_shape([Vector2(-6,0),Vector2(6,0),Vector2(5,5),Vector2(-5,5)],STONE)
			_stroke([Vector2(-5,1),Vector2(5,1)],1.3,LIME)
		Survey.Sign.DYE:
			_stroke([Vector2(-10,5),Vector2(10,5)])
			for x in [-8,8]:
				_stroke([Vector2(x,-7),Vector2(x,5)],1.5)
			_stroke([Vector2(-10,-5),Vector2(10,-5)],1.5)
			_shape([Vector2(-5,-5),Vector2(0,-5),Vector2(-1,3),Vector2(-6,2)],Color("51787e"))
			_shape([Vector2(1,-5),Vector2(6,-5),Vector2(5,1),Vector2(1,0)],TILE)
			_stroke([Vector2(-4,-3),Vector2(-1,-3)],1.1,LIME)
		Survey.Sign.TIMBER:
			_stroke([Vector2(-10,5), Vector2(10,5)])
			for p in [Vector2(0,-4),Vector2(-4,2),Vector2(4,2)]:
				draw_circle(p,4.3,INK,true,-1,true)
				draw_circle(p,3.1,SHADE,true,-1,true)
				draw_arc(p,1.45,-PI/2,PI,9,INK,1.0,true)
		Survey.Sign.BAKERY:
			_stroke([Vector2(-10,5),Vector2(10,5)])
			_shape([Vector2(2,-2),Vector2(2,-8),Vector2(5,-8),Vector2(5,-1)],STONE)
			_shape([Vector2(-8,5),Vector2(-8,0),Vector2(-5,-4),Vector2(4,-4),
				Vector2(8,0),Vector2(8,5)],TILE)
			draw_arc(Vector2(0,4),4,PI,TAU,12,LIME,1.4,true)
			draw_circle(Vector2(0,3),2.5,INK,true,-1,true)
		Survey.Sign.LANTERN:
			_stroke([Vector2(-9,-6),Vector2(9,-6)],1.6)
			for x in [-5,5]:
				_stroke([Vector2(x,-6),Vector2(x,6)],1.5)
				var p := Vector2(x,0)
				draw_circle(p,4.4,INK,true,-1,true)
				draw_circle(p,3.3,TILE,true,-1,true)
				_stroke([p+Vector2(-1,-2),p+Vector2(-1,1)],1.4,LIME)
		Survey.Sign.MILL:
			_house(-8,5,11,8)
			var hub := Vector2(5,1)
			draw_circle(hub,5,LIME,true,-1,true)
			for angle in [0,PI/3,2*PI/3]:
				var spoke := Vector2.from_angle(angle)*4.6
				_stroke([hub-spoke,hub+spoke],1.0)
			draw_circle(hub,5,INK,false,1.5,true)
			_stroke([Vector2(-10,5.5),Vector2(1,5.5)])
		Survey.Sign.MARKET:
			_shape([Vector2(-7,5),Vector2(-7,-2),Vector2(7,-2),Vector2(7,5)],LIME)
			_stroke([Vector2(-8,2),Vector2(8,2)],1.4)
			_stroke([Vector2(-10,5),Vector2(10,5)])
			_shape([Vector2(-10,-1),Vector2(-6,-6),Vector2(6,-6),Vector2(10,-1)],TILE)
			for x in [-1,1]:
				_stroke([Vector2(2.4*x,-5.4),Vector2(3.6*x,-1.6)],2.5,LIME)
		Survey.Sign.KILN:
			_house(-8,5,7,4)
			_shape([Vector2(-2,5),Vector2(-2,1),Vector2(1,-4),Vector2(1,-8),
				Vector2(5,-8),Vector2(5,-4),Vector2(8,1),Vector2(8,5)],TILE)
			_stroke([Vector2(0,-7.7),Vector2(6,-7.7)],1.5)
			_stroke([Vector2(0,4),Vector2(0,2),Vector2(1,-0.5)],1.2,LIME)
			draw_circle(Vector2(4,3),1.8,INK,true,-1,true)
			_stroke([Vector2(-10,5),Vector2(10,5)])
		Survey.Sign.FORT:
			_shape([Vector2(-8,5),Vector2(-6,-3),Vector2(-7,-3),Vector2(-7,-7),
				Vector2(-4,-7),Vector2(-4,-5),Vector2(-1,-5),Vector2(-1,-7),
				Vector2(2,-7),Vector2(2,-4),Vector2(4,-4),Vector2(4,-6),
				Vector2(7,-6),Vector2(7,-3),Vector2(6,-3),Vector2(8,5)],STONE)
			_stroke([Vector2(-5.5,4),Vector2(-4.5,-2),Vector2(4,-2)],1.25,LIME)
			_stroke([Vector2(0,0),Vector2(0,5)],3)
			_stroke([Vector2(-10,5),Vector2(10,5)])
		Survey.Sign.SANCTUARY:
			_stroke([Vector2(-9,6),Vector2(8.5,6)],1.8)
			for x in [-6,-1,5]:
				var top := 0 if x == 5 else -3
				_stroke([Vector2(x,5),Vector2(x,top)],3.6)
				_stroke([Vector2(x-0.2,5),Vector2(x-0.2,top)],1.4,LIME)
			_shape([Vector2(-9,-3),Vector2(-1,-8),Vector2(3,-6),Vector2(1,-3)],STONE)
			_stroke([Vector2(-5,-4.4),Vector2(-1,-6.5)],1.0,LIME)
		Survey.Sign.BEACON:
			_stroke([Vector2(-5,6),Vector2(0,-4),Vector2(5,6)],1.8)
			_stroke([Vector2(-8,6),Vector2(8,6)])
			_shape([Vector2(-4,-4),Vector2(-3,-8),Vector2(-1,-6),Vector2(1,-10),Vector2(4,-4)],TILE)
			_stroke([Vector2(-5,-3),Vector2(5,-3)],1.8)
			_stroke([Vector2(-2,2),Vector2(2,2)])
		_:
			_base()
