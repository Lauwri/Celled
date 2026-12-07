extends Screen
## Everything the game knows about: cell types, mutations, abilities, viruses, biomes, events,
## species and bosses. Species and bosses stay silhouettes until the player has met them.

const TABS: Array = [
	["cells", "Cells"], ["mutations", "Mutations"], ["abilities", "Abilities"], ["viruses", "Viruses"],
	["biomes", "Biomes"], ["events", "Events"], ["species", "Species"], ["bosses", "Bosses"],
]

var tab: String = "cells"
var category: String = ""
var _list: VBoxContainer
var _filter_row: Control
var _count_label: Label
var _tab_buttons: Dictionary = {}


func _init() -> void:
	heading = "Encyclopedia"


func build() -> void:
	_count_label = UI.label("", 20, UI.DIM, true)
	body.add_child(_count_label)
	var ts := SwipeScroll.new()
	ts.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	ts.custom_minimum_size = Vector2(0, 76)
	ts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(ts)
	var tr: HBoxContainer = UI.hbox(8)
	ts.add_child(tr)
	var group := ButtonGroup.new()
	for t in TABS:
		var b := Button.new()
		b.text = String(t[1])
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(150, 64)
		b.add_theme_font_size_override("font_size", 22)
		b.button_pressed = String(t[0]) == tab
		var tid: String = String(t[0])
		b.pressed.connect(func() -> void: show_tab(tid))
		tr.add_child(b)
		_tab_buttons[tid] = b
	_filter_row = Control.new()
	var fs := SwipeScroll.new()
	fs.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	fs.custom_minimum_size = Vector2(0, 76)
	fs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(fs)
	_filter_row = fs
	var sc: Array = UI.scroll()
	body.add_child(sc[0])
	_list = sc[1]
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	show_tab(tab)


func show_tab(id: String) -> void:
	tab = id
	for k in _tab_buttons:
		(_tab_buttons[k] as Button).set_pressed_no_signal(String(k) == id)
	_update_counts()
	_build_filter()
	_fill()


func _update_counts() -> void:
	Content.ensure()
	var parts: Array[String] = []
	for k in [["species", Content.species_ids.size(), "species"], ["boss", Content.boss_ids.size(), "bosses"],
			["mutation", Content.mutation_ids.size(), "mutations"], ["cell", Content.cell_ids.size(), "cells"],
			["virus", Content.virus_ids.size(), "viruses"], ["biome", Content.biome_ids.size(), "biomes"]]:
		parts.append("%d/%d %s" % [mini(Profile.discovery_count(String(k[0])), int(k[1])), int(k[1]), k[2]])
	_count_label.text = "Discovered: " + ", ".join(PackedStringArray(parts))


func _build_filter() -> void:
	var fs: ScrollContainer = _filter_row as ScrollContainer
	for c in fs.get_children():
		fs.remove_child(c)
		c.queue_free()
	fs.visible = tab == "mutations"
	if tab != "mutations":
		return
	var row: HBoxContainer = UI.hbox(8)
	fs.add_child(row)
	var group := ButtonGroup.new()
	var cats: Array = [""]
	for mid in Content.mutation_ids:
		var cat: String = String(Content.mutations[mid]["cat"])
		if not cats.has(cat):
			cats.append(cat)
	for c in cats:
		var b := Button.new()
		b.text = "All" if c == "" else String(c).capitalize()
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(130, 64)
		b.add_theme_font_size_override("font_size", 22)
		b.button_pressed = c == category
		if c != "":
			var ic: IconRect = UI.icon(String(c), 28.0, UI.TEXT)
			ic.set_anchors_and_offsets_preset(Control.PRESET_CENTER_LEFT)
			ic.position = Vector2(10, -14)
			b.add_child(ic)
			b.text = "      " + b.text
			b.custom_minimum_size = Vector2(170, 64)
		var cc: String = String(c)
		b.pressed.connect(func() -> void:
			category = cc
			_fill())
		row.add_child(b)


func _fill() -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	Content.ensure()
	match tab:
		"cells":
			for id in Content.cell_ids:
				_list.add_child(_cell_entry(id))
		"mutations":
			for id in Content.mutation_ids:
				if category == "" or String(Content.mutations[id]["cat"]) == category:
					_list.add_child(_mutation_entry(id))
		"abilities":
			for id in Content.abilities:
				_list.add_child(_ability_entry(id))
		"viruses":
			for id in Content.virus_ids:
				_list.add_child(_virus_entry(id))
		"biomes":
			for id in Content.biome_ids:
				_list.add_child(_biome_entry(id))
		"events":
			for id in Content.events:
				_list.add_child(_event_entry(id))
		"species":
			for id in Content.species_ids:
				_list.add_child(_species_entry(id))
		"bosses":
			for id in Content.boss_ids:
				_list.add_child(_boss_entry(id))
	if _list.get_child_count() == 0:
		_list.add_child(Bio.empty_state("Nothing here."))


