class_name NativeViewState
extends RefCounted

var bounds: Rect2
var cell_origin: Vector2i
var pixel_offset: Vector2
var visible: bool
var composite: ShaderMaterial
var weather_masks: Dictionary[Vector2i, Image] = {}
var weather_revision: int
