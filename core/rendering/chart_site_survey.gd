extends RefCounted

enum Kind { CAMP, RUIN, WORKSHOP, VILLAGE }
# Wire order matches sites::Sign. Size/depth ordering still uses Kind.
enum Sign { PLAIN, WHARF, FARM, MILL, MARKET, KILN, FORT, SANCTUARY, BEACON, WELL, DYE, TIMBER, BAKERY, LANTERN }
var bounds: Rect2i
var closest: int
var places: Array = []
var _pages = {}

func poll(source: MapPages) -> bool:
	var step := MapPages.SITES if closest == Kind.CAMP else MapPages.TOWNS
	if not source.collect(bounds,step,_pages): return false
	for coords in _pages:
		var records: PackedByteArray = _pages[coords]
		for i in range(0,records.size(),MapPages.SITE_BYTES):
			var kind := records[i+6]
			var cell: Vector2i = coords*MapPages.span(step)+Vector2i(records.decode_u16(i),records.decode_u16(i+2))
			if bounds.has_point(cell) and kind >= closest and kind <= Kind.VILLAGE:
				var title := records.slice(i+8,i+MapPages.SITE_BYTES).get_string_from_ascii() if records[i+8] else ""
				places.append({"cell":cell,"kind":kind,"area":records.decode_u16(i+4),"symbol":records[i+7],"title":title})
	# Larger settlements keep their place when marks get too close together.
	places.sort_custom(func(a,b):
		if a.kind != b.kind: return a.kind > b.kind
		if a.area != b.area: return a.area > b.area
		return a.cell < b.cell)
	return true
