extends Screen
## Saved genomes: try them, start a lineage from them, share, export, rename, delete, and import
## new ones from a code, a file or a link. Every import shows a preview before anything is saved.

const MAX_FILE_BYTES: int = 4096
const MAX_CODE_CHARS: int = 1000

var _list: VBoxContainer
var _code_edit: LineEdit
var _preview_box: VBoxContainer
var _expanded: int = -1
var _renaming: int = -1
var _pending_code: String = ""


func _init() -> void:
	heading = "Genome library"


func build() -> void:
	var sc: Array = UI.scroll()
	body.add_child(sc[0])
	var col: VBoxContainer = sc[1]
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(Bio.section("Import a genome"))
	_code_edit = UI.line_edit("", "Paste a genome code (OG1-...)", MAX_CODE_CHARS + 200)
	col.add_child(_code_edit)
	var r: HBoxContainer = UI.hbox(8)
	col.add_child(r)
	var imp: Button = UI.button("Preview", func() -> void: _preview_text(_code_edit.text), "primary", "download")
	imp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_child(imp)
	var file: Button = UI.button("From file", func() -> void: _pick_file(), "secondary", "upload")
	file.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_child(file)
	_code_edit.text_submitted.connect(func(t: String) -> void: _preview_text(t))
	_preview_box = UI.vbox(10)
	col.add_child(_preview_box)
	col.add_child(Bio.section("Your genomes"))
	_list = UI.vbox(12)
	col.add_child(_list)
	_rebuild_list()
	var imp_arg: String = String(args.get("import", ""))
	if imp_arg != "":
		_code_edit.text = imp_arg
		_preview_text(imp_arg)


# ---------------------------------------------------------------- import

func _pick_file() -> void:
	Platform.pick_file(self, ".txt,.origin-genome,.genome", func(fname: String, data: PackedByteArray) -> void:
		if fname == "":
			return
		import_bytes(data))


## Validates the contents of a chosen file and shows the preview. Public so tests can drive it.
func import_bytes(data: PackedByteArray) -> void:
	if data.is_empty():
		_show_error("The file is empty or could not be read.")
		return
	if data.size() > MAX_FILE_BYTES:
		_show_error("That file is too large to be a genome code.")
		return
	for b in data:
		if b == 0 or (b < 32 and b != 9 and b != 10 and b != 13):
			_show_error("That file is not a text genome code.")
			return
	_preview_text(data.get_string_from_utf8())


func _preview_text(raw: String) -> void:
	_clear_preview()
	var code: String = raw.strip_edges()
	if code == "":
		_show_error("Enter or paste a genome code first.")
		return
	if code.length() > MAX_CODE_CHARS:
		_show_error("That code is too long to be a genome code.")
		return
	var r: Dictionary = Genome.decode(code)
	if not bool(r.get("ok", false)):
		_show_error("This is not a valid genome: %s." % String(r.get("error", "unknown problem")))
		return
	var g: Genome = r["genome"]
	_pending_code = g.encode()
	_show_preview(g)


func _clear_preview() -> void:
	_pending_code = ""
	for c in _preview_box.get_children():
		_preview_box.remove_child(c)
		c.queue_free()


func _show_error(text: String) -> void:
	_clear_preview()
	var p: PanelContainer = UI.panel(true, 14)
	p.add_theme_stylebox_override("panel", UI.box(Color(UI.DANGER.r, UI.DANGER.g, UI.DANGER.b, 0.12), 16, UI.DANGER, 2, 14))
	var h: HBoxContainer = UI.hbox(10)
	p.add_child(h)
	h.add_child(UI.icon("warning", 36.0, UI.DANGER))
	h.add_child(UI.label(text, 22, UI.TEXT, true))
	_preview_box.add_child(p)


func _show_preview(g: Genome) -> void:
	var p: PanelContainer = UI.panel(false, 16)
	_preview_box.add_child(p)
	var v: VBoxContainer = UI.vbox(10)
	p.add_child(v)
	var top: HBoxContainer = UI.hbox(14)
	v.add_child(top)
	var por := BioPortrait.new(120.0)
	por.genome = g
	top.add_child(por)
	var info: VBoxContainer = UI.vbox(4)
	top.add_child(info)
	info.add_child(UI.label(g.species_name(), 28, UI.TEXT, true))
	info.add_child(UI.label("%d cells, %d mutations" % [g.cells.size(), g.mutations.size()], 22, UI.DIM))
	var ok_row: HBoxContainer = UI.hbox(8)
	info.add_child(ok_row)
	var strict: String = g.validate(true)
	ok_row.add_child(UI.icon("check" if strict == "" else "warning", 28.0, UI.GOOD if strict == "" else UI.ACCENT2))
	ok_row.add_child(UI.label("Valid genome" if strict == "" else "Loads, but: %s" % strict, 20, UI.GOOD if strict == "" else UI.ACCENT2, true))
	var counts: Dictionary = Bio.cell_counts(g)
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 8)
	flow.add_theme_constant_override("v_separation", 8)
	v.add_child(flow)
	for t in Content.cell_ids:
		if counts.has(t):
			flow.add_child(Bio.chip("%s x%d" % [Bio.cell_name(t), counts[t]], t, OrganismDraw.type_color(t)))
	if not g.mutations.is_empty():
		var names: Array[String] = []
		for m in g.mutations:
			names.append(Bio.mutation_name(String(m)))
		v.add_child(UI.label("Mutations: " + ", ".join(PackedStringArray(names)), 20, UI.DIM, true))
	var name_edit: LineEdit = UI.line_edit(g.species_name(), "Name", 24)
	name_edit.name = "NameEdit"
	v.add_child(name_edit)
	var row: HBoxContainer = UI.hbox(8)
	v.add_child(row)
	var save: Button = UI.button("Save to library", func() -> void: _save_pending(name_edit.text), "primary", "save")
	save.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(save)
	var sb: Button = UI.button("Try", func() -> void: app.start_sandbox(g), "secondary", "sandbox")
	sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(sb)
	var cancel: Button = UI.button("Discard", func() -> void: _clear_preview(), "ghost")
	v.add_child(cancel)


