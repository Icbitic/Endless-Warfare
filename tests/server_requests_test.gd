extends SceneTree

class TestKernel extends RefCounted:
	var accepting = true
	var submitted: Array[Dictionary] = []
	func submit(value: String) -> bool:
		if not accepting:
			return false
		submitted.append(JSON.parse_string(value))
		return true

class TestServer extends Node:
	var boot = "request-test-boot"
	var config = {"world": "request-test-world"}
	var kernel = TestKernel.new()
	var serving = true
	var domain_planning = TestPlanning.new()

class TestPlanning extends RefCounted:
	var calls = 0
	func prepare(_coords: Vector2i, _callback: Callable, _alive: Callable = Callable()) -> bool:
		calls += 1
		return false

class TestWire extends RefCounted:
	var sent: Array[Dictionary] = []
	func send(message: Dictionary) -> bool:
		sent.append(message)
		return true

func _initialize():
	var server = TestServer.new()
	var requests = NativeRequests.new(server)
	var replies: Array[Dictionary] = []
	var collect = func(result: Dictionary): replies.append(result)
	requests.db({"op": "manifest"}, collect)
	var expired: String = server.kernel.submitted.back().request_id
	assert(server.kernel.submitted.back().world == server.config.world)
	# Advancing this recorded deadline tests the real expiration path without a
	# 45-second sleep or an injectable clock in the production service.
	requests.callbacks[expired].deadline = Time.get_ticks_msec() - 1
	requests.expire()
	assert(replies.size() == 1 and replies.back().code == "timeout" and replies.back().retryable)
	requests.db({"op": "manifest"}, collect)
	var retried: String = server.kernel.submitted.back().request_id
	assert(expired != retried)
	requests.complete(expired, {"ok": true, "value": "late committed response"})
	assert(replies.size() == 1 and requests.callbacks.has(retried))
	requests.complete(retried, {"ok": true, "value": "retried response"})
	requests.complete(retried, {"ok": true, "value": "duplicate response"})
	assert(replies.size() == 2 and replies.back().value == "retried response")
	assert(requests.callbacks.is_empty())
	server.kernel.accepting = false
	requests.db({"op": "manifest"}, collect)
	assert(replies.size() == 3 and replies.back().code == "busy" and replies.back().retryable)
	assert(requests.callbacks.is_empty())
	server.kernel.accepting = true
	requests.db({"op": "manifest"}, collect)
	var stopped: String = server.kernel.submitted.back().request_id
	requests.shutdown()
	requests.complete(stopped, {"ok": true})
	assert(replies.size() == 4 and replies.back().code == "unavailable")
	requests.db({"op": "manifest"}, collect)
	assert(replies.size() == 5 and replies.back().code == "unavailable")
	assert(requests.callbacks.is_empty() and server.kernel.submitted.size() == 3)
	var gateway = GatewayRouter.new(server)
	var wire = TestWire.new()
	var peer = {"wire": wire, "inflight": 24, "subscriptions": {}}
	var command = {"type": "command", "id": "overload", "command": {"type": "place_tile", "position": [0, 0], "tile": 5}}
	gateway.client_request(peer, command)
	assert(wire.sent.back().code == "busy" and wire.sent.back().retryable)
	gateway.client_request(peer, {"type": "chunk", "coords": [0, 0]})
	assert(wire.sent.back().code == "busy" and wire.sent.back().retryable)
	peer.inflight = 0
	command.command.tile = -1
	gateway.client_request(peer, command)
	assert(wire.sent.back().code == "invalid_request" and not wire.sent.back().retryable)
	command.command = []
	gateway.client_request(peer, command)
	assert(wire.sent.back().code == "invalid_request")
	assert(server.domain_planning.calls == 0)
	var host = HostRequests.new(server)
	host.host_request({"action": "command", "domain": "island:test", "epoch": 1, "command": []}, collect)
	assert(replies.size() == 6 and replies.back().code == "invalid_request")
	assert(server.domain_planning.calls == 0)
	server.free()
	print("SERVER_REQUESTS_RESULT: PASS")
	quit()
