class_name ReportImage
extends RefCounted
## Builds the shareable "evolution report" picture of a finished run as a Control tree inside a
## SubViewport and returns it as PNG bytes. Needs a real renderer (empty bytes on the dummy renderer).

const SIZE: Vector2i = Vector2i(1080, 1350)


## Readable name of a mutation / cell id.
static func mutation_name(id: String) -> String:
	if Content.mutations.has(id):
		return String(Content.mutations[id].get("name", id))
	if Content.cells.has(id):
		return String(Content.cells[id].get("name", id))
	return id.capitalize().replace("_", " ")


## One readable line for a history entry {t, k, id}.
static func history_line(e: Dictionary) -> String:
	var id: String = String(e.get("id", ""))
	var what: String
	match String(e.get("k", "")):
		"mutation":
			what = "Mutation: %s" % mutation_name(id)
		"cell":
			what = "New cell type: %s" % mutation_name(id)
		"convert":
			what = "Cell became %s" % mutation_name(id)
		"promote":
			what = "A new core took over"
		"offspring":
			what = "Offspring born"
		"infection":
			what = "Infected: %s" % String(Content.viruses.get(id, {}).get("name", id.capitalize()))
		"side_effect":
			what = "Side effect: %s" % id.capitalize().replace("_", " ")
		"respawn":
			what = "Respawned as a spore"
		_:
			what = String(e.get("k", "event")).capitalize()
	return "%s  %s" % [UI.mmss(float(e.get("t", 0.0))), what]


static func _col(params: Dictionary, key: String, fallback: Color) -> Color:
	var v: Variant = params.get(key, null)
	if v is String and Color.html_is_valid(v):
		return Color(String(v))
	return fallback


## Control tree for the report. `run` is a run summary (GameMode.run_summary shape).
static func build_tree(run: Dictionary, date_text: String = "") -> Control:
	var theme_p: Dictionary = Profile.equipped_params("report_theme")
	var top: Color = _col(theme_p, "bg_top", Color("06182a"))
	var bottom: Color = _col(theme_p, "bg_bottom", Color("020a14"))
	var accent: Color = _col(theme_p, "accent", Color("5ab8ff"))
	var text: Color = _col(theme_p, "text", Color("dff4ff"))
	var dim: Color = text.lerp(bottom, 0.45)

	var root := Control.new()
	root.theme = UI.theme()
	root.custom_minimum_size = Vector2(SIZE)
	root.size = Vector2(SIZE)
	var grad := Gradient.new()
	grad.colors = PackedColorArray([top, bottom])
	var gt := GradientTexture2D.new()
	gt.gradient = grad
	gt.fill_from = Vector2(0, 0)
	gt.fill_to = Vector2(0, 1)
	gt.width = 8
	gt.height = 256
	var bg := TextureRect.new()
	bg.texture = gt
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_SCALE
	bg.size = Vector2(SIZE)
	root.add_child(bg)

	var m := MarginContainer.new()
	m.size = Vector2(SIZE)
	for side in ["left", "right"]:
		m.add_theme_constant_override("margin_" + side, 72)
	m.add_theme_constant_override("margin_top", 60)
	m.add_theme_constant_override("margin_bottom", 48)
	root.add_child(m)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	m.add_child(v)

	var head: Label = UI.label("EVOLUTION REPORT", 38, accent)
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(head)
	var genome: Genome = OrganismPortrait.genome_from_code(String(run.get("genome", "")))
	var pt := OrganismPortrait.new(genome, 340.0)
	pt.framed = false
	pt.look = OrganismPortrait.equipped_look()
	pt.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(pt)
	var species: Label = UI.label(String(run.get("species", "Unknown organism")), 60, text)
	species.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	species.clip_text = true
	v.add_child(species)
	var sub: Label = UI.label("%s - %s" % [String(run.get("mode", "solo")).capitalize(), String(run.get("outcome", "")).capitalize()], 32, accent)
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(sub)

	var stats := GridContainer.new()
	stats.columns = 3
	stats.add_theme_constant_override("h_separation", 24)
	stats.add_theme_constant_override("v_separation", 8)
	v.add_child(stats)
	var kills: int = int(run.get("kills", float(run.get("counters", {}).get("kills", 0))))
	var items: Array = [
		["Score", UI.num(run.get("score", 0))], ["Time alive", UI.mmss(float(run.get("time_alive", 0)))], ["Stage", str(int(run.get("max_stage", 1)))],
		["Cells", str(int(run.get("max_cells", 1)))], ["Kills", str(kills)], ["Mutations", str((run.get("mutations", []) as Array).size())],
	]
	for it in items:
		var cell := VBoxContainer.new()
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var val: Label = UI.label(String(it[1]), 44, text)
		val.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var cap: Label = UI.label(String(it[0]), 26, dim)
		cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		cell.add_child(val)
		cell.add_child(cap)
		stats.add_child(cell)

	var muts: Array = run.get("mutations", [])
	if not muts.is_empty():
		v.add_child(UI.label("Mutations", 30, accent))
		var names: Array = []
		for i in mini(muts.size(), 12):
			names.append(mutation_name(String(muts[i])))
		var more: String = "" if muts.size() <= 12 else "  +%d more" % (muts.size() - 12)
		v.add_child(UI.label(", ".join(names) + more, 26, text, true))

	var hist: Array = run.get("history", [])
	var keyed: Array = []
	for e in hist:
		if e is Dictionary and String(e.get("k", "")) in ["mutation", "cell", "convert", "promote", "infection"]:
			keyed.append(e)
	if not keyed.is_empty():
		v.add_child(UI.label("Timeline", 30, accent))
		var start: int = maxi(keyed.size() - 7, 0)
		for i in range(start, keyed.size()):
			v.add_child(UI.label(history_line(keyed[i]), 26, text))
	var filler := Control.new()
	filler.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(filler)
	var foot := HBoxContainer.new()
	v.add_child(foot)
	var d: Label = UI.label(date_text if date_text != "" else String(run.get("date", Daily.today())), 26, dim)
	d.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot.add_child(d)
	foot.add_child(UI.label("ORIGIN", 36, accent))
	return root


## Renders the report and returns PNG bytes (empty when no renderer is available).
static func render(host: Node, run: Dictionary, date_text: String = "") -> PackedByteArray:
	var vp := SubViewport.new()
	vp.size = SIZE
	vp.transparent_bg = false
	vp.disable_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.add_child(build_tree(run, date_text))
	host.add_child(vp)
	await host.get_tree().process_frame
	await host.get_tree().process_frame
	if DisplayServer.get_name() == "headless":
		vp.queue_free()   # no renderer: nothing is ever drawn, and waiting for a drawn frame would never return
		return PackedByteArray()
	await RenderingServer.frame_post_draw
	var img: Image = vp.get_texture().get_image() if vp.get_texture() != null else null
	vp.queue_free()
	if img == null or img.is_empty():
		return PackedByteArray()
	return img.save_png_to_buffer()
