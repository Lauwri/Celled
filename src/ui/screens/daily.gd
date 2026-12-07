extends Screen
## Daily challenge: same seed and rules for everyone on a given UTC date.

var date: String = ""


func _init() -> void:
	heading = "Daily challenge"


## Accepts "YYYY-MM-DD" or "daily-YYYY-MM-DD"; returns "" when not a valid date.
static func parse_date(raw: String) -> String:
	var d: String = raw.strip_edges().trim_prefix("daily-")
	return d if Daily.valid_date(d) else ""


func build() -> void:
	date = Daily.today()
	var raw: String = String(args.get("id", ""))
	if raw != "":
		var parsed: String = parse_date(raw)
		if parsed == "":
			app.toast("That challenge link is not valid. Showing today's challenge.", "bad")
		else:
			date = parsed
	var ch: Dictionary = Daily.for_date(date)
	var content: VBoxContainer = UI.body_scroll(body)
	if ch.is_empty():
		content.add_child(UI.note("No challenge is available."))
		return
	var card: Array = UI.card(false, 18, 8)
	content.add_child(card[0])
	var v: VBoxContainer = card[1]
	v.add_child(UI.label(String(ch["name"]), 34, UI.TEXT, true))
	v.add_child(UI.label(date + ("  (today)" if date == Daily.today() else ""), 22, UI.ACCENT2))
	v.add_child(UI.label(String(ch["desc"]), 24, UI.TEXT, true))
	v.add_child(UI.row("Difficulty", String(ch["difficulty"]).capitalize()))
	var biome: String = String(ch["start_biome"])
	if Content.biomes.has(biome):
		biome = String(Content.biomes[biome].get("name", biome))
	v.add_child(UI.row("Start biome", biome))
	v.add_child(UI.row("Time limit", UI.mmss(float(ch["time_limit"]))))
	var muts: Array = []
	for m in ch["start_mutations"]:
		muts.append(String(Content.mutations.get(m, {}).get("name", m)))
	v.add_child(UI.row("Starting mutations", ", ".join(muts) if not muts.is_empty() else "None"))
	var best: int = Profile.challenge_best(date)
	v.add_child(UI.row("Your best", UI.num(best) if best > 0 else "Not played", UI.ACCENT2))
	content.add_child(UI.button("Start challenge", func() -> void: app.start_daily(date), "primary", "play"))
	var link: String = Platform.link("challenge", date)
	var share_row := AutoGrid.new(240.0, 2, 8)
	content.add_child(share_row)
	share_row.add_child(UI.button("Share link", func() -> void:
		var how: String = Platform.share("ORIGIN daily challenge", "Try the ORIGIN challenge for %s: %s" % [date, String(ch["name"])], link)
		app.toast("Link shared" if how == "shared" else "Link copied", "good"), "secondary", "share"))
	share_row.add_child(UI.button("Copy link", func() -> void:
		Platform.copy(link)
		app.toast("Link copied", "good"), "secondary", "copy"))
	if link != "":
		content.add_child(UI.note(link))
	content.add_child(UI.section("Recent challenges"))
	var hist: Array = Profile.challenge_history()
	if hist.is_empty():
		content.add_child(UI.note("No attempts yet."))
	for i in mini(hist.size(), 8):
		var e: Dictionary = hist[i]
		content.add_child(UI.row(String(e["date"]), "best %s (%d runs)" % [UI.num(e.get("best", 0)), int(e.get("runs", 0))]))
