class_name VegetationPass
extends GenerationStage

# Habitat-weighted woodland proposals compete for root space across the whole
# island. Chunk boundaries and traversal order never define a stand's shape.
const EMERGENT_SPACING = 10.0
func _init() -> void:
	super(&"vegetation", [&"tideline"])

func generate(run: TerrainGenerationRun) -> Dictionary:
	var world = run.world
	var context = run.context
	var counts = {"trees": 0, "dead_trees": 0, "bushes": 0}
	if not world.content.has_flag(WorldTypes.Tile.LAND, ContentCatalog.Flag.SUPPORTS_OBJECTS):
		return counts
	if context.profile.tree_density == 0.0 and context.profile.bush_density == 0.0:
		return counts
	var woodland_distribution = WoodlandDistribution.new(context)
	var seed_value = context.stage_seed(43)
	var habitat = context.habitat()
	# The cheap rejection must bound the regional stand gain too, otherwise
	# dense forest cores silently lose valid proposals before habitat sampling.
	var candidate_limit = context.profile.tree_density * woodland_distribution.maximum_density() * 1.12 + context.profile.bush_density * 1.85 * 1.25
	# Avoid six world/dictionary lookups per candidate. Previous passes have
	# finished their overlays, so this worker-owned occupancy buffer is stable.
	var occupied = PackedByteArray()
	occupied.resize(context.land.size())
	var warm_woodland = not context.climate.is_empty() and context.climate.region in [WorldClimate.Region.EQUATORIAL,WorldClimate.Region.SUBTROPICAL]
	var side = context.size
	var chunks_per_row = ceili(float(side) / WorldTypes.CHUNK_SIZE)
	var ground_chunks: Array[PackedInt32Array] = []
	ground_chunks.resize(chunks_per_row * chunks_per_row)
	var supports_plants = PackedByteArray()
	supports_plants.resize(world.content.count())
	for tile in range(supports_plants.size()):
		supports_plants[tile] = int(world.content.has_flag(tile, ContentCatalog.Flag.SUPPORTS_OBJECTS))
	for coords in world.chunks:
		var chunk: WorldChunkData = world.chunks[coords]
		ground_chunks[coords.y * chunks_per_row + coords.x] = chunk.terrain
		if not chunk.settlement.is_empty():
			# Keep drying yards and paths to shared fixtures open. Trees can
			# still colonise the broken floor of an abandoned room.
			for i in range(WorldChunkData.Settlement.CELLS):
				if not chunk.settlement[i + WorldChunkData.Settlement.CELLS]: continue
				var cell = coords * WorldTypes.CHUNK_SIZE + Vector2i(i % WorldTypes.CHUNK_SIZE, i / WorldTypes.CHUNK_SIZE)
				occupied[cell.y * side + cell.x] = 1
		for local in chunk.objects:
			var pos = coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)
			var index = pos.y * side + pos.x
			if chunk.objects[local] in [WorldTypes.Tile.TREE, WorldTypes.Tile.DEAD_TREE]: occupied[index] = 2
			elif occupied[index] == 0: occupied[index] = 1
	# Keep a clear line of sight from the workshops to the shore.
	# Low plants can still colonise the edges of the path.
	for site in context.ruins:
		if not site.has("landing"): continue
		var shore: Vector2i = site.landing
		var bounds: Rect2i = site.bounds
		var gate = shore.clamp(bounds.position, bounds.end - Vector2i.ONE)
		var slip = Rect2i(gate.min(shore), (shore - gate).abs() + Vector2i.ONE)
		var apron = slip.grow(1).intersection(Rect2i(0, 0, side, side))
		for y in range(apron.position.y, apron.end.y):
			for x in range(apron.position.x, apron.end.x):
				if not occupied[y * side + x]: occupied[y * side + x] = 1
	# Proposals keep their source row order. Only a few choices near the
	# waterline depend on the climate and the shape of the bay.
	var kernel = TerrainKernel.new()
	var source = woodland_distribution.stand_parameters(context)
	source.merge({"seed": seed_value, "warm": warm_woodland, "occupied": occupied, "limit": candidate_limit,
		"bush_density": context.profile.bush_density, "coast": habitat.coast_distance,
		"water": habitat.water_distance, "moisture": habitat.moisture, "dead_tree_ratio": context.profile.dead_tree_ratio,
		"origin": world.climate_offset, "period": WorldGeography.CIRCUMFERENCE,
		"species_seed": world.climate_seed + WorldClimate.SPECIES_SALT,
		"crown_bands": WorldClimate.crown_bands(world.climate_offset.y, side) if warm_woodland else PackedInt32Array(),
		"root_spacing": woodland_distribution.root_spacing, "emergent_spacing": EMERGENT_SPACING,
		"crown_spacing": lerpf(5.5,1.75,woodland_distribution.closed_canopy)})
	if not context.climate.is_empty():
		source.merge({"district_heights":run.heights, "district_pools":habitat.pool_distance, "district_seed":world.climate_seed})
	var proposals = kernel.vegetation_proposals(source, woodland_distribution.noise_fields(), ground_chunks, supports_plants)
	assert(not proposals.is_empty(), "Native vegetation proposals failed")
	var cells: PackedInt32Array = proposals.cells
	var tiles: PackedInt32Array = proposals.ordinary
	var mature: PackedByteArray = proposals.mature
	var sheltered: PackedInt32Array = proposals.sheltered
	for i in proposals.conditional:
		var pos = Vector2i(cells[i] % side, cells[i] / side)
		var geographic = pos + world.climate_offset
		if tiles[i] != sheltered[i]:
			if WorldClimate.mangrove_site(world,pos) and WorldClimate.species(geographic,world.climate_seed,true) == "mangrove":
				tiles[i] = sheltered[i]
				mature[i] = 1
		else:
			geographic.x = WorldGeography.wrap_x(geographic.x)
			mature[i] = int(WorldClimate.moisture_at(Vector2(geographic),world.climate_seed) >= WorldClimate.DRY_WOODLAND_MOISTURE)
	var planted = kernel.plant_woodland(source, cells, tiles, mature)
	assert(not planted.is_empty(), "Native root spacing failed")
	# Only newly occupied cells of the private generation snapshot are
	# returned. Live worlds keep their usual notification and validation path.
	for coords: Vector2i in planted.chunks:
		var additions: Dictionary = planted.chunks[coords]
		if world.notifications_enabled:
			var base = coords * WorldTypes.CHUNK_SIZE
			for local: Vector3i in additions:
				world.set_cell(base.x + local.x, base.y + local.y, local.z, additions[local])
		else:
			var chunk: WorldChunkData = world.chunks[coords]
			chunk.objects.merge(additions)
			chunk.revision += additions.size()
			world.revision += additions.size()
	planted.erase("chunks")
	return planted
