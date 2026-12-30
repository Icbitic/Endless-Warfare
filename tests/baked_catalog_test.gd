extends SceneTree
const Resources = preload("res://tools/art/mesh_resources.gd")

func _initialize() -> void:
	_check_native_packing()
	_check_receiver_addresses()
	var compiled = Resources.new()
	var loaded = MeshObjectLibrary.new()
	var other = MeshObjectLibrary.new()
	assert(loaded.valid and loaded.batches.size() == compiled.batches.size())
	_check_prop_rows(loaded.prop_batch, compiled.prop_batch)
	_check_tree_rows(loaded)
	_check_shadow_sections(loaded)
	for variety in loaded.lightloom_entries + loaded.detail_lightloom_entries:
		_check_painted_slots(variety.bundle)
	assert(loaded.crown_shadows == compiled.crown_shadows,"Baking preserves physical shadow heights and source assignments")
	assert(loaded.named_materials.grass != other.named_materials.grass,"Each renderer owns independent material state")
	assert(loaded.lightloom_entries[0].bundle.material != other.lightloom_entries[0].bundle.material)
	for index in range(loaded.lightloom_entries.size()):
		var actual: Dictionary = loaded.lightloom_entries[index].overview_crowns
		var expected: Dictionary = compiled.lightloom_entries[index].overview_crowns
		assert(actual == expected,"Baking preserves every coarse crown label and source address")
	var surfaces = 0
	for index in range(loaded.batches.size()):
		var actual: Mesh = loaded.batches[index].mesh
		var expected: Mesh = compiled.batches[index].mesh
		assert(actual.get_surface_count() == expected.get_surface_count())
		if loaded.batches[index].has("caster_arrays"):
			assert(loaded.batches[index].caster_arrays == actual.surface_get_arrays(0), "Fitted shadow data matches the loaded surface")
		for surface in range(actual.get_surface_count()):
			var baked = actual.surface_get_arrays(surface)
			var fresh = expected.surface_get_arrays(surface)
			if not _same_surface(baked, fresh):
				push_error("Baked mesh differs from source in batch %d (%s), surface %d" % [index, loaded.batches[index].role, surface])
				quit(1)
				return
			surfaces += 1
	var live: ShaderMaterial = loaded.lightloom_entries[0].bundle.material
	var independent: ShaderMaterial = other.lightloom_entries[0].bundle.material
	var paint = live.get_shader_parameter("tree_art")
	var before = independent.get_shader_parameter("object_sun")
	live.set_shader_parameter("object_sun", Vector3(.8,.2,.1).normalized())
	assert(independent.get_shader_parameter("object_sun") == before, "Each renderer owns its solar state")
	assert(paint is Texture2D and live.get_shader_parameter("tree_art") == paint,
		"Moving the sun preserves the tree's painted texture")
	print("BAKED_CATALOG_RESULT: PASS; verified surfaces=",surfaces,"; isolated dynamic state")
	quit()

# Calculating the bark geometry on Linux and macOS can differ by a float
# rounding step near zero. Keep paint, UVs, normals and topology exact.
static func _same_surface(baked: Array, fresh: Array) -> bool:
	for slot in Mesh.ARRAY_MAX:
		if baked[slot] == fresh[slot]: continue
		if slot != Mesh.ARRAY_VERTEX: return false
		var a: PackedVector3Array = baked[slot]
		var b: PackedVector3Array = fresh[slot]
		if a.size() != b.size(): return false
		for i in a.size():
			if not (a[i].distance_to(b[i]) <= 1.0e-12): return false
	return true

# Both render paths must shade the same painted material. The optimized
# quad reads only this sprite's area of the existing pigment atlas.
func _check_shadow_sections(library: MeshObjectLibrary) -> void:
	var batch: WoodlandPropBatch = library.prop_batch
	assert(batch.shadow_material.get_shader_parameter("prop_atlas") == batch.material.get_shader_parameter("prop_atlas"))
	var checked := 0
	var pitch := deg_to_rad(FoliageChunkBuilder.CAMERA_PITCH)
	for preset in library.presets.values():
		for variant in preset.variants:
			var part: Dictionary = library.batches[variant.parts[-1]]
			if not part.has("impostor_arrays"): continue
			var source: Dictionary = batch.sources[library.batches[variant.parts[0]].prop_variant]
			var vertices: PackedVector3Array = part.impostor_arrays[Mesh.ARRAY_VERTEX]
			if vertices.size() == 4: continue
			var uv: PackedVector2Array = part.impostor_arrays[Mesh.ARRAY_TEX_UV]
			var flags: PackedFloat32Array = part.impostor_arrays[Mesh.ARRAY_CUSTOM0]
			assert(source.count == 1, "A single lighting envelope encloses every piece of the caster")
			var rect: Rect2i = source.art.get_used_rect()
			assert(uv[-4] == Vector2(source.origin + rect.position) and uv[-2] == Vector2(source.origin + rect.end))
			for i in range(-4, 0):
				var p := vertices[i] * WorldTypes.PIXELS_PER_UNIT
				var up := p.y * cos(pitch) - p.z * sin(pitch)
				var pixel := Vector2(p.x + source.side * 0.5, source.side - up)
				assert(flags[i * 4 + 3] == 1.0 and (uv[i] - Vector2(source.origin)).distance_to(pixel) < 0.001)
			checked += 1
	assert(checked > 0)
	print("Compound shadow sections checked: ", checked)

