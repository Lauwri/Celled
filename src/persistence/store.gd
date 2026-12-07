class_name Store
extends RefCounted
## Versioned, checksummed, atomic JSON persistence below a root directory. No scene-tree dependencies.

static var root: String = "user://"


static func abs_path(rel_path: String) -> String:
	return root.path_join(rel_path)


static func _ensure_dir_for(rel_path: String) -> bool:
	var dir: String = abs_path(rel_path).get_base_dir()
	if DirAccess.dir_exists_absolute(dir):
		return true
	return DirAccess.make_dir_recursive_absolute(dir) == OK


## Converts whole-number floats back to ints (JSON has a single number type).
static func _intify(v: Variant) -> Variant:
	if v is Dictionary:
		var out: Dictionary = {}
		for k in v.keys():
			out[k] = _intify(v[k])
		return out
	if v is Array:
		var arr: Array = []
		for e in v:
			arr.append(_intify(e))
		return arr
	if v is float and is_finite(v) and v == floorf(v) and absf(v) < 9.0e15:
		return int(v)
	return v


## Canonical checksum text: stringify -> parse -> stringify, so int/float round-trips agree.
static func _checksum(data: Dictionary) -> String:
	var canon: Variant = JSON.parse_string(JSON.stringify(data, "", true))
	return JSON.stringify(canon, "", true).sha256_text()


static func _write_text_atomic(rel_path: String, text: String) -> bool:
	return write_bytes(rel_path, text.to_utf8_buffer())


static func save_json(rel_path: String, data: Dictionary, version: int) -> bool:
	var env: Dictionary = {
		"v": version,
		"saved_at": int(Time.get_unix_time_from_system()),
		"checksum": _checksum(data),
		"data": data,
	}
	return _write_text_atomic(rel_path, JSON.stringify(env, "", true))


## Reads and validates one file. Returns {ok, error, version, saved_at, data}.
static func _read_envelope(rel_path: String) -> Dictionary:
	var path: String = abs_path(rel_path)
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": "not found"}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"ok": false, "error": "cannot open"}
	var text: String = f.get_as_text()
	f.close()
	var json := JSON.new()
	if json.parse(text) != OK or not (json.data is Dictionary):
		return {"ok": false, "error": "corrupt (not JSON)"}
	var parsed: Variant = json.data
	var env: Dictionary = parsed
	if not (env.get("data") is Dictionary) or not env.has("v") or not env.has("checksum"):
		return {"ok": false, "error": "corrupt (bad envelope)"}
	if not (env["v"] is float or env["v"] is int):
		return {"ok": false, "error": "corrupt (bad version)"}
	if _checksum(env["data"]) != str(env["checksum"]):
		return {"ok": false, "error": "corrupt (checksum mismatch)"}
	return {"ok": true, "error": "", "version": int(env["v"]), "saved_at": int(env.get("saved_at", 0)), "data": _intify(env["data"])}


static func load_json(rel_path: String, current_version: int, migrate: Callable = Callable()) -> Dictionary:
	var fail := {"ok": false, "data": {}, "recovered": false, "error": "", "version": 0}
	var recovered: bool = false
	var env: Dictionary = _read_envelope(rel_path)
	if not env["ok"]:
		var primary_err: String = env["error"]
		var bak: Dictionary = _read_envelope(rel_path + ".bak")
		if env["error"] == "not found" and not bak["ok"]:
			fail["error"] = "not found"
			return fail
		if not bak["ok"]:
			fail["error"] = primary_err
			return fail
		env = bak
		recovered = true
	var v: int = env["version"]
	if v > current_version:
		fail["error"] = "file version %d is newer than supported version %d" % [v, current_version]
		fail["version"] = v
		return fail
	var data: Dictionary = env["data"]
	if v < current_version:
		if migrate.is_valid():
			var upgraded: Variant = migrate.call(data, v)
			if not (upgraded is Dictionary):
				fail["error"] = "migration failed"
				fail["version"] = v
				return fail
			data = upgraded
		else:
			fail["error"] = "file version %d is older and no migration was provided" % v
			fail["version"] = v
			return fail
	return {"ok": true, "data": data, "recovered": recovered, "error": "", "version": current_version, "saved_at": env["saved_at"]}


static func exists(rel_path: String) -> bool:
	return FileAccess.file_exists(abs_path(rel_path)) or FileAccess.file_exists(abs_path(rel_path) + ".bak")


static func delete(rel_path: String) -> void:
	var p: String = abs_path(rel_path)
	for suffix in ["", ".bak", ".tmp"]:
		if FileAccess.file_exists(p + suffix):
			DirAccess.remove_absolute(p + suffix)


## Recursively removes a directory below the root.
static func delete_dir(dir_rel: String) -> void:
	_remove_tree(abs_path(dir_rel))


static func _remove_tree(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	for f in d.get_files():
		DirAccess.remove_absolute(path.path_join(f))
	for sub in d.get_directories():
		_remove_tree(path.path_join(sub))
	DirAccess.remove_absolute(path)


## File names directly inside dir_rel (temporary and backup files excluded), sorted.
static func list(dir_rel: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(abs_path(dir_rel))
	if d == null:
		return out
	for f in d.get_files():
		if f.ends_with(".tmp") or f.ends_with(".bak"):
			continue
		out.append(f)
	out.sort()
	return out


static func list_dirs(dir_rel: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(abs_path(dir_rel))
	if d == null:
		return out
	for f in d.get_directories():
		out.append(f)
	out.sort()
	return out


static func write_bytes(rel_path: String, bytes: PackedByteArray) -> bool:
	if not _ensure_dir_for(rel_path):
		return false
	var path: String = abs_path(rel_path)
	var tmp: String = path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_buffer(bytes)
	f.flush()
	var err: Error = f.get_error()
	f.close()
	if err != OK:
		DirAccess.remove_absolute(tmp)
		return false
	if FileAccess.file_exists(path):
		# Keep the previous file as .bak only when it is a good file (never overwrite a good backup with garbage).
		if path.get_extension() != "json" or _read_envelope(rel_path)["ok"]:
			if FileAccess.file_exists(path + ".bak"):
				DirAccess.remove_absolute(path + ".bak")
			DirAccess.copy_absolute(path, path + ".bak")
		DirAccess.remove_absolute(path)
	if DirAccess.rename_absolute(tmp, path) != OK:
		DirAccess.remove_absolute(tmp)
		return false
	return true


static func read_bytes(rel_path: String) -> PackedByteArray:
	var path: String = abs_path(rel_path)
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return PackedByteArray()
	var b: PackedByteArray = f.get_buffer(f.get_length())
	f.close()
	return b
