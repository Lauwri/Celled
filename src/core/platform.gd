class_name Platform
extends RefCounted
## Capability-based platform integration (browser APIs through JavaScriptBridge, native fallbacks).
## Gameplay code never talks to the browser directly; it goes through this class.
##
## Every function works on native builds (usually a sensible no-op or a native equivalent) and when a browser
## API is missing. Browser-side helpers live in one JavaScript object, `window.__originBridge`, installed lazily
## from BRIDGE_JS, so the game also runs inside any other HTML shell. Asynchronous results come back through a
## single dispatcher callback (`window.__origin_dispatch(id, ...args)`).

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
static var _bridge_ready: bool = false
static var _visible: bool = true
static var _dispatcher: JavaScriptObject = null
static var _pending: Dictionary = {}      # id -> {cb: Callable, once: bool}
static var _next_id: int = 1
static var test_mode: bool = false
## Why the last pick_file() delivered nothing: "", "cancelled" or "too_large".
static var last_pick_error: String = ""

const BRIDGE_JS: String = r"""
(function () {
	if (window.__originBridge && window.__originBridge.v === 2) { return true; }
	var B = { v: 2 };
	function cb(id) {
		if (id && window.__origin_dispatch) {
			try { window.__origin_dispatch.apply(null, arguments); } catch (e) { console.warn('origin bridge callback failed', e); }
		}
	}
	function refocus() { var c = document.getElementById('canvas'); if (c && c.focus) { try { c.focus({ preventScroll: true }); } catch (e) { /* ignore */ } } }
	B.copy = function (text, id) {
		function fallback() {
			var ok = false;
			try {
				var t = document.createElement('textarea');
				t.value = text; t.setAttribute('readonly', '');
				t.style.cssText = 'position:fixed;top:0;left:0;width:1px;height:1px;opacity:0;';
				document.body.appendChild(t); t.focus(); t.select();
				try { t.setSelectionRange(0, text.length); } catch (e) { /* ignore */ }
				ok = document.execCommand('copy');
				document.body.removeChild(t);
			} catch (e) { ok = false; }
			refocus();
			return ok;
		}
		if (navigator.clipboard && navigator.clipboard.writeText) {
			navigator.clipboard.writeText(text).then(function () { cb(id, true, 'clipboard'); }, function () { cb(id, fallback(), 'fallback'); });
		} else {
			cb(id, fallback(), 'fallback');
		}
	};
	B.canShare = function () { return !!navigator.share; };
	B.share = function (title, text, url, id) {
		var data = {};
		if (title) { data.title = title; }
		if (text) { data.text = text; }
		if (url) { data.url = url; }
		if (!navigator.share) { cb(id, 'unsupported'); return; }
		navigator.share(data).then(function () { cb(id, 'shared'); }, function (e) { cb(id, e && e.name === 'AbortError' ? 'cancelled' : 'failed'); });
	};
	B.shareFile = function (title, text, name, mime, b64, id) {
		try {
			var bin = atob(b64), n = bin.length, u8 = new Uint8Array(n);
			for (var i = 0; i < n; i++) { u8[i] = bin.charCodeAt(i); }
			var file = new File([u8], name, { type: mime });
			var data = { files: [file] };
			if (title) { data.title = title; }
			if (text) { data.text = text; }
			if (!navigator.share || !navigator.canShare || !navigator.canShare(data)) { cb(id, 'unsupported'); return; }
			navigator.share(data).then(function () { cb(id, 'shared'); }, function (e) { cb(id, e && e.name === 'AbortError' ? 'cancelled' : 'failed'); });
		} catch (e) { cb(id, 'failed'); }
	};
	B.pickFile = function (accept, maxBytes, id) {
		var done = false;
		var input = document.createElement('input');
		input.type = 'file';
		input.accept = accept;
		input.style.cssText = 'position:fixed;left:-1000px;top:0;opacity:0;';
		function finish(name, err, buf) {
			if (done) { return; }
			done = true;
			if (input.parentNode) { input.parentNode.removeChild(input); }
			refocus();
			cb(id, name, err, buf);
		}
		input.addEventListener('change', function () {
			var f = input.files && input.files[0];
			if (!f) { finish('', 'cancelled', null); return; }
			if (f.size > maxBytes) { finish('', 'too_large', null); return; }
			var r = new FileReader();
			r.onload = function () { finish(f.name, '', r.result); };
			r.onerror = function () { finish('', 'read_failed', null); };
			r.readAsArrayBuffer(f);
		});
		input.addEventListener('cancel', function () { finish('', 'cancelled', null); });
		document.body.appendChild(input);
		input.click();
	};
	B.fullscreenElement = function () { return document.fullscreenElement || document.webkitFullscreenElement || null; };
	B.canFullscreen = function () {
		var d = document.documentElement;
		return !!((document.fullscreenEnabled || document.webkitFullscreenEnabled) && (d.requestFullscreen || d.webkitRequestFullscreen));
	};
	B.toggleFullscreen = function () {
		if (!B.canFullscreen()) { return 'unsupported'; }
		try {
			if (B.fullscreenElement()) {
				(document.exitFullscreen || document.webkitExitFullscreen).call(document);
				return 'exited';
			}
			var d = document.documentElement, p = (d.requestFullscreen || d.webkitRequestFullscreen).call(d);
			if (p && p.catch) { p.catch(function () {}); }
			return 'entered';
		} catch (e) { return 'unsupported'; }
	};
	B.persisted = function () {
		if (window.__originPersisted === undefined) {
			window.__originPersisted = false;
			if (navigator.storage && navigator.storage.persisted) {
				navigator.storage.persisted().then(function (p) { window.__originPersisted = !!p; }, function () {});
			}
		}
		return window.__originPersisted === true;
	};
	B.persist = function (id) {
		if (navigator.storage && navigator.storage.persist) {
			navigator.storage.persist().then(function (g) { window.__originPersisted = !!g; cb(id, !!g); }, function () { cb(id, false); });
		} else { cb(id, false); }
	};
	B.estimate = function (id) {
		if (navigator.storage && navigator.storage.estimate) {
			navigator.storage.estimate().then(function (e) { cb(id, e.usage || 0, e.quota || 0); }, function () { cb(id, 0, 0); });
		} else { cb(id, 0, 0); }
	};
	B.install = function (id) {
		var e = window.__originInstallPrompt;
		if (!e || !e.prompt) { cb(id, 'unavailable'); return; }
		window.__originInstallPrompt = null;
		try {
			e.prompt();
			(e.userChoice || Promise.resolve({ outcome: 'dismissed' })).then(function (c) { cb(id, c.outcome || 'dismissed'); }, function () { cb(id, 'dismissed'); });
		} catch (err) { cb(id, 'unavailable'); }
	};
	B.standalone = function () {
		var mm = function (q) { return !!(window.matchMedia && window.matchMedia(q).matches); };
		return mm('(display-mode: standalone)') || mm('(display-mode: fullscreen)') || mm('(display-mode: minimal-ui)') || navigator.standalone === true;
	};
	B.isIOS = function () {
		var ua = navigator.userAgent || '';
		return /iPad|iPhone|iPod/.test(ua) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
	};
	B.onVisibility = function (id) {
		function fire() { cb(id, document.visibilityState !== 'hidden'); }
		document.addEventListener('visibilitychange', fire);
		window.addEventListener('pagehide', function () { cb(id, false); });
		window.addEventListener('pageshow', function () { fire(); });
	};
	B.onOnline = function (id) {
		window.addEventListener('online', function () { cb(id, true); });
		window.addEventListener('offline', function () { cb(id, false); });
	};
	B.location = function () {
		return JSON.stringify({ p: location.pathname, s: location.search, h: location.hash, b: new URL(document.baseURI).pathname, o: location.origin });
	};
	B.setUrl = function (path) {
		try {
			// keep unrelated query parameters (e.g. test=1); route parameters would contradict the new path
			var q = new URLSearchParams(location.search);
			['join', 'genome', 'challenge', 'replay', 'solo', 'play', 'reset-cache'].forEach(function (k) { q.delete(k); });
			var qs = q.toString();
			history.replaceState(history.state, '', path + (qs ? '?' + qs : ''));
			return true;
		} catch (e) { return false; }
	};
	B.insets = function () {
		var s = getComputedStyle(document.documentElement);
		return ['top', 'right', 'bottom', 'left'].map(function (k) { return parseFloat(s.getPropertyValue('--sa-' + k)) || 0; }).join(',');
	};
	window.__originBridge = B;
	return true;
})()
"""


