extends Node
## Headless test runner:  godot --headless -- --tests [--filter=substring] [--dir=unit]
## Discovers every tests/<dir>/test_*.gd script extending TestCase and runs its test_* methods.

var opts: Dictionary = {}

const DIRS: Array[String] = ["unit", "integration", "simulation", "multiplayer"]


func _ready() -> void:
	await get_tree().process_frame
	var filter: String = opts.get("filter", "")
	var only_dir: String = opts.get("dir", "")
	var total: int = 0
	var failed: int = 0
	var checks: int = 0
	var failed_names: Array = []
	var t0: int = Time.get_ticks_msec()
	for d in DIRS:
		if only_dir != "" and d != only_dir:
			continue
		var path: String = "res://tests/%s" % d
		var dir := DirAccess.open(path)
		if dir == null:
			continue
		var files: Array = []
		for f in dir.get_files():
			if f.begins_with("test_") and f.ends_with(".gd"):
				files.append(f)
		files.sort()
		for f in files:
			var scr: Script = load("%s/%s" % [path, f])
			if scr == null:
				failed += 1
				failed_names.append("%s/%s (failed to load)" % [d, f])
				print("[LOAD ERROR] %s/%s" % [d, f])
				continue
			var probe: Object = scr.new()
			if not (probe is TestCase):
				continue
			var methods: Array = []
			for m in probe.get_method_list():
				if String(m["name"]).begins_with("test_"):
					methods.append(String(m["name"]))
			methods.sort()
			for m in methods:
				var full: String = "%s/%s::%s" % [d, f.trim_suffix(".gd"), m]
				if filter != "" and full.find(filter) < 0:
					continue
				var tc: TestCase = scr.new()
				tc.tree = get_tree()
				var ts: int = Time.get_ticks_msec()
				tc.before_each()
				await tc.call(m)
				tc.after_each()
				total += 1
				checks += tc.checks
				var ms: int = Time.get_ticks_msec() - ts
				if tc.failures.is_empty():
					print("[PASS] %s (%d ms)" % [full, ms])
				else:
					failed += 1
					failed_names.append(full)
					print("[FAIL] %s (%d ms)" % [full, ms])
					for fl in tc.failures:
						print("        - %s" % fl)
	print("")
	print("== %d tests, %d passed, %d failed, %d checks, %.1f s ==" % [total, total - failed, failed, checks, (Time.get_ticks_msec() - t0) / 1000.0])
	for n in failed_names:
		print("   failed: %s" % n)
	get_tree().quit(1 if failed > 0 or total == 0 else 0)
