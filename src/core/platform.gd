class_name Platform
extends RefCounted
## Capability-based platform integration (browser APIs through JavaScriptBridge, native fallbacks).
## Gameplay code never talks to the browser directly; it goes through this class.
##
## Every function works on native builds (usually a sensible no-op or a native equivalent) and when a browser
## API is missing. Browser-side helpers live in one JavaScript object, `window.__originBridge`, installed lazily
## by web/bridge.js (inlined into the HTML shell by scripts/web_stamp.py). No JavaScript is evaluated from strings
## (no JavaScriptBridge.eval), so the page's Content-Security-Policy needs no 'unsafe-eval'. Inside any other HTML
## shell the bridge is absent and every function degrades to its non-browser fallback. Asynchronous results come back
## through one dispatcher callback (`window.__origin_dispatch(id, ...args)`).

## Largest file accepted by pick_file(), in bytes.
const MAX_FILE_BYTES: int = 16 * 1024 * 1024
const ROUTE_KINDS: Array = ["play", "solo", "join", "genome", "challenge", "replay"]
const QUERY_ROUTE_KINDS: Array = ["join", "genome", "challenge", "replay"]
const MAX_ROUTE_LENGTH: int = 1200

static var _route_override: String = ""
static var _insets: Dictionary = {}
static var _insets_at: int = -100000
static var _listeners: Array = []         # visibility callbacks: func(visible: bool)
static var _online_listeners: Array = []  # connectivity callbacks: func(online: bool)
static var _init_done: bool = false
static var _bridge: Variant = null
static var _visible: bool = true
static var _dispatcher: JavaScriptObject = null
static var _pending: Dictionary = {}      # id -> {cb: Callable, once: bool}
static var _next_id: int = 1
static var test_mode: bool = false
## Why the last pick_file() delivered nothing: "", "cancelled" or "too_large".
static var last_pick_error: String = ""

static func is_web() -> bool:
	return OS.has_feature("web")


static func is_touch() -> bool:
	return DisplayServer.is_touchscreen_available() or OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios")


## Evaluates JavaScript in the page (web only; null elsewhere). Needs 'unsafe-eval' in the page CSP, so the platform
## layer itself never uses it; kept for ad-hoc debugging.
static func js(code: String) -> Variant:
	if not is_web():
		return null
	return JavaScriptBridge.eval(code, true)


## One-time setup: bridge, visibility and connectivity listeners, test hook detection.
static func init(cmd_opts: Dictionary = {}) -> void:
	if _init_done:
		return
	_init_done = true
	_route_override = String(cmd_opts.get("route", ""))
	test_mode = cmd_opts.has("test")
	if not is_web():
		return
	if not _ensure_bridge():
		return
	test_mode = test_mode or String(_call("query", ["test"])) != ""
	_call("onVisibility", [_register(_on_visibility_event, false)])
	_call("onOnline", [_register(_on_online_event, false)])


## Calls cb(visible: bool) when the page / app is shown or hidden (tab switch, minimise, bfcache, app switcher).
static func on_visibility(cb: Callable) -> void:
	_listeners.append(cb)


## Calls cb(online: bool) when the browser goes online / offline.
static func on_online(cb: Callable) -> void:
	_online_listeners.append(cb)


static func _on_visibility_event(args: Array) -> void:
	var vis: bool = bool(args[0]) if not args.is_empty() else true
	if vis == _visible:
		return
	_visible = vis
	for l in _listeners:
		if l is Callable and (l as Callable).is_valid():
			(l as Callable).call(vis)


static func _on_online_event(args: Array) -> void:
	var on: bool = bool(args[0]) if not args.is_empty() else true
	for l in _online_listeners:
		if l is Callable and (l as Callable).is_valid():
			(l as Callable).call(on)


# ---------------------------------------------------------------- JavaScript plumbing

## True when the browser half (web/bridge.js) is present; installs the dispatcher callback on first use.
static func _ensure_bridge() -> bool:
	if not is_web():
		return false
	if _bridge == null:
		_bridge = JavaScriptBridge.get_interface("__originBridge")
		if _bridge == null:
			return false
	if _dispatcher == null:
		_dispatcher = JavaScriptBridge.create_callback(_dispatch)
		_bridge.setDispatcher(_dispatcher)
	return true


