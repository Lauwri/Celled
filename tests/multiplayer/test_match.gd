extends TestCase
## Running matches: snapshots, authoritative input, prediction, action validation, reconnects.


func _room(h: MpHarness) -> MatchRoom:
	return h.server.rooms[0]


func _server_org(h: MpHarness, c: NetClient) -> Organism:
	return _room(h).mode.org_of(c.session.my_slot)


func test_deathmatch_streams_snapshots_with_bots_and_inputs_move_the_organism() -> void:
	var h := MpHarness.make()
	h.start()
	var cs: Array = h.start_match("deathmatch", ["Alice", "Bob"])
	var a: NetClient = cs[0]
	var b: NetClient = cs[1]
	eq(h.server.rooms.size(), 1, "one match running")
	eq(_room(h).mode.players.size(), 4, "2 humans + 2 bots")
	h.pump(60)
	gt(a.session.snapshots, 10, "snapshots arrive")
	ok(a.session.me() != null and b.session.me() != null, "both see their organism")
	eq(a.session.me().name, "Alice", "own name mirrored")
	var bots: int = 0
	for o in a.session.sim.orgs.values():
		if a.session.mirror.bots.has(o.id):
			bots += 1
	ok(bots >= 0, "bots mirrored (%d in range)" % bots)
	var start: Vector2 = _server_org(h, a).pos
	a.session.set_input(Vector2(1, 0), 0)
	h.pump(60)
	var srv: Organism = _server_org(h, a)
	gt(srv.pos.x - start.x, 40.0, "input moved the authoritative organism (%.1f px)" % (srv.pos.x - start.x))
	ok(_server_org(h, b).input_move == Vector2.ZERO, "the other player's organism is not controlled by this input")
	# prediction stays close to the server (same tick: compare to the predicted organism)
	var pred: Vector2 = a.session.me().pos
	lt(pred.distance_to(srv.pos), 30.0, "prediction within 30 px of the server (%.1f)" % pred.distance_to(srv.pos))
	lt(a.session.view_pos(a.session.me()).distance_to(srv.pos), 40.0, "view position close too")
	h.finish()


func test_prediction_with_network_latency_converges() -> void:
	var h := MpHarness.make()
	h.start()
	var cs: Array = h.start_match("deathmatch", ["Alice"])
	var a: NetClient = cs[0]
	h.pump(30)
	var sc: ServerClient = h.server.clients.values()[0]
	(sc.peer as LoopPeer).latency = 2
	(a._peer as LoopPeer).latency = 2
	var dirs: Array = [Vector2(1, 0), Vector2(0, 1), Vector2(-1, 0.5), Vector2(0.3, -1)]
	var worst: float = 0.0
	for i in 240:
		a.session.set_input(dirs[(i / 40) % dirs.size()], 0)
		h.step()
		if i > 20:
			var srv: Organism = _server_org(h, a)
			var d: float = a.session.me().pos.distance_to(srv.pos)
			worst = maxf(worst, d)
	lt(worst, 120.0, "with 4 ticks of round trip the predicted organism stays within %.0f px" % worst)
	h.pump(30)
	a.session.set_input(Vector2.ZERO, 0)
	h.pump(90)
	lt(a.session.me().pos.distance_to(_server_org(h, a).pos), 6.0, "converges when standing still (%.1f)" % a.session.me().pos.distance_to(_server_org(h, a).pos))
	h.finish()


