extends PersistObject

signal tested(result)

var persist_value = "null"

func _ready():
	add_to_group("Persist")

func save():
	var save_dict = {
		"filename": get_scene_file_path(),
		"parent" : get_parent().get_path(),
		"persist_value": "ok"
	}
	return save_dict

func test():
	var result = true
	if Settings.enable_test_set:
		GameLogger.info("Starting testing game functions.")
		var initial_time = Time.get_ticks_msec()
		
		# Test game saving.
		if persist_value == "ok":
			GameLogger.info("Game saving tested successfully")
		else:
			result = false
			GameLogger.error("Failed to test game saving.")
		
		var res = $Test2.test()
		
		if res:
			GameLogger.info("Game in-stages saving tested successfully")
		else:
			result = false
			GameLogger.error("Failed to test game in-stages saving.")
		
		emit_signal("tested", result)
		
		var final_time = Time.get_ticks_msec()
		GameLogger.info("Finished testing game functions in " +
				str(((final_time as float) - (initial_time as float)) / 1000) + "s.")
	
