extends Screen
## Organism editor and growth screen (in-game). Uses the Session API for every change and reads
## the organism read-only, so it works the same for local and network sessions.

const STAT_ROWS: Array = [
	["speed", "Speed", 1, ""], ["turn_f", "Turning", 1, ""], ["armor", "Armour", 100, "%"], ["sense_f", "Sense range", 0, ""],
	["regen", "Regeneration", 2, " hp/s"], ["upkeep", "Energy upkeep", 2, "/s"], ["photo", "Light energy", 2, "/s"],
	["digest", "Digestion", 100, "%"], ["energy_cap", "Energy capacity", 0, ""], ["biomass_cap", "Biomass capacity", 0, ""],
	["toxin_res", "Toxin resistance", 100, "%"], ["immunity", "Immunity", 100, "%"], ["heat_tol", "Heat tolerance", 100, "%"],
	["thorns", "Thorns", 1, ""], ["poison", "Poison", 1, ""], ["bite", "Bite damage", 0, ""], ["cell_contact", "Contact damage", 1, ""],
	["mass", "Mass", 1, ""], ["power", "Power rating", 1, ""],
]

var view: BioHexView
var _root: BoxContainer
var _left: VBoxContainer
var _right_scroll: ScrollContainer
var _right: VBoxContainer
var _cells_label: Label
var _bio_bar: ProgressBar
var _en_bar: ProgressBar
var _bio_label: Label
var _en_label: Label
var _sel_label: Label
var _hint: Label
var _palette: GridContainer
var _tiles: Dictionary = {}
var _group: ButtonGroup
var _type: String = ""
var _grow_btn: Button
var _auto_btn: Button
var _conv_btn: Button
var _prune_btn: Button
var _repro_btn: Button
var _ab_box: VBoxContainer
var _stats_box: VBoxContainer
var _species_label: Label
var _t: float = 0.0
var _had_org: bool = false
var _org_id: int = -1
var _sig_ab: String = ""
var _sig_stats: String = ""
var _pal_cols: int = 0
var _portrait: bool = true
var _msg: Label


func _init() -> void:
	heading = "Organism"
	show_back = true
	dim_background = true


func _session() -> Session:
	return app.game.session if app != null and app.game != null else null


func _me() -> Organism:
	var s: Session = _session()
	return s.me() if s != null else null


func build() -> void:
	if _session() == null or _me() == null:
		body.add_child(Bio.empty_state("There is no organism to edit right now. Start or resume a game first.", "core"))
		return
	_had_org = true
	_org_id = _me().id
	_left = UI.vbox(8)
	_left.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var info: HBoxContainer = UI.hbox(12)
	_left.add_child(info)
	_cells_label = UI.label("", 22, UI.TEXT)
	_cells_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cells_label.clip_text = true
	info.add_child(_cells_label)
	var bars: GridContainer = UI.grid(3, 8)
	_left.add_child(bars)
	bars.add_child(UI.icon("biomass", 28.0, UI.ACCENT2))
	_bio_bar = UI.bar(0.0, UI.ACCENT2, 16.0)
	_bio_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bars.add_child(_bio_bar)
	_bio_label = UI.label("", 20, UI.DIM)
	_bio_label.custom_minimum_size = Vector2(120, 0)
	bars.add_child(_bio_label)
	bars.add_child(UI.icon("energy", 28.0, UI.ACCENT))
	_en_bar = UI.bar(0.0, UI.ACCENT, 16.0)
	_en_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bars.add_child(_en_bar)
	_en_label = UI.label("", 20, UI.DIM)
	_en_label.custom_minimum_size = Vector2(120, 0)
	bars.add_child(_en_label)
	view = BioHexView.new()
	view.custom_minimum_size = Vector2(0, 230)
	view.size_flags_stretch_ratio = 1.0
	view.picked.connect(_on_picked)
	_left.add_child(view)
	_sel_label = UI.label("", 20, UI.DIM, true)
	_left.add_child(_sel_label)

	_right_scroll = ScrollContainer.new()
	_right_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_right_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_right_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_right = UI.vbox(12)
	_right_scroll.add_child(_right)
	_build_controls()
	_right_scroll.resized.connect(_fit_palette)
	_arrange()
	_refresh()


func _layout() -> void:
	super._layout()
	if _left != null and is_inside_tree():
		_arrange()
		call_deferred("_fit_palette")


