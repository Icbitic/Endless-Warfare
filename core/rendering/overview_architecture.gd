class_name OverviewArchitecture
extends RefCounted

const MARGIN = 2
const LAYERS = [WorldTypes.Layer.PATH,WorldTypes.Layer.FLOOR,WorldTypes.Layer.WALL,WorldTypes.Layer.ROOF]

# Index the merged snapshot so an erased building cannot reappear from a base page.
static func collect(source: Dictionary, area: Rect2i) -> Dictionary:
	var objects := {}
	for coords: Vector2i in source:
		var origin := coords * WorldTypes.CHUNK_SIZE
		if not Rect2i(origin,Vector2i.ONE*WorldTypes.CHUNK_SIZE).intersects(area): continue
		for local: Vector3i in source[coords].objects:
			if local.z not in LAYERS: continue
			var point := origin + Vector2i(local.x,local.y)
			if area.has_point(point):
				objects[Vector3i(point.x,point.y,local.z)] = true
	return objects

# Surveyed streets, floors, walls and roofs occupy independent channels.
# Keep a cell per texel at both near chart scales, including courtyard gaps.
static func chart_plan(bounds: Rect2i, objects: Dictionary) -> Image:
	var plan := Image.create(bounds.size.x,bounds.size.y,false,Image.FORMAT_RGBA8)
	for cell in objects:
		var pos := Vector2i(cell.x,cell.y) - bounds.position
		var value := plan.get_pixelv(pos)
		match cell.z:
			WorldTypes.Layer.PATH: value.r = 1.0
			WorldTypes.Layer.FLOOR: value.g = 1.0
			WorldTypes.Layer.WALL: value.b = 1.0
			WorldTypes.Layer.ROOF: value.a = 1.0
		plan.set_pixelv(pos,value)
	return plan
