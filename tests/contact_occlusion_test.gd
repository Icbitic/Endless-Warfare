extends "res://tests/support/tree_render_fixture.gd"

# Test the current ambient-contact contract independently of procedural props,
# direct sunlight and the obsolete animated/normal-relit tree implementation.
func _run() -> void:
	if not await setup_fixture():
		quit(1)
		return
	check_fields(renderer._visuals)
	check_regional_fields(renderer._visuals)
	var saved = renderer.world.snapshot()
	var builds = renderer.meshes_built
	# Toggling the light below can switch between cached and live trees.
	# Hide the active paint for every readback, while leaving casters lit.
	RenderingServer.frame_pre_draw.connect(drawings_visible.bind(false))
	renderer.sun_energy = 0.0
	renderer._foliage_pass.sun.shadow_enabled = false
	renderer.set_presentation_parameter("canopy_ambient_strength", 0.0)
	renderer.ambient_occlusion = false
	var clear = await capture(0)
	renderer.ambient_occlusion = true
	var contact = await capture(0)
	clear.save_png(directory.path_join("ground-off.png"))
	contact.save_png(directory.path_join("ground-on.png"))
	var shaded = 0
	var outside = 0
	var brightened = 0
	for y in range(clear.get_height()):
		for x in range(clear.get_width()):
			var difference = clear.get_pixel(x,y).g-contact.get_pixel(x,y).g
			if difference > 0.005:
				shaded += 1
				var point = Vector2i(x,y)
				outside += int(not supports.any(func(rect): return rect.has_point(point)))
			brightened += int(difference < -0.005)
	check(shaded >= sites.size() * 4 and outside == 0 and brightened == 0, "root contact darkens only the bounded physical contact footprints")
	for point in anchors:
		check(clear.get_pixelv(point).g-contact.get_pixelv(point).g > 0.005, "every fitted root contact is registered on its ground receiver")
	var open_ground = Rect2i(40,40,20,20)
	check(clear.get_region(open_ground).get_data() == contact.get_region(open_ground).get_data(), "open meadow outside contact footprints keeps its exact colour")
	renderer.set_presentation_parameter("canopy_ambient_strength",0.65)
	var canopy = await capture(0)
	canopy.save_png(directory.path_join("ground-canopy.png"))
	var broad = 0
	for y in range(clear.get_height()):
		for x in range(clear.get_width()):
			broad += int(contact.get_pixel(x,y).g-canopy.get_pixel(x,y).g > 0.005)
	check(broad > 100, "canopy sky occlusion remains separate from root contact")
	for index in range(8):
		renderer.sun_slope = Vector2.from_angle(index * TAU / 8.0)
		check((await capture(0)).get_data() == canopy.get_data(), "ambient-only contact is independent of direct-sun azimuth")
	var focus = sites[0] * 8 + Vector2i(4,8)
	var patch = Rect2i(focus-Vector2i(16,16),Vector2i(32,32))
	var reference: Dictionary = {}
	var worst = 0
	for relative in [false,true]:
		renderer._foliage_pass.camera_relative = relative
		for zoom in [1.0,1.1,1.3,1.5,2.4,3.7,6.0]:
			renderer.scale = Vector2.ONE * zoom
			renderer.position = Vector2(viewport.size)*0.5-Vector2(focus)*zoom
			await capture(0)
			var pass_view = renderer._foliage_pass
			# Read the same world patch at each raster density. Comparing one
			# texel per art pixel at a half-rate zoom reads a different tree.
			var stride = pass_view._art_stride
			var scale = WorldTypes.PIXELS_PER_UNIT / stride
			var start = ((Vector2(patch.position) - pass_view._last_rect.position) * scale).ceil()
			var end = ((Vector2(patch.end) - pass_view._last_rect.position) * scale).floor()
			var native = pass_view.viewport.get_texture().get_image().get_region(Rect2i(start, end - start))
			if not reference.has(stride): reference[stride] = native
			var baseline: Image = reference[stride]
			check(native.get_size() == baseline.get_size(), "the world-space contact patch keeps its extent")
			for y in range(native.get_height()):
				for x in range(native.get_width()): worst = maxi(worst,roundi(absf(native.get_pixel(x,y).g-baseline.get_pixel(x,y).g)*255.0))
	check(reference.size() == 3, "contact comparison covers full, two-thirds, and half resolution")
	check(worst <= 1, "native ambient contact stays stable through zoom and floating-origin changes")
	check(saved == renderer.world.snapshot() and builds == renderer.meshes_built, "contact and light controls leave simulation and geometry unchanged")
	var report = {"failures":failures,"root_pixels":shaded,"outside_root_support":outside,"canopy_pixels":broad,"worst_zoom_error":worst,"sun_poses":8}
	FileAccess.open(directory.path_join("qa.json"),FileAccess.WRITE).store_string(JSON.stringify(report,"\t")+"\n")
	print("CONTACT_OCCLUSION_RESULT: ","PASS" if failures == 0 else "FAIL"," ",JSON.stringify(report))
	quit(0 if failures == 0 else 1)

