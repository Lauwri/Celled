extends Screen
## The DNA tree, opened from the HUD at any time. Seven branches, each a small tree: a trait can be
## unlocked with DNA once its parent is owned. Nothing is random and nothing is hidden: tap a trait
## to read it, then press Evolve. Reads the organism through the Session API only.

const BRANCHES: Dictionary = {
	"movement": ["Movement", "propulsion", Color("7cc4ff")],
	"metabolism": ["Metabolism", "digestive", Color("8df59a")],
	"offensive": ["Offense", "offensive", Color("ff7b6b")],
	"defensive": ["Defense", "defensive", Color("c9d6e2")],
	"sensory": ["Senses", "sensory", Color("ffc46b")],
	"organization": ["Body", "split", Color("6ff0d0")],
	"adaptation": ["Adaptation", "globe", Color("d59bff")],
}
const NODE_H: float = 104.0
const ROW_GAP: float = 34.0
const COL_GAP: float = 10.0

static var _last_branch: String = ""


## Draws the connectors between a trait and its parent underneath the trait buttons.
class Canvas:
	extends Control
	var links: Array = []   # [from, to, color, width]

	func _draw() -> void:
		for l in links:
			var a: Vector2 = l[0]
			var b: Vector2 = l[1]
			var mid: float = (a.y + b.y) * 0.5
			var pts := PackedVector2Array([a, Vector2(a.x, mid), Vector2(b.x, mid), b])
			draw_polyline(pts, l[2], l[3], true)


var _branch: String = ""
var _selected: String = ""
var _tabs: Dictionary = {}        # branch id -> {btn, count, dot}
var _nodes: Dictionary = {}       # trait id -> {btn, name, cost, icon, star, state}
var _layout_info: Dictionary = {}
var _scroll: SwipeScroll
var _canvas: Canvas
var _dna_label: Label
var _d_icon: IconRect
var _d_name: Label
var _d_meta: Label
var _d_desc: Label
var _d_fx: Label
var _d_chips: HFlowContainer
var _d_btn: Button
var _viral_box: HFlowContainer
var _close_btn: Button
var _org_id: int = -1
var _t: float = 0.0
var _last_hp: float = 1.0
var _alarm_t: float = 0.0
var _suggested: String = ""
var _sig: String = ""


func _init() -> void:
	heading = "DNA tree"
	show_back = false
	dim_background = false


func _session() -> Session:
	return app.game.session if app != null and app.game != null else null


func _me() -> Organism:
	var s: Session = _session()
	return s.me() if s != null else null


func build() -> void:
	var shade := ColorRect.new()
	shade.color = Color(0.01, 0.03, 0.05, 0.86)
	shade.mouse_filter = Control.MOUSE_FILTER_STOP
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	move_child(shade, 0)
	header.add_child(UI.icon("helix", 32.0, Color("6ff0ff")))
	_dna_label = UI.label("", 24, Color("c8fbff"))
	header.add_child(_dna_label)
	_close_btn = UI.button("Close", func() -> void: _close(), "ghost")
	_close_btn.custom_minimum_size = Vector2(120, 60)
	header.add_child(_close_btn)
	# branch tabs
	var tabs: HFlowContainer = UI.flow(8)
	body.add_child(tabs)
	for cat in Content.mutation_cats:
		if not BRANCHES.has(cat):
			continue
		tabs.add_child(_make_tab(String(cat)))
	# the tree of the chosen branch
	_scroll = SwipeScroll.new()
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(_scroll)
	_canvas = Canvas.new()
	_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_canvas)
	_scroll.resized.connect(_place_nodes)
	# what the selected trait does, and the button that unlocks it
	var sheet: PanelContainer = UI.panel(false, 16)
	body.add_child(sheet)
	var v: VBoxContainer = UI.vbox(8)
	sheet.add_child(v)
	var head: HBoxContainer = UI.hbox(10)
	v.add_child(head)
	_d_icon = UI.icon("helix", 40.0, UI.ACCENT)
	head.add_child(_d_icon)
	var names: VBoxContainer = UI.vbox(0)
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(names)
	_d_name = UI.label("", 26, UI.TEXT)
	_d_name.clip_text = true
	names.add_child(_d_name)
	_d_meta = UI.label("", 18, UI.DIM)
	_d_meta.clip_text = true
	names.add_child(_d_meta)
	_d_desc = UI.label("", 20, UI.TEXT, true)
	v.add_child(_d_desc)
	_d_fx = UI.label("", 18, UI.GOOD, true)
	v.add_child(_d_fx)
	_d_chips = UI.flow(6)
	v.add_child(_d_chips)
	_d_btn = UI.button("Evolve", func() -> void: _choose(_selected), "primary", "dna")
	v.add_child(_d_btn)
	_viral_box = UI.flow(6)
	body.add_child(_viral_box)
	var o: Organism = _me()
	if o != null:
		_org_id = o.id
		_last_hp = o.hp_cache
	_pick_start(o)
	_refresh(true)


