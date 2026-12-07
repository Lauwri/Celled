extends TestCase
## Match end: results, run summary, leaderboards, director replay and replay download.


func _short(c: ServerConfig) -> void:
	c.mode_opts = {"deathmatch": {"participants": 4, "duration": 6.0, "collapse_start": 3.0}, "coop": {"bosses": 1}}


func test_match_end_delivers_results_run_leaderboards_and_a_replay() -> void:
	var h := MpHarness.make(_short)
	h.start()
	var cs: Array = h.start_match("deathmatch", ["Alice", "Bob"])
	var a: NetClient = cs[0]
	var b: NetClient = cs[1]
	var ended: Array = []
	a.match_ended.connect(func(r: Dictionary): ended.append(r))
	ok(h.pump_until(func(): return a.session.is_finished() and b.session.is_finished(), 30 * 12), "match finished for both players")
	eq(ended.size(), 1, "match_ended emitted once")
	var r: Dictionary = a.session.results()
	ok(r.has("rows") and r["rows"].size() == 4, "results table has all participants")
	ok(r["rows"][0].has("placement") and r["rows"][0].has("score"), "rows carry placement and score")
	ok(not r["rows"][0].has("history"), "bulky histories are not broadcast")
	ok(r.has("run") and r["run"] is Dictionary and r["run"].get("mode", "") == "deathmatch", "private run summary attached")
	eq(r["run"].get("name", ""), "Alice", "run belongs to the receiving player")
	ok(r["run"].get("participants", 0) is int, "ints survive the JSON round trip")
	var b_run: Dictionary = b.session.results()["run"]
	eq(b_run["name"], "Bob", "each player gets their own run")
	ok(h.server.rooms.is_empty(), "room closed")
	ok(a.last_replay_id.length() == 16, "replay id delivered: %s" % a.last_replay_id)
	# leaderboards
	var rows: Array = h.server.store.rows("deathmatch_score")
	ok(rows.size() == 2, "both humans on the score board (bots are not): %d" % rows.size())
	ok(rows[0].has("name") and rows[0].has("score") and rows[0].has("detail") and rows[0].has("date") and not rows[0].has("key"), "public row shape, no internal keys")
	var got: Array = []
	var got_board: Array = [""]
	a.leaderboard_received.connect(func(board: String, rr: Array): got.assign(rr); got_board[0] = board)
	a.request_leaderboard("deathmatch_score")
	h.pump(10)
	eq(got_board[0], "deathmatch_score", "board name echoed")
	eq(got.size(), 2, "client received the rows")
	var boards_file: String = FileAccess.get_file_as_string(Store.abs_path("boards.json"))
	ok(boards_file.length() > 20, "boards persisted")
	# replay download: id -> chunks -> bytes -> ReplaySession
	var bytes_got: Array = [PackedByteArray()]
	var id_got: Array = [""]
	a.replay_received.connect(func(id: String, bytes: PackedByteArray): bytes_got[0] = bytes; id_got[0] = id)
	a.request_replay(a.last_replay_id)
	ok(h.pump_until(func(): return id_got[0] != "", 200), "replay received")
	eq(id_got[0], a.last_replay_id, "id echoed")
	gt(float(bytes_got[0].size()), 100.0, "replay has content")
	var err: Array = []
	var rs: ReplaySession = ReplaySession.open(bytes_got[0], err)
	ok(rs != null, "replay opens with ReplaySession.open: %s" % str(err))
	if rs != null:
		gt(rs.length, 3.0, "replay length (%.1f s)" % rs.length)
		for i in 60:
			rs.update(1.0 / 30.0)
		eq(rs.error, "", "replay plays")
		ok(rs.focus() != null, "replay has a focus organism")
	# a file on disk too
	ok(FileAccess.file_exists(Store.abs_path("replays/%s.orpl" % a.last_replay_id)), "stored as replays/<id>.orpl")
	# unknown replay id
	id_got[0] = ""
	h.pump(30 * 6)   # replay requests are limited to one per 5 s
	a.request_replay("0123456789abcdef")
	h.pump_until(func(): return id_got[0] != "", 100)
	eq(bytes_got[0].size(), 0, "unknown replay returns empty bytes")
	h.finish()


