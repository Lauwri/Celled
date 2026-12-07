extends Screen
## Local boards from the profile and online boards from the server (when connected).

const LOCAL_TABS: Array = [["solo", "Solo"], ["coop", "Co-op"], ["deathmatch", "Deathmatch"], ["daily", "Daily"]]
const ONLINE_TABS: Array = [["deathmatch_wins", "DM wins"], ["deathmatch_score", "DM score"], ["coop_score", "Co-op score"]]

var _scope: String = "local"
var _board: String = "solo"
var _list: VBoxContainer
var _tabs_box: VBoxContainer
var _connected_signal: bool = false


func _init() -> void:
	heading = "Leaderboards"


func build() -> void:
	var content: VBoxContainer = UI.body_scroll(body)
	content.add_child(UI.choice([["local", "This device"], ["online", "Online"]], _scope, func(v: Variant) -> void:
		_scope = String(v)
		_board = "solo" if _scope == "local" else "deathmatch_wins"
		_rebuild_tabs()
		_fill()))
	_tabs_box = UI.vbox(8)
	content.add_child(_tabs_box)
	_list = UI.vbox(8)
	content.add_child(_list)
	_rebuild_tabs()
	_fill()


func on_close() -> void:
	if _connected_signal and app != null and app.net != null and app.net.has_signal("leaderboard_received"):
		app.net.leaderboard_received.disconnect(_on_online_rows)
		_connected_signal = false


func _rebuild_tabs() -> void:
	for c in _tabs_box.get_children():
		_tabs_box.remove_child(c)
		c.queue_free()
	_tabs_box.add_child(UI.tabs(LOCAL_TABS if _scope == "local" else ONLINE_TABS, _board, func(v: Variant) -> void:
		_board = String(v)
		_fill()))


func _clear() -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()


func _online_ready() -> bool:
	return app.net != null and String(app.net.get("state")) == "online"


func _fill() -> void:
	_clear()
	if _scope == "local":
		if _board == "daily":
			_daily_boards()
		else:
			_rows(Profile.board(_board), "Nothing here yet. Finish a %s run to set a score." % _board)
		return
	if not _online_ready():
		var card: Array = UI.card(true, 16, 10)
		_list.add_child(card[0])
		card[1].add_child(UI.note("Online boards need a connection to the game server. You are not connected right now."))
		card[1].add_child(UI.button("Open online play", func() -> void:
			if app.open("online") == null:
				app.toast("Not available in this build", "neutral"), "primary", "globe"))
		return
	if not _connected_signal and app.net.has_signal("leaderboard_received"):
		app.net.leaderboard_received.connect(_on_online_rows)
		_connected_signal = true
	_list.add_child(UI.note("Loading..."))
	app.net.request_leaderboard(_board)


func _on_online_rows(board: String, rows: Array) -> void:
	if _scope != "online" or board != _board:
		return
	_clear()
	_rows(rows, "No scores on this board yet.")


func _daily_boards() -> void:
	var keys: Array = []
	for k in Profile.data.get("boards", {}).keys():
		if String(k).begins_with("daily:"):
			keys.append(String(k))
	keys.sort()
	keys.reverse()
	if keys.is_empty():
		_list.add_child(UI.note("No daily scores yet."))
		return
	for k in keys.slice(0, 5):
		_list.add_child(UI.section(String(k).trim_prefix("daily:"), UI.ACCENT2))
		_rows(Profile.board(k), "")


func _rows(rows: Array, empty_text: String) -> void:
	if rows.is_empty():
		if empty_text != "":
			_list.add_child(UI.note(empty_text))
		return
	for i in rows.size():
		var r: Dictionary = rows[i]
		var card: Array = UI.card(i % 2 == 1, 10, 2)
		_list.add_child(card[0])
		var h: HBoxContainer = UI.hbox(10)
		card[1].add_child(h)
		var rank: Label = UI.label("#%d" % (i + 1), 26, UI.ACCENT2 if i < 3 else UI.DIM)
		rank.custom_minimum_size = Vector2(64, 0)
		h.add_child(rank)
		var v: VBoxContainer = UI.vbox(0)
		h.add_child(v)
		var nm: Label = UI.label(String(r.get("name", "?")), 24, UI.TEXT)
		nm.clip_text = true
		v.add_child(nm)
		var extra: String = String(r.get("detail", ""))
		var date: String = String(r.get("date", ""))
		var line: String = extra if date == "" else (date if extra == "" else "%s  |  %s" % [extra, date])
		if line != "":
			var dl: Label = UI.label(line, 20, UI.DIM)
			dl.clip_text = true
			v.add_child(dl)
		var sc: Label = UI.label(UI.num(r.get("score", 0)), 26, UI.TEXT)
		h.add_child(sc)
