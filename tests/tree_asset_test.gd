extends SceneTree

# The active family is the sole tree contract. Check every registered receiver,
# caster and spawn part without loading historical artwork or shader pipelines.
const SpriteShadow = preload("res://core/rendering/sprite_shadow.gd")
var failures = 0

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("TREE_ASSET: " + message)

func _initialize() -> void:
	_check_canopy_mask()
	var visuals = TileVisuals.new()
	var library = visuals.mesh_objects
	var preset: Dictionary = library.presets["woodland:tree"]
	check(WorldTypes.CELL_PIXELS == 16, "temperate native artwork uses sixteen pixels per cell")
	check(preset.is_read_only() and preset.variants.is_read_only(), "spawn metadata is immutable")
	check(preset.anchor == Vector2(4,8) and preset.presentation_scale == Vector3.ONE / WorldTypes.PIXELS_PER_UNIT,
		"the original root remains registered with one rendered texel per art pixel")
	check(preset.variants.size() == 21 and preset.variants[0].art == "temperate:conifer",
		"the reference conifer supplies the temperate tree preset")
	check(library.named_materials.keys().size() == 2, "only current grass and shared caster materials are initialized")
	check(not visuals.shadow_profile(WorldTypes.Tile.TREE).casts_shadow(), "living trees do not duplicate their geometry shadows with sprite proxies")
	var drawings = {}
	var crown_family = {}
	var leader_ranges = {"woodland:tree": Vector2.ZERO, "biome:spruce": Vector2.ZERO,
		"biome:palm": Vector2.ZERO, "biome:mangrove": Vector2.ZERO, "biome:juniper": Vector2.ZERO,
		"biome:acacia": Vector2.ZERO, "biome:tropical-subcanopy": Vector2.ZERO}
	for key: String in library.presets:
		if key != "woodland:tree" and not key.begins_with("biome:"): continue
		for drawing: Dictionary in library.presets[key].variants:
			drawings[drawing.art] = drawing
			# Mature and young trees share a drawing family.
			var family := key.trim_suffix("-young")
			if leader_ranges.has(family): crown_family[drawing.art] = family
	check(drawings.size() == library.lightloom_entries.size(), "every registered regional drawing has a matching lookup and shadow caster")
	var used = {}
	for definition: Dictionary in library.presets.values():
		for variant: Dictionary in definition.variants:
			for part: int in variant.parts: used[part] = true
	check(used.size() == library.batches.size(), "every compiled batch is referenced by an active preset")
	# Closed volumes alone do not prevent holes. If two neighbouring
	# patches lie on opposite sides of the sprite, a low sun can shine
	# between them. Every paired face must straddle the same plane.
	var casters := 0
	for part in library.batches:
		if part.role != "shadow" or part.material.shader != preload("res://core/rendering/tree_canopy_shadow.gdshader"): continue
		var points: PackedVector3Array = part.caster_arrays[Mesh.ARRAY_VERTEX]
		var solid := true
		for i in range(0, points.size(), 2):
			var front := points[i]
			var back := points[i + 1]
			if front.x != back.x or front.y != back.y or front.z < 0.0 or back.z > 0.0:
				solid = false
				break
		check(solid, "all patches share the painted cross-section for oblique sunlight")
		casters += 1
	check(casters > drawings.size(), "shadow continuity covers adult trees, saplings and smaller props")
	var ink_count = 0
	for index in range(library.lightloom_entries.size()):
		var bundle: Dictionary = library.lightloom_entries[index].bundle
		var variant: Dictionary = drawings[bundle.id]
		var source = LightloomTreeGeometry.image(bundle.manifest.art)
		var paint: Texture2D = bundle.material.get_shader_parameter("tree_art")
		var art = paint.get_image()
		art.convert(Image.FORMAT_RGBA8)
		source.convert(Image.FORMAT_RGBA8)
		var digest = HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		digest.update(source.get_data())
		check(digest.finish().hex_encode() == bundle.manifest.native_rgba_sha256,
			"the native source pixels survive import exactly")
		check(art.get_data() == source.get_data() and art.get_size() == source.get_size(),
			"the production material contains the exact Aseprite painting including its outline")
		check(not bundle.manifest.has("lighting_atlas"), "single-image trees need no alternate sunlight paintings")
		check(bundle.material.get_shader_parameter("lightloom_native_size") == bundle.native_size,
			"the receiver matches the source dimensions")
		check(variant.art == bundle.id and variant.scale == Vector2.ONE and variant.parts.size() == 2,
			"each drawing has one rooted cast volume")
		var caster: Dictionary = library.batches[variant.parts[-1]]
		check(caster.role == "shadow" and caster.mesh == bundle.shadow and not caster.has("impostor_arrays"),
			"%s uses the same geometry at every zoom" % bundle.id)
		var ink = art.get_used_rect().size
		check(art.get_width() % 2 == 0 and ink.x > 0 and ink.y > 0 and art.get_size() == bundle.native_size,
			"%s preserves its native canvas with a nonempty, editable silhouette" % bundle.id)
		if crown_family.has(variant.art):
			var family: String = crown_family[variant.art]
			var top = art.get_used_rect()
			# The upper quarter contains the raised shelf of a broad acacia.
			# On conifers the narrower tip identifies the leading shoot.
			top.size.y = maxi(2, ceili(top.size.y / (4.0 if family == "biome:acacia" else 8.0)))
			var leader = art.get_region(top).get_used_rect()
			var offset_x = top.position.x + leader.position.x + leader.size.x * 0.5 - bundle.pixel_root.x
			var span: Vector2 = leader_ranges[family]
			leader_ranges[family] = Vector2(minf(span.x, offset_x), maxf(span.y, offset_x))
		var opaque = 0
		# The artist owns all swatches. Check the prepared receiver fields
		# against the current alpha, including edits outside the original fit.
		var receivers: Image = bundle.material.get_shader_parameter("lightloom_receiver_field").get_image()
		var shadows: Image = bundle.material.get_shader_parameter("lightloom_shadow_centroids").get_image()
		check(receivers.get_size() == art.get_size() and shadows.get_size() == art.get_size(),
			"%s keeps its lighting and paint on the same grid" % bundle.id)
		var aligned := true
		var bark_count := 0
		for y in art.get_height():
			for x in art.get_width():
				var index_in_art := y * art.get_width() + x
				var alpha := art.get_pixel(x, y).a
				var receiver := receivers.get_pixel(x, y)
				var tag := int(bundle.geometry.receiver_material[index_in_art])
				var slot := shadows.get_pixel(x, y).a
				if alpha == 0.0:
					aligned = aligned and tag == 0 and receiver.a == 0.0 and slot == 0.0
					continue
				opaque += 1
				aligned = aligned and alpha == 1.0 and tag in [1, 2] and receiver.a == tag and slot == opaque
				aligned = aligned and is_finite(receiver.g) and receiver.g >= 0.0 and is_finite(receiver.b)
				if tag == 2:
					bark_count += 1
		check(aligned and bark_count > 0 and bark_count < opaque,
			"%s lights each painted leaf and branch exactly once and leaves gaps empty" % bundle.id)
		var arrays = bundle.visible.surface_get_arrays(0)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		check(vertices.size() == opaque * 4, "exactly one receiver quad per original opaque pixel")
		check(bundle.opaque_pixels == opaque, "%s assigns a lighting slot to every painted texel" % bundle.id)
		for i in range(0, vertices.size(), 4):
			var point = vertices[i]
			var up = point.y * cos(deg_to_rad(55)) - point.z * sin(deg_to_rad(55))
			var native = Vector2(point.x + bundle.pixel_root.x, bundle.pixel_root.y - up)
			check((native - Vector2.ONE * 0.5).distance_to((native - Vector2.ONE * 0.5).round()) < 0.001, "physical receivers project onto original native pixel centres")
		_check_closed_volume(bundle.shadow)
		var height = 0.0
		for shape in bundle.geometry.primitives:
			if shape.role == "crown": height = maxf(height, shape.center[1] + shape.radii[1])
		var bounds: AABB = bundle.shadow.get_aabb()
		check(is_equal_approx(bounds.end.y, height) and bounds.position.y <= 0.0,
			"%s extends from the ground to its full physical height" % bundle.id)
		var canopy := SpriteShadow.canopy_mask(bundle.geometry.receiver_material, art.get_width())
		check(_matches_silhouette(caster.caster_arrays, art, bundle.pixel_root.x, bounds, canopy),
			"%s casts every painted branch and preserves open spaces" % bundle.id)
		ink_count += opaque
	for family in leader_ranges:
		var span: Vector2 = leader_ranges[family]
		var reach = WorldTypes.CELL_PIXELS * 0.5 if family == "biome:acacia" else 2.0
		check(span.x <= -reach and span.y >= reach, "%s has upper crowns visibly on both sides of the trunk anchors" % family)
	check(is_equal_approx(preset.distribution[-1], 1.0), "weighted selection covers its complete sampling interval")
	print("TREE_ASSET_RESULT: ", "PASS" if failures == 0 else "FAIL", "; variants=", drawings.size(), "; native_pixels=", ink_count, "; solid_casters=", casters)
	quit(0 if failures == 0 else 1)