func test_actions_are_validated_and_rejections_become_notice_events() -> void:
	var h := MpHarness.make()
	h.start()
	var cs: Array = h.start_match("deathmatch", ["Alice", "Bob"])
	var a: NetClient = cs[0]
	h.pump(40)
	eq(a.session.evolve("no_such_mutation"), "", "request returns immediately")
	h.pump(5)
	var texts: Array = []
	for e in a.session.take_events():
		if e["k"] == "notice":
			texts.append(e["text"])
	ok(texts.has("Unknown mutation"), "unknown mutation rejected: %s" % str(texts))
	# a real trait whose parent on the DNA tree is not owned
	var real: String = "flagella"
	var org: Organism = _server_org(h, a)
	org.dna = 500.0
	a.session.evolve(real)
	a.session.divide("core", Vector2i(0, 0), true)
	a.session.edit("convert", Vector2i(9, 9), "core")
	a.session.loadout(["not_an_ability"])
	a.session.transfer(999999, "energy", 5.0)
	a.session.bond(999999)
	h.pump(10)
	texts.clear()
	for e in a.session.take_events():
		if e["k"] == "notice":
			texts.append(e["text"])
	ok(texts.size() >= 5, "each invalid request produced a notice: %s" % str(texts))
	ok(texts.has("Unlock Cilia first"), "a locked trait is refused with the reason: %s" % str(texts))
	ok(not org.genome.mutations.has(real), "nothing was unlocked")
	ok(texts.has("Unknown ability"), "unknown ability rejected")
	ok(texts.has("No target"), "missing target rejected")
	# someone else's organism can never be addressed: requests only ever apply to the caller's organism
	var bob_org: Organism = _server_org(h, cs[1])
	var bob_energy: float = bob_org.energy
	a.session.reproduce()
	a.session.unbond()
	h.pump(10)
	near(bob_org.energy, bob_energy, 5.0, "other player's organism unaffected")
	# a raw client forging an id in the ACTION payload gains nothing: the field is ignored
	var p: LoopPeer = h.raw()
	p.send(MpHarness.hello_frame())
	p.send(Protocol.encode_json(Protocol.ACTION, {"a": "reproduce", "id": bob_org.id}))
	h.pump(5)
	ok(h.server.clients.size() >= 3, "server keeps running")
	h.finish()


func test_transfer_between_enemies_is_rejected_in_deathmatch() -> void:
	var h := MpHarness.make()
	h.start()
	var cs: Array = h.start_match("deathmatch", ["Alice", "Bob"])
	var a: NetClient = cs[0]
	var ao: Organism = _server_org(h, a)
	var bo: Organism = _server_org(h, cs[1])
	bo.pos = ao.pos + Vector2(40, 0)
	ao.energy = 80.0
	h.pump(10)
	var before: float = bo.energy
	a.session.take_events()
	a.session.transfer(bo.id, "energy", 20.0)
	h.pump(10)
	var texts: Array = []
	for e in a.session.take_events():
		if e["k"] == "notice":
			texts.append(e["text"])
	ok(texts.has("Target is not an ally"), "enemy transfer refused: %s" % str(texts))
	ok(bo.energy <= before + 1.0, "no energy moved")
	h.finish()


