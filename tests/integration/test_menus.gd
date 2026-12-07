extends TestCase
## Menu screens driven through code against a real App with an isolated Store.

var app: Node
var _old_root: String


func before_each() -> void:
	_old_root = Store.root
	Store.root = "user://test_menus_%d" % (randi() % 1000000)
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


func _real_run() -> Dictionary:
	var s: LocalSession = LocalSession.create("solo", 99, {}, {}, "Tester", null)
	for i in 120:
		s.update(1.0 / 30.0)
	var run: Dictionary = s.mode.run_summary(0)
	run["date"] = Daily.today()
	return run


func test_main_menu_and_settings_persist() -> void:
	await _frames(3)
	eq(app.top_screen().id, "main_menu", "menu shown at start")
	var s: Screen = app.open("settings")
	await _frames(2)
	Settings.set_value("music_volume", 0.25)
	Settings.load()
	near(float(Settings.value("music_volume")), 0.25, 0.001, "volume persisted")
	ok(s.apply_keybind("up", KEY_I), "rebind accepted")
	eq(int(Settings.value("keybinds")["up"]), KEY_I, "keybind stored")
	Settings.load()
	eq(int(Settings.value("keybinds")["up"]), KEY_I, "keybind persisted")
	s.apply_keybind("down", KEY_I)
	eq(int(Settings.value("keybinds")["up"]), KEY_S, "conflicting key swaps")
	s._name_edit.text = "Zed"
	ok(s._commit_name(), "name accepted")
	eq(Settings.value("player_name"), "Zed", "name stored")
	s._name_edit.text = "   "
	ok(not s._commit_name(), "blank name rejected")
	eq(Settings.value("player_name"), "Zed", "name unchanged")
	s._reset()
	eq(Settings.value("player_name"), "Cell", "reset restores defaults")
	eq(Settings.value("active_profile"), Profile.current, "active profile kept after reset")


func test_solo_setup_starts_with_chosen_difficulty() -> void:
	await _frames(2)
	var s: Screen = app.open("solo_setup")
	await _frames(2)
	s._difficulty = "savage"
	s._permadeath = true
	s._seed_edit.text = "1234"
	s._on_start()
	await _frames(5)
	ok(app.game != null, "game started")
	eq(app.game.session.sim.difficulty, "savage", "difficulty applied")
	ok(app.has_save("slot1"), "save written")
	app.leave_game()
	await _frames(3)
	var s2: Screen = app.open("solo_setup")
	await _frames(2)
	s2._on_start()
	await _frames(2)
	ok(app.top_screen() is Dialog, "overwrite needs confirmation")
	ok(app.game == null, "nothing started before confirming")
	eq((load("res://src/ui/screens/solo_setup.gd") as Script).seed_from_text("abc"), Daily.fnv32("abc"), "word seeds hash")


func test_results_with_real_run() -> void:
	await _frames(2)
	var run: Dictionary = _real_run()
	var rewards: Dictionary = Profile.record_run(run)
	var s: Screen = app.open("results", {"run": run, "results": {"rows": []}, "rewards": rewards, "replay_file": "", "info": {"kind": "solo", "slot": "slot1"}, "won": false})
	await _frames(3)
	ok(s.headline_text() in ["Victory", "Defeat", "Time is up", "Run ended"], "headline")
	var before: int = Profile.genomes().size()
	ok(s.save_genome(), "genome saved")
	eq(Profile.genomes().size(), before + 1, "library grew")
	ok(not s.save_genome(), "duplicate refused")
	s.play_again()
	await _frames(5)
	ok(app.game != null and String(app.run_info.get("kind", "")) == "solo", "play again starts solo")
	# the report tree builds from real data
	var tr: Control = ReportImage.build_tree(run)
	gt(tr.get_child_count(), 1, "report tree has content")
	tr.free()
	ok(ReportImage.history_line({"t": 12.0, "k": "mutation", "id": "flagella"}).find("Flagella") >= 0, "mutation names mapped")


func test_results_empty_args() -> void:
	await _frames(2)
	var s: Screen = app.open("results", {})
	await _frames(2)
	ok(s != null and s.run.is_empty(), "neutral no-results state")


