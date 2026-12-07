extends Screen
## The lobby the player is in: invite code, players, ready state, countdown, start (host) and leave.

var _net: Node
var _code_label: Label
var _mode_label: Label
var _count_label: Label
var _players_box: VBoxContainer
var _note: Label
var _ready_btn: Button
var _start_btn: Button
var _sig: String = ""
var _hooked: bool = false
var _left: bool = false


func _init() -> void:
	heading = "Lobby"
	show_back = false


func build() -> void:
	_net = app.net
	if _net == null:
		body.add_child(Bio.empty_state("Online play is not available in this build.", "wifi"))
		body.add_child(UI.button("Back", func() -> void: app.pop_screen(), "secondary", "back"))
		return
	_net.lobby_updated.connect(_on_lobby)
	_net.notice.connect(_on_notice)
	_hooked = true
	var sc: Array = UI.scroll()
	body.add_child(sc[0])
	var col: VBoxContainer = sc[1]
	var top: PanelContainer = UI.panel(false, 18)
	col.add_child(top)
	var tv: VBoxContainer = UI.vbox(8)
	top.add_child(tv)
	_mode_label = UI.label("", 24, UI.DIM)
	_mode_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tv.add_child(_mode_label)
	var cap: Label = UI.label("Invite code", 20, UI.DIM)
	cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tv.add_child(cap)
	_code_label = UI.label("", 64, UI.ACCENT)
	_code_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tv.add_child(_code_label)
	var cr: HBoxContainer = UI.hbox(8)
	tv.add_child(cr)
	var cp: Button = UI.button("Copy code", func() -> void: _copy(), "secondary", "copy")
	cp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cr.add_child(cp)
	var sh: Button = UI.button("Share link", func() -> void: _share(), "secondary", "share")
	sh.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cr.add_child(sh)
	_count_label = UI.label("", 40, UI.ACCENT2)
	_count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(_count_label)
	col.add_child(Bio.section("Players"))
	_players_box = UI.vbox(8)
	col.add_child(_players_box)
	_note = Bio.note("")
	col.add_child(_note)
	_ready_btn = UI.button("Ready", func() -> void: _toggle_ready(), "primary", "check")
	body.add_child(_ready_btn)
	_start_btn = UI.button("Start match", func() -> void: _net.start_lobby(), "secondary", "play")
	body.add_child(_start_btn)
	body.add_child(UI.button("Leave lobby", func() -> void: _leave(), "danger", "back"))
	_refresh(true)


func on_close() -> void:
	if _hooked and _net != null and is_instance_valid(_net):
		if _net.lobby_updated.is_connected(_on_lobby):
			_net.lobby_updated.disconnect(_on_lobby)
		if _net.notice.is_connected(_on_notice):
			_net.notice.disconnect(_on_notice)
	_hooked = false


func _process(_delta: float) -> void:
	if _hooked:
		_refresh(false)


func _on_notice(text: String, tone: String) -> void:
	if is_visible_in_tree():
		app.toast(text, tone)


func _on_lobby(_l: Dictionary) -> void:
	_refresh(false)


func _me(l: Dictionary) -> Dictionary:
	for p in l.get("players", []):
		if p is Dictionary and bool(p.get("you", false)):
			return p
	return {}


func _refresh(force: bool) -> void:
	var l: Dictionary = _net.lobby
	if l.is_empty():
		_go_online()
		return
	var code: String = String(l.get("code", ""))
	_code_label.text = code
	var m: String = String(l.get("mode", "deathmatch"))
	_mode_label.text = "%s   %s" % ["Co-op" if m == "coop" else "Deathmatch", "Private" if bool(l.get("private", false)) else "Public"]
	var cd: float = float(l.get("countdown", 0.0))
	var st: String = String(l.get("state", "waiting"))
	_count_label.visible = st == "countdown" and cd > 0.0
	_count_label.text = "Starting in %d" % int(ceil(cd))
	var me: Dictionary = _me(l)
	var players: Array = l.get("players", [])
	var is_host: bool = bool(me.get("host", false))
	var mine_ready: bool = bool(me.get("ready", false))
	_ready_btn.text = "Not ready" if mine_ready else "Ready"
	_ready_btn.disabled = me.is_empty() or st == "playing"
	_start_btn.visible = is_host
	var min_p: int = int(l.get("min_players", 2))
	var max_p: int = int(l.get("max_players", 8))
	_start_btn.disabled = players.size() < min_p or st != "waiting"
	if players.size() < min_p:
		_note.text = "Waiting for players: %d of at least %d. The lobby holds up to %d." % [players.size(), min_p, max_p]
	elif is_host:
		_note.text = "Start when everyone is ready. The lobby holds up to %d." % max_p
	else:
		_note.text = "Waiting for the host to start. The lobby holds up to %d." % max_p
	var sig: String = str([players, max_p])
	if force or sig != _sig:
		_sig = sig
		_rebuild_players(players, max_p)


func _rebuild_players(players: Array, max_p: int) -> void:
	for c in _players_box.get_children():
		_players_box.remove_child(c)
		c.queue_free()
	for p in players:
		if not (p is Dictionary):
			continue
		var panel: PanelContainer = UI.panel(true, 12)
		var h: HBoxContainer = UI.hbox(10)
		panel.add_child(h)
		h.add_child(UI.icon("person", 38.0, UI.ACCENT if bool(p.get("you", false)) else UI.DIM))
		var nm: Label = UI.label(Bio.clean_text(String(p.get("name", "Player")), 24), 24, UI.TEXT)
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nm.clip_text = true
		h.add_child(nm)
		if bool(p.get("you", false)):
			h.add_child(Bio.chip("You", "", UI.ACCENT))
		if bool(p.get("host", false)):
			h.add_child(Bio.chip("Host", "crown", UI.ACCENT2))
		if bool(p.get("ready", false)):
			h.add_child(Bio.chip("Ready", "check", UI.GOOD))
		else:
			h.add_child(Bio.chip("Waiting", "", UI.DIM))
		_players_box.add_child(panel)
	for i in range(players.size(), max_p):
		var e: PanelContainer = UI.panel(true, 12)
		e.add_theme_stylebox_override("panel", UI.box(Color(0, 0, 0, 0), 16, UI.LINE, 1, 14))
		var l: Label = UI.label("Open seat", 22, UI.DIM)
		l.custom_minimum_size = Vector2(0, 40)
		e.add_child(l)
		_players_box.add_child(e)


func _toggle_ready() -> void:
	var me: Dictionary = _me(_net.lobby)
	_net.set_ready(not bool(me.get("ready", false)))


func _copy() -> void:
	Platform.copy(String(_net.lobby.get("code", "")))
	app.toast("Invite code copied", "good")


func _share() -> void:
	var code: String = String(_net.lobby.get("code", ""))
	if code == "":
		return
	var how: String = Platform.share("Join my ORIGIN match", "Invite code %s" % code, Platform.link("join", code))
	app.toast("Invite shared" if how == "shared" else "Invite link copied", "good")


func _leave() -> void:
	_net.leave_lobby()
	_go_online()


## The lobby is gone: return to the online hub (below this screen in the stack, or a fresh one).
func _go_online() -> void:
	if _left or app.top_screen() != self:
		return
	_left = true
	var n: int = app.screens.size()
	var below: Screen = app.screens[n - 2] if n >= 2 else null
	app.pop_screen()
	if below == null or below.id != "online":
		app.open("online")
