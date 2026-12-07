class_name Settings
extends RefCounted
## Player settings persisted to settings.json. Validated against the defaults table.

const FILE: String = "settings.json"
const VERSION: int = 1

static var values: Dictionary = {}
static var listeners: Array = []

const RANGES: Dictionary = {
	"music_volume": [0.0, 1.0], "ambience_volume": [0.0, 1.0], "sfx_volume": [0.0, 1.0],
	"touch_sensitivity": [0.5, 2.0], "ui_scale": [0.8, 1.4],
}
const ENUMS: Dictionary = {
	"quality": ["low", "medium", "high"],
	"touch_control": ["follow", "joystick"],
	"difficulty": ["calm", "normal", "savage"],
}


static func defaults() -> Dictionary:
	return {
		"music_volume": 0.6, "ambience_volume": 0.7, "sfx_volume": 0.8,
		"quality": "medium", "haptics": true, "left_handed": false, "touch_sensitivity": 1.0,
		"touch_control": "follow", "mouse_move": false, "high_contrast": false,
		"shape_cues": true, "reduce_motion": false, "ui_scale": 1.0, "show_fps": false,
		"player_name": "Cell", "server_address": "127.0.0.1", "server_port": 24565,
		"difficulty": "normal", "permadeath": false,
		"keybinds": {
			"up": KEY_W, "down": KEY_S, "left": KEY_A, "right": KEY_D,
			"ability1": KEY_1, "ability2": KEY_2, "ability3": KEY_3,
			"evolve": KEY_E, "divide": KEY_Q, "editor": KEY_TAB, "pause": KEY_ESCAPE, "interact": KEY_F,
		},
		"active_profile": "default",
	}


static func _strip(s: String, max_len: int) -> String:
	var out: String = ""
	for i in s.length():
		var c: int = s.unicode_at(i)
		if c < 32 or c == 127 or (c >= 0x80 and c < 0xA0):
			continue
		out += s[i]
	return out.strip_edges().substr(0, max_len).strip_edges()


## Returns [ok, normalised value].
static func _coerce(key: String, v: Variant) -> Array:
	var def: Dictionary = defaults()
	if not def.has(key):
		return [false, null]
	var d: Variant = def[key]
	if RANGES.has(key):
		if not (v is float or v is int) or not is_finite(float(v)):
			return [false, null]
		return [true, clampf(float(v), RANGES[key][0], RANGES[key][1])]
	if ENUMS.has(key):
		if v is String and ENUMS[key].has(v):
			return [true, v]
		return [false, null]
	match key:
		"player_name":
			if not (v is String):
				return [false, null]
			var n: String = _strip(v, 16)
			return [n != "", n]
		"server_address":
			if not (v is String):
				return [false, null]
			var a: String = _strip(v, 253).replace(" ", "")
			return [a != "", a]
		"server_port":
			if not (v is float or v is int) or not is_finite(float(v)):
				return [false, null]
			var p: int = int(v)
			return [p >= 1 and p <= 65535, p]
		"active_profile":
			if not (v is String):
				return [false, null]
			var n2: String = _clean_profile(v)
			return [n2 != "", n2]
		"keybinds":
			if not (v is Dictionary):
				return [false, null]
			var merged: Dictionary = d.duplicate()
			var used: Dictionary = {}
			for action in d.keys():
				var kc: Variant = v.get(action, d[action])
				if not (kc is int or kc is float) or int(kc) <= 0 or int(kc) > 0x7FFFFFFF:
					kc = d[action]
				merged[action] = int(kc)
			for action in merged.keys():
				if used.has(merged[action]):
					return [false, null]
				used[merged[action]] = true
			return [true, merged]
	if d is bool:
		return [v is bool, v]
	return [false, null]


static func _clean_profile(s: String) -> String:
	var out: String = ""
	for ch in s.to_lower():
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") or ch == "_" or ch == "-":
			out += ch
	return out.substr(0, 16)


static func load() -> void:
	values = defaults()
	var r: Dictionary = Store.load_json(FILE, VERSION, _migrate)
	if not r["ok"]:
		return
	var data: Dictionary = r["data"]
	for key in data.keys():
		var c: Array = _coerce(str(key), data[key])
		if c[0]:
			values[key] = c[1]


static func _migrate(data: Dictionary, _from_version: int) -> Dictionary:
	return data


static func save() -> void:
	if values.is_empty():
		values = defaults()
	Store.save_json(FILE, values, VERSION)


static func value(key: String) -> Variant:
	if values.has(key):
		var v: Variant = values[key]
		return v.duplicate(true) if (v is Dictionary or v is Array) else v
	var d: Dictionary = defaults()
	return d.get(key)


static func set_value(key: String, v: Variant) -> void:
	var c: Array = _coerce(key, v)
	if not c[0]:
		return
	if values.is_empty():
		values = defaults()
	values[key] = c[1]
	save()
	_notify(key, c[1])


## Rebinds an action; if another action already uses the key the two swap.
static func set_keybind(action: String, keycode: int) -> bool:
	var kb: Dictionary = value("keybinds")
	if not kb.has(action) or keycode <= 0:
		return false
	var old: int = kb[action]
	for other in kb.keys():
		if other != action and kb[other] == keycode:
			kb[other] = old
	kb[action] = keycode
	set_value("keybinds", kb)
	return true


static func reset() -> void:
	values = defaults()
	save()
	_notify("", null)


static func _notify(key: String, v: Variant) -> void:
	for l in listeners.duplicate():
		if not (l is Callable) or not l.is_valid():
			continue
		var n: int = l.get_argument_count()
		if n == 0:
			l.call()
		elif n == 1:
			l.call(key)
		else:
			l.call(key, v)
