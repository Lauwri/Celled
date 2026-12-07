extends Screen
## Settings: every change applies immediately and is persisted by Settings.set_value.

const ACTION_NAMES: Dictionary = {
	"up": "Move up", "down": "Move down", "left": "Move left", "right": "Move right",
	"ability1": "Ability 1", "ability2": "Ability 2", "ability3": "Ability 3",
	"evolve": "Evolve", "divide": "Divide", "editor": "Organism editor", "pause": "Pause", "interact": "Interact",
}

var _name_edit: LineEdit
var _binding: String = ""          # action waiting for a key press
var _bind_panel: Control
var _key_buttons: Dictionary = {}
var _last_sample: int = 0


func _init() -> void:
	heading = "Settings"


func build() -> void:
	var content: VBoxContainer = UI.body_scroll(body)
	_audio(content)
	_controls(content)
	_graphics(content)
	_access(content)
	_player(content)
	_data(content)


func on_close() -> void:
	_commit_name()


func _sample(sound: String) -> void:
	var now: int = Time.get_ticks_msec()
	if now - _last_sample < 250:
		return
	_last_sample = now
	AudioSys.sfx(sound, 1.0)


func _volume_row(content: VBoxContainer, caption: String, key: String, sound: String) -> void:
	var s: HSlider = UI.slider(0.0, 1.0, float(Settings.value(key)), func(v: float) -> void:
		Settings.set_value(key, v)
		_sample(sound), 0.01)
	content.add_child(UI.field("%s" % caption, s))


func _audio(content: VBoxContainer) -> void:
	content.add_child(UI.section("Audio"))
	_volume_row(content, "Music", "music_volume", "transition")
	_volume_row(content, "Ambience", "ambience_volume", "env_warn")
	_volume_row(content, "Effects", "sfx_volume", "eat")


func _controls(content: VBoxContainer) -> void:
	content.add_child(UI.section("Controls"))
	content.add_child(UI.field("Touch control", UI.choice([["follow", "Follow finger"], ["joystick", "Joystick"]], String(Settings.value("touch_control")), func(v: Variant) -> void: Settings.set_value("touch_control", String(v)))))
	content.add_child(UI.toggle("Left-handed layout", bool(Settings.value("left_handed")), func(on: bool) -> void: Settings.set_value("left_handed", on)))
	content.add_child(UI.field("Touch sensitivity", UI.slider(0.5, 2.0, float(Settings.value("touch_sensitivity")), func(v: float) -> void: Settings.set_value("touch_sensitivity", v), 0.05)))
	content.add_child(UI.toggle("Mouse movement", bool(Settings.value("mouse_move")), func(on: bool) -> void: Settings.set_value("mouse_move", on)))
	content.add_child(UI.toggle("Haptics", bool(Settings.value("haptics")), func(on: bool) -> void: Settings.set_value("haptics", on)))
	content.add_child(UI.label("Key bindings", 24, UI.TEXT))
	content.add_child(UI.note("Tap an action, then press the key you want. Keys already in use are swapped."))
	var kb: Dictionary = Settings.value("keybinds")
	var grid := AutoGrid.new(300.0, 2)
	content.add_child(grid)
	_key_buttons.clear()
	for action in kb.keys():
		var a: String = String(action)
		var b: Button = UI.button("%s: %s" % [ACTION_NAMES.get(a, a.capitalize()), _key_name(int(kb[a]))], func() -> void: _begin_bind(a))
		b.add_theme_font_size_override("font_size", 22)
		_key_buttons[a] = b
		grid.add_child(b)


func _key_name(code: int) -> String:
	var s: String = OS.get_keycode_string(code)
	return s if s != "" else "(unset)"


func _begin_bind(action: String) -> void:
	_binding = action
	if _bind_panel != null:
		_bind_panel.queue_free()
	var p: PanelContainer = UI.panel(false, 20)
	p.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	p.grow_horizontal = Control.GROW_DIRECTION_BOTH
	p.grow_vertical = Control.GROW_DIRECTION_BOTH
	p.custom_minimum_size = Vector2(300, 0)
	var v: VBoxContainer = UI.vbox(14)
	p.add_child(v)
	v.add_child(UI.label("Press a key for \"%s\"" % ACTION_NAMES.get(action, action), 26, UI.TEXT, true))
	v.add_child(UI.button("Cancel", _end_bind))
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.6)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.add_child(p)
	add_child(shade)
	_bind_panel = shade


func _end_bind() -> void:
	_binding = ""
	if _bind_panel != null:
		_bind_panel.queue_free()
		_bind_panel = null


func _input(event: InputEvent) -> void:
	if _binding == "" or not (event is InputEventKey) or not event.pressed or event.echo:
		return
	get_viewport().set_input_as_handled()
	var code: int = event.keycode if event.keycode != 0 else event.physical_keycode
	if code == 0:
		return
	apply_keybind(_binding, int(code))
	_end_bind()


