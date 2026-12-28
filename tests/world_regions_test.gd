extends SceneTree

var failures = 0

func _initialize() -> void:
	call_deferred("_run")

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error("WORLD_REGIONS: " + message)

func _run() -> void:
	_check_native_composition()
	var profile = TerrainGenerationProfile.new()
	WorldRegions.clear_cache()
	var area = Rect2i(-80000, -50000, 160000, 100000)
	var plans = WorldRegionPlanner.query(area, 12345, profile)
	check(not plans.is_empty() and WorldRegions.stats().builds == 0, "planning does not materialize fields")
	for plan in plans:
		var again = WorldRegionPlanner.at(plan.address, 12345, profile)
		check(again.id == plan.id and again.seed_value == plan.seed_value and again.bounds == plan.bounds, "plans are coordinate-addressed and independent of query order")
		check(WorldRegionPlanner.address_at(plan.center) == plan.address, "jitter stays in the planning cell")
		for other in plans:
			if plan.id != other.id:
				check(Vector2(plan.center - other.center).length() >= WorldRegionPlanner.MIN_SEPARATION, "regions have disjoint bounded influences")
	check(WorldRegionPlanner.at(Vector2i(2147483647, 0), 12345, profile) == null, "out-of-world plans are rejected before coordinate multiplication")
	var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, 12345, profile)
	check(arch.is_read_only() and arch.landforms.is_read_only() and arch.landforms[0].is_read_only(), "published region containers are immutable")
	ArchipelagoAtlas.archipelago(Vector2i.ZERO, 12345, profile)
	check(WorldRegions.stats().builds == 1 and WorldRegions.stats().hits == 1, "the typed island view reuses the common region cache")
	_check_exchange(arch)
	var recipe: Dictionary = arch.islands[0]
	IslandGeometry.clear_cache()
	var first = IslandGeometry.generate(recipe, 12345, profile, arch)
	var second = IslandGeometry.generate(recipe, 12345, profile, arch)
	check(IslandGeometry.stats().builds == 1 and first.context != second.context, "geometry is shared while decoration contexts are worker-owned")
	first.context.land[0] = 1
	first.context.islands[0].cells = -1
	first.heights[0] = 123.0
	check(second.context.land[0] == 0 and second.context.islands[0].cells > 0 and second.heights[0] < 0.0, "caller mutations cannot change cached geometry or another worker")
	var local_region = arch.duplicate()
	local_region.landforms = [recipe]
	var sampled = WorldEnvironmentSampler.sample(recipe.bounds.position, recipe.bounds.size, 12345, profile, [local_region])
	var ids: PackedInt32Array = sampled.landforms[0].identities
	var coarse_ids = TerrainKernel.new().feature_grid(recipe.bounds.position, recipe.bounds.size, [arch])
	var ocean = second.context.ocean_water()
	var exclusive_ocean = 0
	var formerly_exclusive = 0
	for cell in range(ids.size()):
		if ocean[cell] != 0:
			exclusive_ocean += int(ids[cell] != 0)
			formerly_exclusive += int(coarse_ids[cell] != 0)
	check(formerly_exclusive > 100 and exclusive_ocean == 0, "production open water ignores coarse island-ID rectangles while keeping finished land and pools exclusive")
	var decoration_only = profile.copy()
	decoration_only.tree_density = 0.0
	IslandGeometry.generate(recipe, 12345, decoration_only, arch)
	check(IslandGeometry.stats().builds == 1, "decoration-only settings reuse finished geography")
	var no_pools = profile.copy()
	no_pools.pond_density = 0.0
	var changed = IslandGeometry.generate(recipe, 12345, no_pools, arch)
	check(IslandGeometry.stats().builds == 2 and changed.context.pond_count == 0, "geometry settings invalidate the shared baseline")
	var content = ContentCatalog.built_in()
	OceanTerrain.clear_cache()
	var decorated = OceanTerrain.generate_island(recipe, 12345, profile, content, arch)
	var center: Vector2i = recipe.center - recipe.bounds.position
	var before = decorated.world.get_cell(center.x, center.y, 0)
	decorated.world.set_cell(center.x, center.y, 0, WorldTypes.Tile.WATER)
	var again = OceanTerrain.generate_island(recipe, 12345, profile, content, arch)
	check(again.world.get_cell(center.x, center.y, 0) == before and OceanTerrain.stats().builds == 1, "mutable caller worlds do not leak edits into cached decoration")
	print("WORLD_REGIONS_RESULT: ", "PASS" if failures == 0 else "FAIL", "; failures=", failures)
	quit(0 if failures == 0 else 1)

