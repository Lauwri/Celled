extends Screen
## In-game pause menu.


func _init() -> void:
	heading = "Paused"
	show_back = false


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and app != null and app.game != null and app.top_screen() == self:
		get_viewport().set_input_as_handled()
		app.resume_game()


func build() -> void:
	var content: VBoxContainer = UI.body_scroll(body)
	if app.game == null:
		content.add_child(UI.note("No game is running."))
		content.add_child(UI.button("Back to menu", func() -> void: app.show_menu(), "primary"))
		return
	var session: Session = app.game.session
	var st: Dictionary = session.mode_state()
	var kind: String = String(app.run_info.get("kind", "solo"))
	var card: Array = UI.card(true, 14, 6)
	content.add_child(card[0])
	card[1].add_child(UI.row("Mode", kind.capitalize()))
	card[1].add_child(UI.row("Time", UI.mmss(float(st.get("time", session.sim.time if session.sim != null else 0.0)))))
	if st.has("challenge"):
		card[1].add_child(UI.row("Challenge", String(st["challenge"])))
	if st.has("time_left"):
		card[1].add_child(UI.row("Time left", UI.mmss(float(st["time_left"]))))
	if st.has("objective") and st["objective"] is Dictionary:
		var o: Dictionary = st["objective"]
		card[1].add_child(UI.label("Objective: %s" % String(o.get("text", "")), 22, UI.ACCENT2, true))
		card[1].add_child(UI.bar(clampf(float(o.get("progress", 0.0)) / maxf(float(o.get("target", 1)), 1.0), 0.0, 1.0), UI.ACCENT2, 12.0))
	if not session.can_pause():
		var n: Array = UI.card(true, 12)
		var h: HBoxContainer = UI.hbox(10)
		h.add_child(UI.icon("info", 32.0, UI.ACCENT2))
		h.add_child(UI.note("This game cannot be paused. The world keeps running while this menu is open.", UI.ACCENT2))
		n[1].add_child(h)
		content.add_child(n[0])
	content.add_child(UI.button("Resume", func() -> void: app.resume_game(), "primary", "play"))
	if kind != "replay":
		content.add_child(UI.button("Organism editor", func() -> void:
			if app.open("editor") == null:
				app.toast("Not available in this build", "neutral"), "secondary", "helix"))
	content.add_child(UI.button("Settings", func() -> void:
		if app.open("settings") == null:
			app.toast("Not available in this build", "neutral"), "secondary", "settings"))
	if kind == "solo":
		content.add_child(UI.button("Save and quit", func() -> void: app.leave_game(), "secondary", "save"))
		content.add_child(UI.button("End run", func() -> void:
			app.confirm("End this run now? Your world is deleted and the run is scored.", func() -> void: app.finish_run(), "End run", "Keep playing", true), "danger", "close"))
	elif kind == "replay":
		content.add_child(UI.button("Stop watching", func() -> void: app.leave_game(), "danger", "close"))
	else:
		content.add_child(UI.button("Leave match", func() -> void:
			app.confirm("Leave this match? Your run in it will be lost.", func() -> void: app.leave_game(), "Leave", "Stay", true), "danger", "close"))