## Rebinds an action and refreshes the key labels. Returns false when it was rejected.
func apply_keybind(action: String, code: int) -> bool:
	var before: Dictionary = Settings.value("keybinds")
	var swapped: String = ""
	for other in before.keys():
		if other != action and int(before[other]) == code:
			swapped = String(other)
	if not Settings.set_keybind(action, code):
		app.toast("That key cannot be used", "bad")
		return false
	var kb: Dictionary = Settings.value("keybinds")
	for a in _key_buttons.keys():
		(_key_buttons[a] as Button).text = "%s: %s" % [ACTION_NAMES.get(a, String(a).capitalize()), _key_name(int(kb[a]))]
	if swapped != "":
		app.toast("%s now uses %s" % [ACTION_NAMES.get(swapped, swapped), _key_name(int(before[action]))], "neutral")
	return true


func _graphics(content: VBoxContainer) -> void:
	content.add_child(UI.section("Graphics"))
	content.add_child(UI.field("Quality", UI.choice([["low", "Low"], ["medium", "Medium"], ["high", "High"]], String(Settings.value("quality")), func(v: Variant) -> void: Settings.set_value("quality", String(v)))))
	content.add_child(UI.toggle("Show FPS", bool(Settings.value("show_fps")), func(on: bool) -> void: Settings.set_value("show_fps", on)))
	content.add_child(UI.toggle("Reduce motion", bool(Settings.value("reduce_motion")), func(on: bool) -> void: Settings.set_value("reduce_motion", on)))
	if not OS.has_feature("mobile"):
		var fs: bool = DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
		content.add_child(UI.toggle("Fullscreen", fs, func(_on: bool) -> void: Platform.toggle_fullscreen()))


func _access(content: VBoxContainer) -> void:
	content.add_child(UI.section("Accessibility"))
	content.add_child(UI.toggle("High contrast", bool(Settings.value("high_contrast")), func(on: bool) -> void: Settings.set_value("high_contrast", on)))
	content.add_child(UI.toggle("Shape cues", bool(Settings.value("shape_cues")), func(on: bool) -> void: Settings.set_value("shape_cues", on)))
	content.add_child(UI.note("Shape cues add distinct outlines so friends, foes and food are not told apart by colour alone."))
	content.add_child(UI.field("UI size", UI.choice([[0.8, "Small"], [1.0, "Normal"], [1.2, "Large"], [1.4, "Huge"]], _nearest_scale(float(Settings.value("ui_scale"))), func(v: Variant) -> void: Settings.set_value("ui_scale", float(v)))))


func _nearest_scale(v: float) -> float:
	var best: float = 1.0
	for c in [0.8, 1.0, 1.2, 1.4]:
		if absf(c - v) < absf(best - v):
			best = c
	return best


func _player(content: VBoxContainer) -> void:
	content.add_child(UI.section("Player"))
	_name_edit = UI.line_edit(String(Settings.value("player_name")), "Display name", 16)
	_name_edit.text_submitted.connect(func(_t: String) -> void: _commit_name())
	_name_edit.focus_exited.connect(_commit_name)
	content.add_child(UI.field("Display name (shown to other players)", _name_edit))


## Saves the typed display name; an invalid (empty) name is reverted with a toast. Returns true if stored.
func _commit_name() -> bool:
	if _name_edit == null or not is_instance_valid(_name_edit):
		return false
	var t: String = _name_edit.text
	if t == String(Settings.value("player_name")):
		return true
	Settings.set_value("player_name", t)
	if String(Settings.value("player_name")) != Settings._strip(t, 16) or Settings._strip(t, 16) == "":
		_name_edit.text = String(Settings.value("player_name"))
		if app != null:
			app.toast("Please enter a display name", "bad")
		return false
	_name_edit.text = String(Settings.value("player_name"))
	return true


func _data(content: VBoxContainer) -> void:
	content.add_child(UI.section("Data"))
	content.add_child(UI.button("Saves and backups", func() -> void:
		if app.open("saves") == null:
			app.toast("Not available in this build", "neutral"), "secondary", "save"))
	var ok_store: bool = Platform.storage_available()
	var persistent: bool = Platform.storage_persistent()
	var msg: String = "Storage: not available. Progress will not be kept."
	var col: Color = UI.DANGER
	if ok_store and persistent:
		msg = "Storage: available and kept."
		col = UI.GOOD
	elif ok_store:
		msg = "Storage: available, but the browser may clear it. Export a backup from Saves."
		col = UI.ACCENT2
	content.add_child(UI.note(msg, col))
	content.add_child(UI.button("Reset settings", func() -> void:
		app.confirm("Reset all settings to their defaults? Your progress and saves are not affected.", _reset, "Reset", "Cancel", true), "danger", "trash"))


func _reset() -> void:
	Settings.reset()
	Settings.set_value("active_profile", Profile.current)
	app.toast("Settings reset", "good")
	for c in body.get_children():
		body.remove_child(c)
		c.queue_free()
	_binding = ""
	build()
