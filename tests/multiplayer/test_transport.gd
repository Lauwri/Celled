extends TestCase
## Real sockets (loopback): WebSocket transport, the full server over WebSocket and the health endpoint.


static func free_port() -> int:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	for _i in 50:
		var p: int = rng.randi_range(30000, 60000)
		var probe := TCPServer.new()
		if probe.listen(p, "127.0.0.1") == OK:
			probe.stop()
			return p
	return 31337


func _spin(fns: Array, ms: int = 5) -> void:
	for f in fns:
		(f as Callable).call()
	OS.delay_msec(ms)


func test_websocket_peer_and_listener_round_trip() -> void:
	var port: int = free_port()
	var l := WsListener.new()
	l.max_connections = 2
	eq(l.listen(port, "127.0.0.1"), OK, "listening")
	var cl: WsPeer = WsPeer.connect_to_url("ws://127.0.0.1:%d" % port)
	ok(cl != null, "client created")
	var sv: NetPeer = null
	for i in 400:
		l.poll()
		cl.poll()
		if sv == null:
			sv = l.take_connection()
		if sv != null:
			sv.poll()
			if sv.state == NetPeer.State.OPEN and cl.state == NetPeer.State.OPEN:
				break
		OS.delay_msec(3)
	ok(sv != null and sv.state == NetPeer.State.OPEN and cl.state == NetPeer.State.OPEN, "both ends open")
	eq(sv.remote_address, "127.0.0.1", "server sees the peer address")
	ok(cl.send(PackedByteArray([1, 2, 3, 4])), "client sends")
	var got: Array[PackedByteArray] = []
	for i in 200:
		sv.poll()
		cl.poll()
		got.append_array(sv.recv())
		if not got.is_empty():
			break
		OS.delay_msec(3)
	eq(got.size(), 1, "server received one message")
	ok(got[0] == PackedByteArray([1, 2, 3, 4]), "payload intact")
	var big := PackedByteArray()
	big.resize(200000)
	big.fill(9)
	ok(sv.send(big), "server sends a 200 KB frame")
	var back: Array[PackedByteArray] = []
	for i in 400:
		sv.poll()
		cl.poll()
		back.append_array(cl.recv())
		if not back.is_empty():
			break
		OS.delay_msec(3)
	ok(back.size() == 1 and back[0].size() == 200000, "large server frame arrives whole")
	ok(sv.buffered() >= 0, "buffered() is available")
	# connection cap: the third connection is refused while two are live
	var c2: WsPeer = WsPeer.connect_to_url("ws://127.0.0.1:%d" % port)
	var c3: WsPeer = WsPeer.connect_to_url("ws://127.0.0.1:%d" % port)
	var extra: Array = []
	for i in 300:
		l.poll()
		c2.poll()
		c3.poll()
		var s: NetPeer = l.take_connection()
		if s != null:
			extra.append(s)
		for e in extra:
			e.poll()
		OS.delay_msec(3)
	eq(l.connection_count(), 2, "max_connections respected")
	ok(l.rejected >= 1, "one connection was rejected")
	cl.close(1000, "bye")
	for i in 100:
		sv.poll()
		cl.poll()
		l.poll()
		OS.delay_msec(3)
		if sv.state == NetPeer.State.CLOSED:
			break
	eq(sv.state, NetPeer.State.CLOSED, "close propagates")
	l.stop()
	for p in [c2, c3]:
		p.close()


func test_invalid_urls_are_refused() -> void:
	ok(WsPeer.connect_to_url("http://x") == null, "only ws:// and wss://")
	ok(WsPeer.connect_to_url("") == null, "empty")