func _check_exchange(arch: Dictionary) -> void:
	var directory = OS.get_user_data_dir().path_join("regions-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_absolute(directory) != OK:
		check(false, "create private exchange fixture")
		return
	var writer = WorldRegions.RegionExchange.new(directory, true)
	var host = WorldRegions.RegionExchange.new(directory, false)
	var key = "test-world"
	check(host.read(key).is_empty(), "cold host can fall back to local generation")
	writer.publish(key, arch)
	var from_disk = host.read(key)
	check(from_disk == arch, "every island, feature and elevation survives interprocess transfer")
	host.publish(key, {"wrong": true})
	check(writer.read(key).is_empty() and host.read(key) == arch, "only gateway publishes and only hosts consume")
	var other = "other-seed"
	for i in range(256):
		other = "other-seed-%d" % i
		if writer._path(other) == writer._path(key): break
	check(writer._path(other) == writer._path(key), "exercise a direct slot collision")
	writer.publish(other, {"other": true})
	check(host.read(key).is_empty() and host.read(other).get("other", false), "a slot collision never returns the wrong region")
	var damaged = FileAccess.open(writer._path(key), FileAccess.WRITE)
	damaged.store_64(0)
	damaged.close()
	check(host.read(other).is_empty(), "damaged transfer falls back to generation")
	DirAccess.remove_absolute(writer._path(key))
	DirAccess.remove_absolute(directory)

func _check_native_composition() -> void:
	var kernel = TerrainKernel.new()
	var metadata = [{"id": "activity-area", "bounds": Rect2i(-32, -32, 64, 64)}]
	var environment = WorldEnvironmentSampler.sample(Vector2i(-16, -16), Vector2i(2, 2), 12345, TerrainGenerationProfile.new(), metadata, 32)
	check(environment.heights == kernel.seabed_grid(Vector2i(-16, -16), Vector2i(2, 2), 12345, [], 32) and environment.landforms.is_empty(), "metadata-only regions leave background geography unchanged")
	var base = PackedFloat32Array([-100, -100, -100, -100])
	var identities = PackedInt32Array([0, 2, 2, 0])
	var overlay = PackedFloat32Array([-9, -3, 7, -5])
	var ocean = PackedByteArray([0, 1, 0, 1])
	var composed = kernel.compose_island_grid(Vector2i(-2, -1), Vector2i(4, 1), base, identities, Rect2i(-2, -1, 4, 1), 1, overlay, ocean)
	check(composed.heights == PackedFloat32Array([-9, -100, 7, -5]) and composed.features == PackedInt32Array([1, 2, 1, 0]), "finished pools and land resolve their identity outside coarse feature footprints")
	check(base == PackedFloat32Array([-100, -100, -100, -100]) and overlay[0] == -9, "composition does not mutate source buffers")
	var open_water = PackedByteArray([1, 1, 1, 1])
	var first = kernel.compose_island_grid(Vector2i.ZERO, Vector2i(4, 1), base, PackedInt32Array([0, 0, 0, 0]), Rect2i(0, 0, 4, 1), 1, PackedFloat32Array([-12, -11, -10, -9]), open_water)
	var second = kernel.compose_island_grid(Vector2i.ZERO, Vector2i(4, 1), first.heights, first.features, Rect2i(0, 0, 4, 1), 2, PackedFloat32Array([-8, -9, -10, -11]), open_water)
	var reverse = kernel.compose_island_grid(Vector2i.ZERO, Vector2i(4, 1), base, PackedInt32Array([0, 0, 0, 0]), Rect2i(0, 0, 4, 1), 2, PackedFloat32Array([-8, -9, -10, -11]), open_water)
	reverse = kernel.compose_island_grid(Vector2i.ZERO, Vector2i(4, 1), reverse.heights, reverse.features, Rect2i(0, 0, 4, 1), 1, PackedFloat32Array([-12, -11, -10, -9]), open_water)
	check(second.heights == PackedFloat32Array([-8, -9, -10, -9]) and second.heights == reverse.heights and second.features == PackedInt32Array([0, 0, 0, 0]), "overlapping open-water slopes combine continuously in either order without acquiring island IDs")
	var coarse = kernel.compose_island_grid(Vector2i(-2, -1), Vector2i(2, 1), PackedFloat32Array([-100, -100]), PackedInt32Array([1, 2]), Rect2i(-2, -1, 4, 1), 1, overlay, ocean, 2)
	check(coarse.heights == PackedFloat32Array([composed.heights[0], composed.heights[2]]), "strided composition samples exactly the same finished heights")
	check(kernel.compose_island_grid(Vector2i.ZERO, Vector2i(2, 1), base, identities, Rect2i(0, 0, 4, 1), 1, overlay, ocean).is_empty(), "malformed sample buffers are rejected")
	var chunks = kernel.land_chunks(Vector2i(-1, -1), Vector2i(2, 2), PackedFloat32Array([1, 1, 1, 1]))
	check(chunks == [Vector2i(-1, -1), Vector2i(0, -1), Vector2i(-1, 0), Vector2i.ZERO], "finished coast footprints use correct signed chunk boundaries")