## Generic entry card. lead: the icon/portrait control.
func _entry(lead: Control, title: String, subtitle: String, desc: String, lines: Array, rarity: String = "", accent: Color = UI.ACCENT) -> Control:
	var p: PanelContainer = Bio.card(rarity)
	var h: HBoxContainer = UI.hbox(14)
	p.add_child(h)
	lead.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	h.add_child(lead)
	var v: VBoxContainer = UI.vbox(6)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(v)
	var head: HBoxContainer = UI.hbox(8)
	v.add_child(head)
	if rarity != "":
		head.add_child(BioRarityMark.new(rarity, 26.0))
	var tl: Label = UI.label(title, 26, UI.TEXT, true)
	tl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(tl)
	if subtitle != "":
		v.add_child(UI.label(subtitle, 20, accent, true))
	if desc != "":
		v.add_child(UI.label(desc, 22, UI.TEXT, true))
	if not lines.is_empty():
		v.add_child(UI.label("\n".join(PackedStringArray(lines)), 20, UI.DIM, true))
	return p


func _icon_lead(id: String, color: Color) -> Control:
	var ic: IconRect = UI.icon(id, 64.0, color)
	ic.custom_minimum_size = Vector2(64, 64)
	return ic


func _cell_entry(id: String) -> Control:
	var d: Dictionary = Content.cells[id]
	var lines: Array = ["Health %s   Biomass cost %s   Upkeep %s energy/s" % [Bio.num(float(d["hp"])), Bio.num(float(d["cost"])), Bio.num(float(d["upkeep"]), 2)]]
	var st: Array = []
	for k in d.get("stats", {}):
		st.append("%s %s" % [String(Bio.MOD_LABELS.get(k, [String(k).replace("_", " ")])[0]), Bio.num(float(d["stats"][k]), 2)])
	if not st.is_empty():
		lines.append("Provides: " + ", ".join(PackedStringArray(st)))
	var req: String = Bio.requirement_text(id)
	lines.append("Unlocked by: " + (req if req != "" else "available from the start"))
	var sub: String = "Vital: the organism dies without one" if bool(d.get("vital", false)) else ""
	return _entry(_icon_lead(id, OrganismDraw.type_color(id)), String(d["name"]), sub, String(d["desc"]), lines, "", OrganismDraw.type_color(id))


func _mutation_entry(id: String) -> Control:
	var m: Dictionary = Content.mutations[id]
	var rarity: String = String(m["rarity"])
	var lines: Array = []
	lines.append_array(Bio.mutation_effects(m))
	if rarity == "viral":
		lines.append("Only a virus can write this into a genome")
	else:
		lines.append("Base cost %s DNA   Upkeep %s" % [Bio.num(float(m["dna"])), "none" if absf(float(m["upkeep"])) < 0.001 else Bio.signed(float(m["upkeep"]), 2)])
	if String(m["ability"]) != "":
		lines.append("Grants ability: " + Bio.ability_name(String(m["ability"])))
	var unl: Array[String] = Bio.mutation_unlocks(id)
	if not unl.is_empty():
		lines.append("Unlocks cells: " + ", ".join(PackedStringArray(unl.map(func(c: String) -> String: return Bio.cell_name(c)))))
	if not (m["requires"] as Array).is_empty():
		lines.append("On the DNA tree after: " + ", ".join(PackedStringArray((m["requires"] as Array).map(func(x: Variant) -> String: return Bio.mutation_name(String(x))))))
	if not (m["requires_any"] as Array).is_empty():
		lines.append("Requires one of: " + ", ".join(PackedStringArray((m["requires_any"] as Array).map(func(x: Variant) -> String: return Bio.mutation_name(String(x))))))
	if not (m["excludes"] as Array).is_empty():
		lines.append("Cannot combine with: " + ", ".join(PackedStringArray((m["excludes"] as Array).map(func(x: Variant) -> String: return Bio.mutation_name(String(x))))))
	if Profile.discovered("mutation").has(id):
		lines.append("Discovered")
	var sub: String = "%s  -  %s" % [Bio.rarity_name(rarity), String(m["cat"]).capitalize()]
	return _entry(_icon_lead(String(m["cat"]), Bio.rarity_color(rarity)), String(m["name"]), sub, String(m["desc"]), lines, rarity, Bio.rarity_color(rarity))


func _ability_entry(id: String) -> Control:
	var a: Dictionary = Content.abilities[id]
	return _entry(_icon_lead(id, UI.ACCENT2), String(a["name"]), "Active ability", String(a.get("desc", "")), Bio.ability_numbers(a), "", UI.ACCENT2)


