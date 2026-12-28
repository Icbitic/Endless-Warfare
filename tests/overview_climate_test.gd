extends SceneTree

var failures = 0

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("OVERVIEW_CLIMATE: " + message)

func _initialize() -> void:
	var fixture = IslandFixture.create_biome(99,61.0)
	var world: WorldData = fixture.world
	var coords = Vector2i(5,6)
	var original_offset = world.climate_offset
	var records = []
	# Reuse exactly the same chunk identities and revisions. Climate is a
	# separate dependency, including when a review moves an island's latitude.
	for place in [[61.0,99,true],[77.0,99,true],[-61.0,42,true],[45.0,99,true],[8.0,99,true],[61.0,99,false],[61.0,99,true]]:
		world.climate_enabled = place[2]
		world.climate_seed = place[1]
		world.climate_offset = WorldGeography.cell_at(0,place[0])-Vector2i.ONE*(world.map_size/2)
		var snapshot = world.capture_region(coords)
		var chunks = {}
		for owner: Vector2i in snapshot.chunks:
			var chunk: WorldChunkData = snapshot.chunks[owner]
			chunks[owner] = {"terrain":chunk.terrain,"objects":chunk.objects,"water_bodies":chunk.water_bodies,
				"elevation":chunk.elevation,"landform_height":chunk.landform_height,
				"source_id":world.chunks[owner].get_instance_id(),"source_revision":chunk.revision}
		var job = OverviewMapJob.new()
		job.bounds = Rect2i(coords*32+Vector2i(4,4),Vector2i(24,24))
		job.stride = 4
		job.seed_value = world.world_seed
		job.climate = world.climate_enabled
		job.climate_offset = world.climate_offset
		job.climate_seed = world.climate_seed
		job.finite_size = world.map_size
		job.chunks = chunks
		job.known_identity = "shared-climate-fixture"
		job.individual_trees = false
		job.build()
		# The reference compiles the actual native world's habitat directly,
		# bypassing the overview's reconstructed world and both summary caches.
		var direct = OverviewLandscape._base_chunk(world,coords,chunks[coords])
		var expected_fields = OverviewLandscape.mip_chain({coords:direct})
		var data: Dictionary = TerrainKernel.new().call("overview_raster",job.bounds.position+Vector2i(2,2),
			Vector2i(6,6),4,expected_fields,{},[],PackedFloat32Array(),false)
		var expected = Image.create_from_data(6,6,false,Image.FORMAT_RGBAF,data.pigments.to_byte_array())
		expected.convert(Image.FORMAT_RGBA8)
		check(job.ground_pigments.get_data() == expected.get_data(),
			"native ground matches overview at latitude %s, climate seed %s, enabled %s" % place)
		records.append({"latitude":place[0],"seed":place[1],"enabled":place[2],
			"matches":job.ground_pigments.get_data() == expected.get_data()})
	world.climate_offset = original_offset
	world.climate_seed = 99
	world.world_seed = 99 # Unloaded islands use the same global seed as streaming.
	var central = world.chunks[coords]
	var central_data = {"terrain":central.terrain,"objects":central.objects}
	for enabled in [true,false]:
		world.climate_enabled = enabled
		var unloaded = OverviewLandscape.island(fixture.recipe,99,TerrainGenerationProfile.new(),{},false,enabled)
		var direct = OverviewLandscape._base_chunk(world,coords,central_data)
		check(unloaded[0][coords].slice(OverviewLandscape.GROUND,OverviewLandscape.GROUND_NORMAL)
			== direct.slice(OverviewLandscape.GROUND,OverviewLandscape.GROUND_NORMAL),
			"decorated unloaded island retains its native habitat origin and climate enablement")
	print("OVERVIEW_CLIMATE_RESULT: ","PASS" if failures == 0 else "FAIL"," ",JSON.stringify(records))
	quit(0 if failures == 0 else 1)
