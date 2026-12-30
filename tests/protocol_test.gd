extends SceneTree

func _initialize():
	if GameProtocol.VERSION != 11:
		push_error("Expected protocol 11 for named settlement signs")
		quit(1)
		return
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
	var burst := FrameConnection.new()
	for i in 9:
		if i % 2:
			assert(burst.send({"type": "result", "id": "page:%d" % i}))
		else:
			assert(burst.send({"type": "chunk", "id": i}))
		assert(burst.send({"type": "event", "id": i}))
	for packet in burst._output: burst._input.append_array(packet)
	var seen := 0
	while not burst._input.is_empty():
		var batch := burst._take_frames()
		assert(not batch.is_empty())
		var snapshots := 0
		for message in batch:
			var index := seen / 2
			if seen % 2:
				assert(message.type == "event" and message.id == index)
			else:
				if index % 2:
					assert(message.type == "result" and message.id == "page:%d" % index)
				else:
					assert(message.type == "chunk" and message.id == index)
				snapshots += 1
			seen += 1
		assert(snapshots <= FrameConnection.SNAPSHOTS_PER_POLL)
	assert(seen == 18)
	burst.close()
	print("PROTOCOL_RESULT: PASS")
	quit()