## Calls a method of window.__originBridge. Returns null when the bridge is missing.
static func _call(method: String, args: Array = []) -> Variant:
	if not _ensure_bridge():
		return null
	# JavaScriptObject forwards every method name to JavaScript, so there is no callv(): one fixed-arity `invoke` does the dispatch
	var a: Array = args.duplicate()
	a.resize(6)
	var b: Variant = _bridge
	return b.invoke(method, a[0], a[1], a[2], a[3], a[4], a[5])


static func _dispatch(args: Array) -> void:
	if args.is_empty():
		return
	var id: int = int(args[0])
	var entry: Variant = _pending.get(id, null)
	if entry == null:
		return
	if bool(entry["once"]):
		_pending.erase(id)
	var cb: Callable = entry["cb"]
	if cb.is_valid():
		cb.call(args.slice(1))


## Registers a Godot callable for a JavaScript callback id. once: forget it after the first call.
static func _register(cb: Callable, once: bool = true) -> int:
	_ensure_bridge()
	var id: int = _next_id
	_next_id += 1
	_pending[id] = {"cb": cb, "once": once}
	return id


## Safe-area inset in physical pixels (web only; native uses DisplayServer). Reads --sa-top/right/bottom/left in CSS px.
static func css_inset(side: String) -> float:
	if not is_web():
		return 0.0
	var now: int = Time.get_ticks_msec()
	if now - _insets_at > 1000:
		_insets_at = now
		var raw: Variant = _call("insets")
		var parts: PackedStringArray = String(raw if raw != null else "0,0,0,0").split(",")
		if parts.size() == 4:
			var scale: float = float(_call("dpr"))
			_insets = {"top": float(parts[0]) * scale, "right": float(parts[1]) * scale, "bottom": float(parts[2]) * scale, "left": float(parts[3]) * scale}
	return float(_insets.get(side, 0.0))


# ---------------------------------------------------------------- routes and links

## Parses where the player wants to go. Returns {kind, arg} with kind in
## "", "play", "solo", "join", "genome", "challenge", "replay". Everything is validated here.
static func route() -> Dictionary:
	if _route_override != "":
		return parse_route(_route_override)
	if not is_web():
		return {"kind": "", "arg": ""}
	var parsed: Variant = JSON.parse_string(String(_call("location")))
	if not (parsed is Dictionary):
		return {"kind": "", "arg": ""}
	var loc: Dictionary = parsed
	return route_from_location(String(loc.get("p", "")), String(loc.get("s", "")), String(loc.get("h", "")), String(loc.get("b", "/")))


## Pure form of route(): path, query string ("?a=b"), hash ("#/x") and the base path of the app ("/" or "/sub/").
## Priority: path route, then ?join= / ?genome= / ?challenge= / ?replay= / ?solo / ?play, then #/route.
static func route_from_location(path: String, search: String, hash: String, base: String = "/") -> Dictionary:
	if base != "" and base != "/" and path.begins_with(base):
		path = path.substr(base.length())
	var r: Dictionary = parse_route(path)
	if String(r["kind"]) != "":
		return r
	var q: Dictionary = parse_query(search)
	for kind in QUERY_ROUTE_KINDS:
		if q.has(kind):
			var qr: Dictionary = parse_route("%s/%s" % [kind, String(q[kind]).uri_encode()])
			if String(qr["arg"]) != "":
				return qr
	for kind2 in ["solo", "play"]:
		if q.has(kind2):
			return {"kind": kind2, "arg": ""}
	if hash.length() > 1:
		return parse_route(hash.trim_prefix("#"))
	return {"kind": "", "arg": ""}


