extends Screen
## Front door: title, player card, primary play actions and the secondary tiles.

var _footer: VBoxContainer
var _timer: Timer
var _sig: String = ""


func _init() -> void:
	heading = ""
	show_back = false
	dim_background = false


func build() -> void:
	_add_scrim()
	header.visible = false
	var content: VBoxContainer = UI.body_scroll(body)
	content.add_theme_constant_override("separation", 14)
	# title block
	var title := UI.label("ORIGIN", 76, UI.TEXT)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
	title.add_theme_constant_override("shadow_offset_x", 0)
	title.add_theme_constant_override("shadow_offset_y", 4)
	content.add_child(title)
	var tag := UI.label("Eat. Adapt. Evolve. Survive.", 24, UI.ACCENT)
	tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tag.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	content.add_child(tag)
	content.add_child(_player_card())

	# primary actions
	if app.has_save():
		content.add_child(UI.button("Continue", func() -> void: app.resume_solo(), "primary", "play"))
	var main_btn: Button = UI.button("New solo run", func() -> void: _open("solo_setup"), "primary" if not app.has_save() else "secondary", "solo")
	content.add_child(main_btn)
	var modes := AutoGrid.new(250.0, 3)
	content.add_child(modes)
	modes.add_child(UI.button("Co-op", func() -> void: _open("online", {"mode": "coop"}), "secondary", "coop"))
	modes.add_child(UI.button("Deathmatch", func() -> void: _open("online", {"mode": "deathmatch"}), "secondary", "deathmatch"))
	modes.add_child(UI.button("Bot practice", func() -> void: app.start_practice(), "secondary", "skull"))
	var ch: Dictionary = Daily.for_date(Daily.today())
	var daily_text: String = "Daily: %s" % String(ch.get("name", "Challenge")) if not ch.is_empty() else "Daily challenge"
	content.add_child(UI.button(daily_text, func() -> void: _open("daily"), "secondary", "calendar"))

	# secondary tiles
	var tiles := AutoGrid.new(170.0, 3)
	content.add_child(tiles)
	var defs: Array = [
		["Genome library", "helix", "genome_library"], ["Encyclopedia", "book", "encyclopedia"],
		["Achievements", "trophy", "achievements"], ["Cosmetics", "star", "cosmetics"],
		["Leaderboards", "crown", "leaderboards"], ["Replays", "play", "replays"],
		["Profile", "person", "profile"], ["Settings", "settings", "settings"], ["Saves", "save", "saves"],
	]
	for d in defs:
		var id: String = d[2]
		tiles.add_child(_tile(String(d[0]), String(d[1]), func() -> void: _open(id)))

	_footer = UI.vbox(10)
	content.add_child(_footer)
	_refresh_footer()
	_timer = Timer.new()
	_timer.wait_time = 2.0
	_timer.timeout.connect(_refresh_footer)
	add_child(_timer)
	_timer.start()


func _add_scrim() -> void:
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	grad.colors = PackedColorArray([Color(0.01, 0.03, 0.05, 0.55), Color(0.01, 0.03, 0.05, 0.2), Color(0.01, 0.03, 0.05, 0.75)])
	var gt := GradientTexture2D.new()
	gt.gradient = grad
	gt.fill_from = Vector2(0, 0)
	gt.fill_to = Vector2(0, 1)
	gt.width = 4
	gt.height = 256
	var tr := TextureRect.new()
	tr.texture = gt
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_SCALE
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(tr)
	move_child(tr, 0)


func _open(sid: String, a: Dictionary = {}) -> void:
	if app.open(sid, a) == null:
		app.toast("Not available in this build", "neutral")


func _player_card() -> Control:
	var b := Button.new()
	b.custom_minimum_size = Vector2(0, 144)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(func() -> void:
		AudioSys.sfx("ui_click", 0.6)
		_open("profile"))
	var m := MarginContainer.new()
	m.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 10)
	b.add_child(m)
	var h: HBoxContainer = UI.hbox(14)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.add_child(h)
	var gl: Array = Profile.genomes()
	var g: Genome = null
	if not gl.is_empty():
		g = OrganismPortrait.genome_from_code(String(gl[gl.size() - 1].get("code", "")))
	if g == null:
		g = Genome.primitive(7, 0.45)
	var pt := OrganismPortrait.new(g, 100.0)
	pt.look = OrganismPortrait.equipped_look()
	h.add_child(pt)
	var v: VBoxContainer = UI.vbox(4)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_child(v)
	var nm := UI.label(Profile.public_name(), 30, UI.TEXT)
	nm.clip_text = true
	v.add_child(nm)
	var title_text: String = String(Profile.equipped_params("title").get("text", ""))
	var lv: Label = UI.label("Level %d%s" % [Profile.level(), ("  -  " + title_text) if title_text != "" else ""], 22, UI.ACCENT2)
	lv.clip_text = true
	v.add_child(lv)
	var prog: Array = Profile.level_progress()
	var bar: ProgressBar = UI.bar(float(prog[0]) / maxf(float(prog[1]), 1.0), UI.ACCENT2, 14.0)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(bar)
	v.add_child(UI.label("%d / %d XP" % [int(prog[0]), int(prog[1])], 20, UI.DIM))
	return b


func _tile(text: String, icon: String, cb: Callable) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(0, 120)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(func() -> void:
		AudioSys.sfx("ui_click", 0.6)
		cb.call())
	var v: VBoxContainer = UI.vbox(6)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	b.add_child(v)
	var ic: IconRect = UI.icon(icon, 44.0)
	ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(ic)
	var l := UI.label(text, 22, UI.TEXT)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.clip_text = true
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(l)
	return b


func _refresh_footer() -> void:
	if _footer == null:
		return
	var sig: String = "%s|%s|%s" % [Platform.online(), Platform.can_install(), DisplayServer.window_get_mode()]
	if sig == _sig:
		return
	_sig = sig
	for c in _footer.get_children():
		_footer.remove_child(c)
		c.queue_free()
	if not Platform.online():
		var p: Array = UI.card(true, 12)
		var h: HBoxContainer = UI.hbox(10)
		h.add_child(UI.icon("wifi", 32.0, UI.ACCENT2))
		h.add_child(UI.note("Offline. Solo, daily and practice still work; online play needs a connection.", UI.ACCENT2))
		p[1].add_child(h)
		_footer.add_child(p[0])
	if Platform.can_install():
		_footer.add_child(UI.button("Install app", func() -> void: Platform.prompt_install(), "secondary", "download"))
	if not OS.has_feature("mobile"):
		var fs: bool = DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
		_footer.add_child(UI.toggle("Fullscreen", fs, func(_on: bool) -> void: Platform.toggle_fullscreen()))
	var ver := UI.label("ORIGIN v%s" % String(ProjectSettings.get_setting("application/config/version", "dev")), 20, UI.DIM)
	ver.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_footer.add_child(ver)
