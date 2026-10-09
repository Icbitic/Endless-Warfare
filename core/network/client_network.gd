class_name ClientNetwork
extends Node

signal message_received(message: Dictionary)
signal connection_status(message: String)
var wire: FrameConnection
var address = "127.0.0.1"
var port = 24567
var credential = ""
var ready_for_commands = false
var _tls_enabled = false
var _tls_ca: X509Certificate
var _enabled = false
var _hello_sent = false
var _retry_at = 0
var _ping_at = 0
var _attempt = 0

func join_game(host: String, host_port: int, token: String, secure: bool = false, ca_file: String = "") -> Error:
	if host.is_empty() or host.length() > 253 or host_port < 1024 or host_port > 65535 or token.length() != 64:
		return ERR_INVALID_PARAMETER
	disconnect_game()
	address = host
	port = host_port
	credential = token
	_tls_enabled = secure or address not in ["127.0.0.1", "::1", "localhost"]
	_tls_ca = null
	if not ca_file.is_empty():
		_tls_ca = X509Certificate.new()
		if _tls_ca.load(ca_file) != OK:
			return ERR_FILE_CANT_READ
	_enabled = true
	_attempt = 0
	_connect()
	return OK

func _connect():
	wire = FrameConnection.new()
	if _tls_enabled:
		wire.use_tls(TLSOptions.client(_tls_ca), false, address)
	wire.connect_to(address, port)
	_hello_sent = false
	connection_status.emit("Connecting to %s:%d…" % [address, port])

func disconnect_game():
	_enabled = false
	ready_for_commands = false
	if wire:
		wire.close()

func send(message: Dictionary) -> bool:
	return ready_for_commands and wire != null and wire.send(message)

func _process(_delta: float):
	if not _enabled:
		return
	var now = Time.get_ticks_msec()
	if wire == null:
		if now >= _retry_at:
			_connect()
		return
	for message in wire.poll():
		if message.get("type") == "welcome":
			ready_for_commands = true
			_attempt = 0
			connection_status.emit("Connected. Changes are saved by the server.")
		elif message.get("type") == "rejected":
			connection_status.emit(message.get("error", "Connection rejected"))
			disconnect_game()
		message_received.emit(message)
	if not _enabled:
		return
	if wire.closed:
		ready_for_commands = false
		connection_status.emit("Disconnected; reconnecting…")
		wire = null
		_attempt += 1
		_retry_at = now + mini(5000, _attempt * 1000)
		return
	if not _hello_sent and wire.peer.get_status() == StreamPeerTCP.STATUS_CONNECTED:
		_hello_sent = true
		wire.send({"type": "hello", "protocol": GameProtocol.VERSION, "credential": credential})
	if ready_for_commands and now >= _ping_at:
		_ping_at = now + 10000
		wire.send({"type": "ping"})
	if now - wire.last_activity > 60000:
		wire.close("Gateway timed out")