func _make_tab(cat: String) -> Button:
	var info: Array = BRANCHES[cat]
	var b := Button.new()
	b.toggle_mode = true
	b.custom_minimum_size = Vector2(150, 62)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.focus_mode = Control.FOCUS_ALL
	b.pressed.connect(func() -> void:
		AudioSys.sfx("ui_click", 0.6)
		_show_branch(cat, ""))
	var h: HBoxContainer = UI.hbox(6)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	b.add_child(h)
	h.add_child(UI.icon(String(info[1]), 24.0, info[2]))
	var names: VBoxContainer = UI.vbox(0)
	names.mouse_filter = Control.MOUSE_FILTER_IGNORE
	names.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_child(names)
	names.add_child(UI.label(String(info[0]), 19, UI.TEXT))
	var count: Label = UI.label("", 15, UI.DIM)
	names.add_child(count)
	# a small light in the corner while something in the branch can be unlocked
	var dot := Panel.new()
	dot.add_theme_stylebox_override("panel", UI.box(UI.ACCENT2, 6, Color(0, 0, 0, 0), 0, 0))
	dot.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	dot.offset_left = -20.0
	dot.offset_right = -8.0
	dot.offset_top = 8.0
	dot.offset_bottom = 20.0
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dot.visible = false
	b.add_child(dot)
	_tabs[cat] = {"btn": b, "count": count, "dot": dot}
	return b


## Opens on the branch that has something to unlock, preferring the one that fits the organism's life so far.
func _pick_start(o: Organism) -> void:
	var cat: String = _last_branch
	var sel: String = ""
	if o != null:
		Evolution.update_offers(o)
		var sug: String = Evolution.suggested(o)
		if sug != "" and o.offers.has(sug):
			cat = String(Content.mutations[sug]["cat"])
			sel = sug
		elif not o.offers.is_empty() and (cat == "" or not _branch_has_ready(o, cat)):
			sel = String(o.offers[0])
			cat = String(Content.mutations[sel]["cat"])
	if not BRANCHES.has(cat):
		cat = "movement"
	_show_branch(cat, sel)


func _branch_has_ready(o: Organism, cat: String) -> bool:
	for mid in o.offers:
		if String(Content.mutations[mid]["cat"]) == cat:
			return true
	return false


func _close() -> void:
	if app != null and app.top_screen() == self:
		app.pop_screen()


func _process(delta: float) -> void:
	_t += delta
	_alarm_t = maxf(_alarm_t - delta, 0.0)
	if _t < 0.25:
		return
	_t = 0.0
	_refresh(false)


func _show_branch(cat: String, select: String) -> void:
	_branch = cat
	_last_branch = cat
	for c in _tabs:
		(_tabs[c]["btn"] as Button).set_pressed_no_signal(c == cat)
	for mid in _nodes:
		(_nodes[mid]["btn"] as Button).queue_free()
	_nodes.clear()
	_layout_info = Evolution.branch_layout(cat)
	for n in _layout_info["nodes"]:
		_nodes[String(n["id"])] = _make_node(String(n["id"]))
	var o: Organism = _me()
	_selected = select
	if _selected == "" or not _nodes.has(_selected):
		_selected = _default_selection(o)
	_scroll.scroll_vertical = 0
	_sig = ""
	_place_nodes()
	_refresh(true)


## The first trait that can be unlocked, else the first that is reachable, else the root.
func _default_selection(o: Organism) -> String:
	var order: Array = Evolution.branch(_branch)
	if order.is_empty():
		return ""
	if o != null:
		for want in ["ready", "short"]:
			for mid in order:
				if Evolution.node_state(o, String(mid)) == want:
					return String(mid)
	return String(order[0])


