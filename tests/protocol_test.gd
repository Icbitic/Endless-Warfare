extends SceneTree

func _initialize():
	assert(GameProtocol.VERSION == 8)
	assert(GameProtocol.chunk_coords([-31249999, 31249999]))
	assert(not GameProtocol.chunk_coords([31250000, 0]))
	assert(not GameProtocol.chunk_coords([0.5, 0]))
	assert(GameProtocol.command_shape({"type": "place_tile", "position": [-1, 0], "tile": 5}))
	assert(not GameProtocol.command_shape({"type": "place_tile", "position": [-1, 0]}))
	assert(not GameProtocol.command_shape({"type": "place_tile", "position": [-1, 0], "tile": 5, "admin": true}))
	assert(not GameProtocol.command_shape({"type": "unknown", "position": [-1, 0]}))
	assert(GameProtocol.failure("fenced", "Different wording").retryable)
	assert(not GameProtocol.failure("forbidden", "fenced appears in text").retryable)
	# The actual framing implementation accepts a worst-case bounded snapshot.
	var wire = FrameConnection.new()
	var edits = {}
	for i in range(GameProtocol.EDIT_PAGE):
		edits["%d:%d:5" % [1000000000 - i, -1000000000]] = -1
	assert(wire.send({"type": "reply", "state": {"edits": edits}}))
	assert(not wire.closed)
	wire.close()
	print("PROTOCOL_RESULT: PASS")
	quit()