func _arrange() -> void:
	var vis: Vector2 = get_viewport().get_visible_rect().size
	var portrait: bool = vis.y >= vis.x * 0.9 or vis.x < 760.0
	if _root != null and portrait == _portrait:
		return
	_portrait = portrait
	if _root != null:
		_root.remove_child(_left)
		_root.remove_child(_right_scroll)
		body.remove_child(_root)
		_root.queue_free()
	_root = VBoxContainer.new() if portrait else HBoxContainer.new()
	_root.add_theme_constant_override("separation", 12)
	_root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(_root)
	_root.add_child(_left)
	_root.add_child(_right_scroll)
	_left.size_flags_stretch_ratio = 2.0 if portrait else 1.0
	_right_scroll.size_flags_stretch_ratio = 3.0 if portrait else 1.0
	_left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_right_scroll.custom_minimum_size = Vector2(0, 0)


func _fit_palette() -> void:
	if _palette == null or _right_scroll == null:
		return
	var avail: float = _right_scroll.size.x - 24.0
	if avail <= 0.0:
		return
	var cols: int = clampi(int(avail / 200.0), 1, 3)
	if cols != _pal_cols:
		_pal_cols = cols
		_palette.columns = cols


func _build_controls() -> void:
	_right.add_child(Bio.section("Cell types"))
	_palette = UI.grid(1, 8)
	_right.add_child(_palette)
	_group = ButtonGroup.new()
	_group.allow_unpress = true
	for tid in Content.cell_ids:
		var col: Color = OrganismDraw.type_color(tid)
		var tile: Button = Bio.tile(tid, Bio.cell_name(tid), "", col, 72.0)
		tile.button_group = _group
		var type_id: String = tid
		tile.toggled.connect(func(on: bool) -> void: _on_type(type_id, on))
		_palette.add_child(tile)
		_tiles[tid] = tile
	_fit_palette()
	_hint = UI.label("", 20, UI.DIM, true)
	_right.add_child(_hint)
	var r1: HBoxContainer = UI.hbox(8)
	_right.add_child(r1)
	_grow_btn = UI.button("Grow", func() -> void: _grow(false), "primary", "plus")
	_grow_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r1.add_child(_grow_btn)
	_auto_btn = UI.button("Auto grow", func() -> void: _grow(true), "secondary")
	_auto_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r1.add_child(_auto_btn)
	var r2: HBoxContainer = UI.hbox(8)
	_right.add_child(r2)
	_conv_btn = UI.button("Convert", func() -> void: _convert(), "secondary")
	_conv_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r2.add_child(_conv_btn)
	_prune_btn = UI.button("Prune", func() -> void: _prune(), "danger", "trash")
	_prune_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r2.add_child(_prune_btn)
	_msg = UI.label("", 20, UI.DANGER, true)
	_right.add_child(_msg)

	_right.add_child(Bio.section("Abilities"))
	_ab_box = UI.vbox(8)
	_right.add_child(_ab_box)
	_right.add_child(Bio.section("Stats"))
	var sp: PanelContainer = UI.panel(true, 14)
	_stats_box = UI.vbox(4)
	sp.add_child(_stats_box)
	_right.add_child(sp)
	_repro_btn = UI.button("Reproduce", func() -> void: _reproduce(), "secondary", "split")
	_right.add_child(_repro_btn)
	_right.add_child(Bio.section("Genome"))
	var gp: PanelContainer = UI.panel(true, 14)
	_right.add_child(gp)
	var gv: VBoxContainer = UI.vbox(8)
	gp.add_child(gv)
	_species_label = UI.label("", 24, UI.TEXT, true)
	gv.add_child(_species_label)
	var gr: HFlowContainer = HFlowContainer.new()
	gr.add_theme_constant_override("h_separation", 8)
	gr.add_theme_constant_override("v_separation", 8)
	gv.add_child(gr)
	for spec in [["Copy code", "copy", "_copy_code"], ["Share link", "share", "_share"], ["Save to library", "save", "_save_genome"]]:
		var b: Button = UI.button(String(spec[0]), Callable(self, String(spec[2])), "secondary", String(spec[1]))
		b.custom_minimum_size = Vector2(220, 68)
		b.add_theme_constant_override("icon_max_width", 0)
		gr.add_child(b)


func _process(delta: float) -> void:
	_t += delta
	if _t < 0.25:
		return
	_t = 0.0
	if _left != null:
		_refresh()


