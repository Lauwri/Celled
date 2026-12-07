extends Screen
## End-of-run summary: outcome, rewards, timeline, ranking and share/export actions.
## args: {run, results, rewards, replay_file, info, won}

var run: Dictionary = {}
var results_d: Dictionary = {}
var rewards: Dictionary = {}
var info: Dictionary = {}
var won: bool = false
var replay_file: String = ""
var genome_saved: bool = false
var _save_btn: Button
var _report_btn: Button
var last_report_bytes: PackedByteArray = PackedByteArray()


func _init() -> void:
	heading = "Results"
	show_back = false


func build() -> void:
	run = args.get("run", {})
	results_d = args.get("results", {})
	rewards = args.get("rewards", {})
	info = args.get("info", {})
	won = bool(args.get("won", false))
	replay_file = String(args.get("replay_file", ""))
	var content: VBoxContainer = UI.body_scroll(body)
	if run.is_empty():
		content.add_child(UI.note("No results to show."))
		content.add_child(UI.button("Menu", func() -> void: app.show_menu(), "primary", "back"))
		return
	_headline(content)
	_stats(content)
	_rewards(content)
	_timeline(content)
	_ranking(content)
	_actions(content)


func headline_text() -> String:
	var outcome: String = String(run.get("outcome", ""))
	if won or outcome == "victory":
		return "Victory"
	match outcome:
		"time":
			return "Time is up"
		"quit":
			return "Run ended"
	return "Defeat"


func _headline(content: VBoxContainer) -> void:
	var col: Color = UI.GOOD if (won or String(run.get("outcome", "")) == "victory") else UI.ACCENT2
	var t: Label = UI.label(headline_text(), 52, col)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	content.add_child(t)
	var g: Genome = OrganismPortrait.genome_from_code(String(run.get("genome", "")))
	var pt := OrganismPortrait.new(g, 220.0)
	pt.look = OrganismPortrait.equipped_look()
	pt.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	content.add_child(pt)
	var sp: Label = UI.label(String(run.get("species", "Unknown organism")), 32, UI.TEXT, true)
	sp.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	content.add_child(sp)


func _stats(content: VBoxContainer) -> void:
	var card: Array = UI.card(true, 14, 6)
	content.add_child(card[0])
	var v: VBoxContainer = card[1]
	v.add_child(UI.row("Score", UI.num(run.get("score", 0)), UI.ACCENT2))
	var parts: int = int(run.get("participants", 1))
	if parts > 1 and int(run.get("placement", 0)) > 0:
		v.add_child(UI.row("Placement", "%d of %d" % [int(run["placement"]), parts]))
	v.add_child(UI.row("Time alive", UI.mmss(float(run.get("time_alive", 0)))))
	v.add_child(UI.row("Most cells", str(int(run.get("max_cells", 1)))))
	v.add_child(UI.row("Evolution stage", str(int(run.get("max_stage", 1)))))
	v.add_child(UI.row("Kills", str(int(run.get("kills", run.get("counters", {}).get("kills", 0))))))
	v.add_child(UI.row("Mutations", str((run.get("mutations", []) as Array).size())))


func _rewards(content: VBoxContainer) -> void:
	if rewards.is_empty():
		return
	content.add_child(UI.section("Rewards"))
	var card: Array = UI.card(false, 14, 6)
	content.add_child(card[0])
	var v: VBoxContainer = card[1]
	v.add_child(UI.label("+%d XP" % int(float(rewards.get("xp", 0))), 30, UI.ACCENT2))
	if bool(rewards.get("best", false)):
		v.add_child(UI.label("New personal best", 24, UI.GOOD))
	for lv in rewards.get("levels", []):
		v.add_child(UI.label("Level up: you reached level %d" % int(lv), 24, UI.GOOD, true))
	for id in rewards.get("achievements", []):
		var nm: String = String(id)
		for a in Content.achievements:
			if a["id"] == id:
				nm = "%s (+%d XP)" % [a["name"], int(a.get("xp", 0))]
		var h: HBoxContainer = UI.hbox(10)
		h.add_child(UI.icon("trophy", 36.0, UI.ACCENT2))
		h.add_child(UI.label("Achievement: %s" % nm, 24, UI.TEXT, true))
		v.add_child(h)
	for id in rewards.get("cosmetics", []):
		var nm2: String = String(id)
		for c in Content.cosmetics:
			if c["id"] == id:
				nm2 = String(c["name"])
		var h2: HBoxContainer = UI.hbox(10)
		h2.add_child(UI.icon("star", 36.0, UI.ACCENT))
		h2.add_child(UI.label("Unlocked: %s" % nm2, 24, UI.TEXT, true))
		v.add_child(h2)
	var disc: Array = rewards.get("discoveries", [])
	if not disc.is_empty():
		v.add_child(UI.label("Discoveries", 24, UI.ACCENT))
		for d in disc:
			var parts: PackedStringArray = String(d).split(":", true, 1)
			var nm3: String = parts[1] if parts.size() > 1 else String(d)
			nm3 = ReportImage.mutation_name(nm3) if parts[0] in ["mutation", "cell"] else nm3.capitalize().replace("_", " ")
			v.add_child(UI.note("%s: %s" % [parts[0].capitalize(), nm3]))