func _make_node(mid: String) -> Dictionary:
	var m: Dictionary = Content.mutations[mid]
	var b := Button.new()
	b.focus_mode = Control.FOCUS_ALL
	b.clip_contents = true
	b.pressed.connect(func() -> void:
		AudioSys.sfx("ui_click", 0.6)
		_select(mid))
	var v: VBoxContainer = UI.vbox(2)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	v.offset_left = 6.0
	v.offset_right = -6.0
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	b.add_child(v)
	var name_l: Label = UI.label(String(m["name"]), 19, UI.TEXT, true)
	name_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(name_l)
	var row: HBoxContainer = UI.hbox(5)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_child(row)
	var ic: IconRect = UI.icon("helix", 18.0, UI.DIM)
	row.add_child(ic)
	var cost_l: Label = UI.label("", 17, UI.DIM)
	cost_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(cost_l)
	var star: IconRect = UI.icon("star", 18.0, UI.ACCENT2)
	star.position = Vector2(6, 6)
	star.size = Vector2(18, 18)
	star.visible = false
	b.add_child(star)
	_canvas.add_child(b)
	return {"btn": b, "name": name_l, "cost": cost_l, "icon": ic, "star": star, "state": ""}


func _layout() -> void:
	super._layout()
	if _canvas != null:
		call_deferred("_place_nodes")


## Lays the trait buttons out as a tidy tree: tiers run downward, a parent sits centred over its children.
func _place_nodes() -> void:
	if _canvas == null or _layout_info.is_empty() or not is_inside_tree():
		return
	var avail: float = _scroll.size.x
	if avail < 50.0:
		return
	var slots: int = int(_layout_info["width"])
	var node_w: float = clampf(floorf((avail - COL_GAP * float(slots - 1)) / float(slots)), 96.0, 230.0)
	var total_w: float = node_w * slots + COL_GAP * float(slots - 1)
	var x0: float = maxf((avail - total_w) * 0.5, 0.0)
	var font: Font = get_theme_default_font()
	for n in _layout_info["nodes"]:
		var info: Dictionary = _nodes.get(String(n["id"]), {})
		if info.is_empty():
			continue
		var b: Button = info["btn"]
		b.position = Vector2(x0 + float(n["col"]) * (node_w + COL_GAP), float(n["depth"]) * (NODE_H + ROW_GAP))
		b.size = Vector2(node_w, NODE_H)
		# shrink long names until their longest word fits the button
		var fs: int = 19
		if font != null:
			for word in String(Content.mutations[n["id"]]["name"]).split(" "):
				while fs > 13 and font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > node_w - 14.0:
					fs -= 1
		(info["name"] as Label).add_theme_font_size_override("font_size", fs)
	_canvas.custom_minimum_size = Vector2(0, float(_layout_info["depth"]) * (NODE_H + ROW_GAP) - ROW_GAP + 6.0)
	_sig = ""
	_update_nodes(_me())


func _refresh(force: bool) -> void:
	var o: Organism = _me()
	if o != null and _org_id < 0:
		_org_id = o.id
	if o == null or not o.alive or (o.id != _org_id and not force):
		if force and o == null:
			_dna_label.text = "No organism"
			_update_nodes(null)
			_update_detail(null)
			return
		_close()
		return
	Evolution.update_offers(o)
	if o.hp_cache < _last_hp - 0.01:
		_alarm_t = 2.5
	_last_hp = o.hp_cache
	_dna_label.text = "Under attack!" if _alarm_t > 0.0 else "%s DNA" % Bio.num(o.dna)
	_dna_label.add_theme_color_override("font_color", UI.DANGER if _alarm_t > 0.0 else Color("c8fbff"))
	_suggested = Evolution.suggested(o)
	for cat in _tabs:
		var order: Array = Evolution.branch(String(cat))
		var owned: int = 0
		for mid in order:
			if o.genome.mutations.has(mid):
				owned += 1
		(_tabs[cat]["count"] as Label).text = "%d / %d" % [owned, order.size()]
		(_tabs[cat]["dot"] as Panel).visible = _branch_has_ready(o, String(cat))
	_update_nodes(o)
	_update_detail(o)
	_update_viral(o)


