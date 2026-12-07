class_name HealthServer
extends RefCounted
## Minimal HTTP responder: GET /health -> small JSON status, everything else 404. Reads at most a
## couple of KB per connection and closes right after answering, so it exposes nothing else.

var tcp := TCPServer.new()
var stats: Callable = Callable()
var _conns: Array = []     # {s: StreamPeerTCP, buf: PackedByteArray, t: int}


func start(port: int, bind_address: String) -> Error:
	return tcp.listen(port, bind_address)


func poll() -> void:
	var n: int = 0
	while tcp.is_connection_available() and n < 8:
		n += 1
		var s: StreamPeerTCP = tcp.take_connection()
		if s != null and _conns.size() < 16:
			_conns.append({"s": s, "buf": PackedByteArray(), "t": Time.get_ticks_msec()})
		elif s != null:
			s.disconnect_from_host()
	var keep: Array = []
	for c in _conns:
		var s: StreamPeerTCP = c["s"]
		s.poll()
		var done: bool = false
		if s.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			var avail: int = s.get_available_bytes()
			if avail > 0:
				var r: Array = s.get_data(mini(avail, 2048 - (c["buf"] as PackedByteArray).size()))
				if r[0] == OK:
					(c["buf"] as PackedByteArray).append_array(r[1])
			var text: String = (c["buf"] as PackedByteArray).get_string_from_ascii()
			if text.contains("\r\n") or (c["buf"] as PackedByteArray).size() >= 2048:
				_respond(s, text)
				done = true
		else:
			done = s.get_status() != StreamPeerTCP.STATUS_CONNECTING
		if not done and Time.get_ticks_msec() - int(c["t"]) > 2000:
			done = true
		if done:
			s.disconnect_from_host()
		else:
			keep.append(c)
	_conns = keep


func _respond(s: StreamPeerTCP, request: String) -> void:
	var line: String = request.get_slice("\r\n", 0)
	var parts: PackedStringArray = line.split(" ")
	var body: String
	var status: String
	if parts.size() >= 2 and parts[0] == "GET" and (parts[1] == "/health" or parts[1].begins_with("/health?")):
		status = "200 OK"
		body = JSON.stringify(stats.call() if stats.is_valid() else {"status": "ok"})
	else:
		status = "404 Not Found"
		body = "{\"error\":\"not found\"}"
	var head: String = "HTTP/1.1 %s\r\nContent-Type: application/json\r\nContent-Length: %d\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n" % [status, body.to_utf8_buffer().size()]
	s.put_data((head + body).to_utf8_buffer())


func stop() -> void:
	for c in _conns:
		(c["s"] as StreamPeerTCP).disconnect_from_host()
	_conns.clear()
	tcp.stop()