func _refresh() -> void:
	var o: Organism = _me()
	if o == null or not o.alive or o.id != _org_id:
		# the organism died (or a new one took its place): this editor no longer applies
		if _had_org and app != null and app.top_screen() == self:
			app.pop_screen()
		return
	view.set_org(o)
	var mx: int = Evolution.max_cells(o)
	_cells_label.text = "Cells %d / %d     Stage %d" % [o.cells.size(), mx, o.stage]
	var bcap: float = maxf(float(o.stats["biomass_cap"]), 1.0)
	var ecap: float = maxf(float(o.stats["energy_cap"]), 1.0)
	_bio_bar.value = clampf(o.biomass / bcap, 0.0, 1.0)
	_en_bar.value = clampf(o.energy / ecap, 0.0, 1.0)
	_bio_label.text = "%s / %s" % [Bio.num(o.biomass), Bio.num(bcap)]
	_en_label.text = "%s / %s" % [Bio.num(o.energy), Bio.num(ecap)]
	for tid in _tiles:
		var tile: Button = _tiles[tid]
		if Evolution.unlocked(o, tid):
			Bio.set_tile_sub(tile, "%s biomass" % Bio.num(Evolution.div_cost(o, tid)), UI.DIM)
			tile.modulate = Color.WHITE
		else:
			Bio.set_tile_sub(tile, "Locked", UI.ACCENT2)
			tile.modulate = Color(1, 1, 1, 0.6)
	_update_selection(o)
	_update_abilities(o)
	_update_stats(o)
	_species_label.text = o.genome.species_name()
	var rr: String = ""
	var s: Session = _session()
	if s != null and s.kind == "local" and s.sim != null:
		rr = s.sim.can_reproduce(o)
	_repro_btn.text = "Reproduce" if rr == "" else "Reproduce (%s)" % rr


func _on_type(tid: String, on: bool) -> void:
	_type = tid if on else ""
	var o: Organism = _me()
	if o != null:
		_update_selection(o)


func _on_picked(_h: Vector2i, _kind: String) -> void:
	var o: Organism = _me()
	if o != null:
		_update_selection(o)


func _sel_kind() -> String:
	if view == null or not view.has_selection:
		return "none"
	return view.kind_at(view.selection)


func _update_selection(o: Organism) -> void:
	var kind: String = _sel_kind()
	var txt: String = "Tap a cell or a dashed slot."
	var cell: Cell = o.cell_map.get(view.selection) if view.has_selection else null
	match kind:
		"cell":
			txt = "Selected: %s cell, health %d / %d" % [Bio.cell_name(cell.type), int(cell.hp), int(cell.max_hp)]
		"slot":
			txt = "Selected: free slot"
		"ghost":
			txt = "Selected: lost cell, it regrows as you feed"
	_sel_label.text = txt
	var can: String = Evolution.can_divide(o, _type) if _type != "" else ""
	var hint: String = ""
	if _type == "":
		hint = "Choose a cell type, then tap a free slot to grow it."
	else:
		if can != "":
			hint = can.substr(0, 1).to_upper() + can.substr(1) + "."
		else:
			hint = "%s costs %s biomass." % [Bio.cell_name(_type), Bio.num(Evolution.div_cost(o, _type))]
		if not Evolution.unlocked(o, _type):
			hint = "%s is locked. Needs: %s." % [Bio.cell_name(_type), Bio.requirement_text(_type)]
		elif kind == "cell" and cell != null and cell.type != _type:
			hint += " Convert costs about %s." % Bio.num(_convert_price(o, cell, _type))
	_hint.text = hint
	_hint.add_theme_color_override("font_color", UI.ACCENT2 if can != "" else UI.DIM)
	var slot_ok: bool = kind == "slot" or kind == "ghost"
	_grow_btn.disabled = _type == "" or not slot_ok
	_auto_btn.disabled = _type == ""
	_conv_btn.disabled = _type == "" or kind != "cell" or cell == null or cell.type == _type
	_prune_btn.disabled = not (kind == "cell" or kind == "ghost")


## Mirrors Evolution.convert's price rule for display only; the session decides.
func _convert_price(o: Organism, cell: Cell, type: String) -> float:
	var dc: float = Evolution.div_cost(o, type)
	return maxf(dc - cell.cost * 0.5, dc * 0.4)


func _result(r: String, ok_text: String) -> void:
	if r == "":
		_msg.text = ""
		app.toast(ok_text, "good")
	else:
		_msg.text = r
		app.toast(r, "bad")
	var o: Organism = _me()
	if o != null:
		view.set_org(o)
		_update_selection(o)


func _grow(auto: bool) -> void:
	var s: Session = _session()
	if s == null or _type == "":
		return
	if auto:
		_result(s.divide(_type, Vector2i.ZERO, true), "%s grown" % Bio.cell_name(_type))
	elif _sel_kind() in ["slot", "ghost"]:
		_result(s.divide(_type, view.selection, false), "%s grown" % Bio.cell_name(_type))
	else:
		_result("select a free slot first", "")


