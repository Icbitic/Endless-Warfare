extends SceneTree

func _initialize() -> void:
	var snapshot = RegionFixture.new(99)
	for y in range(-10,-3):
		for x in range(6,18):
			var islands = snapshot.fetch(Vector3i(x,y,MapPages.ISLANDS))
			if islands.is_empty(): continue
			var chosen = Vector2i(x,y)*8192 + Vector2i(islands.decode_s32(0),islands.decode_s32(4))
			var result = {"target":[chosen.x,chosen.y],"region":[x,y],"seed":99}
			FileAccess.open(OS.get_cmdline_user_args()[0],FileAccess.WRITE).store_string(JSON.stringify(result))
			print(JSON.stringify(result))
			quit()
			return
	quit(1)
