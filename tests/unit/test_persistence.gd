extends TestCase
## Store and Settings.

var saved_root: String = ""
var tmp: String = ""


func before_each() -> void:
	saved_root = Store.root
	tmp = "user://test_tmp_%d_%d/" % [Time.get_ticks_usec(), randi()]
	Store.root = tmp
	Settings.values = {}
	Settings.listeners = []


func after_each() -> void:
	DirAccess.make_dir_recursive_absolute(tmp)
	Store.root = tmp
	Store.delete_dir("")
	Store.root = saved_root
	Settings.values = {}
	Settings.listeners = []


func _read(rel: String) -> String:
	return FileAccess.get_file_as_string(Store.abs_path(rel))


func _write_raw(rel: String, text: String) -> void:
	var f := FileAccess.open(Store.abs_path(rel), FileAccess.WRITE)
	f.store_string(text)
	f.close()


func test_roundtrip() -> void:
	var d := {"a": 1, "b": [1, 2, {"c": "x"}], "f": 2.5, "s": "hi"}
	ok(Store.save_json("dir/sub/x.json", d, 3), "saved")
	var r: Dictionary = Store.load_json("dir/sub/x.json", 3)
	ok(r["ok"], "loaded")
	eq(r["data"], d, "data equal incl. int types")
	ok(r["data"]["a"] is int, "ints preserved")
	eq(r["version"], 3)
	ok(not r["recovered"])
	ok(Store.exists("dir/sub/x.json"))
	eq(Store.list("dir/sub"), ["x.json"])


func test_missing_file() -> void:
	var r: Dictionary = Store.load_json("nope.json", 1)
	ok(not r["ok"])
	eq(r["error"], "not found")


func test_checksum_corruption_recovers_from_bak() -> void:
	Store.save_json("x.json", {"n": 1}, 1)
	Store.save_json("x.json", {"n": 2}, 1)
	var txt: String = _read("x.json")
	ok(txt.find('"n":2') >= 0, "file layout")
	_write_raw("x.json", txt.replace('"n":2', '"n":3'))
	var r: Dictionary = Store.load_json("x.json", 1)
	ok(r["ok"], "recovered")
	ok(r["recovered"], "flag set")
	eq(r["data"], {"n": 1}, "previous good state")


func test_truncated_file_recovers() -> void:
	Store.save_json("x.json", {"n": 1}, 1)
	Store.save_json("x.json", {"n": 2}, 1)
	var txt: String = _read("x.json")
	_write_raw("x.json", txt.substr(0, txt.length() / 2))
	var r: Dictionary = Store.load_json("x.json", 1)
	ok(r["ok"] and r["recovered"])
	eq(r["data"]["n"], 1)


func test_truncated_without_backup_fails() -> void:
	Store.save_json("x.json", {"n": 1}, 1)
	var txt: String = _read("x.json")
	_write_raw("x.json", txt.substr(0, 10))
	var r: Dictionary = Store.load_json("x.json", 1)
	ok(not r["ok"])
	ne(r["error"], "")


func test_corrupt_primary_does_not_overwrite_good_backup() -> void:
	Store.save_json("x.json", {"n": 1}, 1)
	Store.save_json("x.json", {"n": 2}, 1)
	_write_raw("x.json", "garbage")
	Store.save_json("x.json", {"n": 3}, 1)
	var r: Dictionary = Store.load_json("x.json", 1)
	eq(r["data"]["n"], 3)
	_write_raw("x.json", "garbage")
	var r2: Dictionary = Store.load_json("x.json", 1)
	ok(r2["recovered"])
	eq(r2["data"]["n"], 1, "garbage never replaced the good backup")


func test_newer_version_rejected() -> void:
	Store.save_json("x.json", {"n": 1}, 5)
	var r: Dictionary = Store.load_json("x.json", 4)
	ok(not r["ok"], "newer is rejected")
	eq(r["data"], {})
	ok(r["error"].find("newer") >= 0)


func test_migration_applied() -> void:
	Store.save_json("x.json", {"n": 1}, 1)
	var mig := func(d: Dictionary, from: int) -> Dictionary:
		var o: Dictionary = d.duplicate()
		o["n"] = int(o["n"]) + 10
		o["from"] = from
		return o
	var r: Dictionary = Store.load_json("x.json", 2, mig)
	ok(r["ok"])
	eq(r["data"]["n"], 11)
	eq(r["data"]["from"], 1)
	eq(r["version"], 2)
	var r2: Dictionary = Store.load_json("x.json", 2)
	ok(not r2["ok"], "older without migration is not silently loaded")