func _virus_entry(id: String) -> Control:
	var d: Dictionary = Content.viruses[id]
	var col: Color = Color(String(d.get("color", "#c77dff")))
	var lines: Array = []
	lines.append("Infection chance %d%%   Incubation %ss" % [int(round(float(d.get("infect_chance", 0.0)) * 100.0)), Bio.num(float(d.get("incubation", 0.0)))])
	lines.append("Damage %s per second   Lifetime %ss" % [Bio.num(float(d.get("dps", 0.0)), 1), Bio.num(float(d.get("ttl", 0.0)))])
	if float(d.get("spread_chance", 0.0)) > 0.0:
		lines.append("Spreads to neighbouring cells (%d%% per attempt)" % int(round(float(d["spread_chance"]) * 100.0)))
	var gr: Array = d.get("grants", [])
	if not gr.is_empty():
		lines.append("May grant: " + ", ".join(PackedStringArray(gr.map(func(x: Variant) -> String: return Bio.mutation_name(String(x))))))
	if Profile.discovered("virus").has(id):
		lines.append("Discovered")
	return _entry(_icon_lead(String(d.get("kind", id)), col), String(d["name"]), String(d.get("kind", "")).capitalize(), String(d["desc"]), lines, "", col)


func _biome_entry(id: String) -> Control:
	var d: Dictionary = Content.biomes[id]
	var col: Color = Color(String(d.get("color", "#0f5a6e"))).lightened(0.35)
	var lines: Array = []
	lines.append("Light %d%%   Oxygen %d%%   Nutrients %d%%" % [int(round(float(d.get("light", 0)) * 100)), int(round(float(d.get("oxygen", 0)) * 100)), int(round(float(d.get("nutrient", 0)) * 100))])
	lines.append("Warmth %d%%   Current %s" % [int(round(float(d.get("temperature", 0)) * 100)), Bio.num(float(d.get("current", 0)))])
	var food: Array = []
	for f in d.get("food", {}):
		food.append(String(f).capitalize())
	if not food.is_empty():
		lines.append("Food: " + ", ".join(PackedStringArray(food)))
	if float(d.get("toxic", 0.0)) > 0.0:
		lines.append("Toxic: %d%%" % int(round(float(d["toxic"]) * 100)))
	if Profile.discovered("biome").has(id):
		lines.append("Visited")
	return _entry(_icon_lead(id, col), String(d["name"]), "", String(d["desc"]), lines, "", col)


func _event_entry(id: String) -> Control:
	var d: Dictionary = Content.events[id]
	var tone: String = String(d.get("tone", "neutral"))
	var lines: Array = ["Lasts %ss   Warning %ss   Area radius %s" % [Bio.num(float(d.get("duration", 0))), Bio.num(float(d.get("warn", 0))), Bio.num(float(d.get("radius", 0)))]]
	var bn: Array = []
	for b in d.get("biomes", []):
		bn.append(String(Content.biomes.get(b, {}).get("name", b)))
	if not bn.is_empty():
		lines.append("Happens in: " + ", ".join(PackedStringArray(bn)))
	var good: bool = tone == "good"
	return _entry(_icon_lead("good" if good else "bad", UI.tone_color(tone)), String(d["name"]), "Helpful event" if good else "Dangerous event", String(d.get("msg", "")), lines, "", UI.tone_color(tone))


func _species_entry(id: String) -> Control:
	var d: Dictionary = Content.species[id]
	var seen: bool = Profile.discovered("species").has(id)
	var por := BioPortrait.new(96.0)
	por.genome = Bio.species_genome(id)
	por.silhouette = not seen
	if not seen:
		return _entry(por, "???", "Undiscovered species", "Find it in a solo world to learn about it.", [], "", UI.DIM)
	var lines: Array = []
	lines.append("Diet: " + ", ".join(PackedStringArray((d.get("diet", []) as Array).map(func(x: Variant) -> String: return String(x).capitalize()))))
	var bn: Array = []
	for b in d.get("biomes", {}):
		bn.append(String(Content.biomes.get(b, {}).get("name", b)))
	lines.append("Lives in: " + ", ".join(PackedStringArray(bn)))
	lines.append("Up to %d cells" % int(d.get("max_cells", 0)))
	return _entry(por, String(d["name"]), String(d.get("role", "")).capitalize(), String(d.get("desc", "")), lines)


func _boss_entry(id: String) -> Control:
	var d: Dictionary = Content.bosses[id]
	var seen: bool = Profile.discovered("boss").has(id)
	var por := BioPortrait.new(110.0)
	por.genome = Bio.boss_genome(id)
	por.silhouette = not seen
	if not seen:
		return _entry(por, "???", "Undiscovered boss", "Something enormous lives in the deep.", [], "", UI.DIM)
	var lines: Array = ["Reward: %s DNA" % Bio.num(float(d.get("reward_dna", 0)))]
	return _entry(por, String(d["name"]), "Boss", String(d.get("desc", "")), lines, "", UI.DANGER)