static func is_web() -> bool:
	return OS.has_feature("web")


static func is_touch() -> bool:
	return DisplayServer.is_touchscreen_available() or OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios")


## Evaluates JavaScript in the page (web only; null elsewhere or when the code returns undefined).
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
	_ensure_bridge()
	test_mode = test_mode or String(js("new URLSearchParams(window.location.search).get('test') || ''")) != ""
	js("__originBridge.onVisibility(%d)" % _register(_on_visibility_event, false))
	js("__originBridge.onOnline(%d)" % _register(_on_online_event, false))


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

static func _ensure_bridge() -> bool:
	if not is_web():
		return false
	if _bridge_ready and _dispatcher != null:
		return true
	if _dispatcher == null:
		_dispatcher = JavaScriptBridge.create_callback(_dispatch)
		var win: JavaScriptObject = JavaScriptBridge.get_interface("window")
		win.__origin_dispatch = _dispatcher
	_bridge_ready = bool(JavaScriptBridge.eval(BRIDGE_JS, true))
	return _bridge_ready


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
		_ensure_bridge()
		var raw: Variant = js("__originBridge.insets()")
		var parts: PackedStringArray = String(raw if raw != null else "0,0,0,0").split(",")
		if parts.size() == 4:
			var scale: float = float(js("window.devicePixelRatio || 1"))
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
	_ensure_bridge()
	var parsed: Variant = JSON.parse_string(String(js("__originBridge.location()")))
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
	_ensure_bridge()
	var loc: Variant = JSON.parse_string(String(js("__originBridge.location()")))
	var base: String = "/"
	if loc is Dictionary:
		base = String((loc as Dictionary).get("b", "/"))
	var target: String = base + route_path(r)
	return bool(js("__originBridge.setUrl(%s)" % JSON.stringify(target)))


