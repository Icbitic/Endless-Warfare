extends SceneTree

# Read-only chart export. Ownership is sampled directly from DomainAtlas;
# coastlines and depth use the finished terrain geometry, without world saves.
const LAND_RESOLUTION = 2048

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args = OS.get_cmdline_user_args()
	var directory = args[0] if not args.is_empty() else "res://builds/domain-map"
	var seed_value = int(args[1]) if args.size() > 1 else 12345
	var area = Rect2i(-40000, -25000, 80000, 50000)
	DirAccess.make_dir_recursive_absolute(directory)
	var profile = TerrainGenerationProfile.new()
	var atlas = DomainAtlas.new(seed_value, profile)
	var arches = OceanAtlas.query(area.grow(DomainAtlas.WATER_REACH + 32), seed_value, profile.ocean_density, profile.ocean_island_scale)
	var result = {"seed": seed_value, "area": _rect(area), "chunk_size": 32,
		"ocean_domain_chunks": DomainAtlas.OCEAN_BLOCK_CHUNKS,
		"generator_version": TerrainGenerationProfile.VERSION, "coastal_reach_tiles": DomainAtlas.COASTAL_REACH,
		"shelf_reach_tiles": DomainAtlas.WATER_REACH, "shelf_depth": DomainEnvelope.SHELF_DEPTH,
		"archipelagos": [], "source": "DomainAtlas.domain_for_chunk + IslandGeometry"}
	var total_islands = 0
	var started = Time.get_ticks_msec()
	for arch in arches:
		var start = Time.get_ticks_msec()
		var reach = DomainAtlas.OWNERSHIP_REACH
		var first = WorldData.chunk_at(arch.center - Vector2i.ONE * reach)
		var last = WorldData.chunk_at(arch.center + Vector2i.ONE * reach)
		var chunks = Rect2i(first, last - first + Vector2i.ONE)
		var cells = Rect2i(chunks.position * 32, chunks.size * 32)
		var owners = Image.create(chunks.size.x, chunks.size.y, false, Image.FORMAT_RGB8)
		owners.fill(Color.BLACK)
		var ids = {}
		var entry = {"id": arch.id, "center": [arch.center.x, arch.center.y],
			"chunks": _rect(chunks), "cells": _rect(cells), "islands": [], "islets": arch.landforms.size() - arch.islands.size(),
			"owners": "owners-%d.png" % result.archipelagos.size(),
			"land": "land-%d.png" % result.archipelagos.size(),
			"depths": "depths-%d.bin" % result.archipelagos.size()}
		var partition = atlas.partition(arch.address)
		entry.partition = partition.statistics
		var depth_file = FileAccess.open(directory.path_join(entry.depths), FileAccess.WRITE)
		if depth_file == null:
			quit(1)
			return
		depth_file.store_buffer(DomainEnvelope.geography(chunks, seed_value, [arch], profile).depths.to_byte_array())
		depth_file.close()
		for recipe in arch.islands:
			var code = entry.islands.size() + 1
			ids["island:" + recipe.id] = code
			entry.islands.append({"id": recipe.id, "center": [recipe.center.x, recipe.center.y],
				"radius": recipe.radius, "bounds": _rect(recipe.bounds), "habitable": recipe.habitable,
				"code": code, "group": recipe.get("group", "outlying")})
		for y in range(chunks.size.y):
			for x in range(chunks.size.x):
				var domain = atlas.domain_for_chunk(chunks.position + Vector2i(x, y))
				if domain.begins_with("island:"):
					if not ids.has(domain):
						push_error("Unexpected intersecting archipelago domain: " + domain)
						quit(1)
						return
					var code: int = ids[domain]
					owners.set_pixel(x, y, Color8(code & 255, (code >> 8) & 255, 0))
			if y % 32 == 0:
				await process_frame
		if owners.save_png(directory.path_join(entry.owners)) != OK:
			quit(1)
			return
		# Alpha contains actual above-sea-level land; no circles stand in for coasts.
		var land = Image.create(LAND_RESOLUTION, LAND_RESOLUTION, false, Image.FORMAT_RGBA8)
		land.fill(Color.TRANSPARENT)
		var scale = Vector2.ONE * LAND_RESOLUTION / Vector2(cells.size)
		var land_cells = 0
		for recipe in arch.landforms:
			var heights: PackedFloat32Array = IslandGeometry.generate(recipe, seed_value, profile, arch).heights
			if heights.size() != recipe.bounds.size.x * recipe.bounds.size.y:
				push_error("Finished elevation export failed: " + recipe.id)
				quit(1)
				return
			var begin = Vector2i((Vector2(recipe.bounds.position - cells.position) * scale).floor()).max(Vector2i.ZERO)
			var end = Vector2i((Vector2(recipe.bounds.end - cells.position) * scale).ceil()).min(Vector2i.ONE * LAND_RESOLUTION)
			for y in range(begin.y, end.y):
				for x in range(begin.x, end.x):
					var cell = cells.position + Vector2i(((Vector2(x, y) + Vector2.ONE * 0.5) / scale).floor())
					if not recipe.bounds.has_point(cell):
						continue
					var local: Vector2i = cell - recipe.bounds.position
					if heights[local.y * recipe.bounds.size.x + local.x] > 0.0:
						land.set_pixel(x, y, Color.WHITE)
						land_cells += 1
		if land.save_png(directory.path_join(entry.land)) != OK:
			quit(1)
			return
		entry.land_pixels = land_cells
		result.archipelagos.append(entry)
		total_islands += arch.islands.size()
		print("DOMAIN_CHART_ARCH ", arch.id, ": ", arch.islands.size(), " islands; ", chunks.size,
			" chunks; ", (Time.get_ticks_msec() - start) / 1000.0, "s")
		await process_frame
	var file = FileAccess.open(directory.path_join("atlas.json"), FileAccess.WRITE)
	if file == null:
		quit(1)
		return
	file.store_string(JSON.stringify(result, "\t"))
	file.close()
	print("DOMAIN_CHART_RESULT: PASS; ", arches.size(), " archipelagos; ", total_islands,
		" islands; ", (Time.get_ticks_msec() - started) / 1000.0, "s; ", directory)
	quit(0)

func _rect(value: Rect2i) -> Array:
	return [value.position.x, value.position.y, value.size.x, value.size.y]
