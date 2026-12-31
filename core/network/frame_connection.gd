class_name FrameConnection
extends RefCounted

# The same bounded byte protocol is used between machines and on loopback.
const MAX_FRAME = GameProtocol.FRAME_BYTES
const MAX_QUEUED = 8 * MAX_FRAME
# A destination can return its entire nine-chunk halo in a single read.
# At 60 FPS, 120 decodes/s cover 80 terrain + 36 map requests/s in
# local play or 96 island pages/s when native terrain streaming is idle.
const SNAPSHOTS_PER_POLL = 2
var peer: StreamPeerTCP
var transport: StreamPeer
var tls: StreamPeerTLS
var _tls_options: TLSOptions
var _tls_name = ""
var _tls_started = false
var _no_delay_set = false
var closed = false
var error = ""
var _input = PackedByteArray()
var _output: Array[PackedByteArray] = []
var _offset = 0
var _queued = 0
var last_activity = Time.get_ticks_msec()

func _init():
	peer = StreamPeerTCP.new()
	transport = peer

func use_tls(options: TLSOptions, common_name: String):
	_tls_options = options
	_tls_name = common_name
	tls = StreamPeerTLS.new()

func connect_to(address: String, port: int) -> Error:
	return peer.connect_to_host(address, port)

func send(message: Dictionary) -> bool:
	if closed:
		return false
	var body = JSON.stringify(message).to_utf8_buffer()
	if body.size() > MAX_FRAME or _queued + body.size() + 4 > MAX_QUEUED:
		close("Connection queue exceeded")
		return false
	var frame = PackedByteArray()
	frame.resize(4)
	# Network byte order, independent of the host architecture.
	for i in range(4):
		frame[i] = (body.size() >> ((3 - i) * 8)) & 255
	frame.append_array(body)
	_output.append(frame)
	_queued += frame.size()
	return true

func poll() -> Array[Dictionary]:
	var messages: Array[Dictionary] = []
	if closed:
		return messages
	peer.poll()
	if peer.get_status() == StreamPeerTCP.STATUS_CONNECTING:
		if Time.get_ticks_msec() - last_activity > 10000:
			close("Connection timed out")
		return messages
	if peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		close("Connection closed")
		return messages
	if tls:
		if not _tls_started:
			_tls_started = true
			var result = tls.connect_to_stream(peer, _tls_name, _tls_options)
			if result != OK:
				close("TLS initialization failed")
				return messages
			transport = tls
		tls.poll()
		if tls.get_status() == StreamPeerTLS.STATUS_HANDSHAKING:
			if Time.get_ticks_msec() - last_activity > 10000:
				close("TLS handshake timed out")
			return messages
		if tls.get_status() != StreamPeerTLS.STATUS_CONNECTED:
			close("TLS verification or connection failed")
			return messages
	var write_budget = MAX_FRAME
	while not _output.is_empty() and write_budget > 0:
		var frame = _output[0]
		var part = frame.slice(_offset, mini(frame.size(), _offset + write_budget))
		var result = transport.put_partial_data(part)
		if result[0] != OK:
			close("Socket write failed")
			return messages
		var sent = int(result[1])
		if sent == 0:
			break
		_offset += sent
		_queued -= sent
		write_budget -= sent
		if _offset == frame.size():
			_output.pop_front()
			_offset = 0
	# TLS can expose a single record per read. Drain ready records up to
	# the same byte budget, without waiting for another frame per chunk.
	var read_budget = mini(MAX_FRAME, MAX_FRAME + 4 - _input.size())
	for record in 64:
		var available = mini(transport.get_available_bytes(),read_budget)
		if available <= 0: break
		var received = transport.get_data(available)
		if received[0] != OK:
			close("Socket read failed")
			return messages
		if received[1].is_empty(): break
		read_budget -= received[1].size()
		_input.append_array(received[1])
		last_activity = Time.get_ticks_msec()
		if not _no_delay_set:
			# A successful read confirms the asynchronous TCP connection. Some
			# backends briefly report CONNECTED before a refused socket settles.
			peer.set_no_delay(true)
			_no_delay_set = true
	return _take_frames()

# Leave the unconsumed suffix in wire order. In particular an event cannot
# overtake a snapshot. The next read only fills the remaining buffer space.
func _take_frames() -> Array[Dictionary]:
	var messages: Array[Dictionary] = []
	var snapshots = 0
	while _input.size() >= 4 and messages.size() < 64:
		var length = 0
		for i in range(4):
			length = (length << 8) | _input[i]
		if length < 2 or length > MAX_FRAME:
			close("Invalid frame length")
			break
		if _input.size() < length + 4:
			break
		var parser = JSON.new()
		if parser.parse(_input.slice(4, length + 4).get_string_from_utf8()) != OK or not parser.data is Dictionary:
			close("Invalid JSON frame")
			break
		messages.append(parser.data)
		_input = _input.slice(length + 4)
		if parser.data.get("type") == "chunk" or str(parser.data.get("id", "")).begins_with("page:"):
			snapshots += 1
			if snapshots == SNAPSHOTS_PER_POLL: break
	return messages

func close(reason: String = ""):
	if closed:
		return
	closed = true
	error = reason
	if tls:
		tls.disconnect_from_stream()
	peer.disconnect_from_host()
	_input.clear()
	_output.clear()
	_queued = 0
