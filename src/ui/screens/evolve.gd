extends Screen
## Mutation choice, opened by the HUD while `offers` are pending. A bottom sheet on portrait so the
## world stays visible; one large card per offer. Reads the organism through the Session API only.

var _cards: Dictionary = {}       # mutation id -> {btn, status}
var _cards_box: BoxContainer
var _scroll: ScrollContainer
var _dna_label: Label
var _sheet: PanelContainer
var _offers_sig: String = ""
var _had_offers: bool = false
var _org_id: int = -1
var _t: float = 0.0
var _order: Array = []


func _init() -> void:
	heading = "Evolve"
	show_back = false
	dim_background = false


func _session() -> Session:
	return app.game.session if app != null and app.game != null else null


func _me() -> Organism:
	var s: Session = _session()
	return s.me() if s != null else null


func build() -> void:
	var light := ColorRect.new()
	light.color = Color(0.01, 0.03, 0.05, 0.38)
	light.mouse_filter = Control.MOUSE_FILTER_STOP
	light.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(light)
	move_child(light, 0)
	body.add_child(UI.spacer(0, true))
	_sheet = UI.panel(false, 18)
	body.add_child(_sheet)
	var v: VBoxContainer = UI.vbox(12)
	_sheet.add_child(v)
	var top: HBoxContainer = UI.hbox(10)
	v.add_child(top)
	top.add_child(UI.icon("dna", 34.0, UI.ACCENT))
	_dna_label = UI.label("", 24, UI.TEXT)
	_dna_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_dna_label.clip_text = true
	top.add_child(_dna_label)
	var later: Button = UI.button("Later", func() -> void: _close(), "ghost")
	later.custom_minimum_size = Vector2(130, 64)
	top.add_child(later)
	_scroll = ScrollContainer.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(_scroll)
	_cards_box = VBoxContainer.new()
	_cards_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_cards_box)
	_refresh(true)


func _close() -> void:
	if app != null and app.top_screen() == self:
		app.pop_screen()


func _process(delta: float) -> void:
	_t += delta
	if _t < 0.25:
		return
	_t = 0.0
	_refresh(false)


func _layout() -> void:
	super._layout()
	if _cards_box != null:
		_rebuild_cards()
		call_deferred("_fit")


func _fit() -> void:
	if _scroll == null or not is_inside_tree():
		return
	var vis: Vector2 = get_viewport().get_visible_rect().size
	var need: float = _cards_box.get_combined_minimum_size().y
	_scroll.custom_minimum_size.y = minf(need, vis.y * (0.62 if vis.y > vis.x else 0.55))


func _is_portrait() -> bool:
	var vis: Vector2 = get_viewport().get_visible_rect().size
	return vis.x < 900.0 or vis.y > vis.x


func _refresh(force: bool) -> void:
	var o: Organism = _me()
	if o != null and _org_id < 0:
		_org_id = o.id
	if o != null and o.id != _org_id:
		_close()
		return
	if o == null:
		if _had_offers:
			_close()
			return
		if force:
			_show_empty("No organism is evolving right now.")
		return
	if not o.alive:
		_close()
		return
	if o.offers.is_empty():
		if _had_offers:
			_close()
			return
		if force:
			_show_empty("No mutations on offer yet. Collect more DNA.")
		_dna_label.text = "DNA %s / %s" % [Bio.num(o.dna), Bio.num(Evolution.threshold(o))]
		return
	_had_offers = true
	_dna_label.text = "DNA %s   Biomass %s" % [Bio.num(o.dna), Bio.num(o.biomass)]
	var sig: String = ",".join(PackedStringArray(o.offers.map(func(x: Variant) -> String: return str(x))))
	if force or sig != _offers_sig:
		_offers_sig = sig
		_rebuild_cards()
	_update_states(o)


func _show_empty(text: String) -> void:
	for c in _cards_box.get_children():
		c.queue_free()
	_cards.clear()
	_cards_box.add_child(Bio.empty_state(text, "helix"))


func _rebuild_cards() -> void:
	var o: Organism = _me()
	for c in _cards_box.get_children():
		_cards_box.remove_child(c)
		c.queue_free()
	_cards.clear()
	if o == null or o.offers.is_empty():
		return
	# a horizontal row when the screen is wide, otherwise a stack
	var box: BoxContainer = VBoxContainer.new() if _is_portrait() else HBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cards_box.add_child(box)
	_order = o.offers.duplicate()
	for i in _order.size():
		box.add_child(_make_card(o, String(_order[i]), i))
	_update_states(o)
	call_deferred("_fit")