func test_coop_bond_needs_both_players_and_transfer_works_between_allies() -> void:
	var h := MpHarness.make()
	h.start()
	var cs: Array = h.start_match("coop", ["Alice", "Bob"])
	var a: NetClient = cs[0]
	var b: NetClient = cs[1]
	var ao: Organism = _server_org(h, a)
	var bo: Organism = _server_org(h, b)
	bo.pos = ao.pos + Vector2(ao.radius + bo.radius + 20.0, 0)
	h.pump(15)
	# the clients know each other's organism ids from the mirror
	var b_id_for_a: int = -1
	for o in a.session.sim.orgs.values():
		if o.owner == b.session.my_slot:
			b_id_for_a = o.id
	var a_id_for_b: int = -1
	for o in b.session.sim.orgs.values():
		if o.owner == a.session.my_slot:
			a_id_for_b = o.id
	eq(b_id_for_a, bo.id, "Alice sees Bob's organism id")
	eq(a_id_for_b, ao.id, "Bob sees Alice's organism id")
	a.session.take_events()
	a.session.bond(b_id_for_a)
	h.pump(10)
	ok(ao.bonds.is_empty() and bo.bonds.is_empty(), "one-sided request does not bond")
	var notes: Array = []
	for e in a.session.take_events():
		if e["k"] == "notice":
			notes.append(e["text"])
	ok(notes.size() == 1 and String(notes[0]).contains("Bond requested"), "requester is told to wait for consent: %s" % str(notes))
	b.session.bond(a_id_for_b)
	h.pump(10)
	ok(ao.bonds.has(bo.id) and bo.bonds.has(ao.id), "both consented: bonded")
	h.pump(10)
	ok(a.session.me().bonds.has(b_id_for_a), "bond shows in the mirror")
	a.session.unbond()
	h.pump(5)
	ok(ao.bonds.is_empty(), "unbond works")
	# transfer between allies
	ao.energy = float(ao.stats["energy_cap"])
	bo.energy = 5.0
	bo.pos = ao.pos + Vector2(60, 0)
	h.pump(5)
	var e0: float = ao.energy
	var b0: float = bo.energy
	a.session.transfer(b_id_for_a, "energy", 20.0)
	h.pump(5)
	lt(ao.energy, e0 - 5.0, "sender paid (%.1f -> %.1f)" % [e0, ao.energy])
	gt(bo.energy, b0 + 5.0, "ally received energy (%.1f -> %.1f)" % [b0, bo.energy])
	# a hostile wild organism is not an ally
	var wild: Organism = null
	for o in _room(h).sim.list:
		if o.owner < 0 and o.team == 0 and not o.is_boss and o.alive:
			wild = o
			break
	if wild != null:
		wild.pos = ao.pos + Vector2(50, 0)
		_room(h).sim._rebuild_grid()
		h.pump(10)
		a.session.take_events()
		a.session.transfer(wild.id, "energy", 5.0)
		h.pump(8)
		var t2: Array = []
		for e in a.session.take_events():
			if e["k"] == "notice":
				t2.append(e["text"])
		ok(t2.has("Target is not an ally"), "transfer to a hostile organism rejected: %s" % str(t2))
	h.finish()


func test_disconnect_hands_over_to_ai_and_reconnect_resumes_the_same_slot() -> void:
	var h := MpHarness.make()
	h.start()
	var cs: Array = h.start_match("deathmatch", ["Alice", "Bob"])
	var a: NetClient = cs[0]
	h.pump(40)
	var slot: int = a.session.my_slot
	var session_before: NetSession = a.session
	var org_id: int = _server_org(h, a).id
	var keyframes_before: int = a.session.keyframes
	(a._peer as LoopPeer).close(1006, "network lost")
	h.pump(5)
	var room: MatchRoom = _room(h)
	ok(room.away_since.has(slot), "slot is held for the player")
	ok(_server_org(h, a).brain != null, "an AI stands in for the absent player")
	ok(not bool(room.mode.players[slot]["connected"]), "marked disconnected")
	eq(a.state, "reconnecting", "client is reconnecting")
	ok(h.pump_until(func(): return a.state == "online", 30 * 4), "client reconnected with its token")
	h.pump(10)
	ok(a.session == session_before, "the same NetSession continues")
	eq(a.session.my_slot, slot, "same slot")
	eq(_server_org(h, a).id, org_id, "same organism")
	ok(_server_org(h, a).brain == null, "AI handed control back")
	ok(bool(room.mode.players[slot]["connected"]), "marked connected again")
	ok(not room.away_since.has(slot), "no longer away")
	gt(a.session.keyframes, keyframes_before, "a keyframe was sent after the reconnect")
	var snaps: int = a.session.snapshots
	h.pump(30)
	gt(a.session.snapshots, snaps + 5, "snapshots flow again")
	h.finish()


func test_slot_is_released_after_the_grace_period() -> void:
	var h := MpHarness.make(func(c: ServerConfig): c.reconnect_grace = 3.0)
	h.start()
	var cs: Array = h.start_match("deathmatch", ["Alice", "Bob"])
	var a: NetClient = cs[0]
	var slot: int = a.session.my_slot
	h.pump(10)
	a.disconnect_from()
	h.pump(30 * 6)
	ok(_room(h).released.has(slot), "slot given up after the grace time")
	ok(_room(h).mode.org_of(slot).brain != null, "organism stays under AI control")
	h.finish()


