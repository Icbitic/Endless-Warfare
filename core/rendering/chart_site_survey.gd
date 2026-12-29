extends RefCounted

enum Kind { CAMP, RUIN, WORKSHOP, VILLAGE }
var bounds: Rect2i
var closest: int
var places: Array = []
var _pages = {}

func poll(source: MapPages) -> bool:
	if not source.collect(bounds,MapPages.SITES,_pages): return false
	for coords in _pages:
		var records: PackedInt32Array = _pages[coords].to_int32_array()
		for i in range(0,records.size(),4):
			var kind = records[i+2]
			var cell = coords*MapPages.span(MapPages.SITES)+Vector2i(records[i],records[i+1])
			if bounds.has_point(cell) and kind >= closest and kind <= Kind.VILLAGE:
				places.append({"cell":cell,"kind":kind,"area":records[i+3]})
	# Larger settlements keep their place when marks get too close together.
	places.sort_custom(func(a,b):
		if a.kind != b.kind: return a.kind > b.kind
		if a.area != b.area: return a.area > b.area
		return a.cell < b.cell)
	return true