## Public base URL used for shareable links ("" when none is known). Honours window.ORIGIN_PUBLIC_URL (config.js).
static func base_url() -> String:
	if is_web():
		_ensure_bridge()
		var pub: String = String(js("(typeof window.ORIGIN_PUBLIC_URL === 'string') ? window.ORIGIN_PUBLIC_URL : ''"))
		if pub.begins_with("http://") or pub.begins_with("https://"):
			return pub.trim_suffix("/")
		var origin: String = String(js("window.location.origin"))
		var base: String = String(js("new URL(document.baseURI).pathname"))
		return origin + base.trim_suffix("/")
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
	if is_web():
		var cfg: Variant = js("window.ORIGIN_SERVER_URL || ''")
		if cfg != null and valid_server_url(String(cfg)):
			return String(cfg)
		var proto: String = "wss://" if String(js("window.location.protocol")) == "https:" else "ws://"
		return proto + String(js("window.location.host")) + "/ws"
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
	_ensure_bridge()
	var id: int = _register(func(args: Array) -> void:
		_report("copy", {"ok": bool(args[0]), "via": String(args[1]) if args.size() > 1 else ""})
		if cb.is_valid():
			cb.call(bool(args[0])))
	js("__originBridge.copy(%s, %d)" % [JSON.stringify(text), id])


## Shares via the Web Share API when available; otherwise copies to the clipboard.
## Returns what was started: "shared" (the share sheet was opened) or "copied". The optional cb receives the final
## outcome: "shared", "cancelled" (player closed the sheet) or "copied" (fell back to the clipboard).
static func share(title: String, text: String, url: String = "", cb: Callable = Callable()) -> String:
	if is_web() and _ensure_bridge() and bool(js("__originBridge.canShare()")):
		var id: int = _register(func(args: Array) -> void:
			var res: String = String(args[0])
			if res == "failed" or res == "unsupported":
				copy((text + " " + url).strip_edges())
				res = "copied"
			_report("share", res)
			if cb.is_valid():
				cb.call(res))
		js("__originBridge.share(%s, %s, %s, %d)" % [JSON.stringify(title), JSON.stringify(text), JSON.stringify(url), id])
		return "shared"
	copy((text + " " + url).strip_edges())
	if cb.is_valid():
		cb.call("copied")
	return "copied"