func _update_nodes(o: Organism) -> void:
	var sig: String = "%s|%s|%s|" % [_branch, _selected, _suggested]
	var states: Dictionary = {}
	for mid in _nodes:
		var st: String = Evolution.node_state(o, String(mid)) if o != null else "locked"
		states[mid] = st
		sig += st[0] + ("%d" % int(ceil(Evolution.cost(o, String(mid)))) if o != null else "")
	if sig == _sig:
		return
	_sig = sig
	var col: Color = BRANCHES[_branch][2]
	for mid in _nodes:
		var info: Dictionary = _nodes[mid]
		var st: String = states[mid]
		info["state"] = st
		var b: Button = info["btn"]
		var sel: bool = String(mid) == _selected
		var bg: Color = Color(0.05, 0.13, 0.17, 0.92)
		var border: Color = Color(1, 1, 1, 0.16)
		var bw: int = 1
		var text_col: Color = UI.TEXT
		var cost_col: Color = UI.DIM
		var cost_text: String = "%d DNA" % int(ceil(Evolution.cost(o, String(mid)))) if o != null else ""
		var icon_id: String = "helix"
		match st:
			"owned":
				bg = Color(col.r * 0.32, col.g * 0.32, col.b * 0.32, 0.95)
				border = col
				bw = 2
				cost_col = col
				cost_text = "Owned"
				icon_id = "check"
			"ready":
				bg = Color(0.1, 0.24, 0.24, 0.95)
				border = UI.ACCENT2
				bw = 2
				cost_col = UI.ACCENT2
			"short":
				border = Color(col.r, col.g, col.b, 0.6)
			"locked":
				text_col = Color(UI.DIM.r, UI.DIM.g, UI.DIM.b, 0.75)
				cost_col = Color(UI.DIM.r, UI.DIM.g, UI.DIM.b, 0.6)
				bg = Color(0.03, 0.08, 0.1, 0.8)
				icon_id = "lock"
			"blocked":
				text_col = Color(UI.DIM.r, UI.DIM.g, UI.DIM.b, 0.6)
				cost_col = Color(UI.DANGER.r, UI.DANGER.g, UI.DANGER.b, 0.7)
				bg = Color(0.03, 0.08, 0.1, 0.8)
				cost_text = "Closed"
				icon_id = "close"
		if sel:
			border = Color.WHITE
			bw = 3
		var sb: StyleBoxFlat = UI.box(bg, 14, border, bw, 4)
		for k in ["normal", "hover", "pressed", "focus", "disabled"]:
			b.add_theme_stylebox_override(k, sb)
		(info["name"] as Label).add_theme_color_override("font_color", text_col)
		(info["cost"] as Label).text = cost_text
		(info["cost"] as Label).add_theme_color_override("font_color", cost_col)
		(info["icon"] as IconRect).icon = icon_id
		(info["icon"] as IconRect).color = cost_col
		(info["icon"] as IconRect).queue_redraw()
		(info["star"] as IconRect).visible = String(mid) == _suggested and st != "owned"
	# connectors from each parent to its children
	var links: Array = []
	for n in _layout_info.get("nodes", []):
		var parent: String = String(n["parent"])
		if parent == "" or not _nodes.has(parent):
			continue
		var pb: Button = _nodes[parent]["btn"]
		var cb: Button = _nodes[n["id"]]["btn"]
		var cst: String = states[n["id"]]
		var lc: Color = Color(1, 1, 1, 0.14)
		var lw: float = 2.0
		if cst == "owned":
			lc = col
			lw = 3.0
		elif cst == "ready" or cst == "short":
			lc = Color(col.r, col.g, col.b, 0.55)
		links.append([pb.position + Vector2(pb.size.x * 0.5, pb.size.y), cb.position + Vector2(cb.size.x * 0.5, 0.0), lc, lw])
	_canvas.links = links
	_canvas.queue_redraw()


func _select(mid: String) -> void:
	_selected = mid
	var o: Organism = _me()
	_update_nodes(o)
	_update_detail(o)


