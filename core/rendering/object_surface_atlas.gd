class_name ObjectSurfaceAtlas
extends RefCounted

# Shading geometry is authored independently of pigment and cast silhouettes.
# Compile it once at native texel centres; shaders never loop over shapes.
const PATH = "res://asset/lighting/object-surfaces.json"
const CAMERA_UP = Vector3(0.0, 0.573576436, -0.819152044)
const CAMERA_FRONT = Vector3(0.0, 0.819152044, 0.573576436)

static func compile(base: Image, shrubs: Image, registry: ContentCatalog, visuals) -> Dictionary:
	var plan: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	var normals = Image.create(base.get_width(), base.get_height(), false, Image.FORMAT_RGBA8)
	var shrub_normals = Image.create(shrubs.get_width(), shrubs.get_height(), false, Image.FORMAT_RGBA8)
	normals.fill(Color.TRANSPARENT)
	shrub_normals.fill(Color.TRANSPARENT)
	var visited = {}
	var shadows = registry.shadow_profiles()
	for tile in range(registry.count()):
		if registry.layer_for(tile) in [WorldTypes.Layer.WALL,WorldTypes.Layer.ROOF]:
			continue
		var visual = registry.visual_for(tile)
		if visual.kind == "sprite" and not visuals.plant_regions.has(tile):
			continue # Retired artwork has no visible or receiving surface.
		var binding: String = plan.bindings[visual.shadow] if plan.bindings.has(visual.shadow) else _default_binding(shadows[visual.shadow])
		if binding == "none":
			continue
		var profile: Dictionary = plan.profiles[binding]
		if visual.spatial_bush:
			var size = shrubs.get_height()
			for variant in range(visuals.shrub_variant_count):
				_normals(shrubs, shrub_normals, Rect2i(variant * size, 0, size, size), profile)
			continue
		var regions: Array = []
		if visual.kind == "farm_row":
			regions = visuals._farm_lookup[visual.row_stage]
		elif visual.kind == "sprite":
			regions = [visuals.plant_regions[tile]]
		elif visual.kind == "atlas":
			for options in visuals.layers[visual.atlas_layer][visual.source].lookup:
				regions.append_array(options)
		for source: Rect2 in regions:
			var options: Array = visuals.animation_regions.get(source, [{"region": source, "kind": EnvironmentAnimationAtlas.Kind.STILL}])
			for option in options:
				var rect = Rect2i(option.region)
				if visited.has(rect): continue
				visited[rect] = true
				_normals(base, normals, rect, profile)
	return {"normals": normals, "shrub_normals": shrub_normals}

static func _default_binding(shadow: Dictionary) -> String:
	var kinds = {}
	for part in shadow.parts:
		kinds[part.kind] = true
	if kinds.has("shrub"):
		return "shrubs"
	if kinds.has("sprite"):
		return "stems"
	if kinds.has("box") or kinds.has("connected_box"):
		return "beams"
	return "none"

# Surface geometry is independent of the artist's colours and outline choices.
static func _normals(source: Image, normals: Image, rect: Rect2i, profile: Dictionary) -> void:
	var drawing = source.get_region(rect)
	for y in rect.size.y:
		for x in rect.size.x:
			if drawing.get_pixel(x, y).a < 0.5: continue
			var local := Vector2i(x, y)
			var normal: Vector3
			if profile.shape == "canopy":
				var point := (Vector2(local) + Vector2(0.5, 0.5)) / Vector2(rect.size)
				normal = _canopy_normal(point, profile.lobes)
			else:
				normal = _stem_normal(drawing, local, profile)
			normals.set_pixelv(rect.position + local, Color(normal.x * 0.5 + 0.5, normal.y * 0.5 + 0.5, normal.z * 0.5 + 0.5))

static func _canopy_normal(point: Vector2, lobes: Array) -> Vector3:
	var selected = Vector3.UP
	var closest = -INF
	for index in range(lobes.size()):
		var lobe: Array = lobes[index]
		var radius = Vector2(lobe[2], lobe[3])
		var delta = (point - Vector2(lobe[0], lobe[1])) / radius
		var length_squared = delta.length_squared()
		var front = sqrt(maxf(0.01, 1.0 - length_squared))
		var score: float = lobe[4] * front - maxf(0.0, length_squared - 1.0)
		if score > closest:
			closest = score
			var screen = Vector3(delta.x / radius.x, -delta.y / radius.y, front / lobe[4]).normalized()
			selected = Vector3.RIGHT * screen.x + CAMERA_UP * screen.y + CAMERA_FRONT * screen.z
	return selected.normalized()

static func _stem_normal(drawing: Image, point: Vector2i, profile: Dictionary) -> Vector3:
	var left = point.x
	var right = point.x
	while left > 0 and drawing.get_pixel(left - 1, point.y).a >= 0.5:
		left -= 1
	while right + 1 < drawing.get_width() and drawing.get_pixel(right + 1, point.y).a >= 0.5:
		right += 1
	var across = (point.x - (left + right) * 0.5) / maxf(1.0, (right - left + 1) * 0.5)
	var normal = Vector3(across, 0.0, sqrt(maxf(0.01, 1.0 - across * across)))
	if profile.shape == "beams" and right - left >= 3:
		normal = Vector3(0.0, 0.0, 1.0)
	if point.y == 0 or drawing.get_pixel(point.x, point.y - 1).a < 0.5:
		normal = (normal + Vector3.UP * 1.8).normalized()
	return normal.normalized()
