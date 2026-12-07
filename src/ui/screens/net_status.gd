extends Screen
## Connection-problem overlay opened by the game on connection loss. Closes itself once the client
## is online again; lets the player leave the match or retry after a failure.

var _net: Node
var _title: Label
var _detail: Label
var _icon: IconRect
var _retry: Button
var _t: float = 0.0
var _elapsed: float = 0.0
var _closed: bool = false


func _init() -> void:
	heading = ""
	show_back = false
	dim_background = true


func build() -> void:
	_net = app.net
	body.alignment = BoxContainer.ALIGNMENT_CENTER
	var p: PanelContainer = UI.panel(false, 24)
	body.add_child(p)
	var v: VBoxContainer = UI.vbox(14)
	p.add_child(v)
	_icon = UI.icon("wifi", 72.0, UI.ACCENT2)
	_icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(_icon)
	_title = UI.label("", 34, UI.TEXT, true)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(_title)
	_detail = UI.label("", 22, UI.DIM, true)
	_detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(_detail)
	_retry = UI.button("Retry", func() -> void:
		if _net != null:
			_net.connect_to(), "primary")
	v.add_child(_retry)
	v.add_child(UI.button("Leave match", func() -> void: app.leave_game(), "danger", "back"))
	if _net != null:
		_net.state_changed.connect(_on_state)
	_update()


func on_close() -> void:
	if _net != null and is_instance_valid(_net) and _net.state_changed.is_connected(_on_state):
		_net.state_changed.disconnect(_on_state)


func _on_state(_s: String) -> void:
	_update()


func _process(delta: float) -> void:
	_elapsed += delta
	_t += delta
	if _t > 0.5:
		_t = 0.0
		_update()


func _update() -> void:
	if _closed or _title == null:
		return
	var reason: String = String(args.get("reason", ""))
	if _net == null:
		_title.text = "Connection lost"
		_detail.text = reason if reason != "" else "No network client is available."
		_retry.visible = false
		return
	var st: String = String(_net.state)
	if st == "online":
		_closed = true
		if app.top_screen() == self:
			app.pop_screen()
		return
	_retry.visible = st == "failed"
	match st:
		"failed":
			_title.text = "Connection failed"
			_icon.color = UI.DANGER
			var why: String = String(_net.last_error)
			_detail.text = why if why != "" else (reason if reason != "" else "The server could not be reached.")
		"connecting", "reconnecting":
			_title.text = "Reconnecting..."
			_icon.color = UI.ACCENT2
			var d: String = "Trying for %d s. Your match keeps running on the server for a short time." % int(_elapsed)
			if reason != "":
				d = reason + "\n" + d
			_detail.text = d
		_:
			_title.text = "Connection lost"
			_icon.color = UI.ACCENT2
			_detail.text = reason if reason != "" else "You are not connected to the server."
