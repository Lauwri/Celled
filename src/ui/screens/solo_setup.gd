extends Screen
## New solo world: difficulty, permadeath, optional seed and optional lineage to continue.

const SLOT: String = "slot1"
const DIFFICULTY_TEXT: Dictionary = {
	"calm": "Fewer and slower predators, gentler events. A good place to learn.",
	"normal": "The intended balance of hunters, prey and world events.",
	"savage": "More aggressive predators with better aim and harsher events.",
}

var _difficulty: String = "normal"
var _permadeath: bool = false
var _lineage: int = -1                # index into Profile.genomes(), -1 = start fresh
var _seed_edit: LineEdit
var _diff_note: Label


func _init() -> void:
	heading = "New solo run"


func build() -> void:
	_difficulty = String(Settings.value("difficulty"))
	_permadeath = bool(Settings.value("permadeath"))
	var content: VBoxContainer = UI.body_scroll(body)

	content.add_child(UI.section("Difficulty"))
	var opts: Array = []
	var ids: Array = Content.balance.get("difficulty", {}).keys()
	if ids.is_empty():
		ids = ["normal"]
	for did in ids:
		opts.append([String(did), String(did).capitalize()])
	if not ids.has(_difficulty):
		_difficulty = String(ids[0])
	content.add_child(UI.choice(opts, _difficulty, func(v: Variant) -> void:
		_difficulty = String(v)
		Settings.set_value("difficulty", _difficulty)
		_refresh_note()))
	_diff_note = UI.note("")
	content.add_child(_diff_note)
	_refresh_note()

	content.add_child(UI.section("Permadeath"))
	content.add_child(UI.toggle("Permadeath", _permadeath, func(on: bool) -> void:
		_permadeath = on
		Settings.set_value("permadeath", on)))
	content.add_child(UI.note("When on, losing your last cell ends the run for good. When off, you respawn as a spore and keep going."))

	content.add_child(UI.section("World seed"))
	_seed_edit = UI.line_edit("", "Random", 24)
	content.add_child(_seed_edit)
	content.add_child(UI.note("Optional. The same seed builds the same world. Numbers or words both work."))

	var genomes: Array = Profile.genomes()
	if not genomes.is_empty():
		content.add_child(UI.section("Continue a lineage"))
		content.add_child(UI.note("Start as a spore carrying a genome from your library."))
		var group := ButtonGroup.new()
		content.add_child(_lineage_card(-1, group, "Start fresh", "A new primitive organism.", null))
		for i in genomes.size():
			var e: Dictionary = genomes[i]
			var g: Genome = OrganismPortrait.genome_from_code(String(e.get("code", "")))
			if g == null:
				continue
			var label: String = String(e.get("label", ""))
			var sp: String = String(e.get("species", g.species_name()))
			content.add_child(_lineage_card(i, group, label if label != "" else sp, "%s - %d cells" % [sp, int(e.get("cells", g.cells.size()))], g))

	content.add_child(UI.spacer(6))
	if app.has_save(SLOT):
		var p: Array = UI.card(true, 12)
		var h: HBoxContainer = UI.hbox(10)
		h.add_child(UI.icon("warning", 32.0, UI.ACCENT2))
		h.add_child(UI.note("A saved world already exists. Starting a new run replaces it.", UI.ACCENT2))
		p[1].add_child(h)
		content.add_child(p[0])
	content.add_child(UI.button("Start", _on_start, "primary", "play"))


func _refresh_note() -> void:
	_diff_note.text = String(DIFFICULTY_TEXT.get(_difficulty, "Custom difficulty."))


func _lineage_card(index: int, group: ButtonGroup, title: String, sub: String, g: Genome) -> Button:
	var tc: Array = UI.tap_card(100, func() -> void: _lineage = index, true)
	var b: Button = tc[0]
	b.button_group = group
	b.button_pressed = index == _lineage
	var h: HBoxContainer = tc[1]
	var pt := OrganismPortrait.new(g, 76.0)
	h.add_child(pt)
	var v: VBoxContainer = UI.vbox(2)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(v)
	var t: Label = UI.label(title, 24, UI.TEXT)
	t.clip_text = true
	v.add_child(t)
	var s: Label = UI.label(sub, 20, UI.DIM)
	s.clip_text = true
	v.add_child(s)
	return b


## Seed text to an int: digits are used as they are, words are hashed.
static func seed_from_text(text: String) -> int:
	var t: String = text.strip_edges()
	if t == "":
		return randi()
	if t.is_valid_int() and t.length() < 15:
		return absi(int(t))
	return Daily.fnv32(t)


func _on_start() -> void:
	if app.has_save(SLOT):
		app.confirm("Starting a new run replaces the saved world in this slot. Continue?", _launch, "Replace save", "Cancel", true)
	else:
		_launch()


func _launch() -> void:
	var o: Dictionary = {"difficulty": _difficulty, "permadeath": _permadeath, "seed": seed_from_text(_seed_edit.text), "slot": SLOT}
	var genomes: Array = Profile.genomes()
	if _lineage >= 0 and _lineage < genomes.size():
		var g: Genome = OrganismPortrait.genome_from_code(String(genomes[_lineage].get("code", "")))
		if g != null:
			o["genome"] = g
	app.start_solo(o)