func _check_prop_rows(batch: WoodlandPropBatch, reference: WoodlandPropBatch) -> void:
	assert(ChunkMeshBuffer.quad_indices(8) == PackedInt32Array([0,1,2,0,2,3,4,5,6,4,6,7]))
	var atlas: Image = batch.material.get_shader_parameter("prop_atlas").get_image()
	var shapes: Image = batch.material.get_shader_parameter("prop_shapes").get_image()
	var surfaces: Image = batch.material.get_shader_parameter("prop_surfaces").get_image()
	var pitch = deg_to_rad(FoliageChunkBuilder.CAMERA_PITCH)
	var saved = 0
	for i in batch.sources.size():
		var source = batch.sources[i]
		var origin: Vector2i = source.origin
		assert(int(shapes.get_pixel(0, i).b) == reference.sources[i].surface,
			"Surface codes and the native depth of the canopy survive baking")
		var expected: Image = reference.sources[i].art.duplicate()
		expected.convert(Image.FORMAT_RGBA8)
		assert(atlas.get_region(Rect2i(origin,expected.get_size())).get_data() == expected.get_data(),
			"The baked pigment retains every native pixel and transparent gap")
		var entry = shapes.get_pixel(19, i)
		assert(Vector2i(entry.b, entry.a) == origin and source.paint[Mesh.ARRAY_NORMAL] == null)
		var points: PackedVector3Array = source.visible[Mesh.ARRAY_VERTEX]
		var rows: PackedVector3Array = source.paint[Mesh.ARRAY_VERTEX]
		var v = 0
		for start in range(0, rows.size(), 4):
			var length = int(source.paint[Mesh.ARRAY_TEX_UV][start+1].x)
			assert(length > 0 and source.paint[Mesh.ARRAY_TEX_UV2][start].x == length - 1)
			assert(length == 1 or source.motion not in [1, 2, 12], "Wings and cloth keep individual corners")
			var first = rows[start] * WorldTypes.PIXELS_PER_UNIT
			var up = first.y * cos(pitch) - first.z * sin(pitch)
			var p = Vector2i(floori(first.x + source.side * 0.5), floori(source.side - up))
			if source.motion == 0:
				assert(p.x + length == expected.get_width() or expected.get_pixel(p.x + length, p.y).a < 0.5,
					"Each rigid row shares vertices all the way to the next gap")
			for x in length:
				var fitted = surfaces.get_pixelv(origin + p + Vector2i(x, 0))
				var receiver = rows[start] + Vector3.RIGHT * x / WorldTypes.PIXELS_PER_UNIT
				receiver += Vector3(0, 1, 1.0 / tan(pitch)) * (fitted.a - receiver.y)
				assert(receiver.distance_to(points[v]) < 0.0001, "Rows reproduce every original light receiver")
				assert(Vector3(fitted.r, fitted.g, fitted.b) == source.visible[Mesh.ARRAY_NORMAL][v])
				v += 4
		assert(v == points.size(), "Each painted pixel is covered exactly once")
		saved += points.size() - rows.size()
	assert(saved > 0, "Connected paint rows share vertices")

func _check_tree_rows(library: MeshObjectLibrary) -> void:
	var variants = library.lightloom_entries + library.detail_lightloom_entries
	var sizes: Array[Vector2i] = []
	for entry in variants: sizes.append(entry.bundle.native_size)
	var atlas = LightloomReceiverCache.PaintAtlas.new()
	atlas.configure(variants, LightloomReceiverCache.pack_native_rects(sizes), null, null)
	var rows = atlas.rows.get_image()
	var art = atlas.paint.get_image()
	var normals = atlas.normals.get_image()
	var arrays = atlas.mesh.surface_get_arrays(0)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	assert(points == PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3(1, 1, 0), Vector3.UP]))
	assert(indices == PackedInt32Array([0, 1, 2, 0, 2, 3]), "A single quad covers the entire tree")
	for id in variants.size():
		var bundle: Dictionary = variants[id].bundle
		var rect = rows.get_pixel(0, id)
		var area = Rect2i(int(rect.r), int(rect.g), int(rect.b), int(rect.a))
		assert(area.size == bundle.native_size)
		assert(art.get_region(area).get_data() == bundle.material.get_shader_parameter("tree_art").get_image().get_data())
		assert(normals.get_region(area).get_data() == bundle.reflection_normals.get_image().get_data())
		var origin = rows.get_pixel(1, id)
		var bounds = rows.get_pixel(2, id)
		var ink: Rect2i = art.get_region(area).get_used_rect()
		assert(bounds == Color(ink.position.x, ink.position.y, ink.end.x, ink.end.y))
		assert(Vector2(origin.r, origin.g) == bundle.pixel_root)
		var reach: Vector2 = bundle.pixel_root.max(Vector2(area.size) - bundle.pixel_root) * LightloomTreeGeometry.DISPLAY_SCALE
		assert(atlas.reach.max(reach) == atlas.reach, "The batch covers the whole drawing at its original pivot")