func _save_pending(label: String) -> void:
	if _pending_code == "":
		return
	var r: String = Profile.save_genome(_pending_code, Bio.clean_text(label, 24))
	if r != "":
		app.toast(r, "bad")
		return
	app.toast("Saved to your library", "good")
	_clear_preview()
	_code_edit.text = ""
	_rebuild_list()


# ---------------------------------------------------------------- library

func _rebuild_list() -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	var items: Array = Profile.genomes()
	if items.is_empty():
		_list.add_child(Bio.empty_state("No saved genomes yet. Save one from the organism editor, or import a code above.", "helix"))
		return
	for i in items.size():
		_list.add_child(_entry(i, items[i]))


func _entry(i: int, e: Dictionary) -> Control:
	var code: String = String(e.get("code", ""))
	var dec: Dictionary = Genome.decode(code)
	var g: Genome = dec["genome"] if bool(dec.get("ok", false)) else null
	var p: PanelContainer = UI.panel(false, 14)
	var v: VBoxContainer = UI.vbox(10)
	p.add_child(v)
	var top: HBoxContainer = UI.hbox(12)
	v.add_child(top)
	var por := BioPortrait.new(96.0)
	por.genome = g
	top.add_child(por)
	var info: VBoxContainer = UI.vbox(2)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(info)
	info.add_child(UI.label(String(e.get("label", "Genome")), 26, UI.TEXT, true))
	info.add_child(UI.label(String(e.get("species", "")), 20, UI.ACCENT, true))
	info.add_child(UI.label("%d cells, %d mutations" % [int(e.get("cells", 0)), int(e.get("mutations", 0))], 20, UI.DIM))
	if g == null:
		info.add_child(UI.label("This genome can no longer be read.", 20, UI.DANGER, true))
	var main: HBoxContainer = UI.hbox(8)
	v.add_child(main)
	var sb: Button = UI.button("Sandbox", func() -> void: _sandbox(g), "primary", "sandbox")
	sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sb.disabled = g == null
	main.add_child(sb)
	var solo: Button = UI.button("Lineage", func() -> void: _solo(g), "secondary", "solo")
	solo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	solo.disabled = g == null
	main.add_child(solo)
	var more: Button = UI.button("More", func() -> void:
		_expanded = -1 if _expanded == i else i
		_renaming = -1
		_rebuild_list(), "ghost")
	more.custom_minimum_size = Vector2(110, 68)
	main.add_child(more)
	if _expanded == i:
		if _renaming == i:
			var ed: LineEdit = UI.line_edit(String(e.get("label", "")), "Name", 24)
			v.add_child(ed)
			var rr: HBoxContainer = UI.hbox(8)
			v.add_child(rr)
			var ok: Button = UI.button("Rename", func() -> void: _rename(i, ed.text), "primary")
			ok.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			rr.add_child(ok)
			var no: Button = UI.button("Cancel", func() -> void:
				_renaming = -1
				_rebuild_list(), "secondary")
			no.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			rr.add_child(no)
		else:
			var flow := HFlowContainer.new()
			flow.add_theme_constant_override("h_separation", 8)
			flow.add_theme_constant_override("v_separation", 8)
			v.add_child(flow)
			var acts: Array = [
				["Copy code", "copy", func() -> void:
					Platform.copy(code)
					app.toast("Genome code copied", "good"), "secondary"],
				["Share link", "share", func() -> void:
					var how: String = Platform.share("ORIGIN genome", String(e.get("species", "")), Platform.link("genome", code))
					app.toast("Link shared" if how == "shared" else "Link copied", "good"), "secondary"],
				["Export file", "download", func() -> void: _export(e), "secondary"],
				["Rename", "settings", func() -> void:
					_renaming = i
					_rebuild_list(), "secondary"],
				["Delete", "trash", func() -> void: _delete(i, e), "danger"],
			]
			for a in acts:
				var b: Button = UI.button(String(a[0]), a[2], String(a[3]), String(a[1]))
				b.custom_minimum_size = Vector2(200, 68)
				flow.add_child(b)
	return p


func _sandbox(g: Genome) -> void:
	if g != null:
		app.start_sandbox(g)


func _solo(g: Genome) -> void:
	if g == null:
		return
	app.confirm("Start a new solo world as this organism? An unfinished solo world in the same slot is replaced.", func() -> void: app.start_solo({"genome": g}), "Start", "Cancel")


func _export(e: Dictionary) -> void:
	var label: String = Bio.clean_text(String(e.get("label", "genome")), 24)
	if label == "":
		label = "genome"
	var where: String = Platform.download("%s.origin-genome.txt" % label, String(e.get("code", "")).to_utf8_buffer(), "text/plain")
	if where == "":
		app.toast("The file could not be saved.", "bad")
	else:
		app.toast(where, "good")


func _rename(i: int, label: String) -> void:
	var clean: String = Bio.clean_text(label, 24)
	if clean == "" or i < 0 or i >= Profile.data["genomes"].size():
		app.toast("Enter a name.", "bad")
		return
	Profile.data["genomes"][i]["label"] = clean
	Profile.save()
	_renaming = -1
	_rebuild_list()


func _delete(i: int, e: Dictionary) -> void:
	app.confirm("Delete \"%s\" from your library?" % String(e.get("label", "genome")), func() -> void:
		Profile.delete_genome(i)
		_expanded = -1
		_rebuild_list(), "Delete", "Keep", true)
