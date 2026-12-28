extends SceneTree

func _initialize() -> void:
	var profile = TerrainGenerationProfile.new()
	for address in [Vector2i(2,-3),Vector2i(3,-3),Vector2i(3,-4),Vector2i(4,-4),Vector2i(5,-4)]:
		var arch = ArchipelagoAtlas.archipelago(address,99,profile)
		if arch.is_empty(): continue
		var recipe: Dictionary = arch.islands[0]
		for candidate in arch.islands:
			if candidate.bounds.get_area() > recipe.bounds.get_area(): recipe = candidate
		var island = OceanTerrain.generate_island(recipe,99,profile,ContentCatalog.built_in(),arch)
		var center: Vector2i = recipe.bounds.size/2
		var chosen = center
		var distance = INF
		for coords in island.world.chunks:
			for p in island.world.chunks[coords].objects:
				if p.z != WorldTypes.Layer.PLANT or island.world.chunks[coords].objects[p] != WorldTypes.Tile.TREE: continue
				var cell = coords*32+Vector2i(p.x,p.y)
				var d = (cell-center).length_squared()
				if d < distance:
					distance = d
					chosen = cell
		chosen += recipe.bounds.position
		var result = {"target":[chosen.x,chosen.y],"region":[address.x,address.y],"seed":99}
		FileAccess.open(OS.get_cmdline_user_args()[0],FileAccess.WRITE).store_string(JSON.stringify(result))
		print(JSON.stringify(result))
		quit()
		return
	push_error("No destination found")
	quit(1)