func test_saves_import_and_backup() -> void:
	await _frames(2)
	app.start_solo({"seed": 5, "slot": "t1"})
	await _frames(5)
	app.leave_game()
	await _frames(3)
	var s: Screen = app.open("saves")
	await _frames(2)
	var bytes: PackedByteArray = Store.read_bytes(app.save_path("t1"))
	gt(bytes.size(), 100, "real save bytes")
	ne(s.import_save_bytes("not json at all".to_utf8_buffer(), "x.json"), "", "corrupt file rejected")
	ne(s.import_save_bytes(PackedByteArray(), "x.json"), "", "empty rejected")
	ne(s.import_save_bytes("{\"a\": 1}".to_utf8_buffer(), "x.json"), "", "wrong json rejected")
	eq(s.import_save_bytes(bytes, "origin-save-t1.json"), "", "real save accepted")
	eq(Profile.save_slots().size(), 2, "imported into a new slot")
	for sl in Profile.save_slots():
		ok(bool(sl["ok"]), "slot loads")
	var backup: PackedByteArray = s.build_backup()
	eq(s.check_backup(backup), "", "own backup is valid")
	ne(s.check_backup("{}".to_utf8_buffer()), "", "random json is not a backup")
	Profile.save_genome(Genome.primitive(3, 0.2).encode(), "x")
	Store.delete(app.save_path("t1"))
	eq(s.restore_backup(backup), "", "restore works")
	ok(app.has_save("t1"), "save restored")
	eq(Profile.genomes().size(), 0, "profile restored to backup state")


func test_profile_create_switch_delete() -> void:
	await _frames(2)
	var s: Screen = app.open("profile")
	await _frames(2)
	ok(not s.do_create("!!!"), "invalid name rejected")
	ok(s.do_create("Alice"), "created")
	ok(not s.do_create("alice"), "duplicate rejected")
	ok(s.do_switch("alice"), "switched")
	eq(Profile.current, "alice", "profile switched")
	eq(Settings.value("active_profile"), "alice", "setting follows")
	ok(not s.do_delete("alice"), "cannot delete active")
	ok(s.do_switch("default"), "back to default")
	ok(s.do_delete("alice"), "deleted")
	ok(not Profile.list_profiles().has("alice"), "gone")


func test_cosmetics_equip() -> void:
	await _frames(2)
	var s: Screen = app.open("cosmetics")
	await _frames(2)
	ok(not s.equip("membrane_ridged"), "locked item refused")
	Profile.grant("membrane_ridged", "level")
	ok(s.equip("membrane_ridged"), "owned item equips")
	eq(Profile.equipped("membrane"), "membrane_ridged", "equipped")
	ok(not Profile.grant("membrane_crystal", "store"), "store grants stay disabled")
	ok(not PaymentProvider.current().is_available(), "no payments")


func test_daily_link_validation() -> void:
	await _frames(2)
	eq((load("res://src/ui/screens/daily.gd") as Script).parse_date("daily-2026-03-04"), "2026-03-04", "prefixed id")
	eq((load("res://src/ui/screens/daily.gd") as Script).parse_date("2026-03-04"), "2026-03-04", "bare date")
	eq((load("res://src/ui/screens/daily.gd") as Script).parse_date("garbage"), "", "garbage rejected")
	eq((load("res://src/ui/screens/daily.gd") as Script).parse_date("2026-13-40"), "", "bad month rejected")
	var s: Screen = app.open("daily", {"id": "daily-2026-03-04"})
	await _frames(2)
	eq(s.date, "2026-03-04", "shown date")
	app.start_daily(s.date)
	await _frames(3)
	eq(String(app.run_info["challenge"]["date"]), "2026-03-04", "started that day")


func test_leaderboards_and_pause() -> void:
	await _frames(2)
	Profile.submit_score("solo", 1234, "Testus")
	var s: Screen = app.open("leaderboards")
	await _frames(2)
	s._scope = "online"
	s._board = "coop_score"
	s._fill()
	ok(app.net == null or String(app.net.get("state")) != "online", "offline explanation path")
	app.pop_screen()
	app.start_solo({"seed": 3})
	await _frames(5)
	app.pause_game()
	await _frames(2)
	eq(app.top_screen().id, "pause", "pause opens in game")
	app.resume_game()
	ok(app.top_screen() == null, "resume closes menus")