func _convert() -> void:
	var s: Session = _session()
	if s == null or _type == "" or _sel_kind() != "cell":
		return
	_result(s.edit("convert", view.selection, _type), "Converted to %s" % Bio.cell_name(_type))


func _prune() -> void:
	var s: Session = _session()
	var o: Organism = _me()
	var kind: String = _sel_kind()
	if s == null or o == null or not (kind == "cell" or kind == "ghost"):
		return
	var slot: Vector2i = view.selection
	var what: String = "this lost cell from the blueprint"
	var refund: String = ""
	if kind == "cell":
		var c: Cell = o.cell_map[slot]
		what = "this %s cell" % Bio.cell_name(c.type)
		refund = " You get back 35%% of its biomass (%s)." % Bio.num(c.cost * 0.35)
	app.confirm("Remove %s?%s" % [what, refund], func() -> void:
		var s2: Session = _session()
		if s2 != null:
			_result(s2.edit("prune", slot, ""), "Cell removed"), "Prune", "Keep", true)


func _reproduce() -> void:
	var s: Session = _session()
	if s != null:
		_result(s.reproduce(), "Offspring budded")


func _update_abilities(o: Organism) -> void:
	var sig: String = "%s|%s" % [str(o.all_abilities), str(o.abilities)]
	if sig == _sig_ab:
		return
	_sig_ab = sig
	for c in _ab_box.get_children():
		_ab_box.remove_child(c)
		c.queue_free()
	if o.all_abilities.is_empty():
		_ab_box.add_child(Bio.note("No active abilities yet. Some mutations grant them."))
		return
	var choose: bool = o.all_abilities.size() > 3
	_ab_box.add_child(Bio.note("Equipped %d of 3.%s" % [o.abilities.size(), " Tap another ability to swap it in for the first slot." if choose else " All of them are equipped."]))
	for aid in o.all_abilities:
		var ad: Dictionary = Content.abilities.get(aid, {})
		var on: bool = o.abilities.has(aid)
		var nums: String = ", ".join(PackedStringArray(Bio.ability_numbers(ad)))
		var tile: Button = Bio.tile(String(aid), String(ad.get("name", aid)) + ("  (equipped)" if on else ""), String(ad.get("desc", "")) if nums == "" else "%s  %s" % [ad.get("desc", ""), nums], UI.ACCENT if on else UI.DIM, 76.0)
		tile.toggle_mode = false
		var id2: String = aid
		tile.pressed.connect(func() -> void: _equip(id2))
		_ab_box.add_child(tile)


func _equip(aid: String) -> void:
	var s: Session = _session()
	var o: Organism = _me()
	if s == null or o == null or o.all_abilities.size() <= 3 or o.abilities.has(aid):
		return
	var wanted: Array = o.abilities.duplicate()
	if wanted.size() >= 3:
		wanted.remove_at(0)
	wanted.append(aid)
	_result(s.loadout(wanted), "%s equipped" % Bio.ability_name(aid))


func _update_stats(o: Organism) -> void:
	var rows: Array = []
	for r in STAT_ROWS:
		var key: String = String(r[0])
		var v: float = float(o.stats.get(key, 0.0)) * float(r[2]) if int(r[2]) == 100 else float(o.stats.get(key, 0.0))
		if absf(v) < 0.005:
			continue
		var digits: int = 0 if int(r[2]) == 100 else int(r[2])
		rows.append([String(r[1]), Bio.num(v, digits) + String(r[3])])
	var sig: String = str(rows)
	if sig == _sig_stats:
		return
	_sig_stats = sig
	for c in _stats_box.get_children():
		_stats_box.remove_child(c)
		c.queue_free()
	for r in rows:
		_stats_box.add_child(UI.row(String(r[0]), String(r[1])))


func _copy_code() -> void:
	var o: Organism = _me()
	if o == null:
		return
	Platform.copy(o.genome.encode())
	app.toast("Genome code copied", "good")


func _share() -> void:
	var o: Organism = _me()
	if o == null:
		return
	var code: String = o.genome.encode()
	var how: String = Platform.share("My ORIGIN organism", o.genome.species_name(), Platform.link("genome", code))
	app.toast("Link shared" if how == "shared" else "Link copied", "good")


func _save_genome() -> void:
	var o: Organism = _me()
	if o == null:
		return
	var r: String = Profile.save_genome(o.genome.encode(), o.genome.species_name())
	if r == "":
		app.toast("Saved to your genome library", "good")
	else:
		app.toast(r, "bad")
