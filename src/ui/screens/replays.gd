extends Screen
## Saved replays: watch, export, delete, import from a file, and open a shared replay by id
## (downloaded from the server when a connection exists).

const MAX_IMPORT_BYTES: int = 8 * 1024 * 1024

var _list: VBoxContainer
var _id_edit: LineEdit
var _status: Label
var _net_hooked: bool = false
var _pending_id: String = ""
var _waiting_connect: bool = false


func _init() -> void:
	heading = "Replays"


func build() -> void:
	var sc: Array = UI.scroll()
	body.add_child(sc[0])
	var col: VBoxContainer = sc[1]
	col.add_child(Bio.section("Open a shared replay"))
	if app.net == null:
		col.add_child(Bio.note("Online replays need a server connection, which this build does not have. Replay files you saved or imported still work below."))
	_id_edit = UI.line_edit("", "Replay id", 64)
	col.add_child(_id_edit)
	var r: HBoxContainer = UI.hbox(8)
	col.add_child(r)
	var open: Button = UI.button("Open", func() -> void: fetch(_id_edit.text), "primary", "globe")
	open.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_child(open)
	var imp: Button = UI.button("Import file", func() -> void: _pick(), "secondary", "upload")
	imp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_child(imp)
	_status = UI.label("", 20, UI.DIM, true)
	col.add_child(_status)
	col.add_child(Bio.section("Your replays"))
	_list = UI.vbox(12)
	col.add_child(_list)
	_rebuild()
	var f: String = String(args.get("fetch", ""))
	if f != "":
		_id_edit.text = f
		fetch(f)


func on_close() -> void:
	_unhook()


func _unhook() -> void:
	if _net_hooked and app != null and app.net != null:
		if app.net.replay_received.is_connected(_on_replay):
			app.net.replay_received.disconnect(_on_replay)
		if app.net.state_changed.is_connected(_on_state):
			app.net.state_changed.disconnect(_on_state)
	_net_hooked = false


func _say(text: String, tone: Color = UI.DIM) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", tone)


# ---------------------------------------------------------------- shared replays

static func valid_id(id: String) -> bool:
	if id.is_empty() or id.length() > 64:
		return false
	for ch in id:
		if not ((ch >= "0" and ch <= "9") or (ch >= "A" and ch <= "Z") or (ch >= "a" and ch <= "z") or ch == "-" or ch == "_"):
			return false
	return true


func fetch(raw: String) -> void:
	var id: String = raw.strip_edges()
	if not valid_id(id):
		_say("That is not a valid replay id.", UI.DANGER)
		app.toast("That is not a valid replay id.", "bad")
		return
	if app.net == null:
		_say("Online replays need a server connection. This build has none.", UI.ACCENT2)
		return
	if not _net_hooked:
		app.net.replay_received.connect(_on_replay)
		app.net.state_changed.connect(_on_state)
		_net_hooked = true
	_pending_id = id
	if String(app.net.state) != "online":
		_waiting_connect = true
		_say("Connecting to the server...")
		app.net.connect_to()
		return
	_request()


func _request() -> void:
	_waiting_connect = false
	_say("Downloading replay...")
	app.net.request_replay(_pending_id)


func _on_state(state: String) -> void:
	if _waiting_connect and _pending_id != "":
		if state == "online":
			_request()
		elif state == "failed":
			_waiting_connect = false
			_pending_id = ""
			_say("Could not reach the server: %s" % String(app.net.last_error), UI.DANGER)


func _on_replay(id: String, bytes: PackedByteArray) -> void:
	if id != _pending_id:
		return
	_pending_id = ""
	if bytes.is_empty():
		_say("Replay not found.", UI.DANGER)
		app.toast("Replay not found", "bad")
		return
	var r: Dictionary = ReplayRecorder.from_bytes(bytes)
	if not bool(r.get("ok", false)):
		_say(String(r.get("error", "Replay is damaged")), UI.DANGER)
		app.toast(String(r.get("error", "Replay is damaged")), "bad")
		return
	_say("Replay downloaded.", UI.GOOD)
	app.watch_replay(bytes)


# ---------------------------------------------------------------- files

func _pick() -> void:
	Platform.pick_file(self, ".orpl", func(fname: String, data: PackedByteArray) -> void:
		if fname == "":
			return
		import_bytes(data))