func _make_card(o: Organism, mid: String, index: int) -> Control:
	var m: Dictionary = Content.mutations.get(mid, {})
	var rarity: String = String(m.get("rarity", "common"))
	var p: PanelContainer = Bio.card(rarity)
	var v: VBoxContainer = UI.vbox(8)
	p.add_child(v)
	var head: HBoxContainer = UI.hbox(10)
	v.add_child(head)
	head.add_child(UI.icon(String(m.get("cat", "info")), 52.0, Bio.rarity_color(rarity)))
	var names: VBoxContainer = UI.vbox(2)
	head.add_child(names)
	var nl: Label = UI.label("%d. %s" % [index + 1, String(m.get("name", mid))], 28, UI.TEXT, true)
	names.add_child(nl)
	var meta: HBoxContainer = UI.hbox(8)
	names.add_child(meta)
	meta.add_child(BioRarityMark.new(rarity, 26.0))
	meta.add_child(UI.label("%s  -  %s" % [Bio.rarity_name(rarity), String(m.get("cat", "")).capitalize()], 20, Bio.rarity_color(rarity)))
	v.add_child(UI.label(String(m.get("desc", "")), 22, UI.TEXT, true))
	var fx: Array[String] = Bio.mutation_effects(m)
	if not fx.is_empty():
		v.add_child(UI.label("\n".join(PackedStringArray(fx)), 20, UI.GOOD, true))
	var ab: String = String(m.get("ability", ""))
	if ab != "":
		var ad: Dictionary = Content.abilities.get(ab, {})
		v.add_child(Bio.chip("Active ability: %s" % String(ad.get("name", ab)), "bolt", UI.ACCENT2))
	for ct in Bio.mutation_unlocks(mid):
		v.add_child(Bio.chip("Unlocks cell: %s" % Bio.cell_name(ct), ct, OrganismDraw.type_color(ct)))
	var costs: GridContainer = UI.grid(2, 8)
	v.add_child(costs)
	costs.add_child(UI.label("DNA", 20, UI.DIM))
	var dna_l: Label = UI.label(Bio.num(Evolution.cost(o, mid)), 22, UI.TEXT)
	dna_l.name = "Dna"
	costs.add_child(dna_l)
	costs.add_child(UI.label("Biomass", 20, UI.DIM))
	costs.add_child(UI.label(Bio.num(float(m.get("biomass", 0))), 22, UI.TEXT))
	var up: float = float(m.get("upkeep", 0.0))
	costs.add_child(UI.label("Upkeep", 20, UI.DIM))
	costs.add_child(UI.label("none" if absf(up) < 0.001 else "%s energy/s" % Bio.signed(up, 2), 22, UI.DANGER if up > 0.0 else UI.GOOD))
	var status: Label = UI.label("", 20, UI.DANGER, true)
	v.add_child(status)
	var btn: Button = UI.button("Evolve", func() -> void: _choose(mid), "primary", "dna")
	v.add_child(btn)
	_cards[mid] = {"btn": btn, "status": status, "card": p}
	return p


func _afford_reason(o: Organism, mid: String) -> String:
	var c: float = Evolution.cost(o, mid)
	if o.dna < c:
		return "Needs %s more DNA" % Bio.num(c - o.dna)
	var bc: float = float(Content.mutations[mid]["biomass"])
	if o.biomass < bc:
		return "Needs %s more biomass" % Bio.num(bc - o.biomass)
	return ""


func _update_states(o: Organism) -> void:
	for mid in _cards:
		var info: Dictionary = _cards[mid]
		var why: String = _afford_reason(o, String(mid))
		var btn: Button = info["btn"]
		var st: Label = info["status"]
		st.text = why
		st.visible = why != ""
		btn.text = "Cannot afford" if why != "" else "Evolve"
		# stays pressable: the session explains the refusal in a toast
		btn.modulate = Color(1, 1, 1, 0.65) if why != "" else Color.WHITE


func _choose(mid: String) -> void:
	var s: Session = _session()
	if s == null:
		return
	var r: String = s.evolve(mid)
	if r == "":
		AudioSys.sfx("ui_click", 0.6)
		_close()
	else:
		app.toast(r, "bad")


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo or app == null or app.top_screen() != self:
		return
	var k: int = (event as InputEventKey).keycode
	if k == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		_close()
	elif k >= KEY_1 and k <= KEY_3:
		var i: int = k - KEY_1
		if i < _order.size():
			get_viewport().set_input_as_handled()
			_choose(String(_order[i]))
