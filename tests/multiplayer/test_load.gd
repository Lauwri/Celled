extends TestCase
## Load measurement: a 20-participant deathmatch with different human/bot mixes.
## Prints bytes per second per client and server tick times (simulation and snapshot encoding).


func _run_match(humans: int, seconds: float) -> Dictionary:
	var h := MpHarness.make(func(c: ServerConfig):
		c.sim_opts = {}                      # production world settings
		c.mode_opts = {"deathmatch": {"participants": 20, "duration": 500.0}}
		c.max_clients = 64)
	h.start()
	var peers: Array = []
	for i in humans:
		var p: LoopPeer = h.raw()
		p.send(MpHarness.hello_frame("", "P%d" % i))
		peers.append(p)
	h.pump(3)
	peers[0].send(Protocol.encode_json(Protocol.LOBBY_CREATE, {"mode": "deathmatch", "private": true}))
	h.pump(3)
	var code: String = ""
	for m in MpHarness.drain(peers[0]):
		if m["type"] == Protocol.LOBBY and m["d"].has("code"):
			code = m["d"]["code"]
	for i in range(1, humans):
		peers[i].send(Protocol.encode_json(Protocol.LOBBY_JOIN, {"code": code}))
	h.pump(5)
	peers[0].send(Protocol.encode_json(Protocol.LOBBY_START, {}))
	h.pump(3)
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var bytes_total: int = 0
	var frames_total: int = 0
	var dirs: Array = []
	for i in humans:
		dirs.append(Vector2.from_angle(rng.randf() * TAU))
	var ticks: int = int(seconds * 30.0)
	for t in ticks:
		for i in humans:
			if t % 45 == 0:
				dirs[i] = Vector2.from_angle(rng.randf() * TAU)
			(peers[i] as LoopPeer).send(Protocol.encode_input(t, dirs[i], 0))
		h.server.update(MpHarness.DT)
		for p in peers:
			(p as LoopPeer).poll()
			for f in (p as LoopPeer).recv():
				if f.size() > 0 and f[0] == Protocol.SNAPSHOT:
					bytes_total += f.size()
					frames_total += 1
	var stats: Dictionary = h.server.tick_stats()
	var room: MatchRoom = h.server.rooms[0] if not h.server.rooms.is_empty() else null
	var out: Dictionary = {"humans": humans, "ticks": ticks, "bps_per_client": float(bytes_total) / float(humans) / seconds,
		"snap_bytes": float(bytes_total) / maxf(float(frames_total), 1.0), "tick_ms": stats["avg_ms"], "sim_ms": stats["sim_ms"], "snap_ms": stats["snap_ms"],
		"participants": room.mode.players.size() if room != null else 0, "kicks": h.server.kicks}
	h.finish()
	return out


func _seconds() -> float:
	var e: String = OS.get_environment("MP_LOAD_SECONDS")
	return float(e) if e.is_valid_float() else 20.0


func test_twenty_participants_all_human() -> void:
	var r: Dictionary = _run_match(20, _seconds())
	print("        [info] 20 humans / 20 participants, %.0f s: %.0f B/s per client (%.0f B per snapshot), server tick %.2f ms (simulation %.2f ms + snapshots %.2f ms), kicks %d" % [_seconds(), r["bps_per_client"], r["snap_bytes"], r["tick_ms"], r["sim_ms"], r["snap_ms"], r["kicks"]])
	eq(r["participants"], 20, "20 participants")
	eq(r["kicks"], 0, "nobody kicked")
	lt(r["bps_per_client"], 64.0 * 1024.0, "within the per-client bandwidth budget")
	lt(r["tick_ms"], 33.0, "a tick fits in the 30 Hz budget")


func test_twenty_participants_two_humans_and_bots() -> void:
	var r: Dictionary = _run_match(2, _seconds())
	print("        [info] 2 humans + 18 bots, %.0f s: %.0f B/s per client (%.0f B per snapshot), server tick %.2f ms (simulation %.2f ms + snapshots %.2f ms)" % [_seconds(), r["bps_per_client"], r["snap_bytes"], r["tick_ms"], r["sim_ms"], r["snap_ms"]])
	eq(r["participants"], 20, "bots fill to 20 participants")
	lt(r["bps_per_client"], 64.0 * 1024.0, "within the per-client bandwidth budget")
	lt(r["tick_ms"], 33.0, "a tick fits in the 30 Hz budget")
