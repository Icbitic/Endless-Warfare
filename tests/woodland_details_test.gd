extends SceneTree

var failures = 0
var counts = {}

func _initialize() -> void: call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error("WOODLAND_DETAILS: " + message)

func owned(placements: Array[Dictionary], coords: Vector2i) -> Array[Dictionary]:
	return placements.filter(func(item): return WorldData.chunk_at(item.cell) == coords)

func _run() -> void:
	var visuals = TileVisuals.new()
	var library = visuals.mesh_objects
	library.island_details_enabled = false # This test isolates the original eleven kinds; the complete family has its own test.
	check(visuals.meadow_pattern != null and visuals.object_normals != null and visuals.terrain_patterns != null,
		"production visual compilation completes, including surface and meadow resources")
	check(not visuals.plant_regions.has(WorldTypes.Tile.DEAD_TREE) and not visuals.shadow_profile(WorldTypes.Tile.DEAD_TREE).casts_shadow(),
		"retired bare dead-tree sticks have neither visible art nor a cast shadow")
	check(library.detail_kinds.size() >= 11 and library.detail_lightloom_entries.size() == 8, "original eleven prop types and authored foliage lighting are loaded")
	check(library.presets["woodland:tree"].variants.size() == 21, "the temperate tree family remains separate from small foliage")
	var currant_heights: Array[int] = []
	var sapling_shapes: Array[Vector2i] = []
	var definitions: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://asset/vegetation/woodland-details/details.json"))
	for entry: Dictionary in definitions.variants:
		var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(entry.manifest))
		var art = LightloomTreeGeometry.image(manifest.art)
		if entry.kind == "berry-bush": currant_heights.append(art.get_used_rect().size.y)
		if entry.kind == "sapling":
			check(art.get_size() == Vector2i(manifest.native_size[0], manifest.native_size[1])
				and art.get_used_rect().size.y <= 21 and manifest.daylight_pigment,
				"%s is painted at sapling scale and lit in the same daylight as the adult firs" % entry.name)
			var geometry: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(manifest.geometry))
			NativePixelGeometry.register_coverage(art, geometry)
			var leaves := 0
			var trunk = Rect2i()
			for y in art.get_height():
				for x in art.get_width():
					var pixel: Color = art.get_pixel(x, y)
					var tag = int(geometry.receiver_material[y * art.get_width() + x])
					check(pixel.a in [0.0, 1.0] and (tag == 0 if pixel.a == 0.0 else tag in [1, 2]),
						"%s registers all opaque pixels with a stem or leaf receiver" % entry.name)
					if tag == 1: leaves += 1
					if tag == 2:
						trunk = trunk.merge(Rect2i(x, y, 1, 1)) if trunk.has_area() else Rect2i(x, y, 1, 1)
			check(leaves > 0 and trunk.has_area() and trunk.end.y >= art.get_height() - 1 and absi(trunk.get_center().x - art.get_width() / 2) <= 1,
				"%s has a visible trunk at the root" % entry.name)
			sapling_shapes.append(art.get_used_rect().size)
		check(art.get_width() in [16, 24] and art.get_height() == art.get_width(), "every new prop is fixed at 16 or 24 native pixels")
		check(Vector2i(manifest.logical_cell_size[0],manifest.logical_cell_size[1]) == Vector2i.ONE * WorldTypes.CELL_PIXELS, "asset size never changes the logical cell size")
		var preset: Dictionary = library.presets["detail:" + entry.kind]
		var root = Vector2i(31, -1)
		var variant = MeshObjectBuilder.variant_for(preset, root, 99)
		var transform = MeshObjectBuilder.transform_for(preset, variant, Vector2i(31,31), root, 99)
		var basis_scale = 1.0 / WorldTypes.PIXELS_PER_UNIT if entry.lighting == "lightloom" else 1.0
		check(transform.basis.get_scale().is_equal_approx(Vector3.ONE * basis_scale) and preset.anchor == Vector2(4,8), "the baked unit basis and native canopy basis share a ground anchor")
	check(sapling_shapes.size() == 3 and sapling_shapes[0].y < sapling_shapes[1].y and sapling_shapes[1].x < sapling_shapes[2].x,
		"short, upright and spreading saplings have different silhouettes")
	check(currant_heights.size() == 2 and currant_heights.min() < currant_heights.max() * 0.7,
		"the low arching currant has a distinct silhouette beside the upright bush")
	# Every pass shares this transform, including across signed chunk and world seams.
	var detail_preset: Dictionary = library.presets["detail:reeds"]
	var footprints = {}
	for x in range(-16, 16):
		var cell = Vector2i(x,-33)
		var variant = MeshObjectBuilder.variant_for(detail_preset,cell,99)
		var local = Vector2i(posmod(x,32),31)
		var transform = MeshObjectBuilder.transform_for(detail_preset,variant,local,cell,99)
		var point = (Vector2(transform.origin.x, transform.origin.z / FoliageChunkBuilder.GROUND_SCALE) - Vector2(local) * WorldTypes.CELL_SIZE) * WorldTypes.PIXELS_PER_UNIT
		var texel = Vector2i(point.round())
		check(point.distance_to(Vector2(texel)) < 0.001 and Rect2i(2,10,13,7).has_point(texel),
			"decorative feet stay on native texels of their owning cell")
		check(transform == MeshObjectBuilder.transform_for(detail_preset,variant,local,cell+Vector2i(WorldGeography.CIRCUMFERENCE,0),99),
			"planting offsets repeat at the world seam")
		footprints[texel] = true
	check(footprints.size() >= 12, "a row of plants has varied native root positions")
	# Full production fixture verifies habitat coverage and immutable state.
	var fixture = IslandFixture.create(99, null, true)
	var world: WorldData = fixture.world
	var saved = world.snapshot()
	var placements: Array[Dictionary] = []
	var occupied = {}
	var groups = {}
	for coords: Vector2i in world.chunks:
		var snapshot = world.capture_region(coords)
		var all = WoodlandDetails.build(snapshot, coords, visuals, IslandGround.new(snapshot, coords))
		var local = owned(all, coords)
		placements.append_array(local)
		for item in local:
			check(not occupied.has(item.cell), "each cosmetic root cell owns at most one prop")
			occupied[item.cell] = true
			counts[item.kind] = counts.get(item.kind, 0) + 1
			groups[item.group] = groups.get(item.group, 0) + 1
			check(WoodlandDetails.eligible(world, item.cell, item.kind, visuals), "setback from water, structures and tree trunks")
		# Local snapshots and complete source must agree on owned roots.
		if coords.x % 3 == 0 and coords.y % 3 == 0:
			check(local == owned(WoodlandDetails.build(world, coords, visuals, IslandGround.new(world, coords)), coords), "bounded chunk snapshots preserve placement")
	check(counts.size() == 11, "all eleven types occur naturally in the fixture")
	check(placements.size() > 50 and placements.size() < world.map_size * world.map_size * .04, "sparse details keep most meadow empty")
	var grouped = 0
	for count in groups.values(): grouped += int(count >= 2) * count
	check(grouped > placements.size() * .55, "most props belong to small habitat groups")
	check(saved == world.snapshot(), "cosmetic generation leaves simulation and saved world unchanged")
	# Signed seam fixture: each chunk's halo and its neighbour's ownership agree.
	for base in [Vector2i(-64,-64), Vector2i(33554368,-33554432)]:
		var field = WorldData.new(0, 99)
		field.notifications_enabled = false
		for y in range(96):
			for x in range(96): field.set_cell(base.x+x, base.y+y, 0, WorldTypes.Tile.LAND)
		for offset in [Vector2i(31,31), Vector2i(33,32), Vector2i(51,46)]:
			field.set_cell(base.x+offset.x, base.y+offset.y, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
		var coords = WorldData.chunk_at(base + Vector2i(31,31))
		var left = WoodlandDetails.build(field.capture_region(coords), coords, visuals)
		var right = WoodlandDetails.build(field.capture_region(coords + Vector2i.RIGHT), coords + Vector2i.RIGHT, visuals)
		var joint = Rect2i(coords * 32 + Vector2i(24,8), Vector2i(16,16))
		check(left.filter(func(item): return joint.has_point(item.cell)) == right.filter(func(item): return joint.has_point(item.cell)), "habitat groups cross signed and remote chunk seams without changing")
	# Direction, colour and strength never resize assets or rebuild geometry.
	var first: Dictionary = library.detail_lightloom_entries[0]
	var material: ShaderMaterial = first.bundle.material
	var paint: Texture2D = material.get_shader_parameter("tree_art")
	var mesh_id: int = first.bundle.visible.get_instance_id()
	material.set_shader_parameter("object_sun", Vector3(.8, .5, .4).normalized())
	check(material.get_shader_parameter("tree_art") == paint and first.bundle.visible.get_instance_id() == mesh_id,
		"changing sunlight preserves the authored foliage texture and geometry")
	library.details_enabled = false
	check(WoodlandDetails.build(world, Vector2i(5,6), visuals).is_empty(), "review toggle removes only cosmetic details")
	var report = {"failures": failures, "types": counts, "total": placements.size(), "grouped": grouped,
		"maximum_native":24, "cell_native":WorldTypes.CELL_PIXELS, "adult_native":library.lightloom_entries[0].bundle.manifest.native_size, "adaptive_resolution":false,
		"simulation_unchanged":saved == world.snapshot(), "neighbour_halo":[library.canopy_neighbours.halo.x,library.canopy_neighbours.halo.y]}
	DirAccess.make_dir_recursive_absolute("res://builds/validation/woodland_details_test")
	FileAccess.open("res://builds/validation/woodland_details_test/placement-qa.json", FileAccess.WRITE).store_string(JSON.stringify(report, "\t") + "\n")
	print("WOODLAND_DETAILS_RESULT: ", "PASS" if failures == 0 else "FAIL", " ", JSON.stringify(report))
	quit(0 if failures == 0 else 1)