func _update_detail(o: Organism) -> void:
	if _selected == "" or not Content.mutations.has(_selected):
		_d_name.text = "Pick a trait"
		_d_meta.text = ""
		_d_desc.text = ""
		_d_fx.visible = false
		_d_btn.visible = false
		return
	var m: Dictionary = Content.mutations[_selected]
	var info: Array = BRANCHES.get(String(m["cat"]), ["", "helix", UI.ACCENT])
	_d_icon.icon = String(info[1])
	_d_icon.color = info[2]
	_d_icon.queue_redraw()
	_d_name.text = String(m["name"])
	var meta: String = "%s, tier %d" % [String(info[0]), Evolution.depth_of(_selected) + 1]
	if _selected == _suggested:
		meta += "  -  suits how you play"
	_d_meta.text = meta
	_d_desc.text = String(m["desc"])
	var fx: Array[String] = Bio.mutation_effects(m)
	var up: float = float(m.get("upkeep", 0.0))
	if absf(up) >= 0.001:
		fx.append("Upkeep %s energy/s" % Bio.signed(up, 2))
	_d_fx.text = ",  ".join(PackedStringArray(fx))
	_d_fx.visible = not fx.is_empty()
	var chips_sig: String = _selected
	if String(_d_chips.get_meta("sig", "")) != chips_sig:
		_d_chips.set_meta("sig", chips_sig)
		for c in _d_chips.get_children():
			_d_chips.remove_child(c)
			c.queue_free()
		var ab: String = String(m.get("ability", ""))
		if ab != "":
			_d_chips.add_child(Bio.chip("Active ability: %s" % String(Content.abilities.get(ab, {}).get("name", ab)), "bolt", UI.ACCENT2))
		for ct in Bio.mutation_unlocks(_selected):
			_d_chips.add_child(Bio.chip("Unlocks cell: %s" % Bio.cell_name(ct), ct, OrganismDraw.type_color(ct)))
		_d_chips.visible = _d_chips.get_child_count() > 0
	_d_btn.visible = true
	if o == null:
		_d_btn.text = "No organism"
		_d_btn.modulate = Color(1, 1, 1, 0.55)
		return
	var st: String = Evolution.node_state(o, _selected)
	var c: float = Evolution.cost(o, _selected)
	match st:
		"owned":
			_d_btn.text = "Owned"
		"ready":
			_d_btn.text = "Evolve for %d DNA" % int(ceil(c))
		"short":
			_d_btn.text = "Needs %d more DNA" % int(ceil(c - o.dna))
		_:
			_d_btn.text = Evolution.locked_reason(o, _selected)
	# stays pressable: the session explains a refusal in a toast
	_d_btn.modulate = Color.WHITE if st == "ready" else Color(1, 1, 1, 0.55)


## Traits that only a virus can write into the genome are listed under the tree once the organism carries them.
func _update_viral(o: Organism) -> void:
	var have: Array = []
	for mid in o.genome.mutations:
		if String(Content.mutations.get(mid, {}).get("rarity", "")) == "viral":
			have.append(mid)
	var sig: String = ",".join(PackedStringArray(have))
	if String(_viral_box.get_meta("sig", "-")) == sig:
		return
	_viral_box.set_meta("sig", sig)
	for c in _viral_box.get_children():
		_viral_box.remove_child(c)
		c.queue_free()
	for mid in have:
		_viral_box.add_child(Bio.chip("Viral gene: %s" % String(Content.mutations[mid]["name"]), "burst_virus", UI.RARITY["viral"]))
	_viral_box.visible = not have.is_empty()


func _choose(mid: String) -> void:
	var s: Session = _session()
	if s == null or mid == "":
		return
	var o: Organism = _me()
	if o != null and o.genome.mutations.has(mid):
		return
	var r: String = s.evolve(mid)
	if r == "":
		_sig = ""
		_refresh(false)
		# move on to what the new trait opened up, so the next choice is one tap away
		var o2: Organism = _me()
		if o2 != null and o2.genome.mutations.has(mid):
			for kid in Evolution.children_of(mid):
				if Evolution.node_state(o2, String(kid)) in ["ready", "short"]:
					_select(String(kid))
					break
	else:
		app.toast(r, "bad")


## State for automated tests.
func test_info() -> Dictionary:
	var states: Dictionary = {}
	var rects: Dictionary = {}
	for mid in _nodes:
		states[mid] = String(_nodes[mid]["state"])
		var b: Button = _nodes[mid]["btn"]
		var r: Rect2 = b.get_global_rect()
		rects[mid] = [r.position.x, r.position.y, r.size.x, r.size.y]
	var br: Rect2 = _d_btn.get_global_rect()
	var tabs: Dictionary = {}
	for cat in _tabs:
		var tr: Rect2 = (_tabs[cat]["btn"] as Button).get_global_rect()
		tabs[cat] = [tr.position.x, tr.position.y, tr.size.x, tr.size.y]
	var cr: Rect2 = _close_btn.get_global_rect()
	return {"branch": _branch, "selected": _selected, "suggested": _suggested, "states": states, "rects": rects, "tabs": tabs,
		"button": [br.position.x, br.position.y, br.size.x, br.size.y], "button_text": _d_btn.text,
		"close": [cr.position.x, cr.position.y, cr.size.x, cr.size.y]}


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo or app == null or app.top_screen() != self:
		return
	var k: int = (event as InputEventKey).keycode
	if k == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		_close()
	elif k == KEY_ENTER or k == KEY_KP_ENTER:
		get_viewport().set_input_as_handled()
		_choose(_selected)
	elif k >= KEY_1 and k <= KEY_7:
		var cats: Array = _tabs.keys()
		var i: int = k - KEY_1
		if i < cats.size():
			get_viewport().set_input_as_handled()
			_show_branch(String(cats[i]), "")
