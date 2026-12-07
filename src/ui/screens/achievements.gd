extends Screen
## All achievements with progress; hidden ones stay secret until unlocked.

var _filter: String = "all"
var _list: VBoxContainer
var _summary: Label


func _init() -> void:
	heading = "Achievements"


func build() -> void:
	var content: VBoxContainer = UI.body_scroll(body)
	_summary = UI.label("", 26, UI.ACCENT2, true)
	content.add_child(_summary)
	content.add_child(UI.tabs([["all", "All"], ["unlocked", "Unlocked"], ["locked", "Locked"]], _filter, func(v: Variant) -> void:
		_filter = String(v)
		_fill()))
	_list = UI.vbox(10)
	content.add_child(_list)
	_fill()


func _fill() -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	var total: int = Content.achievements.size()
	var done: int = 0
	for a in Content.achievements:
		if Profile.has_achievement(String(a["id"])):
			done += 1
	_summary.text = "%d of %d unlocked (%d%%)" % [done, total, int(round(100.0 * done / maxf(total, 1)))]
	var shown: int = 0
	for a in Content.achievements:
		var unlocked: bool = Profile.has_achievement(String(a["id"]))
		if (_filter == "unlocked" and not unlocked) or (_filter == "locked" and unlocked):
			continue
		_list.add_child(_entry(a, unlocked))
		shown += 1
	if shown == 0:
		_list.add_child(UI.note("Nothing here yet."))


func _reward_name(id: String) -> String:
	for c in Content.cosmetics:
		if c["id"] == id:
			return String(c["name"])
	return ""


func _entry(a: Dictionary, unlocked: bool) -> Control:
	var hidden: bool = bool(a.get("hidden", false)) and not unlocked
	var p: Array = UI.card(not unlocked, 14, 6)
	var h: HBoxContainer = UI.hbox(12)
	p[1].add_child(h)
	h.add_child(UI.icon("lock" if hidden else ("trophy" if unlocked else "star"), 48.0, UI.ACCENT2 if unlocked else UI.DIM))
	var v: VBoxContainer = UI.vbox(4)
	h.add_child(v)
	v.add_child(UI.label("Hidden" if hidden else String(a["name"]), 26, UI.TEXT if not hidden else UI.DIM, true))
	v.add_child(UI.note("Keep playing to discover this achievement." if hidden else String(a["desc"])))
	if not hidden:
		var reward: String = _reward_name(String(a.get("reward", "")))
		var line: String = "%d XP" % int(a.get("xp", 0))
		if reward != "":
			line += "  |  Reward: %s" % reward
		v.add_child(UI.label(line, 20, UI.ACCENT2 if unlocked else UI.DIM, true))
		var pr: Array = Profile.achievement_progress(String(a["id"]))
		var frac: float = float(pr[0]) / maxf(float(pr[1]), 1.0)
		v.add_child(UI.bar(frac, UI.GOOD if unlocked else UI.ACCENT, 12.0))
		if not unlocked:
			v.add_child(UI.label("%s / %s" % [UI.num(pr[0]), UI.num(pr[1])], 20, UI.DIM))
		else:
			var at: int = int(Profile.data["achievements"].get(String(a["id"]), 0))
			v.add_child(UI.label("Unlocked %s" % UI.date_text(at), 20, UI.GOOD))
	return p[0]