## Shares a file (Web Share API level 2). Falls back to a download. Returns "shared" (sheet opened), "downloaded" or "failed".
static func share_file(title: String, text: String, filename: String, bytes: PackedByteArray, mime: String = "application/octet-stream", cb: Callable = Callable()) -> String:
	filename = _safe_filename(filename)
	if is_web() and _ensure_bridge() and bool(js("__originBridge.canShare()")):
		var id: int = _register(func(args: Array) -> void:
			var res: String = String(args[0])
			if res == "failed" or res == "unsupported":
				download(filename, bytes, mime)
				res = "downloaded"
			_report("share_file", res)
			if cb.is_valid():
				cb.call(res))
		js("__originBridge.shareFile(%s, %s, %s, %s, %s, %d)" % [JSON.stringify(title), JSON.stringify(text), JSON.stringify(filename), JSON.stringify(mime), JSON.stringify(Marshalls.raw_to_base64(bytes)), id])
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
	if is_web():
		_ensure_bridge()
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
		js("__originBridge.pickFile(%s, %d, %d)" % [JSON.stringify(accept), MAX_FILE_BYTES, id])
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
		return _ensure_bridge() and bool(js("__originBridge.canFullscreen()"))
	return true


static func is_fullscreen() -> bool:
	if is_web():
		return _ensure_bridge() and bool(js("!!__originBridge.fullscreenElement()"))
	return DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN


## Enters or leaves fullscreen (browsers require a user gesture; iPhone Safari has no fullscreen API and ignores this).
static func toggle_fullscreen() -> void:
	if is_web():
		if _ensure_bridge():
			var res: String = String(js("__originBridge.toggleFullscreen()"))
			_report("fullscreen", res)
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
	return _ensure_bridge() and bool(js("__originBridge.persisted()"))


## Asks the browser not to evict our data. Result is delivered asynchronously to cb(granted: bool).
static func request_persistent_storage(cb: Callable = Callable()) -> void:
	if not is_web():
		if cb.is_valid():
			cb.call(true)
		return
	_ensure_bridge()
	var id: int = _register(func(args: Array) -> void:
		_report("persist", bool(args[0]))
		if cb.is_valid():
			cb.call(bool(args[0])))
	js("__originBridge.persist(%d)" % id)


## Browser storage use: cb(used_bytes: int, quota_bytes: int); zeros when unknown.
static func storage_estimate(cb: Callable) -> void:
	if not is_web():
		cb.call(0, 0)
		return
	_ensure_bridge()
	var id: int = _register(func(args: Array) -> void: cb.call(int(args[0]), int(args[1])))
	js("__originBridge.estimate(%d)" % id)


## True when the browser offered an install prompt (Chromium family) and it has not been used yet.
static func can_install() -> bool:
	return is_web() and bool(js("!!window.__originInstallPrompt"))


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
	js("__originBridge.install(%d)" % id)


## True when running as an installed app (standalone / fullscreen display mode, or iOS home-screen launch).
static func is_standalone() -> bool:
	return is_web() and _ensure_bridge() and bool(js("__originBridge.standalone()"))


## What the UI should say about installing: "" (nothing to offer / native), "prompt" (call prompt_install),
## "ios" (tell the player: Share, then Add to Home Screen), "installed".
static func install_hint() -> String:
	if not is_web():
		return ""
	if is_standalone():
		return "installed"
	if can_install():
		return "prompt"
	if _ensure_bridge() and bool(js("__originBridge.isIOS()")):
		return "ios"
	return ""


static func update_available() -> bool:
	return is_web() and bool(js("!!window.__originUpdateReady"))


## Activates the waiting service worker and reloads into the new version.
static func apply_update() -> void:
	js("window.__originApplyUpdate ? window.__originApplyUpdate() : window.location.reload()")


static func online() -> bool:
	if is_web():
		return bool(js("navigator.onLine"))
	return true


# ---------------------------------------------------------------- automation hooks

## Browser automation hook: publishes a small JSON state when the page was opened with ?test=1.
static func publish_state(state: Dictionary) -> void:
	if test_mode and is_web():
		js("window.__origin_state = %s" % JSON.stringify(state))


## Test hook input: automation may queue commands in window.__origin_cmds (array of strings). Commands that start with
## "platform:" are executed here (see _test_exec) and are not returned.
static func take_commands() -> Array:
	if not (test_mode and is_web()):
		return []
	var raw: Variant = js("(function(){var c=window.__origin_cmds||[];window.__origin_cmds=[];return JSON.stringify(c);})()")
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
		js("(window.__origin_platform = window.__origin_platform || {})[%s] = %s" % [JSON.stringify(key), JSON.stringify(value)])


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