## "?a=b&c" -> {a: "b", c: ""} (percent-decoded, at most 32 keys).
static func parse_query(search: String) -> Dictionary:
	var out: Dictionary = {}
	var s: String = search.trim_prefix("?")
	if s == "" or s.length() > MAX_ROUTE_LENGTH:
		return out
	for pair in s.split("&", false):
		if out.size() >= 32:
			break
		var kv: PackedStringArray = pair.split("=", true, 1)
		var k: String = kv[0].uri_decode()
		if k != "":
			out[k] = kv[1].uri_decode() if kv.size() > 1 else ""
	return out


## "join/AB12" or "/genome/CODE/" -> {kind, arg}. Unknown or malformed input gives {kind: "", arg: ""}.
static func parse_route(raw: String) -> Dictionary:
	raw = raw.strip_edges().trim_prefix("/").trim_prefix("#").trim_prefix("/")
	if raw.length() > MAX_ROUTE_LENGTH:
		return {"kind": "", "arg": ""}
	var parts: PackedStringArray = raw.split("/", false)
	if parts.is_empty():
		return {"kind": "", "arg": ""}
	var kind: String = parts[0].to_lower()
	if not ROUTE_KINDS.has(kind):
		return {"kind": "", "arg": ""}
	if kind == "play" or kind == "solo":
		return {"kind": kind, "arg": ""}
	var arg: String = parts[1].uri_decode() if parts.size() > 1 else ""
	# only characters that can occur in lobby codes, genome codes, challenge ids and replay ids
	var clean: String = ""
	for ch in arg:
		if (ch >= "0" and ch <= "9") or (ch >= "A" and ch <= "Z") or (ch >= "a" and ch <= "z") or ch == "-" or ch == "_":
			clean += ch
	return {"kind": kind, "arg": clean}


## Path (without base) for a parsed route: "" for the menu, "solo", "join/AB12" ...
static func route_path(r: Dictionary) -> String:
	var kind: String = String(r.get("kind", ""))
	if kind == "":
		return ""
	var arg: String = String(r.get("arg", ""))
	return kind if arg == "" else "%s/%s" % [kind, arg]


## Updates the address bar without reloading (so a shared URL matches what is on screen). The route is validated;
## returns false on native builds, when the browser refuses, or when the route is unknown.
static func set_url(route_str: String, _replace: bool = true) -> bool:
	if not is_web():
		return false
	var r: Dictionary = parse_route(route_str)
	if route_str.strip_edges() != "" and String(r["kind"]) == "":
		return false
	var loc: Variant = JSON.parse_string(String(_call("location")))
	var base: String = "/"
	if loc is Dictionary:
		base = String((loc as Dictionary).get("b", "/"))
	return bool(_call("setUrl", [base + route_path(r)]))


## Public base URL used for shareable links ("" when none is known). Honours window.ORIGIN_PUBLIC_URL (config.js).
static func base_url() -> String:
	if is_web() and _ensure_bridge():
		var pub: String = String(_call("config", ["ORIGIN_PUBLIC_URL"]))
		if pub.begins_with("http://") or pub.begins_with("https://"):
			return pub.trim_suffix("/")
		var loc: Variant = JSON.parse_string(String(_call("location")))
		if loc is Dictionary:
			return String((loc as Dictionary).get("o", "")) + String((loc as Dictionary).get("b", "/")).trim_suffix("/")
	return String(Settings.value("public_url")) if Settings.defaults().has("public_url") else ""


## Shareable link for a route, e.g. link("join", "AB12") -> https://host/join/AB12. Native builds without a public URL
## produce origin://join/AB12.
static func link(kind: String, arg: String = "") -> String:
	var b: String = base_url()
	var tail: String = kind if arg == "" else "%s/%s" % [kind, arg.uri_encode()]
	if b == "":
		return "origin://%s" % tail
	return "%s/%s" % [b, tail]


## Default multiplayer endpoint: window.ORIGIN_SERVER_URL (config.js) or same host as the page on the web, settings on native.
static func default_server_url() -> String:
	if is_web() and _ensure_bridge():
		var cfg: String = String(_call("config", ["ORIGIN_SERVER_URL"]))
		if valid_server_url(cfg):
			return cfg
		var loc: Variant = JSON.parse_string(String(_call("location")))
		if loc is Dictionary:
			var origin: String = String((loc as Dictionary).get("o", ""))
			return origin.replace("https://", "wss://").replace("http://", "ws://") + "/ws"
	return "ws://%s:%d" % [String(Settings.value("server_address")), int(Settings.value("server_port"))]