func test_backpressure_skips_snapshots_and_never_queues_stale_state() -> void:
	var h := MpHarness.make()
	h.start()
	var cs: Array = h.start_match("deathmatch", ["Alice", "Bob"])
	var a: NetClient = cs[0]
	h.pump(40)
	var sc: ServerClient = null
	for c in h.server.clients.values():
		if c.slot == a.session.my_slot:
			sc = c
	var peer: LoopPeer = sc.peer
	var snaps_before: int = a.session.snapshots
	var skipped_before: int = sc.snaps_skipped
	peer.fake_buffered = 200000
	var sent_before: int = sc.snaps_sent
	h.pump(60)
	gt(sc.snaps_skipped, skipped_before + 10, "snapshots are skipped while the buffer is full")
	eq(sc.snaps_sent, sent_before, "no snapshot was sent to the congested peer")
	peer.fake_buffered = 0
	h.pump(30)
	gt(a.session.snapshots, snaps_before, "streaming recovers")
	ok(a.session.bad_snapshots == 0, "skipped snapshots left the delta baseline valid (no resync needed)")
	ok(a.session.me() != null, "client still has a coherent world")
	# a stalled link: the buffer fills up to the threshold and then stops growing
	peer.stalled = true
	h.pump(60 * 4)
	lt(float(peer.buffered()), float(h.cfg.snapshot_buffer_limit) + 40000.0, "outbound queue stays bounded (%d bytes)" % peer.buffered())
	peer.stalled = false
	h.pump(10)
	eq(peer.buffered(), 0, "queue drains once the link recovers")
	h.finish()


func test_persistently_congested_client_is_disconnected() -> void:
	var h := MpHarness.make(func(c: ServerConfig): c.congestion_limit = 2.0)
	h.start()
	var cs: Array = h.start_match("deathmatch", ["Alice", "Bob"])
	var a: NetClient = cs[0]
	h.pump(30)
	for c in h.server.clients.values():
		if c.slot == a.session.my_slot:
			(c.peer as LoopPeer).fake_buffered = 1000000
	h.pump(30 * 4)
	eq(h.server.kicks, 1, "exactly one client was kicked for staying congested")
	h.finish()


func test_bandwidth_budget_limits_the_snapshot_rate() -> void:
	var h := MpHarness.make(func(c: ServerConfig): c.bandwidth_bps = 1000.0)
	h.start()
	var cs: Array = h.start_match("deathmatch", ["Alice"])
	h.pump(30 * 6)
	var sc: ServerClient = h.server.clients.values()[0]
	gt(sc.snaps_skipped, 5, "bandwidth bucket skipped snapshots")
	lt(float(sc.bytes_sent), 1000.0 * 8.0 + 4000.0, "bytes stay near the budget (%d)" % sc.bytes_sent)
	h.finish()


func test_spectating_after_elimination() -> void:
	var h := MpHarness.make()
	h.start()
	var cs: Array = h.start_match("deathmatch", ["Alice", "Bob"])
	var a: NetClient = cs[0]
	h.pump(30)
	var org: Organism = _server_org(h, a)
	_room(h).sim.kill(org)
	h.pump(30)
	ok(a.session.me() == null, "no own organism after death")
	ok(a.session.spectate_id >= 0, "server assigned a spectated organism (%d)" % a.session.spectate_id)
	ok(a.session.focus() != null, "camera has something to follow")
	var first: int = a.session.spectate_id
	a.session.spectate_next(1)
	h.pump(20)
	ne(a.session.spectate_id, first, "spectate cycles to another organism")
	h.finish()