func test_full_server_over_websocket_with_health_endpoint() -> void:
	var port: int = free_port()
	var hport: int = free_port()
	var cfg := ServerConfig.new()
	cfg.port = port
	cfg.health_port = hport
	cfg.bind = "127.0.0.1"
	cfg.data_dir = "/tmp/origin_mp_ws_%d" % OS.get_process_id()
	cfg.lobby_countdown = 2.0
	cfg.sim_opts = {"organisms": 10}
	cfg.mode_opts = {"deathmatch": {"participants": 3, "duration": 30.0}}
	var old_root: String = Store.root
	var srv := GameServer.new(cfg)
	srv.set_quiet(true)
	eq(srv.start(), "", "server starts on a real port")
	var c := NetClient.new()
	c.persist_tokens = false
	c.display_name = "WsTester"
	c.connect_to("ws://127.0.0.1:%d" % port)
	var t0: int = Time.get_ticks_msec()
	while c.state != "online" and Time.get_ticks_msec() - t0 < 5000:
		srv.update(0.01)
		c.pump(0.01)
		OS.delay_msec(4)
	eq(c.state, "online", "client connected over a real WebSocket")
	ok(c.secure, "loopback counts as secure")
	c.create_lobby("deathmatch", true)
	t0 = Time.get_ticks_msec()
	while c.lobby.is_empty() and Time.get_ticks_msec() - t0 < 3000:
		srv.update(0.01)
		c.pump(0.01)
		OS.delay_msec(4)
	c.set_ready(true)
	t0 = Time.get_ticks_msec()
	var last: int = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 4000 and (c.session == null or c.session.snapshots < 5):
		var now: int = Time.get_ticks_msec()
		var dt: float = float(now - last) / 1000.0
		last = now
		srv.update(dt)
		c.pump(dt)
		if c.session != null:
			c.session.update(dt)
		OS.delay_msec(4)
	ok(c.session != null and c.session.snapshots >= 5, "snapshots arrive over the real socket")
	# health endpoint
	var h := StreamPeerTCP.new()
	h.connect_to_host("127.0.0.1", hport)
	var resp: String = ""
	t0 = Time.get_ticks_msec()
	var sent: bool = false
	while Time.get_ticks_msec() - t0 < 2000:
		srv.update(0.01)
		h.poll()
		if h.get_status() == StreamPeerTCP.STATUS_CONNECTED and not sent:
			h.put_data("GET /health HTTP/1.1\r\nHost: x\r\n\r\n".to_utf8_buffer())
			sent = true
		if h.get_status() == StreamPeerTCP.STATUS_CONNECTED and h.get_available_bytes() > 0:
			resp += h.get_utf8_string(h.get_available_bytes())
		if resp.contains("}"):
			break
		OS.delay_msec(4)
	ok(resp.begins_with("HTTP/1.1 200 OK"), "health answers 200: %s" % resp.left(40))
	ok(resp.contains("application/json"), "json content type")
	var body: Variant = JSON.parse_string(resp.substr(resp.find("\r\n\r\n") + 4))
	ok(body is Dictionary and body.get("status") == "ok", "status ok")
	eq(int(body["clients"]), 1, "one client")
	eq(int(body["matches"]), 1, "one match")
	ok(body.has("uptime") and body.has("version") and body.size() == 5, "exactly the documented fields: %s" % str(body))
	# anything else is 404
	var h2 := StreamPeerTCP.new()
	h2.connect_to_host("127.0.0.1", hport)
	var resp2: String = ""
	sent = false
	t0 = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 2000:
		srv.update(0.01)
		h2.poll()
		if h2.get_status() == StreamPeerTCP.STATUS_CONNECTED and not sent:
			h2.put_data("GET /accounts.json HTTP/1.1\r\n\r\n".to_utf8_buffer())
			sent = true
		if h2.get_status() == StreamPeerTCP.STATUS_CONNECTED and h2.get_available_bytes() > 0:
			resp2 += h2.get_utf8_string(h2.get_available_bytes())
		if resp2.contains("}"):
			break
		OS.delay_msec(4)
	ok(resp2.begins_with("HTTP/1.1 404"), "other paths are 404: %s" % resp2.left(30))
	c.disconnect_from()
	c.free()
	srv.shutdown()
	Store.root = old_root
	MpHarness._remove_tree(cfg.data_dir)
