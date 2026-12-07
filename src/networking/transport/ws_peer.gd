class_name WsPeer
extends NetPeer
## WebSocket connection (binary frames only). Client side: connect_to_url(). Server side: accepted().
## wss:// uses the platform's default TLS verification; it is never disabled here.

const MAX_PACKETS_PER_POLL: int = 128

var ws := WebSocketPeer.new()
var handshake_timeout_ms: int = 5000
var _tls: StreamPeerTLS = null
var _tcp: StreamPeerTCP = null
var _started_ms: int = 0
var _closing_since_ms: int = 0
var _inbox: Array[PackedByteArray] = []
var _server_side: bool = false
var _ws_started: bool = true


## Client connection. Returns null when the URL is not a valid ws:// or wss:// address.
static func connect_to_url(url: String, inbound_bytes: int = 1 << 20) -> WsPeer:
	if not (url.begins_with("ws://") or url.begins_with("wss://")):
		return null
	var p := WsPeer.new()
	p.ws.inbound_buffer_size = inbound_bytes
	p.ws.outbound_buffer_size = 1 << 15
	p.ws.max_queued_packets = 256
	p.ws.handshake_timeout = 10.0
	p.handshake_timeout_ms = 10000
	p.remote_address = url
	p._started_ms = Time.get_ticks_msec()
	if p.ws.connect_to_url(url) != OK:
		return null
	return p


## Server side: wraps an accepted TCP connection (optionally terminating TLS itself).
static func accepted(stream: StreamPeerTCP, tls_options: TLSOptions = null) -> WsPeer:
	var p := WsPeer.new()
	p._server_side = true
	p.ws.inbound_buffer_size = 1 << 14
	p.ws.outbound_buffer_size = 1 << 20
	p.ws.max_queued_packets = 128
	p.ws.handshake_timeout = 5.0
	p.remote_address = stream.get_connected_host()
	p._started_ms = Time.get_ticks_msec()
	p._tcp = stream
	if tls_options != null:
		p._tls = StreamPeerTLS.new()
		p._ws_started = false
		if p._tls.accept_stream(stream, tls_options) != OK:
			p.state = NetPeer.State.CLOSED
			p.close_reason = "tls"
	elif p.ws.accept_stream(stream) != OK:
		p.state = NetPeer.State.CLOSED
		p.close_reason = "handshake"
	return p


func poll() -> void:
	if state == NetPeer.State.CLOSED and ws.get_ready_state() == WebSocketPeer.STATE_CLOSED:
		return
	if _tls != null and not _ws_started:
		_tls.poll()
		var st: int = _tls.get_status()
		if st == StreamPeerTLS.STATUS_CONNECTED:
			if ws.accept_stream(_tls) != OK:
				_fail("handshake")
				return
			_ws_started = true
		elif st == StreamPeerTLS.STATUS_HANDSHAKING:
			_check_timeout()
			return
		else:
			_fail("tls")
			return
	ws.poll()
	match ws.get_ready_state():
		WebSocketPeer.STATE_CONNECTING:
			_check_timeout()
		WebSocketPeer.STATE_OPEN:
			if state == NetPeer.State.CONNECTING:
				state = NetPeer.State.OPEN
			var n: int = 0
			while ws.get_available_packet_count() > 0 and n < MAX_PACKETS_PER_POLL:
				n += 1
				var pkt: PackedByteArray = ws.get_packet()
				if ws.was_string_packet():
					close(1003, "binary frames only")
					return
				_inbox.append(pkt)
		WebSocketPeer.STATE_CLOSING:
			if state != NetPeer.State.CLOSED:
				state = NetPeer.State.CLOSED
				close_code = ws.get_close_code()
		WebSocketPeer.STATE_CLOSED:
			if state != NetPeer.State.CLOSED:
				state = NetPeer.State.CLOSED
				close_code = ws.get_close_code()
				close_reason = ws.get_close_reason()
	if state == NetPeer.State.CLOSED and _closing_since_ms > 0 and Time.get_ticks_msec() - _closing_since_ms > 2000:
		_force_drop()


func _check_timeout() -> void:
	if Time.get_ticks_msec() - _started_ms > handshake_timeout_ms:
		_fail("handshake timeout")


func _fail(reason: String) -> void:
	state = NetPeer.State.CLOSED
	close_reason = reason
	_force_drop()


func _force_drop() -> void:
	ws.close()
	if _tcp != null:
		_tcp.disconnect_from_host()


func send(bytes: PackedByteArray) -> bool:
	if state != NetPeer.State.OPEN or ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return false
	return ws.send(bytes, WebSocketPeer.WRITE_MODE_BINARY) == OK


func recv() -> Array[PackedByteArray]:
	var out: Array[PackedByteArray] = _inbox
	_inbox = []
	return out


func buffered() -> int:
	if ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return 0
	return ws.get_current_outbound_buffered_amount()


func close(code: int = 1000, reason: String = "") -> void:
	if state == NetPeer.State.CLOSED and _closing_since_ms > 0:
		return
	var was_open: bool = ws.get_ready_state() == WebSocketPeer.STATE_OPEN
	state = NetPeer.State.CLOSED
	close_code = code
	if close_reason == "":
		close_reason = reason
	_closing_since_ms = Time.get_ticks_msec()
	if was_open or ws.get_ready_state() == WebSocketPeer.STATE_CONNECTING:
		ws.close(code, reason.left(100))
	else:
		_force_drop()


## True when the underlying socket is completely closed (nothing left to flush).
func finished() -> bool:
	return state == NetPeer.State.CLOSED and ws.get_ready_state() == WebSocketPeer.STATE_CLOSED