static func valid_server_url(url: String) -> bool:
	return (url.begins_with("ws://") or url.begins_with("wss://")) and url.length() < 300 and not url.contains(" ")


# ---------------------------------------------------------------- sharing / files

## Puts text on the clipboard. Web: async Clipboard API with an execCommand fallback. cb(ok: bool) is optional.
static func copy(text: String, cb: Callable = Callable()) -> void:
	DisplayServer.clipboard_set(text)
	if not is_web():
		if cb.is_valid():
			cb.call(true)
		return
	if not _ensure_bridge():
		if cb.is_valid():
			cb.call(true)
		return
	var id: int = _register(func(args: Array) -> void:
		_report("copy", {"ok": bool(args[0]), "via": String(args[1]) if args.size() > 1 else ""})
		if cb.is_valid():
			cb.call(bool(args[0])))
	_call("copy", [text, id])


## Shares via the Web Share API when available; otherwise copies to the clipboard.
## Returns what was started: "shared" (the share sheet was opened) or "copied". The optional cb receives the final
## outcome: "shared", "cancelled" (player closed the sheet) or "copied" (fell back to the clipboard).
static func share(title: String, text: String, url: String = "", cb: Callable = Callable()) -> String:
	if _ensure_bridge() and bool(_call("canShare")):
		var id: int = _register(func(args: Array) -> void:
			var res: String = String(args[0])
			if res == "failed" or res == "unsupported":
				copy((text + " " + url).strip_edges())
				res = "copied"
			_report("share", res)
			if cb.is_valid():
				cb.call(res))
		_call("share", [title, text, url, id])
		return "shared"
	copy((text + " " + url).strip_edges())
	if cb.is_valid():
		cb.call("copied")
	return "copied"


## Shares a file (Web Share API level 2). Falls back to a download. Returns "shared" (sheet opened), "downloaded" or "failed".
static func share_file(title: String, text: String, filename: String, bytes: PackedByteArray, mime: String = "application/octet-stream", cb: Callable = Callable()) -> String:
	filename = _safe_filename(filename)
	if _ensure_bridge() and bool(_call("canShare")):
		var id: int = _register(func(args: Array) -> void:
			var res: String = String(args[0])
			if res == "failed" or res == "unsupported":
				download(filename, bytes, mime)
				res = "downloaded"
			_report("share_file", res)
			if cb.is_valid():
				cb.call(res))
		_call("shareFile", [title, text, filename, mime, Marshalls.raw_to_base64(bytes), id])
		return "shared"
	var where: String = download(filename, bytes, mime)
	var res2: String = "downloaded" if where != "" else "failed"
	if cb.is_valid():
		cb.call(res2)
	return res2


static func _safe_filename(filename: String) -> String:
	var f: String = filename.validate_filename()
	return f if f != "" else "origin.bin"


## Saves a file for the player. Web: browser download (Blob). Native: user://exports/. Returns a description of where it went ("" on failure).
static func download(filename: String, bytes: PackedByteArray, mime: String = "application/octet-stream") -> String:
	filename = _safe_filename(filename)
	if is_web():
		JavaScriptBridge.download_buffer(bytes, filename, mime)
		_report("download", {"name": filename, "size": bytes.size(), "mime": mime})
		return "Downloaded %s" % filename
	DirAccess.make_dir_recursive_absolute("user://exports")
	var path: String = "user://exports/%s" % filename
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_buffer(bytes)
	f.close()
	return ProjectSettings.globalize_path(path)


