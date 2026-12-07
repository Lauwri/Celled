class_name Daily
extends RefCounted
## Deterministic daily challenge: the same UTC date yields the same challenge and seed on every device.


static func today() -> String:
	return Time.get_date_string_from_system(true)


static func fnv32(s: String) -> int:
	var hsh: int = 2166136261
	for byte in s.to_utf8_buffer():
		hsh = ((hsh ^ byte) * 16777619) & 0xFFFFFFFF
	return hsh


static func valid_date(date: String) -> bool:
	if date.length() != 10 or date[4] != "-" or date[7] != "-":
		return false
	var y: String = date.substr(0, 4)
	var m: String = date.substr(5, 2)
	var d: String = date.substr(8, 2)
	if not (y.is_valid_int() and m.is_valid_int() and d.is_valid_int()):
		return false
	return int(m) >= 1 and int(m) <= 12 and int(d) >= 1 and int(d) <= 31


static func for_date(date: String) -> Dictionary:
	Content.ensure()
	var cfg: Dictionary = Content.challenges.get("daily", {})
	var templates: Array = cfg.get("templates", [])
	if templates.is_empty():
		return {}
	var t: Dictionary = templates[fnv32("template:" + date) % templates.size()]
	return {
		"id": "daily-%s" % date,
		"date": date,
		"seed": fnv32("seed:" + date),
		"name": t.get("name", "Daily Challenge"),
		"desc": t.get("desc", ""),
		"difficulty": t.get("difficulty", "normal"),
		"start_biome": t.get("start_biome", "sunlit"),
		"start_mutations": t.get("start_mutations", []).duplicate(),
		"time_limit": float(cfg.get("time_limit", 300)),
		"template": t.get("id", ""),
	}


static func score(run: Dictionary) -> int:
	var s: float = float(run.get("score", 0))
	if not is_finite(s):
		return 0
	return clampi(int(s), 0, 10_000_000)
