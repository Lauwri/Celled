extends TestCase
## Hostile input: malformed JSON, garbage bytes, oversized frames, floods. The server must stay up.


func _client_with_hello(h: MpHarness) -> LoopPeer:
	var p: LoopPeer = h.raw()
	p.send(MpHarness.hello_frame())
	h.pump(3)
	MpHarness.drain(p)
	return p


func test_malformed_json_and_garbage_are_ignored_with_strikes() -> void:
	var h := MpHarness.make()
	h.start()
	var good: NetClient = h.online("Good")
	var p: LoopPeer = _client_with_hello(h)
	var sc: ServerClient = null
	for c in h.server.clients.values():
		if c.peer == p.other:
			sc = c
	var junk_cases: Array = [
		PackedByteArray([Protocol.QUICK]) + "{not json".to_utf8_buffer(),
		PackedByteArray([Protocol.QUICK]) + "[1,2,3]".to_utf8_buffer(),
		PackedByteArray([Protocol.QUICK]) + "\"string\"".to_utf8_buffer(),
		PackedByteArray([Protocol.QUICK]) + "{\"mode\":5}".to_utf8_buffer(),
		PackedByteArray([Protocol.QUICK]) + "{\"mode\":\"chess\"}".to_utf8_buffer(),
		PackedByteArray([Protocol.QUICK]) + PackedByteArray([0xFF, 0xFE, 0x00, 0x80]),
		PackedByteArray([Protocol.LOBBY_JOIN]) + "{\"code\":\"ABC\"}".to_utf8_buffer(),
		PackedByteArray([Protocol.ACTION]) + "{\"a\":\"explode\"}".to_utf8_buffer(),
		PackedByteArray([Protocol.ACTION]) + "{\"a\":\"transfer\",\"target\":1.5,\"res\":\"energy\",\"amount\":1}".to_utf8_buffer(),
		PackedByteArray([Protocol.ACTION]) + "{\"a\":\"transfer\",\"target\":1,\"res\":\"energy\",\"amount\":1e999}".to_utf8_buffer(),
		PackedByteArray([200, 1, 2, 3]),
		PackedByteArray([Protocol.INPUT, 1, 2]),
		PackedByteArray(),
	]
	for jc in junk_cases:
		p.send(jc)
		h.pump(1)
	ok(sc != null and sc.strikes > 4.0, "garbage earns strikes (%.1f)" % (sc.strikes if sc != null else -1.0))
	eq(p.state, NetPeer.State.OPEN, "a few mistakes do not kick")
	ok(h.server.lobbies.is_empty(), "nothing was created by invalid requests")
	eq(good.state, "online", "other clients unaffected")
	h.finish()


func test_nested_and_huge_json_do_not_crash() -> void:
	var h := MpHarness.make()
	h.start()
	var p: LoopPeer = _client_with_hello(h)
	var deep: String = "[".repeat(3000) + "]".repeat(3000)
	p.send(PackedByteArray([Protocol.QUICK]) + deep.to_utf8_buffer())
	var wide: String = "{" + ",".join(PackedStringArray(Array(range(400)).map(func(i): return "\"k%d\":%d" % [i, i]))) + "}"
	p.send(PackedByteArray([Protocol.QUICK]) + wide.to_utf8_buffer())
	h.pump(5)
	ok(h.server.clients.size() >= 1, "server alive")
	h.finish()


func test_oversized_frames_are_violations_and_repeat_offenders_are_kicked() -> void:
	var h := MpHarness.make()
	h.start()
	var p: LoopPeer = _client_with_hello(h)
	var big := PackedByteArray()
	big.resize(Protocol.MAX_CLIENT_FRAME + 1)
	big[0] = Protocol.PING
	for i in 5:
		p.send(big)
		h.pump(1)
	h.pump(3)
	p.poll()
	eq(p.state, NetPeer.State.CLOSED, "kicked for oversized frames")
	var saw_kick: bool = false
	for m in MpHarness.drain(p):
		if m["type"] == Protocol.KICK:
			saw_kick = true
	ok(saw_kick, "a KICK explains the disconnect")
	eq(h.server.kicks, 1, "one kick")
	h.finish()


func test_flood_is_rate_limited_then_kicked_and_server_keeps_running() -> void:
	var h := MpHarness.make()
	h.start()
	var good: NetClient = h.online("Good")
	var p: LoopPeer = _client_with_hello(h)
	for i in 400:
		p.send(Protocol.encode_json(Protocol.PING, {"t": 1.0}))
	h.pump(3)
	p.poll()
	eq(p.state, NetPeer.State.CLOSED, "flooder kicked")
	eq(h.server.kicks, 1, "exactly the flooder")
	eq(good.state, "online", "well-behaved client unaffected")
	h.pump(30)
	ok(h.server.clients.size() == 1, "server keeps running with the good client")
	# input flood
	var q: LoopPeer = _client_with_hello(h)
	for i in 2000:
		q.send(Protocol.encode_input(i, Vector2(1, 0), 0))
	h.pump(3)
	q.poll()
	eq(q.state, NetPeer.State.CLOSED, "input flooder kicked")
	h.finish()


func test_strikes_decay_so_honest_mistakes_are_forgiven() -> void:
	var h := MpHarness.make()
	h.start()
	var p: LoopPeer = _client_with_hello(h)
	for round in 6:
		for i in 2:
			p.send(PackedByteArray([250]))
		h.pump(30 * 45)
		MpHarness.drain(p)
	p.poll()
	eq(p.state, NetPeer.State.OPEN, "occasional mistakes never add up to a kick")
	h.finish()


func test_input_encoding_limits_and_ability_mask() -> void:
	var b: PackedByteArray = Protocol.encode_input(70000, Vector2(1, 1), 0xFF)
	eq(b.size(), 8, "8 byte input frame")
	var r: Dictionary = Protocol.decode_client(b)
	ok(r["ok"], "decodes")
	eq(r["d"]["seq"], 70000, "seq")
	lt(r["d"]["move"].length(), 1.0001, "move length is clamped to 1")
	eq(r["d"]["bits"], 7, "only the low 3 ability bits are honoured")
	# -128 is not a legal axis value
	var hostile := PackedByteArray([Protocol.INPUT, 0, 0, 0, 0, 0x80, 0x80, 0])
	var rr: Dictionary = Protocol.decode_client(hostile)
	ok(rr["d"]["move"].length() <= 1.0001, "extreme values clamp")


func test_input_sequence_wraps_cleanly() -> void:
	ok(NetSession._seq_le(5, 6) and NetSession._seq_le(6, 6) and not NetSession._seq_le(7, 6), "ordering")
	ok(NetSession._seq_le(0xFFFFFFFE, 3), "wrap-around ordering")


func test_connection_caps() -> void:
	var h := MpHarness.make(func(c: ServerConfig):
		c.max_clients = 3
		c.max_per_address = 2)
	h.start()
	var a: LoopPeer = h.raw("198.51.100.1")
	var b: LoopPeer = h.raw("198.51.100.1")
	var c: LoopPeer = h.raw("198.51.100.1")
	h.pump(3)
	var open_n: int = 0
	for p in [a, b, c]:
		p.poll()
		if p.state == NetPeer.State.OPEN:
			open_n += 1
	eq(open_n, 2, "per-address cap enforced by the server")
	var d: LoopPeer = h.raw("198.51.100.2")
	var e: LoopPeer = h.raw("198.51.100.3")
	h.pump(3)
	d.poll()
	e.poll()
	eq(h.server.clients.size(), 3, "global cap enforced")
	h.finish()
