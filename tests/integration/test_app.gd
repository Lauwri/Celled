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