## Validates and stores a replay file. Returns "" on success, otherwise the reason.
func import_bytes(data: PackedByteArray) -> String:
	var why: String = ""
	if data.is_empty() or data.size() > MAX_IMPORT_BYTES:
		why = "That file is empty or too large to be a replay."
	else:
		var r: Dictionary = ReplayRecorder.from_bytes(data)
		if not bool(r.get("ok", false)):
			why = String(r.get("error", "Not a replay file"))
		else:
			var h: Dictionary = r["header"]
			var file: String = "profiles/%s/replays/import_%d_%d.orpl" % [Profile.current, int(Time.get_unix_time_from_system()), randi() % 1000]
			if not Store.write_bytes(file, data):
				why = "The replay could not be stored."
			else:
				var meta: Dictionary = {
					"file": file, "mode": Bio.clean_text(String(h.get("mode", "solo")), 16), "name": Bio.clean_text(String(h.get("name", "")), 24),
					"score": int(clampf(float(h.get("score", 0)), 0.0, 10000000.0)), "date": Bio.clean_text(String(h.get("date", "")), 12),
					"duration": float(clampf(float(h.get("duration", 0.0)), 0.0, 100000.0)), "size": data.size(), "imported": true,
				}
				Profile.add_replay(meta)
	if why == "":
		app.toast("Replay imported", "good")
		_say("Replay imported.", UI.GOOD)
		_rebuild()
	else:
		app.toast(why, "bad")
		_say(why, UI.DANGER)
	return why


# ---------------------------------------------------------------- list

func _rebuild() -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	var items: Array = Profile.replays()
	if items.is_empty():
		_list.add_child(Bio.empty_state("No replays yet. Finished runs are recorded here automatically.", "play"))
		return
	var n: int = items.size()
	for i in n:
		_list.add_child(_entry(items[i], n - i))


func _entry(e: Dictionary, number: int) -> Control:
	var file: String = String(e.get("file", ""))
	var p: PanelContainer = UI.panel(false, 14)
	var v: VBoxContainer = UI.vbox(8)
	p.add_child(v)
	var top: HBoxContainer = UI.hbox(10)
	v.add_child(top)
	var mode: String = String(e.get("mode", "solo"))
	top.add_child(UI.icon(mode if Icons.ALIAS.has(mode) or mode in ["solo", "coop", "deathmatch", "sandbox"] else "play", 44.0, UI.ACCENT))
	var info: VBoxContainer = UI.vbox(2)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(info)
	var title: String = mode.capitalize()
	if String(e.get("species", "")) != "":
		title += " - " + String(e["species"])
	info.add_child(UI.label(title, 24, UI.TEXT, true))
	var bits: Array[String] = []
	if String(e.get("date", "")) != "":
		bits.append(String(e["date"]))
	bits.append("Score %d" % int(e.get("score", 0)))
	bits.append(UI.mmss(float(e.get("duration", 0.0))))
	bits.append("%d KB" % maxi(1, int(round(float(e.get("size", 0)) / 1024.0))))
	info.add_child(UI.label("   ".join(PackedStringArray(bits)), 20, UI.DIM, true))
	var row: HFlowContainer = HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 8)
	row.add_theme_constant_override("v_separation", 8)
	v.add_child(row)
	var watch: Button = UI.button("Watch", func() -> void: _watch(file), "primary", "play")
	watch.custom_minimum_size = Vector2(190, 68)
	row.add_child(watch)
	var exp: Button = UI.button("Export", func() -> void: _export(file, number), "secondary", "download")
	exp.custom_minimum_size = Vector2(190, 68)
	row.add_child(exp)
	var del: Button = UI.button("Delete", func() -> void: _delete(file), "danger", "trash")
	del.custom_minimum_size = Vector2(190, 68)
	row.add_child(del)
	return p


func _watch(file: String) -> void:
	var bytes: PackedByteArray = Store.read_bytes(file)
	if bytes.is_empty():
		app.toast("This replay file is missing.", "bad")
		return
	app.watch_replay(bytes)


func _export(file: String, number: int) -> void:
	var bytes: PackedByteArray = Store.read_bytes(file)
	if bytes.is_empty():
		app.toast("This replay file is missing.", "bad")
		return
	var where: String = Platform.download("origin-replay-%d.orpl" % number, bytes)
	if where == "":
		app.toast("The file could not be saved.", "bad")
	else:
		app.toast(where, "good")


func _delete(file: String) -> void:
	app.confirm("Delete this replay?", func() -> void:
		Profile.remove_replay(file)
		Store.delete(file)
		_rebuild(), "Delete", "Keep", true)
