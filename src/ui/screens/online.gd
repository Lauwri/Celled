extends Screen
## Online hub: connection, quick match, private lobbies, join by code, public lobby list and an
## optional account. Without a network client (offline builds) it offers practice against bots.

const CODE_LEN: int = 6

var mode: String = "deathmatch"
var _net: Node
var _status: Label
var _status_icon: IconRect
var _connect_btn: Button
var _play_box: VBoxContainer
var _name_edit: LineEdit
var _addr_edit: LineEdit
var _port_edit: LineEdit
var _code_edit: LineEdit
var _code_msg: Label
var _lobbies_box: VBoxContainer
var _acct_box: VBoxContainer
var _pending: Callable = Callable()
var _t: float = 0.0
var _hooked: bool = false


func _init() -> void:
	heading = "Play online"


func build() -> void:
	_net = app.net
	var m: String = String(args.get("mode", ""))
	if m == "coop" or m == "deathmatch":
		mode = m
	var sc: Array = UI.scroll()
	body.add_child(sc[0])
	var col: VBoxContainer = sc[1]
	if _net == null:
		col.add_child(Bio.empty_state("Online play is not available in this build. You can still play a deathmatch against bots on this device.", "wifi"))
		var pr: Button = UI.button("Practice vs bots", func() -> void: app.start_practice(), "primary", "deathmatch")
		col.add_child(pr)
		return
	_hook()
	# connection
	var sp: PanelContainer = UI.panel(false, 16)
	col.add_child(sp)
	var sv: VBoxContainer = UI.vbox(10)
	sp.add_child(sv)
	var sr: HBoxContainer = UI.hbox(10)
	sv.add_child(sr)
	_status_icon = UI.icon("wifi", 40.0, UI.DIM)
	sr.add_child(_status_icon)
	_status = UI.label("", 24, UI.TEXT, true)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sr.add_child(_status)
	_connect_btn = UI.button("Connect", func() -> void: _connect(), "primary")
	sv.add_child(_connect_btn)
	if not Platform.is_web():
		var ar: HBoxContainer = UI.hbox(8)
		sv.add_child(ar)
		_addr_edit = UI.line_edit(String(Settings.value("server_address")), "Server address", 253)
		ar.add_child(_addr_edit)
		_port_edit = UI.line_edit(str(int(Settings.value("server_port"))), "Port", 5)
		_port_edit.custom_minimum_size = Vector2(130, 64)
		_port_edit.size_flags_horizontal = Control.SIZE_SHRINK_END
		ar.add_child(_port_edit)
	var nr: HBoxContainer = UI.hbox(8)
	sv.add_child(nr)
	nr.add_child(UI.label("Name", 22, UI.DIM))
	_name_edit = UI.line_edit(String(Settings.value("player_name")), "Display name", 24)
	_name_edit.text_submitted.connect(func(_t: String) -> void: _save_name())
	_name_edit.focus_exited.connect(_save_name)
	nr.add_child(_name_edit)

	# play
	col.add_child(Bio.section("Play"))
	col.add_child(UI.choice([["deathmatch", "Deathmatch"], ["coop", "Co-op"]], mode, func(v: Variant) -> void:
		mode = String(v)
		_refresh_lobbies()))
	_play_box = UI.vbox(10)
	col.add_child(_play_box)
	var qm: Button = UI.button("Quick match", func() -> void: _when_online(func() -> void: _net.quick_match(mode)), "primary", "play")
	_play_box.add_child(qm)
	var cl: Button = UI.button("Create private lobby", func() -> void: _when_online(func() -> void: _net.create_lobby(mode, true)), "secondary", "people")
	_play_box.add_child(cl)
	col.add_child(Bio.section("Join with a code"))
	var jr: HBoxContainer = UI.hbox(8)
	col.add_child(jr)
	_code_edit = UI.line_edit("", "Invite code", CODE_LEN)
	_code_edit.text_changed.connect(_on_code_changed)
	_code_edit.text_submitted.connect(func(_t: String) -> void: _join_typed())
	jr.add_child(_code_edit)
	var jb: Button = UI.button("Join", func() -> void: _join_typed(), "primary")
	jb.custom_minimum_size = Vector2(150, 68)
	jr.add_child(jb)
	_code_msg = UI.label("", 20, UI.DANGER, true)
	col.add_child(_code_msg)
	var lr: HBoxContainer = UI.hbox(8)
	col.add_child(lr)
	var lt: Label = Bio.section("Public lobbies")
	lt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lr.add_child(lt)
	var rf: Button = UI.button("Refresh", func() -> void: _refresh_lobbies(true), "secondary")
	rf.custom_minimum_size = Vector2(170, 64)
	lr.add_child(rf)
	_lobbies_box = UI.vbox(8)
	col.add_child(_lobbies_box)
	_lobbies_box.add_child(Bio.note("Connect to see public lobbies."))
	col.add_child(Bio.section("Account"))
	_acct_box = UI.vbox(10)
	col.add_child(_acct_box)
	col.add_child(UI.button("Practice vs bots", func() -> void: app.start_practice(), "ghost", "deathmatch"))
	_update_status()
	_build_account()
	if not _net.lobby.is_empty():
		call_deferred("_open_lobby")
	var jc: String = String(args.get("join", ""))
	if jc != "":
		var norm: String = normalize_code(jc)
		_code_edit.text = norm
		if not valid_code(norm):
			_code_msg.text = "That invite link has an invalid code. Codes have %d letters or digits." % CODE_LEN
			app.toast("Invalid invite code", "bad")
		else:
			_code_msg.text = ""
			_when_online(func() -> void: _net.join_lobby(norm))
	elif String(_net.state) == "online":
		_refresh_lobbies()


