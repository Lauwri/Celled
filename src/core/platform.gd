class_name Platform
extends RefCounted
## Capability-based platform integration (browser APIs through JavaScriptBridge, native fallbacks).
## Gameplay code never talks to the browser directly; it goes through this class.

static var _route_override: String = ""
static var _insets: Dictionary = {}
static var _insets_at: int = -100000
static var _listeners: Array = []         # visibility callbacks: func(visible: bool)
static var _js_refs: Array = []           # keeps JavaScript callbacks alive
static var _init_done: bool = false
static var test_mode: bool = false


static func is_web() -> bool:
	return OS.has_feature("web")


static func is_touch() -> bool:
	return DisplayServer.is_touchscreen_available() or OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios")


static func js(code: String) -> Variant:
	if not is_web():
		return null
	return JavaScriptBridge.eval(code, true)


## One-time setup: visibility listener, test hook detection.
static func init(cmd_opts: Dictionary = {}) -> void:
	if _init_done:
		return
	_init_done = true
	_route_override = String(cmd_opts.get("route", ""))
	test_mode = cmd_opts.has("test")
	if not is_web():
		return
	test_mode = test_mode or String(js("new URLSearchParams(window.location.search).get('test') || ''")) != ""
	var cb: JavaScriptObject = JavaScriptBridge.create_callback(func(_args: Array) -> void:
		var vis: bool = String(js("document.visibilityState")) != "hidden"
		for l in _listeners:
			l.call(vis))
	_js_refs.append(cb)
	var doc: JavaScriptObject = JavaScriptBridge.get_interface("document")
	if doc != null:
		doc.addEventListener("visibilitychange", cb)


static func on_visibility(cb: Callable) -> void:
	_listeners.append(cb)


## Safe-area inset in CSS pixels (web only; native uses DisplayServer).
static func css_inset(side: String) -> float:
	if not is_web():
		return 0.0
	var now: int = Time.get_ticks_msec()
	if now - _insets_at > 2000:
		_insets_at = now
		var raw: Variant = js("(function(){var s=getComputedStyle(document.documentElement);return ['top','right','bottom','left'].map(function(k){return parseFloat(s.getPropertyValue('--sa-'+k))||0;}).join(',');})()")
		var parts: PackedStringArray = String(raw if raw != null else "0,0,0,0").split(",")
		if parts.size() == 4:
			var scale: float = float(js("window.devicePixelRatio || 1"))
			_insets = {"top": float(parts[0]) * scale, "right": float(parts[1]) * scale, "bottom": float(parts[2]) * scale, "left": float(parts[3]) * scale}
	return float(_insets.get(side, 0.0))


# ---------------------------------------------------------------- routes and links

## Parses where the player wants to go. Returns {kind, arg} with kind in
## "", "play", "solo", "join", "genome", "challenge", "replay". All data is validated by the caller.
static func route() -> Dictionary:
	var raw: String = _route_override
	if raw == "" and is_web():
		var path: String = String(js("window.location.pathname"))
		var base: String = String(js("(document.querySelector('base')||{}).getAttribute ? (document.querySelector('base').getAttribute('href')||'/') : '/'"))
		if base != "" and base != "/" and path.begins_with(base):
			path = path.substr(base.length())
		raw = path.trim_prefix("/").trim_suffix("index.html")
		var q: String = String(js("window.location.search"))
		for kind in ["join", "genome", "challenge", "replay"]:
			var v: Variant = js("new URLSearchParams(window.location.search).get('%s')" % kind)
			if v != null and String(v) != "":
				raw = "%s/%s" % [kind, String(v)]
		if q.contains("solo") and raw == "":
			raw = "solo"
		var hash_part: String = String(js("window.location.hash")).trim_prefix("#").trim_prefix("/")
		if raw == "" and hash_part != "":
			raw = hash_part
	return parse_route(raw)


static func parse_route(raw: String) -> Dictionary:
	raw = raw.strip_edges().trim_prefix("/").trim_suffix("/")
	if raw.length() > 1200:
		return {"kind": "", "arg": ""}
	var parts: PackedStringArray = raw.split("/", false, 1)
	if parts.is_empty():
		return {"kind": "", "arg": ""}
	var kind: String = parts[0].to_lower()
	var arg: String = parts[1].uri_decode() if parts.size() > 1 else ""
	if not ["play", "solo", "join", "genome", "challenge", "replay"].has(kind):
		return {"kind": "", "arg": ""}
	# only characters that can occur in lobby codes, genome codes, challenge ids and replay ids
	var clean: String = ""
	for ch in arg:
		if (ch >= "0" and ch <= "9") or (ch >= "A" and ch <= "Z") or (ch >= "a" and ch <= "z") or ch == "-" or ch == "_":
			clean += ch
	return {"kind": kind, "arg": clean}


## Public base URL used for shareable links ("" when none is known).
static func base_url() -> String:
	if is_web():
		var origin: String = String(js("window.location.origin"))
		var base: String = String(js("(document.querySelector('base') && document.querySelector('base').getAttribute('href')) || '/'"))
		return origin + base.trim_suffix("/")
	return String(Settings.value("public_url")) if Settings.defaults().has("public_url") else ""


static func link(kind: String, arg: String = "") -> String:
	var b: String = base_url()
	var tail: String = kind if arg == "" else "%s/%s" % [kind, arg.uri_encode()]
	if b == "":
		return "origin://%s" % tail
	return "%s/%s" % [b, tail]