func check_fields(visuals: TileVisuals) -> void:
	# Physical ground stretch is stored in float32 instance origins. Native
	# translation must neither expand the template by a row nor shift its ink.
	for variant in visuals.mesh_objects.presets["woodland:tree"].variants:
		var rect: Rect2i = variant.contact.rect
		for position in [Vector2i(-8, -8), Vector2i(4, 7), Vector2i(12, 39), Vector2i(92, 167), Vector2i(252, 247), Vector2i(260, 263),
			Vector2i(0, ContactOcclusion.FIELD_SIZE - ContactOcclusion.MARGIN - rect.position.y)]:
			var expected = PackedByteArray()
			var values: PackedByteArray = variant.contact.values
			for y in range(rect.size.y):
				for x in range(rect.size.x):
					var point = position + rect.position + Vector2i(x, y) + Vector2i.ONE
					if point.x < 0 or point.y < 0 or point.x >= ContactOcclusion.FIELD_SIZE or point.y >= ContactOcclusion.FIELD_SIZE:
						continue
					if expected.is_empty():
						expected.resize(ContactOcclusion.FIELD_SIZE * ContactOcclusion.FIELD_SIZE)
					expected[point.y * ContactOcclusion.FIELD_SIZE + point.x] = values[y * rect.size.x + x]
			var pose = Transform3D(Basis.IDENTITY, Vector3(position.x, 0, position.y * FoliageChunkBuilder.GROUND_SCALE))
			var actual = TerrainKernel.new().contact_masks([variant.contact], [pose], ContactOcclusion.PIXELS,
				ContactOcclusion.MARGIN, 1, FoliageChunkBuilder.GROUND_SCALE)
			check(actual == expected, "integer placement retains the exact native contact template across float32 ground stretch and clipped borders")
	for base in [Vector2i.ZERO, Vector2i(-32, -32), Vector2i(33554400, -65536)]:
		var world = WorldData.new(0, 29)
		world.climate_enabled = false # The independent native Grove contact fixture.
		world.set_cell(base.x + 31, base.y + 31, WorldTypes.Layer.PLANT, WorldTypes.Tile.TREE)
		var owner = WorldData.chunk_at(base)
		var left = ContactOcclusion.build(world.capture_region(owner), owner, visuals)
		var right = ContactOcclusion.build(world.capture_region(owner + Vector2i.RIGHT), owner + Vector2i.RIGHT, visuals)
		check(not left.is_empty() and not right.is_empty(), "root contact crosses signed and distant owner chunk seams")
		check(left.size() == ContactOcclusion.FIELD_SIZE * ContactOcclusion.FIELD_HEIGHT and right.size() == left.size(),
			"root and quarter-native canopy fields share the bounded R8 atlas")
		for y in range(ContactOcclusion.PIXELS):
			for x in [255, 256]:
				check(left[(y + 1) * ContactOcclusion.FIELD_SIZE + x + 1] == right[(y + 1) * ContactOcclusion.FIELD_SIZE + x - 256 + 1],
					"both native field borders agree across chunk installation order")
		for y in range(ContactOcclusion.CANOPY_SIZE):
			for x in [64, 65]:
				var row = (ContactOcclusion.FIELD_SIZE + y) * ContactOcclusion.FIELD_SIZE
				check(left[row + x] == right[row + x - 64],
					"quarter-native canopy borders agree at signed and distant chunk seams")
		world.set_cell(base.x + 31, base.y + 31, WorldTypes.Layer.PLANT, -1)
		check(ContactOcclusion.build(world.capture_region(owner), owner, visuals).is_empty(),
			"removing the occluder removes its field; empty chunks allocate no private contact texture")
	var lifted = ContactOcclusion.compile([AABB(Vector3(-2, 5, -2), Vector3(4, 2, 4))])
	check(lifted.values.is_empty(), "high geometry does not paint a ground contact halo")

