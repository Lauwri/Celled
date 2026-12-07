extends Screen
## Cosmetics by category with live previews. Everything is earned by playing; the store is disabled.

const VISUAL: Array = ["membrane", "palette", "glow"]

var _category: String = ""
var _cats: Array = []
var _list: VBoxContainer
var _preview_genome: Genome


func _init() -> void:
	heading = "Cosmetics"


func build() -> void:
	for c in Content.cosmetics:
		if not _cats.has(c["category"]):
			_cats.append(c["category"])
	if args.has("category") and _cats.has(String(args["category"])):
		_category = String(args["category"])
	elif not _cats.is_empty():
		_category = String(_cats[0])
	var gl: Array = Profile.genomes()
	if not gl.is_empty():
		_preview_genome = OrganismPortrait.genome_from_code(String(gl[gl.size() - 1].get("code", "")))
	if _preview_genome == null:
		_preview_genome = Genome.primitive(11, 0.45)
	var content: VBoxContainer = UI.body_scroll(body)
	var opts: Array = []
	for c in _cats:
		opts.append([c, String(c).capitalize().replace("_", " ")])
	content.add_child(UI.tabs(opts, _category, func(v: Variant) -> void:
		_category = String(v)
		_fill()))
	_list = UI.vbox(10)
	content.add_child(_list)
	_store(content)
	_fill()


func _fill() -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	for item in Content.cosmetics:
		if item["category"] == _category:
			_list.add_child(_entry(item))


func requirement_text(item: Dictionary) -> String:
	var u: Dictionary = item["unlock"]
	match String(u.get("type", "")):
		"default":
			return "Included"
		"level":
			return "Reach level %d" % int(u.get("value", 0))
		"achievement":
			var nm: String = String(u.get("value", ""))
			for a in Content.achievements:
				if a["id"] == nm:
					nm = String(a["name"])
			return "Unlock the achievement \"%s\"" % nm
		"store":
			return "Store item (not available)"
	return "Unknown"


func _entry(item: Dictionary) -> Control:
	var id: String = String(item["id"])
	var owned: bool = Profile.owns(id)
	var equipped: bool = Profile.equipped(String(item["category"])) == id
	var p: Array = UI.card(not owned, 14, 8)
	var h: HBoxContainer = UI.hbox(14)
	p[1].add_child(h)
	h.add_child(_preview(item))
	var v: VBoxContainer = UI.vbox(4)
	h.add_child(v)
	v.add_child(UI.label(String(item["name"]), 26, UI.TEXT, true))
	v.add_child(UI.note(String(item["desc"])))
	v.add_child(UI.label(("Owned" if owned else "Locked") + "  |  " + requirement_text(item), 20, UI.GOOD if owned else UI.ACCENT2, true))
	var b: Button
	if equipped:
		b = UI.button("Equipped", Callable(), "secondary", "check")
		b.disabled = true
	elif owned:
		b = UI.button("Equip", func() -> void: equip(id), "primary")
	else:
		b = UI.button("Locked", Callable(), "secondary", "lock")
		b.disabled = true
	p[1].add_child(b)
	return p[0]


func equip(id: String) -> bool:
	var err: String = Profile.equip(id)
	if err != "":
		app.toast(err, "bad")
		return false
	app.toast("Equipped", "good")
	_fill()
	return true


func _preview(item: Dictionary) -> Control:
	var cat: String = String(item["category"])
	var params: Dictionary = item.get("params", {})
	if VISUAL.has(cat):
		var pt := OrganismPortrait.new(_preview_genome, 120.0)
		var look: Dictionary = OrganismPortrait.equipped_look()
		look.merge(params, true)
		pt.look = look
		return pt
	var box := PanelContainer.new()
	box.custom_minimum_size = Vector2(120, 120)
	var col: Color = UI.ACCENT
	for k in ["color", "accent", "bg_top"]:
		if params.has(k):
			col = Color(String(params[k]))
			break
	var sb: StyleBoxFlat = UI.box(Color(0.03, 0.09, 0.12), 18, col, 3, 8)
	if params.has("bg_top"):
		sb.bg_color = Color(String(params["bg_top"]))
	box.add_theme_stylebox_override("panel", sb)
	var inner: Control
	if cat == "title":
		var l: Label = UI.label(String(params.get("text", "")), 22, UI.TEXT, true)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		inner = l
	else:
		inner = UI.icon("star" if cat != "profile" else "person", 56.0, col)
		inner.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		inner.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.add_child(inner)
	return box


func _store(content: VBoxContainer) -> void:
	content.add_child(UI.section("Store", UI.ACCENT2))
	var prov: PaymentProvider = PaymentProvider.current()
	var card: Array = UI.card(true, 16, 8)
	content.add_child(card[0])
	if not prov.is_available():
		card[1].add_child(UI.label("Purchases are not available", 24, UI.TEXT, true))
		card[1].add_child(UI.note("No payment provider is set up in this build, so nothing can be bought. Every cosmetic here can be earned by levelling up or unlocking achievements."))
		return
	for pr in prov.list_products():
		var pid: String = String((pr as Dictionary).get("id", ""))
		card[1].add_child(UI.button(String((pr as Dictionary).get("name", pid)), func() -> void:
			var r: Dictionary = prov.purchase(pid)
			app.toast("Purchase complete" if bool(r.get("ok", false)) else String(r.get("error", "Purchase failed")), "good" if bool(r.get("ok", false)) else "bad")))
