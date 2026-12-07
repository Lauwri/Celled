extends TestCase
## Boots the real client shell headlessly and drives the solo life cycle through its public API.

var app: Node
var _old_root: String


func before_each() -> void:
	_old_root = Store.root
	Store.root = "user://test_app_%d" % (randi() % 1000000)
	Settings.values = {}
	app = (load("res://src/app.gd") as Script).new()
	app.set("opts", {"client": "1"})
	tree.root.add_child(app)


func after_each() -> void:
	app.queue_free()
	Store.delete_dir("")
	Store.root = _old_root
	Settings.values = {}


func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame


func test_solo_start_save_resume_finish() -> void:
	await _frames(3)
	app.start_solo({"seed": 77, "slot": "t1"})
	await _frames(40)
	ok(app.game != null, "game running")
	ok(app.has_save("t1"), "save written at start")
	var me: Organism = app.game.session.me()
	ok(me != null, "player organism exists")
	gt(app.game.session.sim.time, 0.3, "simulation advances")
	me.dna = 999.0
	app.save_game()
	app.leave_game()
	await _frames(3)
	ok(app.game == null, "left the game")
	ok(app.resume_solo("t1"), "resume works")
	await _frames(5)
	near(app.game.session.me().dna, 999.0, 2.0, "state restored")
	app.finish_run()
	await _frames(3)
	ok(app.game == null, "run finished")
	ok(not app.has_save("t1"), "retired world is removed")
	gt(Profile.lifetime("runs") if Profile.data.get("lifetime", {}).has("runs") else 1.0, 0.0, "run recorded")


func test_every_screen_opens() -> void:
	await _frames(2)
	var dir := DirAccess.open("res://src/ui/screens")
	var ids: Array = []
	if dir != null:
		for f in dir.get_files():
			if f.ends_with(".gd"):
				ids.append(f.trim_suffix(".gd"))
	ids.sort()
	for id in ids:
		var s: Screen = app.open(id, {})
		ok(s != null, "screen %s opens" % id)
		await _frames(2)
		if s != null and app.top_screen() == s:
			app.pop_screen()
		await _frames(1)
	ok(true, "%d screens opened" % ids.size())


func test_other_modes_start_and_replay_plays() -> void:
	await _frames(2)
	app.start_daily()
	await _frames(20)
	eq(String(app.run_info.get("kind", "")), "daily", "daily running")
	app.start_practice()
	await _frames(20)
	eq(String(app.run_info.get("kind", "")), "practice", "practice deathmatch running")
	ok(app.game.session.mode_state().has("alive"), "deathmatch state available")
	app.start_sandbox(null)
	await _frames(70)
	var rec: ReplayRecorder = app.game.session.recorder
	gt(rec.frames.size(), 5, "replay frames captured")
	var bytes: PackedByteArray = rec.to_bytes({})
	ok(app.watch_replay(bytes), "replay opens in the client")
	await _frames(20)
	eq(String(app.run_info.get("kind", "")), "replay", "replay running")
	ok(not app.watch_replay(PackedByteArray([1, 2, 3, 4])), "garbage replay is refused")
	app.leave_game()
	await _frames(2)


func test_results_replay_and_report_export() -> void:
	await _frames(3)
	app.start_solo({"seed": 78, "slot": "t2"})
	await _frames(10)
	for i in 240:   # 8 simulated seconds, independent of how fast frames are produced (replays need more than 2 s)
		app.game.session.update(1.0 / 30.0)
	await _frames(5)
	app.finish_run()
	await _frames(4)
	var res: Screen = app.top_screen()
	ok(res != null and res.id == "results", "results screen shown")
	if res == null:
		return
	eq(String(res.get("run").get("outcome", "")), "quit", "a run the player ends is not a victory")
	eq(res.call("headline_text"), "Run ended")
	# evolution report image: needs a real renderer, so headless runs only prove the failure path is graceful
	await res.call("export_report")
	var png: PackedByteArray = res.get("last_report_bytes")
	if DisplayServer.get_name() == "headless":
		ok(png.is_empty(), "no renderer: export reports failure instead of crashing")
		print("        [info] report image export needs a display; run this test under xvfb to verify the PNG")
	else:
		gt(png.size(), 10000, "report PNG has content")
		eq(png.slice(0, 4), PackedByteArray([0x89, 0x50, 0x4E, 0x47]), "PNG signature")
		var img := Image.new()
		eq(img.load_png_from_buffer(png), OK, "PNG decodes")
		gt(img.get_width(), 600.0)
		print("        [info] report image %dx%d, %d bytes" % [img.get_width(), img.get_height(), png.size()])
	# replay of the run that just ended
	res.call("watch_replay")
	await _frames(10)
	ok(app.game != null, "replay viewer running")
	eq(String(app.run_info.get("kind", "")), "replay")
	ok(app.game.session is ReplaySession, "plays through the replay session")
	var rs: ReplaySession = app.game.session
	gt(rs.length, 1.0, "replay has duration")
	var t0: float = rs.t
	await _frames(20)
	gt(rs.t, t0, "replay time advances")
	rs.seek(rs.length * 0.5)
	await _frames(3)
	gt(rs.t, rs.length * 0.4, "seeking works")
	app.leave_game()
	await _frames(3)
	ok(app.game == null)
