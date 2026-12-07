extends Screen
## Profile: level, lifetime stats, histories and profile management.

const STAT_ROWS: Array = [
	["runs", "Runs"], ["wins", "Wins"], ["play_time", "Time played"], ["xp_total", "Total XP"],
	["best_stage", "Best stage"], ["best_cells", "Most cells"], ["eaten", "Food eaten"], ["kills", "Kills"],
	["boss_kills", "Boss kills"], ["divisions", "Divisions"], ["mutations", "Mutations"], ["daily_runs", "Daily runs"],
	["genomes_saved", "Genomes saved"],
]

var _content: VBoxContainer
var _new_edit: LineEdit


func _init() -> void:
	heading = "Profile"


func build() -> void:
	_content = UI.body_scroll(body)
	_fill()


func _fill() -> void:
	for c in _content.get_children():
		_content.remove_child(c)
		c.queue_free()
	_header_card()
	_stats()
	_history()
	_challenges()
	_manage()


func _header_card() -> void:
	var card: Array = UI.card(false, 16, 8)
	_content.add_child(card[0])
	var v: VBoxContainer = card[1]
	v.add_child(UI.label(Profile.public_name(), 32, UI.TEXT))
	v.add_child(UI.note("Profile: %s" % Profile.current))
	v.add_child(UI.label("Level %d" % Profile.level(), 26, UI.ACCENT2))
	var prog: Array = Profile.level_progress()
	v.add_child(UI.bar(float(prog[0]) / maxf(float(prog[1]), 1.0), UI.ACCENT2, 16.0))
	v.add_child(UI.note("%d / %d XP to the next level" % [int(prog[0]), int(prog[1])]))
	v.add_child(UI.row("Title", _cos_name(Profile.equipped("title"))))
	v.add_child(UI.row("Frame", _cos_name(Profile.equipped("profile"))))
	if Profile.load_error != "":
		v.add_child(UI.note("This profile could not be loaded (%s). Progress is not being saved." % Profile.load_error, UI.DANGER))


func _cos_name(id: String) -> String:
	for c in Content.cosmetics:
		if c["id"] == id:
			return String(c["name"])
	return "None"


func _stats() -> void:
	_content.add_child(UI.section("Lifetime"))
	var card: Array = UI.card(true, 14, 6)
	_content.add_child(card[0])
	for r in STAT_ROWS:
		var val: float = Profile.lifetime(String(r[0]))
		var txt: String = UI.mmss(val) if r[0] == "play_time" else UI.num(val)
		card[1].add_child(UI.row(String(r[1]), txt))
	var best: Dictionary = Profile.data.get("best", {})
	for m in best.keys():
		card[1].add_child(UI.row("Best score, %s" % String(m), UI.num(best[m]), UI.ACCENT2))


func _history() -> void:
	_content.add_child(UI.section("Recent matches"))
	var hist: Array = Profile.match_history()
	if hist.is_empty():
		_content.add_child(UI.note("No matches yet. Finish a run and it will appear here."))
		return
	for i in mini(hist.size(), 10):
		var e: Dictionary = hist[i]
		var card: Array = UI.card(true, 12, 4)
		_content.add_child(card[0])
		var sp: String = String(e.get("species", ""))
		card[1].add_child(UI.label("%s - %s" % [String(e.get("mode", "")).capitalize(), String(e.get("outcome", "")).capitalize()], 24, UI.TEXT, true))
		var line: String = "%s  |  score %s  |  %s" % [String(e.get("date", "")), UI.num(e.get("score", 0)), UI.mmss(float(e.get("time_alive", 0)))]
		if int(e.get("participants", 1)) > 1:
			line += "  |  place %d of %d" % [int(e.get("placement", 0)), int(e.get("participants", 0))]
		card[1].add_child(UI.note(line))
		if sp != "":
			card[1].add_child(UI.note(sp))


func _challenges() -> void:
	_content.add_child(UI.section("Daily challenges"))
	var hist: Array = Profile.challenge_history()
	if hist.is_empty():
		_content.add_child(UI.note("You have not played a daily challenge yet."))
		return
	for i in mini(hist.size(), 8):
		var e: Dictionary = hist[i]
		_content.add_child(UI.row(String(e["date"]), "best %s  (%d runs)" % [UI.num(e.get("best", 0)), int(e.get("runs", 0))]))


func _manage() -> void:
	_content.add_child(UI.section("Profiles"))
	_content.add_child(UI.note("Each profile keeps its own progress, genomes, cosmetics and saves."))
	for name in Profile.list_profiles():
		var n: String = String(name)
		var card: Array = UI.card(true, 12, 8)
		_content.add_child(card[0])
		var h: HBoxContainer = UI.hbox(10)
		card[1].add_child(h)
		var l: Label = UI.label(n + ("  (active)" if n == Profile.current else ""), 24, UI.ACCENT if n == Profile.current else UI.TEXT)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.clip_text = true
		h.add_child(l)
		if n != Profile.current:
			var sw: Button = UI.button("Switch", func() -> void: do_switch(n))
			h.add_child(sw)
			h.add_child(UI.button("", func() -> void:
				app.confirm("Delete profile \"%s\" and all its progress? This cannot be undone." % n, func() -> void: do_delete(n), "Delete", "Cancel", true), "danger", "trash"))
	_new_edit = UI.line_edit("", "New profile name", 16)
	_new_edit.text_submitted.connect(func(_t: String) -> void: do_create(_new_edit.text))
	_content.add_child(_new_edit)
	_content.add_child(UI.button("Create profile", func() -> void: do_create(_new_edit.text), "primary", "plus"))


func do_create(name: String) -> bool:
	var err: String = Profile.create(name)
	if err != "":
		app.toast(err, "bad")
		return false
	app.toast("Profile created", "good")
	_fill()
	return true


func do_switch(name: String) -> bool:
	var err: String = Profile.switch(name)
	if err != "":
		app.toast(err, "bad")
		return false
	Settings.set_value("active_profile", Profile.current)
	app.toast("Switched to %s" % Profile.current, "good")
	_fill()
	return true


func do_delete(name: String) -> bool:
	var err: String = Profile.delete_profile(name)
	if err != "":
		app.toast(err, "bad")
		return false
	app.toast("Profile deleted", "good")
	_fill()
	return true