func test_wins_board_accumulates_and_survives_restart() -> void:
	var h := MpHarness.make(_short)
	h.start()
	h.server.store.submit("deathmatch_wins", "k1", "Alice", 1, "wins", true)
	h.server.store.submit("deathmatch_wins", "k1", "Alice", 1, "wins", true)
	h.server.store.submit("deathmatch_wins", "k2", "Bob", 1, "wins", true)
	h.server.store.submit("deathmatch_score", "k1", "Alice", 50, "", false)
	h.server.store.submit("deathmatch_score", "k1", "Alice", 20, "", false)
	h.server.store.save()
	var again := ServerStore.new()
	again.load_file()
	var rows: Array = again.rows("deathmatch_wins")
	eq(rows[0]["name"], "Alice", "sorted by score")
	eq(rows[0]["score"], 2, "wins accumulate")
	eq(again.rows("deathmatch_score")[0]["score"], 50, "score boards keep the best")
	for i in 130:
		again.submit("coop_score", "k%d" % i, "P%d" % i, i, "", false)
	eq(again.rows("coop_score").size(), 100, "boards are trimmed to the top 100")
	eq(again.rows("coop_score")[0]["score"], 129, "best first")
	h.finish()


func test_replay_is_sent_in_chunks_and_reassembled() -> void:
	var h := MpHarness.make()
	h.start()
	var big := PackedByteArray()
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for i in 150000:
		big.append(rng.randi() & 255)
	var id: String = h.server.store.save_replay(big)
	eq(id.length(), 16, "saved")
	var c: NetClient = h.online("Alice")
	var got: Array = [PackedByteArray(), ""]
	c.replay_received.connect(func(rid: String, bytes: PackedByteArray): got[0] = bytes; got[1] = rid)
	c.request_replay(id)
	ok(h.pump_until(func(): return got[1] != "", 300), "download completed")
	ok(got[0] == big, "bytes identical after chunking (%d)" % got[0].size())
	ok(ceil(150000.0 / Protocol.REPLAY_CHUNK_BYTES) == 3.0, "three chunks")
	# path traversal and bad ids never reach the file system
	ok(h.server.store.load_replay("../accounts").is_empty(), "traversal rejected")
	ok(not ServerStore.valid_replay_id("../../etc/passwd0"), "validator")
	# replay requests are rate limited (1 per 5 s)
	got[1] = ""
	c.request_replay(id)
	h.pump(10)
	got[1] = ""
	c.request_replay(id)
	h.pump(10)
	eq(got[1], "", "second request inside the window is dropped")
	h.finish()


func test_replay_store_keeps_newest_200() -> void:
	var h := MpHarness.make()
	h.start()
	var blob := PackedByteArray()
	blob.resize(64)
	blob.fill(7)
	for i in 205:
		Store.write_bytes("replays/%08x00000000.orpl" % (1000 + i), blob)
	var id: String = h.server.store.save_replay(blob)
	ok(id != "", "saved")
	eq(Store.list("replays").size(), 200, "only the newest 200 are kept")
	ok(not FileAccess.file_exists(Store.abs_path("replays/%08x00000000.orpl" % 1000)), "oldest deleted")
	h.finish()


func test_coop_victory_or_timeout_ends_with_results() -> void:
	var h := MpHarness.make(func(c: ServerConfig):
		c.mode_opts = {"coop": {"bosses": 1}}
		c.sim_opts = {"organisms": 10})
	h.start()
	var cs: Array = h.start_match("coop", ["Alice", "Bob"])
	var room: MatchRoom = h.server.rooms[0]
	# force an outcome through the mode (the objective chain itself is covered by test_modes)
	room.mode.finished = true
	room.mode.outcome = "victory"
	h.pump(10)
	ok(cs[0].session.is_finished(), "coop match end delivered")
	eq(cs[0].session.results()["outcome"], "victory", "outcome")
	ok(h.server.store.rows("coop_score").size() == 2, "coop score board updated")
	h.finish()
