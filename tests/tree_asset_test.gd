extends SceneTree

# The active family is the sole tree contract. Check every registered receiver,
# caster and spawn part without loading historical artwork or shader pipelines.
var failures = 0

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("TREE_ASSET: " + message)

func _initialize() -> void:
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
			if leader_ranges.has(key): crown_family[drawing.art] = key
	check(drawings.size() == library.lightloom_entries.size(), "every registered regional drawing has a matching lookup and shadow caster")
	var used = {}
	for definition: Dictionary in library.presets.values():
		for variant: Dictionary in definition.variants:
			for part: int in variant.parts: used[part] = true
	check(used.size() == library.batches.size(), "every compiled batch is referenced by an active preset")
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
		check(variant.art == bundle.id and variant.scale == Vector2.ONE and variant.parts.size() == 3,
			"the sprite and its crown and trunk casters share a root")
		check(_attached_stem(bundle, library.batches[variant.parts[-1]]),
			"%s casts one connected shadow from its foot into a bough" % bundle.id)
		if variant.art == "biome:tropical-side-bough":
			check(_covers_low_bough(bundle), "the low rainforest bough casts its own leaf-shaped shadow")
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
		for role in ["shadow", "trunk_shadow"]: _check_closed_volume(bundle[role])
		if LightloomTreeGeometry.is_conifer(bundle.id) or bundle.id.begins_with("biome:palm"):
			var height = 0.0
			for shape in bundle.geometry.primitives:
				if shape.role == "crown": height = maxf(height, shape.center[1] + shape.radii[1])
			check(is_equal_approx(bundle.shadow.get_aabb().end.y, height),
				"%s keeps its full physical height in the branch silhouette" % bundle.id)
		ink_count += opaque
	for family in leader_ranges:
		var span: Vector2 = leader_ranges[family]
		var reach = WorldTypes.CELL_PIXELS * 0.5 if family == "biome:acacia" else 2.0
		check(span.x <= -reach and span.y >= reach, "%s has upper crowns visibly on both sides of the trunk anchors" % family)
	check(is_equal_approx(preset.distribution[-1], 1.0), "weighted selection covers its complete sampling interval")
	print("TREE_ASSET_RESULT: ", "PASS" if failures == 0 else "FAIL", "; variants=", preset.variants.size(), "; native_pixels=", ink_count)
	quit(0 if failures == 0 else 1)

func _attached_stem(bundle: Dictionary, part: Dictionary) -> bool:
	# Recover the joint from the actual batched card. Both poles must
	# also be vertices of the closed mesh used outside the batch.
	var card: Array = part.impostor_arrays
	var sizes: PackedFloat32Array = card[Mesh.ARRAY_CUSTOM0]
	var vertices: PackedVector3Array = part.caster_arrays[Mesh.ARRAY_VERTEX]
	for first in range(0, sizes.size(), 16):
		if sizes[first + 3] == 0.0: continue
		var center: Vector3 = card[Mesh.ARRAY_VERTEX][first >> 2]
		var half_axis = Vector3(center.x, sizes[first + 1], center.z)
		var foot = center - half_axis
		var tip = center + half_axis
		if foot.y >= 0.0 or tip.y <= 0.0: return false
		var rooted = false
		var joined = false
		for point in vertices:
			if point.distance_to(foot) < 0.001: rooted = true
			if point.distance_to(tip) < 0.001: joined = true
		if not rooted or not joined: return false
		for bough: Dictionary in bundle.geometry.primitives:
			if bough.role != "crown": continue
			var c = Vector3(bough.center[0], bough.center[1], bough.center[2])
			var r = Vector3(bough.radii[0], bough.radii[1], bough.radii[2])
			if ((tip - c) / r).length() < 0.6: return true
	return false

func _covers_low_bough(bundle: Dictionary) -> bool:
	var tip: Array = []
	for shape: Dictionary in bundle.geometry.primitives:
		if shape.role == "crown" and (tip.is_empty() or shape.projection[0] > tip[0]):
			tip = shape.projection
	if tip.is_empty(): return false
	var intersection = 0
	var union_pixels = 0
	var size = Vector2i(bundle.native_size)
	# Beyond the fork the right-hand spray is isolated against the sky.
	for y in range(size.y):
		for x in range(ceili(bundle.pixel_root.x + size.x * 0.2), size.x):
			var leaf = bundle.geometry.receiver_material[y * size.x + x] == 1
			var offset = (Vector2(x, y) + Vector2(0.5, 0.5) - Vector2(tip[0], tip[1])) / Vector2(tip[2], tip[3])
			var cast = offset.length_squared() <= 1.0
			union_pixels += int(leaf or cast)
			intersection += int(leaf and cast)
	return intersection > 0 and intersection >= union_pixels * 0.7

func _check_closed_volume(mesh: ArrayMesh) -> void:
	# Imported primitives duplicate vertices at UV seams and hard edges. Weld
	# positions before checking that every triangle edge has a matching edge.
	# Overlapping closed root boxes may share an edge more than twice.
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