func _check_canopy_mask() -> void:
	var tags := [
		1,1,1,1,1,1,1,
		1,0,1,0,1,2,1,
		1,2,1,0,1,1,1,
		1,1,1,2,1,0,0,
	]
	var filled := SpriteShadow.canopy_mask(tags, 7)
	check(filled == PackedByteArray([
		1,1,1,1,1,1,1,
		1,1,1,0,1,1,1,
		1,1,1,0,1,1,1,
		1,1,1,0,1,0,0,
	]), "only enclosed leaf gaps are filled, including isolated warm fruit")
	check(tags[8] == 0 and tags[12] == 2, "the cast mask leaves paint and receivers intact")

# Compare the projected mesh with the union of the paint and solid canopy.
func _matches_silhouette(arrays: Array, art: Image, root_x: float, bounds: AABB, canopy: PackedByteArray) -> bool:
	var rect = art.get_used_rect()
	var points = PackedVector2Array()
	for vertex: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
		var p = Vector2(vertex.x + root_x, rect.position.y + (bounds.end.y - vertex.y) * rect.size.y / bounds.size.y)
		if p.distance_to(p.round()) > 0.001: return false
		points.append(p.round())
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var mask = Image.create(art.get_width(), art.get_height(), false, Image.FORMAT_L8)
	var area = 0.0
	for i in range(0, indices.size(), 3):
		var a = points[indices[i]]
		var b = points[indices[i+1]]
		var c = points[indices[i+2]]
		var twice = (b - a).cross(c - a)
		if twice <= 0.0: continue
		area += 0.5 * twice
		var start = a.min(b).min(c)
		var end = a.max(b).max(c)
		for y in range(start.y, end.y):
			for x in range(start.x, end.x):
				var sample = Vector2(x + 0.5, y + 0.5)
				if (b-a).cross(sample-a) >= 0.0 and (c-b).cross(sample-b) >= 0.0 and (a-c).cross(sample-c) >= 0.0:
					mask.set_pixel(x, y, Color.WHITE)
	var count = 0
	for y in art.get_height():
		for x in art.get_width():
			var covered = art.get_pixel(x, y).a >= 0.5 or canopy[y * art.get_width() + x] != 0
			if covered != (mask.get_pixel(x, y).r > 0.5): return false
			count += int(covered)
	return area == count

func _check_closed_volume(mesh: ArrayMesh) -> void:
	# Check closure by position, including diagonal pixel contacts where more
	# than two sides can meet at the same edge.
	var arrays = mesh.surface_get_arrays(0)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var triangles: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var positions = {}
	var welded = PackedInt32Array()
	for point in points:
		check(point.is_finite(), "sculpted shadow volumes have finite vertices")
		var key = Vector3i((point * 1000.0).round())
		if not positions.has(key):
			positions[key] = positions.size()
		welded.append(positions[key])
	var edges = {}
	for index in range(0, triangles.size(), 3):
		var a = welded[triangles[index]]
		var b = welded[triangles[index + 1]]
		var c = welded[triangles[index + 2]]
		if a == b or b == c or c == a:
			continue
		for pair in [Vector2i(a, b), Vector2i(b, c), Vector2i(c, a)]:
			var key = Vector2i(mini(pair.x, pair.y), maxi(pair.x, pair.y))
			edges[key] = edges.get(key, 0) + 1
	check(not edges.is_empty() and edges.values().all(func(count): return count % 2 == 0),
		"sculpting keeps shadow volumes closed across all primitive seams")