func _timeline(content: VBoxContainer) -> void:
	var hist: Array = run.get("history", [])
	if hist.is_empty():
		return
	content.add_child(UI.section("Evolution timeline"))
	var card: Array = UI.card(true, 14, 4)
	content.add_child(card[0])
	var shown: int = 0
	for e in hist:
		if not (e is Dictionary) or String(e.get("k", "")) == "offspring":
			continue
		card[1].add_child(UI.label(ReportImage.history_line(e), 22, UI.TEXT, true))
		shown += 1
		if shown >= 40:
			card[1].add_child(UI.note("... and more"))
			break
	if shown == 0:
		card[1].add_child(UI.note("Nothing notable happened."))


func _ranking(content: VBoxContainer) -> void:
	var rows: Array = results_d.get("rows", [])
	if rows.size() < 2:
		return
	content.add_child(UI.section("Ranking"))
	for r in rows:
		var card: Array = UI.card(false, 10, 2)
		content.add_child(card[0])
		var h: HBoxContainer = UI.hbox(10)
		card[1].add_child(h)
		var pl: Label = UI.label("#%d" % int(r.get("placement", 0)), 26, UI.ACCENT2)
		pl.custom_minimum_size = Vector2(64, 0)
		h.add_child(pl)
		var v: VBoxContainer = UI.vbox(0)
		h.add_child(v)
		var nm: Label = UI.label(String(r.get("name", "?")) + (" (bot)" if bool(r.get("bot", false)) else ""), 24, UI.TEXT)
		nm.clip_text = true
		v.add_child(nm)
		v.add_child(UI.label("%d kills, %d cells" % [int(r.get("kills", 0)), int(r.get("max_cells", 1))], 20, UI.DIM))
		h.add_child(UI.label(UI.num(r.get("score", 0)), 26, UI.TEXT))


func _actions(content: VBoxContainer) -> void:
	content.add_child(UI.spacer(4))
	content.add_child(UI.button("Play again", play_again, "primary", "play"))
	var code: String = String(run.get("genome", ""))
	if code != "":
		_save_btn = UI.button("Save genome to library", save_genome, "secondary", "helix")
		content.add_child(_save_btn)
		var row := AutoGrid.new(240.0, 2, 8)
		content.add_child(row)
		row.add_child(UI.button("Share genome", share_genome, "secondary", "share"))
		row.add_child(UI.button("Copy code", func() -> void:
			Platform.copy(code)
			app.toast("Genome code copied", "good"), "secondary", "copy"))
	if replay_file != "":
		content.add_child(UI.button("Watch replay", watch_replay, "secondary", "play"))
	_report_btn = UI.button("Export evolution report image", export_report, "secondary", "download")
	content.add_child(_report_btn)
	content.add_child(UI.button("Share summary", share_summary, "secondary", "share"))
	content.add_child(UI.button("Menu", func() -> void: app.show_menu(), "ghost", "back"))


func play_again() -> void:
	var kind: String = String(info.get("kind", run.get("mode", "solo")))
	match kind:
		"daily":
			app.start_daily(String(info.get("challenge", {}).get("date", "")))
		"practice":
			app.start_practice()
		"sandbox":
			app.start_sandbox(null)
		"online":
			app.show_menu()
			if app.open("online", {"mode": String(run.get("mode", "deathmatch"))}) == null:
				app.toast("Not available in this build", "neutral")
		_:
			app.start_solo({"difficulty": String(run.get("difficulty", Settings.value("difficulty"))), "permadeath": bool(run.get("permadeath", Settings.value("permadeath"))), "slot": String(info.get("slot", "slot1"))})


func save_genome() -> bool:
	var err: String = Profile.save_genome(String(run.get("genome", "")), String(run.get("species", "")))
	if err != "":
		app.toast(err, "bad")
		return false
	genome_saved = true
	app.toast("Saved to your genome library", "good")
	if _save_btn != null:
		_save_btn.disabled = true
		_save_btn.text = "Saved to library"
	return true


func share_genome() -> void:
	var code: String = String(run.get("genome", ""))
	var how: String = Platform.share("My ORIGIN organism", "%s - genome code %s" % [String(run.get("species", "")), code], Platform.link("genome", code))
	app.toast("Genome shared" if how == "shared" else "Link and code copied", "good")


func share_summary() -> void:
	var text: String = "I reached stage %d as %s in ORIGIN with %s points." % [int(run.get("max_stage", 1)), String(run.get("species", "an organism")), UI.num(run.get("score", 0))]
	var how: String = Platform.share("ORIGIN", text, Platform.link("genome", String(run.get("genome", ""))) if String(run.get("genome", "")) != "" else "")
	app.toast("Shared" if how == "shared" else "Copied to the clipboard", "good")


func watch_replay() -> void:
	var bytes: PackedByteArray = Store.read_bytes(replay_file)
	if bytes.is_empty():
		app.toast("The replay file could not be found", "bad")
		return
	app.watch_replay(bytes)


func export_report() -> void:
	if _report_btn != null:
		_report_btn.disabled = true
	var png: PackedByteArray = await ReportImage.render(self, run)
	if _report_btn != null and is_instance_valid(_report_btn):
		_report_btn.disabled = false
	if png.is_empty():
		app.toast("The report image could not be created on this device", "bad")
		return
	last_report_bytes = png
	var where: String = Platform.download("origin-report.png", png, "image/png")
	app.toast(where if where != "" else "Export failed", "good" if where != "" else "bad")