## Default multiplayer endpoint: same host as the page on the web, settings on native.
static func default_server_url() -> String:
	if is_web():
		var cfg: Variant = js("window.ORIGIN_SERVER_URL || ''")
		if cfg != null and String(cfg) != "":
			return String(cfg)
		var proto: String = "wss://" if String(js("window.location.protocol")) == "https:" else "ws://"
		return proto + String(js("window.location.host")) + "/ws"
	return "ws://%s:%d" % [String(Settings.value("server_address")), int(Settings.value("server_port"))]


# ---------------------------------------------------------------- sharing / files

static func copy(text: String) -> void:
	DisplayServer.clipboard_set(text)
	if is_web():
		js("navigator.clipboard && navigator.clipboard.writeText(%s).catch(function(){})" % JSON.stringify(text))


## Shares via the Web Share API when available; otherwise copies to the clipboard.
## Returns "shared" or "copied".
static func share(title: String, text: String, url: String = "") -> String:
	if is_web() and bool(js("!!navigator.share")):
		js("navigator.share({title:%s,text:%s,url:%s}).catch(function(){})" % [JSON.stringify(title), JSON.stringify(text), JSON.stringify(url)])
		return "shared"
	copy((text + " " + url).strip_edges())
	return "copied"


## Saves a file for the player. Web: browser download. Native: user://exports/. Returns a description of where it went.
static func download(filename: String, bytes: PackedByteArray, mime: String = "application/octet-stream") -> String:
	filename = filename.validate_filename()
	if is_web():
		JavaScriptBridge.download_buffer(bytes, filename, mime)
		return "Downloaded %s" % filename
	DirAccess.make_dir_recursive_absolute("user://exports")
	var path: String = "user://exports/%s" % filename
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_buffer(bytes)
	f.close()
	return ProjectSettings.globalize_path(path)


## Lets the player choose a file. cb(filename: String, bytes: PackedByteArray); empty name on cancel.
static func pick_file(host: Node, accept: String, cb: Callable) -> void:
	if is_web():
		var on_data: JavaScriptObject = JavaScriptBridge.create_callback(func(args: Array) -> void:
			var fname: String = String(args[0])
			var b64: String = String(args[1])
			cb.call(fname, Marshalls.base64_to_raw(b64)))
		_js_refs.append(on_data)
		var win: JavaScriptObject = JavaScriptBridge.get_interface("window")
		win.__origin_file_cb = on_data
		js("(function(){var i=document.createElement('input');i.type='file';i.accept=%s;i.onchange=function(){var f=i.files[0];if(!f||f.size>8388608){window.__origin_file_cb('', '');return;}var r=new FileReader();r.onload=function(){var s=r.result;window.__origin_file_cb(f.name, s.substring(s.indexOf(',')+1));};r.readAsDataURL(f);};i.click();})()" % JSON.stringify(accept))
		return
	var fd := FileDialog.new()
	fd.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	fd.access = FileDialog.ACCESS_FILESYSTEM
	fd.use_native_dialog = true
	for ext in accept.split(","):
		fd.add_filter("*" + ext.strip_edges())
	host.add_child(fd)
	fd.file_selected.connect(func(path: String) -> void:
		var data: PackedByteArray = FileAccess.get_file_as_bytes(path)
		cb.call(path.get_file(), data if data.size() <= 8388608 else PackedByteArray())
		fd.queue_free())
	fd.canceled.connect(func() -> void:
		cb.call("", PackedByteArray())
		fd.queue_free())
	fd.popup_centered_ratio(0.8)


static func toggle_fullscreen() -> void:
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
	# navigator.storage.persisted() is asynchronous: kick it off once and read the cached answer
	var v: Variant = js("(function(){if(window.__originPersisted===undefined){window.__originPersisted=false;if(navigator.storage&&navigator.storage.persisted){navigator.storage.persisted().then(function(p){window.__originPersisted=!!p;});}}return window.__originPersisted===true;})()")
	return bool(v)


## Asks the browser not to evict our data. Result is delivered asynchronously to cb(granted: bool).
static func request_persistent_storage(cb: Callable = Callable()) -> void:
	if not is_web():
		if cb.is_valid():
			cb.call(true)
		return
	var on_res: JavaScriptObject = JavaScriptBridge.create_callback(func(args: Array) -> void:
		if cb.is_valid():
			cb.call(bool(args[0])))
	_js_refs.append(on_res)
	var win: JavaScriptObject = JavaScriptBridge.get_interface("window")
	win.__origin_persist_cb = on_res
	js("(navigator.storage && navigator.storage.persist) ? navigator.storage.persist().then(function(g){window.__originPersisted=!!g;window.__origin_persist_cb(g);}) : window.__origin_persist_cb(false)")


static func can_install() -> bool:
	return is_web() and bool(js("!!window.__originInstallPrompt"))


static func prompt_install() -> void:
	js("window.__originInstallPrompt && window.__originInstallPrompt.prompt()")


static func update_available() -> bool:
	return is_web() and bool(js("!!window.__originUpdateReady"))


static func apply_update() -> void:
	js("window.__originApplyUpdate ? window.__originApplyUpdate() : window.location.reload()")


static func online() -> bool:
	if is_web():
		return bool(js("navigator.onLine"))
	return true


## Browser automation hook: publishes a small JSON state when the page was opened with ?test=1.
static func publish_state(state: Dictionary) -> void:
	if test_mode and is_web():
		js("window.__origin_state = %s" % JSON.stringify(state))


## Test hook input: automation may queue commands in window.__origin_cmds (array of strings).
static func take_commands() -> Array:
	if not (test_mode and is_web()):
		return []
	var raw: Variant = js("(function(){var c=window.__origin_cmds||[];window.__origin_cmds=[];return JSON.stringify(c);})()")
	var parsed: Variant = JSON.parse_string(String(raw)) if raw != null else null
	return parsed if parsed is Array else []