## Lets the player choose a file. cb(filename: String, bytes: PackedByteArray); empty name on cancel or when the file is
## larger than MAX_FILE_BYTES (see last_pick_error). accept: ".json,.orpl" style extension list or MIME types (web only).
## Must be called from a user action on the web (browsers block file pickers otherwise).
static func pick_file(host: Node, accept: String, cb: Callable) -> void:
	last_pick_error = ""
	if is_web() and _ensure_bridge():
		var id: int = _register(func(args: Array) -> void:
			var fname: String = String(args[0])
			last_pick_error = String(args[1]) if args.size() > 1 else ""
			if fname == "" or args.size() < 3 or args[2] == null:
				_report("pick", {"name": "", "error": last_pick_error})
				cb.call("", PackedByteArray())
				return
			var data: PackedByteArray = JavaScriptBridge.js_buffer_to_packed_byte_array(args[2])
			_report("pick", {"name": fname, "size": data.size(), "head": data.slice(0, 64).get_string_from_utf8()})
			cb.call(fname, data))
		_call("pickFile", [accept, MAX_FILE_BYTES, id])
		return
	if host == null or not host.is_inside_tree():
		cb.call("", PackedByteArray())
		return
	var fd := FileDialog.new()
	fd.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.use_native_dialog = true
	for ext in accept.split(","):
		var e: String = ext.strip_edges()
		if e.begins_with("."):
			fd.add_filter("*" + e)
	host.add_child(fd)
	fd.file_selected.connect(func(path: String) -> void:
		var data: PackedByteArray = FileAccess.get_file_as_bytes(path)
		if data.size() > MAX_FILE_BYTES:
			last_pick_error = "too_large"
			data = PackedByteArray()
			path = ""
		cb.call(path.get_file(), data)
		fd.queue_free())
	fd.canceled.connect(func() -> void:
		last_pick_error = "cancelled"
		cb.call("", PackedByteArray())
		fd.queue_free())
	fd.popup_centered_ratio(0.8)


static func can_fullscreen() -> bool:
	if is_web():
		return bool(_call("canFullscreen"))
	return true


static func is_fullscreen() -> bool:
	if is_web():
		return bool(_call("isFullscreen"))
	return DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN


## Enters or leaves fullscreen (browsers require a user gesture; iPhone Safari has no fullscreen API and ignores this).
static func toggle_fullscreen() -> void:
	if is_web():
		if _ensure_bridge():
			_report("fullscreen", String(_call("toggleFullscreen")))
		return
	var mode: int = DisplayServer.window_get_mode()
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if mode == DisplayServer.WINDOW_MODE_FULLSCREEN else DisplayServer.WINDOW_MODE_FULLSCREEN)


# ---------------------------------------------------------------- storage / PWA

## Can anything be saved at all? (False in some private-browsing modes.)
static func storage_available() -> bool:
	return OS.is_userfs_persistent()


## Has the browser promised not to evict our data? Always true on native builds.
static func storage_persistent() -> bool:
	if not is_web():
		return true
	if not OS.is_userfs_persistent():
		return false
	# navigator.storage.persisted() is asynchronous: the bridge starts it once and caches the answer
	return bool(_call("persisted"))


## Asks the browser not to evict our data. Result is delivered asynchronously to cb(granted: bool).
static func request_persistent_storage(cb: Callable = Callable()) -> void:
	if not is_web():
		if cb.is_valid():
			cb.call(true)
		return
	var id: int = _register(func(args: Array) -> void:
		_report("persist", bool(args[0]))
		if cb.is_valid():
			cb.call(bool(args[0])))
	_call("persist", [id])


## Browser storage use: cb(used_bytes: int, quota_bytes: int); zeros when unknown.
static func storage_estimate(cb: Callable) -> void:
	if not is_web():
		cb.call(0, 0)
		return
	var id: int = _register(func(args: Array) -> void: cb.call(int(args[0]), int(args[1])))
	_call("estimate", [id])


## True when the browser offered an install prompt (Chromium family) and it has not been used yet.
static func can_install() -> bool:
	return is_web() and bool(_call("canInstall"))


## Shows the browser's install prompt. cb(outcome: String): "accepted", "dismissed" or "unavailable".
static func prompt_install(cb: Callable = Callable()) -> void:
	if not is_web() or not _ensure_bridge():
		if cb.is_valid():
			cb.call("unavailable")
		return
	var id: int = _register(func(args: Array) -> void:
		_report("install", String(args[0]))
		if cb.is_valid():
			cb.call(String(args[0])))
	_call("install", [id])