func test_atomic_artefacts_cleaned() -> void:
	Store.save_json("a/x.json", {"n": 1}, 1)
	Store.save_json("a/x.json", {"n": 2}, 1)
	ok(not FileAccess.file_exists(Store.abs_path("a/x.json.tmp")), "no tmp left")
	ok(FileAccess.file_exists(Store.abs_path("a/x.json.bak")), "bak kept")
	eq(Store.list("a"), ["x.json"], "list hides tmp/bak")
	Store.delete("a/x.json")
	ok(not Store.exists("a/x.json"))
	ok(not FileAccess.file_exists(Store.abs_path("a/x.json.bak")))
	ok(not FileAccess.file_exists(Store.abs_path("a/x.json.tmp")))


func test_bytes_roundtrip() -> void:
	var b := PackedByteArray([1, 2, 3, 250, 0, 7])
	ok(Store.write_bytes("r/replay.bin", b))
	eq(Store.read_bytes("r/replay.bin"), b)
	ok(Store.write_bytes("r/replay.bin", PackedByteArray([9])))
	eq(Store.read_bytes("r/replay.bin"), PackedByteArray([9]))
	eq(Store.read_bytes("r/none.bin").size(), 0)


func test_settings_defaults_and_persist() -> void:
	Settings.load()
	near(Settings.value("music_volume"), 0.6)
	eq(Settings.value("quality"), "medium")
	eq(Settings.value("server_port"), 24565)
	eq(Settings.value("nonexistent_key"), null)
	Settings.set_value("music_volume", 0.25)
	Settings.set_value("high_contrast", true)
	Settings.values = {}
	Settings.load()
	near(Settings.value("music_volume"), 0.25)
	eq(Settings.value("high_contrast"), true)


func test_settings_validation_and_clamping() -> void:
	Settings.load()
	Settings.set_value("music_volume", 5.0)
	near(Settings.value("music_volume"), 1.0)
	Settings.set_value("touch_sensitivity", 0.01)
	near(Settings.value("touch_sensitivity"), 0.5)
	Settings.set_value("ui_scale", 9)
	near(Settings.value("ui_scale"), 1.4)
	Settings.set_value("quality", "ultra")
	eq(Settings.value("quality"), "medium", "invalid enum ignored")
	Settings.set_value("haptics", "yes")
	eq(Settings.value("haptics"), true, "wrong type ignored")
	Settings.set_value("server_port", 70000)
	eq(Settings.value("server_port"), 24565)
	Settings.set_value("player_name", "  Ab\u0001c\nd  ")
	eq(Settings.value("player_name"), "Abcd", "control chars stripped")
	Settings.set_value("player_name", "A".repeat(40))
	eq(String(Settings.value("player_name")).length(), 16)
	Settings.set_value("player_name", "\u0002\u0003")
	eq(String(Settings.value("player_name")).length(), 16, "empty name rejected")
	Settings.set_value("music_volume", NAN)
	near(Settings.value("music_volume"), 1.0, 0.001, "nan rejected")


func test_settings_unknown_and_invalid_in_file() -> void:
	Store.save_json("settings.json", {"music_volume": 3.0, "bogus": 1, "quality": "nope", "sfx_volume": 0.1}, Settings.VERSION)
	Settings.load()
	near(Settings.value("music_volume"), 1.0)
	eq(Settings.value("quality"), "medium")
	near(Settings.value("sfx_volume"), 0.1)
	ok(not Settings.values.has("bogus"), "unknown dropped")


func test_keybind_swap() -> void:
	Settings.load()
	ok(Settings.set_keybind("up", KEY_Z))
	eq(Settings.value("keybinds")["up"], KEY_Z)
	ok(Settings.set_keybind("up", KEY_S), "taking another action's key")
	var kb: Dictionary = Settings.value("keybinds")
	eq(kb["up"], KEY_S)
	eq(kb["down"], KEY_Z, "swapped to the old key")
	var seen: Dictionary = {}
	for v in kb.values():
		ok(not seen.has(v), "unique keys")
		seen[v] = true
	ok(not Settings.set_keybind("fly", KEY_P), "unknown action")


func test_settings_listeners_and_reset() -> void:
	Settings.load()
	var log: Array = []
	Settings.listeners.append(func(k: String) -> void: log.append(k))
	Settings.set_value("show_fps", true)
	eq(log, ["show_fps"])
	Settings.reset()
	eq(Settings.value("show_fps"), false)
	eq(Settings.defaults()["difficulty"], "normal")