func on_close() -> void:
	if _hooked and _net != null and is_instance_valid(_net):
		for pair in [["state_changed", _on_state], ["notice", _on_notice], ["lobby_updated", _on_lobby], ["lobby_list", _on_list], ["account_changed", _on_account]]:
			var sig := Signal(_net, StringName(pair[0]))
			if sig.is_connected(pair[1]):
				sig.disconnect(pair[1])
	_hooked = false


func _hook() -> void:
	_net.state_changed.connect(_on_state)
	_net.notice.connect(_on_notice)
	_net.lobby_updated.connect(_on_lobby)
	_net.lobby_list.connect(_on_list)
	_net.account_changed.connect(_on_account)
	_hooked = true


static func normalize_code(raw: String) -> String:
	return raw.strip_edges().to_upper()


static func valid_code(code: String) -> bool:
	if code.length() != CODE_LEN:
		return false
	for ch in code:
		if not ((ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9")):
			return false
	return true


func _process(delta: float) -> void:
	if _net == null or _status == null:
		return
	_t += delta
	if _t > 0.5:
		_t = 0.0
		_update_status()


# ---------------------------------------------------------------- connection

func _save_name() -> void:
	if _name_edit == null:
		return
	var n: String = Bio.clean_text(_name_edit.text, 24)
	if n != "":
		Settings.set_value("player_name", n)


func _apply_server() -> bool:
	if _addr_edit == null:
		return true
	var a: String = _addr_edit.text.strip_edges()
	var ok: bool = a != "" and a.length() <= 253
	for ch in a:
		if not ((ch >= "0" and ch <= "9") or (ch >= "A" and ch <= "Z") or (ch >= "a" and ch <= "z") or ch in ".-:[]_"):
			ok = false
	var port: int = int(_port_edit.text) if _port_edit.text.is_valid_int() else 0
	if not ok or port < 1 or port > 65535:
		app.toast("Enter a valid server address and port.", "bad")
		return false
	Settings.set_value("server_address", a)
	Settings.set_value("server_port", port)
	return true


func _connect() -> void:
	if _net == null or not _apply_server():
		return
	_save_name()
	_net.connect_to()


## Runs `cb` now when online, otherwise connects first and runs it once the connection is up.
func _when_online(cb: Callable) -> void:
	_save_name()
	if String(_net.state) == "online":
		cb.call()
		return
	if String(_net.state) == "connecting" or String(_net.state) == "reconnecting":
		_pending = cb
		return
	if not _apply_server():
		return
	_pending = cb
	_net.connect_to()


func _on_state(state: String) -> void:
	_update_status()
	if state == "online":
		if _pending.is_valid():
			var cb: Callable = _pending
			_pending = Callable()
			cb.call()
		else:
			_refresh_lobbies()
		_build_account()
	elif state == "failed":
		if _pending.is_valid():
			_pending = Callable()
			app.toast("Could not connect: %s" % String(_net.last_error), "bad")
		_build_account()


func _on_notice(text: String, tone: String) -> void:
	if is_visible_in_tree():
		app.toast(text, tone)
	if _code_msg != null and tone == "bad":
		_code_msg.text = text


func _update_status() -> void:
	if _status == null or _net == null:
		return
	var st: String = String(_net.state)
	var txt: String = "Not connected"
	var col: Color = UI.DIM
	match st:
		"online":
			txt = "Connected   %d ms   %s" % [int(_net.ping_ms), "Secure" if bool(_net.secure) else "Not encrypted"]
			col = UI.GOOD if bool(_net.secure) else UI.ACCENT2
		"connecting":
			txt = "Connecting..."
			col = UI.ACCENT
		"reconnecting":
			txt = "Reconnecting..."
			col = UI.ACCENT2
		"failed":
			txt = "Connection failed: %s" % String(_net.last_error) if String(_net.last_error) != "" else "Connection failed"
			col = UI.DANGER
	_status.text = txt
	_status.add_theme_color_override("font_color", col)
	_status_icon.color = col
	_connect_btn.visible = st != "online"
	_connect_btn.disabled = st == "connecting" or st == "reconnecting"
	_connect_btn.text = "Retry" if st == "failed" else "Connect"


# ---------------------------------------------------------------- lobbies

func _on_code_changed(t: String) -> void:
	var up: String = t.to_upper()
	if up != t:
		var cp: int = _code_edit.caret_column
		_code_edit.text = up
		_code_edit.caret_column = cp
	_code_msg.text = ""


func _join_typed() -> void:
	var code: String = normalize_code(_code_edit.text)
	if not valid_code(code):
		_code_msg.text = "Invite codes have %d letters or digits." % CODE_LEN
		return
	_code_msg.text = ""
	_when_online(func() -> void: _net.join_lobby(code))


func _refresh_lobbies(force: bool = false) -> void:
	if _net == null or _lobbies_box == null:
		return
	if String(_net.state) != "online":
		if force:
			_when_online(func() -> void: _net.request_lobbies(mode))
		return
	_net.request_lobbies(mode)


func _on_list(lobbies: Array) -> void:
	if _lobbies_box == null:
		return
	for c in _lobbies_box.get_children():
		_lobbies_box.remove_child(c)
		c.queue_free()
	var shown: int = 0
	for l in lobbies:
		if not (l is Dictionary):
			continue
		var code: String = normalize_code(String(l.get("code", "")))
		if not valid_code(code):
			continue
		shown += 1
		if shown > 30:
			break
		var p: PanelContainer = UI.panel(true, 12)
		var h: HBoxContainer = UI.hbox(10)
		p.add_child(h)
		var lm: String = String(l.get("mode", "deathmatch"))
		h.add_child(UI.icon("coop" if lm == "coop" else "deathmatch", 40.0, UI.ACCENT))
		var v: VBoxContainer = UI.vbox(0)
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(v)
		v.add_child(UI.label("%s   %s" % [("Co-op" if lm == "coop" else "Deathmatch"), code], 22, UI.TEXT))
		v.add_child(UI.label("%d / %d players" % [int(l.get("players", 0)), int(l.get("max_players", 0))], 20, UI.DIM))
		var jb: Button = UI.button("Join", func() -> void: _when_online(func() -> void: _net.join_lobby(code)), "primary")
		jb.custom_minimum_size = Vector2(130, 64)
		h.add_child(jb)
		_lobbies_box.add_child(p)
	if shown == 0:
		_lobbies_box.add_child(Bio.note("No public lobbies right now. Start a quick match to create one."))


func _on_lobby(l: Dictionary) -> void:
	if not l.is_empty():
		_open_lobby()


func _open_lobby() -> void:
	if app.top_screen() == self and not _net.lobby.is_empty():
		app.open("lobby")


# ---------------------------------------------------------------- account

func _on_account(_a: Dictionary) -> void:
	_build_account()


func _build_account() -> void:
	if _acct_box == null:
		return
	for c in _acct_box.get_children():
		_acct_box.remove_child(c)
		c.queue_free()
	var acc: Dictionary = _net.account
	var guest: bool = bool(acc.get("guest", true))
	_acct_box.add_child(UI.label("Playing as a guest" if guest else "Signed in as %s" % String(acc.get("name", "")), 22, UI.TEXT, true))
	if not guest:
		_acct_box.add_child(UI.button("Log out", func() -> void: _net.logout(), "secondary"))
		return
	if not bool(_net.secure):
		_acct_box.add_child(Bio.note("Accounts are only available over a secure connection, so passwords are never sent in the clear. You can play as a guest."))
		return
	_acct_box.add_child(Bio.note("Optional. A guest can play everything; an account keeps your online name and results."))
	var ne: LineEdit = UI.line_edit("", "Account name", 24)
	_acct_box.add_child(ne)
	var pe: LineEdit = UI.line_edit("", "Password", 128)
	pe.secret = true
	_acct_box.add_child(pe)
	var r: HBoxContainer = UI.hbox(8)
	_acct_box.add_child(r)
	var lg: Button = UI.button("Log in", func() -> void: _auth(false, ne.text, pe.text), "primary")
	lg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_child(lg)
	var rg: Button = UI.button("Register", func() -> void: _auth(true, ne.text, pe.text), "secondary")
	rg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_child(rg)


func _auth(register: bool, name: String, password: String) -> void:
	var n: String = Bio.clean_text(name, Protocol.NAME_MAX)
	if n.length() < 3:
		app.toast("The account name needs at least 3 characters.", "bad")
		return
	if password.length() < Protocol.PASSWORD_MIN or password.length() > Protocol.PASSWORD_MAX:
		app.toast("The password needs %d to %d characters." % [Protocol.PASSWORD_MIN, Protocol.PASSWORD_MAX], "bad")
		return
	if String(_net.state) != "online":
		app.toast("Connect first.", "bad")
		return
	if register:
		_net.register(n, password)
	else:
		_net.login(n, password)