## True when running as an installed app (standalone / fullscreen display mode, or iOS home-screen launch).
static func is_standalone() -> bool:
	return is_web() and bool(_call("standalone"))


## What the UI should say about installing: "" (nothing to offer / native), "prompt" (call prompt_install),
## "ios" (tell the player: Share, then Add to Home Screen), "installed".
static func install_hint() -> String:
	if not is_web():
		return ""
	if is_standalone():
		return "installed"
	if can_install():
		return "prompt"
	if bool(_call("isIOS")):
		return "ios"
	return ""


static func update_available() -> bool:
	return is_web() and bool(_call("updateReady"))


## Activates the waiting service worker and reloads into the new version.
static func apply_update() -> void:
	_call("applyUpdate")


static func online() -> bool:
	if is_web() and _ensure_bridge():
		return bool(_call("online"))
	return true


# ---------------------------------------------------------------- automation hooks

## Browser automation hook: publishes a small JSON state when the page was opened with ?test=1.
static func publish_state(state: Dictionary) -> void:
	if test_mode and is_web():
		_call("publish", [JSON.stringify(state)])


## Test hook input: automation may queue commands in window.__origin_cmds (array of strings). Commands that start with
## "platform:" are executed here (see _test_exec) and are not returned.
static func take_commands() -> Array:
	if not (test_mode and is_web()):
		return []
	var raw: Variant = _call("takeCommands")
	var parsed: Variant = JSON.parse_string(String(raw)) if raw != null else null
	var out: Array = []
	if parsed is Array:
		for c in parsed:
			if String(c).begins_with("platform:"):
				_test_exec(String(c).trim_prefix("platform:"))
			else:
				out.append(c)
	return out


## Stores the last result of a bridge call in window.__origin_platform[key] (test mode only) so browser tests can assert on it.
static func _report(key: String, value: Variant) -> void:
	if test_mode and is_web():
		_call("report", [key, JSON.stringify(value)])


## Commands: download:<name>, pick:<accept>, copy:<text>, share:<text>, sharefile:<name>, fullscreen, persist, estimate,
## install, seturl:<route>, info. Results land in window.__origin_platform.
static func _test_exec(cmd: String) -> void:
	var parts: PackedStringArray = cmd.split(":", true, 1)
	var arg: String = parts[1] if parts.size() > 1 else ""
	match parts[0]:
		"download":
			download(arg if arg != "" else "test.txt", ("origin test payload for %s" % arg).to_utf8_buffer(), "text/plain")
		"pick":
			pick_file(null, arg if arg != "" else ".json,.txt", func(_n: String, _b: PackedByteArray) -> void: pass)
		"copy":
			copy(arg)
		"share":
			_report("share_started", share("ORIGIN", arg, "https://example.invalid/x"))
		"sharefile":
			_report("share_file_started", share_file("ORIGIN", "file", arg if arg != "" else "genome.json", "{}".to_utf8_buffer(), "application/json"))
		"fullscreen":
			toggle_fullscreen()
		"persist":
			request_persistent_storage()
		"estimate":
			storage_estimate(func(used: int, quota: int) -> void: _report("estimate", {"used": used, "quota": quota}))
		"install":
			prompt_install()
		"seturl":
			_report("seturl", set_url(arg))
		"info":
			_report("info", {"route": route(), "base_url": base_url(), "link": link("join", "AB12"), "server_url": default_server_url(),
				"can_install": can_install(), "standalone": is_standalone(), "install_hint": install_hint(), "online": online(),
				"storage": storage_available(), "persistent": storage_persistent(), "fullscreen": is_fullscreen(),
				"can_fullscreen": can_fullscreen(), "update": update_available(), "touch": is_touch(),
				"inset_top": css_inset("top"), "inset_bottom": css_inset("bottom"), "inset_left": css_inset("left"), "inset_right": css_inset("right")})