func _check_native_packing() -> void:
	var sizes: Array[Vector2i] = []
	for i in range(9): sizes.append(Vector2i(40,40))
	sizes.append_array([Vector2i(84,85),Vector2i(32,45),Vector2i(24,16),Vector2i(40,40)])
	var layout = LightloomReceiverCache.pack_native_rects(sizes)
	var bounds = Rect2i(Vector2i.ZERO,layout.size)
	var rectangles: Array[Rect2i] = []
	for index in range(sizes.size()):
		var rect = Rect2i(layout.origins[index],sizes[index])
		assert(bounds.encloses(rect),"every native rectangle lies inside its allocated receiving atlas")
		for other in rectangles: assert(not rect.intersects(other),"independently addressed native receivers never overlap")
		rectangles.append(rect)
		if index < 9: assert(rect.position == Vector2i(index%8,index/8)*40,"original Grove packing retains its native grid")
	assert(rectangles[9].size == Vector2i(84,85),"rectangular native art is retained without square padding or scaling")

func _check_painted_slots(bundle: Dictionary) -> void:
	var material: ShaderMaterial = bundle.material
	var ink: Image = material.get_shader_parameter("tree_art").get_image()
	var field: Image = material.get_shader_parameter("lightloom_shadow_centroids").get_image()
	assert(field.get_size() == ink.get_size())
	var slot = 0
	for y in ink.get_height():
		for x in ink.get_width():
			var painted = ink.get_pixel(x, y).a >= 0.5
			if painted: slot += 1
			assert(field.get_pixel(x, y).a == (slot if painted else 0), "Only painted texels own a receiving slot")
	assert(slot == bundle.opaque_pixels, "One cache entry per painted pixel")

func _check_receiver_addresses() -> void:
	var scale = LightloomTreeGeometry.DISPLAY_SCALE
	var visible: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array()]
	for i in range(5):
		visible[0].append_array(PackedFloat32Array([scale,0,0,8*i, 0,scale,0,0, 0,0,scale,24, 0,0,i+7,3]))
	var reflected: Array[PackedFloat32Array] = [visible[0].slice(16,32)]
	reflected[0].append_array(visible[0].slice(64,80))
	visible[1] = PackedFloat32Array([scale,0,0,48, 0,scale,0,0, 0,0,scale,24, 0,0,12,1])
	reflected.append(visible[1].duplicate())
	var batches: Array[Dictionary] = [
		{"receiver_variant":4, "receiver_size":Vector2i(84,85), "receiver_pixels":3877},
		{"receiver_variant":2, "receiver_size":Vector2i(32,32), "receiver_pixels":518}]
	var layout = LightloomReceiverCache.prepare_chunk(visible,reflected,batches)
	assert(layout.count == 6 and layout.max_size == Vector2i(84,85))
	var unused = layout.size.x * layout.size.y - 5 * batches[0].receiver_pixels - batches[1].receiver_pixels
	assert(unused >= 0 and unused < layout.size.x, "Only the last row can contain unpainted space")
	var records: PackedFloat32Array = layout.data.to_float32_array()
	for i in range(5):
		var address = int(records[i*8+4])
		assert(address == i * batches[0].receiver_pixels, "Root slots are contiguous even when they cross a row")
		assert(visible[0][i*16+13] == -address-1 and records[i*8+1] == i+7, "packed address and original neighbour span stay paired")
		assert(layout.paint.main[i*16+14] == 4.0 and visible[0][i*16+14] == i+7, "Only atlas instances replace the neighbour offset with the drawing ID")
	assert(reflected[0][13] == visible[0][29] and reflected[0][29] == visible[0][77], "shore reflections keep their source addresses after inland roots are culled")
	var shore: PackedFloat32Array = layout.paint.shore
	assert(shore[13] == visible[0][29] and shore[29] == visible[0][77] and shore[14] == 4 and shore[30] == 4)
	var last = layout.paint.main.slice(5 * 16)
	assert(last.size() == 16 and last == shore.slice(2 * 16), "Mixed species share the draw and the shore keeps its source root")
	assert(last[13] == -5 * batches[0].receiver_pixels - 1 and last[14] == 2 and visible[1][14] == 12)
	var rotated = visible[0].duplicate()
	rotated[1] = 0.1
	assert(not ChunkMeshBuffer.upright_instances(rotated,scale,false), "a rotated plant requires its full transform")