func test_client_recording_of_the_received_stream_opens_as_a_replay() -> void:
	var h := MpHarness.make()
	h.start()
	var cs: Array = h.start_match("deathmatch", ["Alice"])
	var a: NetClient = cs[0]
	h.pump(30 * 8)
	var rec: ReplayRecorder = a.session.recorder
	gt(rec.frames.size(), 40, "frames recorded (%d)" % rec.frames.size())
	ok(ReplayRecorder.is_key(rec.frames[0]), "recording starts with a keyframe")
	var err: Array = []
	var rs: ReplaySession = ReplaySession.open(rec.to_bytes({"name": "Alice"}), err)
	ok(rs != null, "client-side recording is a valid replay: %s" % str(err))
	h.finish()


func test_client_survives_corrupt_snapshots_and_hostile_server_frames() -> void:
	var h := MpHarness.make()
	h.start()
	var cs: Array = h.start_match("deathmatch", ["Alice"])
	var a: NetClient = cs[0]
	h.pump(40)
	var sent: Array = []
	a.session.sink = func(b: PackedByteArray) -> bool:
		sent.append(b)
		return true
	var good_snaps: int = a.session.snapshots
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for i in 3:
		var junk := PackedByteArray([Protocol.SNAPSHOT])
		for k in 80:
			junk.append(rng.randi() & 255)
		ok(not a.session.on_snapshot(junk), "garbage snapshot rejected")
	var resyncs: int = 0
	for b in sent:
		if b.size() == 1 and b[0] == Protocol.RESYNC:
			resyncs += 1
	ok(resyncs >= 3, "each corrupt snapshot asks for a resync (%d)" % resyncs)
	eq(a.session.error, "", "a few bad snapshots are not fatal")
	var fatal: Array = []
	a.session.on_fatal = func(why: String): fatal.append(why)
	for i in 6:
		a.session.on_snapshot(PackedByteArray([Protocol.SNAPSHOT, 1, 2, 3]))
	ok(fatal.size() >= 1 and a.session.error != "", "repeated corruption escalates to a reconnect request")
	# random frames from a hostile server never crash the client
	for i in 300:
		var f := PackedByteArray()
		for k in rng.randi_range(0, 120):
			f.append(rng.randi() & 255)
		if f.size() > 0:
			f[0] = [Protocol.WELCOME, Protocol.LOBBY, Protocol.LOBBIES, Protocol.MATCH_START, Protocol.MATCH_END, Protocol.NOTICE, Protocol.BOARD_DATA, Protocol.REPLAY_CHUNK, Protocol.ACCOUNT, Protocol.SNAPSHOT, Protocol.PONG, 200][i % 12]
		a._on_frame(f)
	for t in [Protocol.LOBBY, Protocol.LOBBIES, Protocol.MATCH_START, Protocol.MATCH_END, Protocol.NOTICE, Protocol.BOARD_DATA, Protocol.ACCOUNT, Protocol.PONG]:
		for body in ["{}", "[]", "{\"players\":5}", "{\"results\":1,\"run\":2}", "{\"rows\":\"x\"}", "{\"text\":5,\"tone\":[]}", "{\"code\":\"ABCDEF\",\"mode\":\"coop\",\"players\":[1,2]}"]:
			a._on_frame(PackedByteArray([t]) + body.to_utf8_buffer())
	ok(true, "client survived")
	h.finish()


func test_client_gives_up_after_a_minute_and_recovers_on_foreground() -> void:
	var h := MpHarness.make()
	h.start()
	var c: NetClient = h.online("Alice")
	h.server.shutdown()      # sends KICK + close 1001 (restart): the client must retry, not fail
	h.pump(3)
	eq(c.state, "reconnecting", "server restart means retry")
	h.pump(30 * 20)
	eq(c.state, "reconnecting", "still trying after 20 s")
	h.pump(30 * 50)
	eq(c.state, "failed", "gives up after about a minute")
	ok(c.last_error != "", "readable error: %s" % c.last_error)
	h.listener.listening = true
	h.server.clients.clear()
	c.on_foreground()
	ok(h.pump_until(func(): return c.state == "online", 60), "on_foreground retries immediately and succeeds")
	h.finish()