func check_regional_fields(visuals: TileVisuals) -> void:
	var site = Vector2i(16,16)
	var footprints = {}
	for island_seed in range(18):
		var world = WorldData.new(32,island_seed)
		world.climate_enabled = true
		world.climate_offset = WorldGeography.cell_at(0.0,61.0)-site
		world.set_cell(site.x,site.y,WorldTypes.Layer.PLANT,WorldTypes.Tile.TREE)
		var field = ContactOcclusion.build(world.capture_region(Vector2i.ZERO),Vector2i.ZERO,visuals)
		var preset = visuals.mesh_preset(WorldTypes.Tile.TREE,world,site)
		check(preset in ["biome:spruce","biome:spruce-young"],"cold roots use an age-appropriate spruce")
		var art = MeshObjectBuilder.variant_for(visuals.mesh_objects.presets[preset],site,island_seed).art
		check(not field.is_empty(), "a conifer casts contact shade at any latitude")
		if footprints.has(art): check(field == footprints[art], "the same painted conifer casts the same root footprint")
		footprints[art] = field
	check(footprints.size() >= 2, "the fixture covers different planted shapes")
	var coast = WorldData.new(32,99)
	coast.climate_enabled = true
	coast.climate_offset = WorldGeography.cell_at(0.0,8.0)-site
	for y in range(32):
		for x in range(32): coast.set_cell(x,y,WorldTypes.Layer.TERRAIN,WorldTypes.Tile.LAND)
	coast.set_cell(site.x,site.y,WorldTypes.Layer.TERRAIN,WorldTypes.Tile.MUD)
	coast.set_cell(site.x,site.y,WorldTypes.Layer.PLANT,WorldTypes.Tile.TREE)
	coast.set_cell(site.x+2,site.y,WorldTypes.Layer.TERRAIN,WorldTypes.Tile.WATER)
	coast.chunks[Vector2i.ZERO].water_bodies[site.y*32+site.x+2] = WorldTypes.WaterBody.OCEAN
	check(WorldClimate.tree_species(coast,site) == "mangrove","the contact fixture contains a sheltered marine mangrove")
	var marine = ContactOcclusion.build(coast.capture_region(Vector2i.ZERO),Vector2i.ZERO,visuals)
	coast.set_cell(site.x+2,site.y,WorldTypes.Layer.TERRAIN,WorldTypes.Tile.LAND)
	check(WorldClimate.tree_species(coast,site) != "mangrove","removing marine habitat selects an inland tree")
	var inland = ContactOcclusion.build(coast.capture_region(Vector2i.ZERO),Vector2i.ZERO,visuals)
	check(marine != inland,"a changed marine habitat selects the inland artwork and its matching contact field")
