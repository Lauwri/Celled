class_name WsListener
extends NetListener
## Accepts WebSocket connections on a TCP port. Optional TLS termination (certificate + key);
## normally TLS is terminated by the reverse proxy. Enforces the connection caps and a short
## handshake timeout, and keeps closing peers polled until their close frame is flushed.

const MAX_ACCEPT_PER_POLL: int = 16

var tcp := TCPServer.new()
var tls_options: TLSOptions = null
var handshake_timeout_ms: int = 5000
var _fresh: Array[WsPeer] = []
var _live: Array[WsPeer] = []
var rejected: int = 0


## Loads certificate + key (PEM files). Returns an error text, "" on success.
func configure_tls(cert_path: String, key_path: String) -> String:
	var cert := X509Certificate.new()
	var key := CryptoKey.new()
	if cert.load(cert_path) != OK:
		return "cannot load TLS certificate"
	if key.load(key_path) != OK:
		return "cannot load TLS key"
	tls_options = TLSOptions.server(key, cert)
	return ""


func listen(port: int, bind_address: String = "*") -> Error:
	return tcp.listen(port, bind_address)


func local_port() -> int:
	return tcp.get_local_port()


func poll() -> void:
	var n: int = 0
	while tcp.is_connection_available() and n < MAX_ACCEPT_PER_POLL:
		n += 1
		var s: StreamPeerTCP = tcp.take_connection()
		if s == null:
			break
		_prune()
		var addr: String = s.get_connected_host()
		if _live.size() >= max_connections or (max_per_address > 0 and _count_address(addr) >= max_per_address):
			rejected += 1
			s.disconnect_from_host()
			continue
		s.set_no_delay(true)
		var p: WsPeer = WsPeer.accepted(s, tls_options)
		p.handshake_timeout_ms = handshake_timeout_ms
		_live.append(p)
		_fresh.append(p)
	# peers that are closing still need polling so the close frame (e.g. KICK) is flushed
	for p in _live:
		if p.state == NetPeer.State.CLOSED and not p.finished():
			p.poll()


func _count_address(addr: String) -> int:
	var c: int = 0
	for p in _live:
		if p.remote_address == addr:
			c += 1
	return c


func _prune() -> void:
	var keep: Array[WsPeer] = []
	for p in _live:
		if p.state != NetPeer.State.CLOSED or not p.finished():
			keep.append(p)
	_live = keep


func take_connection() -> NetPeer:
	if _fresh.is_empty():
		return null
	return _fresh.pop_front()


func connection_count() -> int:
	_prune()
	return _live.size()


func stop() -> void:
	tcp.stop()
	for p in _live:
		p.close(1001, "server stopping")
		p.poll()
	_live.clear()
	_fresh.clear()
