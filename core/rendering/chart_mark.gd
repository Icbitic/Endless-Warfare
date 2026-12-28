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
var appeared: float = 0.0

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

func _draw() -> void:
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
