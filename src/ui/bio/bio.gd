class_name Bio
extends RefCounted
## Shared helpers of the biology screens (evolve, editor, genome library, encyclopedia): readable
## numbers, mutation effect text, genomes built from species plans, small widgets.

## stat key -> [label, kind]. kind "pct" shows value * 100 as a percentage, "abs" the plain number.
const MOD_LABELS: Dictionary = {
	"thrust_scale": ["thrust", "pct"], "turn_scale": ["turning", "pct"], "accel_scale": ["acceleration", "pct"],
	"speed_scale": ["speed", "pct"], "hp_scale": ["cell health", "pct"], "regen_scale": ["regeneration", "pct"],
	"sense_scale": ["sensing range", "pct"], "contact_scale": ["contact damage", "pct"],
	"energy_cap_scale": ["energy storage", "pct"], "biomass_cap_scale": ["biomass storage", "pct"],
	"photo_scale": ["photosynthesis", "pct"], "upkeep_scale": ["energy upkeep", "pct"],
	"div_cost": ["growth cost", "pct"], "div_cd_scale": ["division cooldown", "pct"], "dna_gain": ["DNA gain", "pct"],
	"armor": ["armour", "pct"], "toxin_res": ["toxin resistance", "pct"], "immunity": ["immunity", "pct"],
	"heat_tol": ["heat tolerance", "pct"], "cold_tol": ["cold tolerance", "pct"], "ram_res": ["ram resistance", "pct"],
	"current_grip": ["current grip", "pct"], "armor_pierce": ["armour piercing", "pct"], "digest": ["digestion", "pct"],
	"scavenge": ["scavenging", "pct"], "regrow_scale": ["regrowth speed", "pct"], "mass_relief": ["mass relief", "pct"],
	"starve_res": ["starvation resistance", "pct"], "specialist": ["specialist bonus", "pct"],
	"max_cells": ["max cells", "abs"], "eat_range": ["feeding reach", "abs"], "sense": ["sense range", "abs"],
	"bite": ["bite damage", "abs"], "poison": ["poison", "abs"], "thorns": ["thorns", "abs"],
	"core_contact": ["core contact damage", "abs"], "chemo": ["chemical sense", "abs"], "absorb": ["absorption", "abs"],
	"crush": ["crushing", "abs"], "lure": ["lure", "abs"], "dark_sense": ["dark vision", "abs"],
	"light_sense": ["light sense", "abs"], "photo": ["light energy", "abs"], "offer_bonus": ["extra mutation offers", "abs"],
	"share": ["resource sharing", "abs"], "stun_touch": ["stun on touch", "abs"],
}

static var _genomes: Dictionary = {}


static func num(v: float, digits: int = 1) -> String:
	if absf(v - round(v)) < 0.05 and digits <= 1:
		return str(int(round(v)))
	return ("%." + str(digits) + "f") % v


static func signed(v: float, digits: int = 1) -> String:
	return ("+" if v >= 0.0 else "-") + num(absf(v), digits)


static func rarity_color(r: String) -> Color:
	return UI.RARITY.get(r, UI.DIM)


static func rarity_name(r: String) -> String:
	return r.capitalize()


static func cell_name(id: String) -> String:
	return String(Content.cells.get(id, {}).get("name", id.capitalize()))


static func mutation_name(id: String) -> String:
	return String(Content.mutations.get(id, {}).get("name", id.capitalize()))


static func ability_name(id: String) -> String:
	return String(Content.abilities.get(id, {}).get("name", id.capitalize()))


static func mod_text(key: String, v: float) -> String:
	var def: Array = MOD_LABELS.get(key, [key.replace("_", " "), "abs"])
	if String(def[1]) == "pct":
		return "%s%d%% %s" % ["+" if v >= 0.0 else "-", int(round(absf(v) * 100.0)), def[0]]
	return "%s %s" % [signed(v), def[0]]


## Plain-language effect lines of a mutation definition.
static func mutation_effects(m: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var mods: Dictionary = m.get("mods", {})
	for k in mods:
		out.append(mod_text(String(k), float(mods[k])))
	var cm: Dictionary = m.get("cell_mods", {})
	for ct in cm:
		for k in cm[ct]:
			out.append("%s cells: %s" % [cell_name(String(ct)), mod_text(String(k), float(cm[ct][k]))])
	for f in m.get("flags", []):
		out.append("Trait: %s" % String(f).replace("_", " "))
	return out


## Cell types whose unlock depends on this mutation.
static func mutation_unlocks(mid: String) -> Array[String]:
	var out: Array[String] = []
	for cid in Content.cell_ids:
		if (Content.cells[cid].get("requires_any", []) as Array).has(mid):
			out.append(cid)
	return out


## "Photosynthesis or Chemoreceptors" for a locked cell type.
static func requirement_text(cell_id: String) -> String:
	var req: Array = Content.cells.get(cell_id, {}).get("requires_any", [])
	var names: Array[String] = []
	for r in req:
		names.append(mutation_name(String(r)))
	return " or ".join(names)


static func ability_numbers(a: Dictionary) -> Array[String]:
	var out: Array[String] = []
	if a.has("cd"):
		out.append("Cooldown %ss" % num(float(a["cd"])))
	if a.has("energy"):
		out.append("Energy %s" % num(float(a["energy"])))
	if a.has("duration"):
		out.append("Lasts %ss" % num(float(a["duration"])))
	if a.has("radius"):
		out.append("Radius %s" % num(float(a["radius"])))
	if a.has("damage"):
		out.append("Damage %s" % num(float(a["damage"])))
	if a.has("dps"):
		out.append("%s damage per second" % num(float(a["dps"])))
	if a.has("stun"):
		out.append("Stun %ss" % num(float(a["stun"])))
	if a.has("heal"):
		out.append("Heals %s" % num(float(a["heal"])))
	if a.has("speed_mul"):
		out.append("Speed x%s" % num(float(a["speed_mul"]), 2))
	return out


static func cell_counts(g: Genome) -> Dictionary:
	var counts: Dictionary = {}
	for c in g.cells:
		counts[c[2]] = int(counts.get(c[2], 0)) + 1
	return counts


# ---------------------------------------------------------------- genomes from content

## A displayable genome for a wild species: its core plus the plan cells grown greedily around it.
static func species_genome(sid: String) -> Genome:
	var key: String = "s:" + sid
	if _genomes.has(key):
		return _genomes[key]
	Content.ensure()
	var sd: Dictionary = Content.species.get(sid, {})
	var g := Genome.new()
	g.hue = float(sd.get("hue", 0.5))
	g.seed = sid.hash() & 0xFFFF
	g.cells = [[0, 0, "core"]]
	var used: Dictionary = {Vector2i.ZERO: true}
	for t in sd.get("plan", []):
		if not Content.cells.has(t) or g.cells.size() >= 24:
			continue
		var best: Vector2i = Vector2i(999, 999)
		var best_d: float = 1e9
		for c in g.cells:
			for d in Hex.DIRS:
				var h: Vector2i = Vector2i(int(c[0]), int(c[1])) + d
				if used.has(h):
					continue
				var p: Vector2 = Hex.to_local(h, 1.0)
				# keep the body compact and slightly elongated sideways so it reads as an animal
				var score: float = p.length() + absf(p.y) * 0.15 + float(h.x * 31 + h.y * 17 + g.cells.size() * 7 % 5) * 0.001
				if score < best_d:
					best_d = score
					best = h
		if best.x < 900:
			used[best] = true
			g.cells.append([best.x, best.y, String(t)])
	for m in sd.get("mutations", []):
		if Content.mutations.has(m) and not g.mutations.has(m):
			g.mutations.append(m)
	_genomes[key] = g
	return g


static func boss_genome(bid: String) -> Genome:
	var key: String = "b:" + bid
	if _genomes.has(key):
		return _genomes[key]
	Content.ensure()
	var bd: Dictionary = Content.bosses.get(bid, {})
	var g := Genome.new()
	g.hue = float(bd.get("hue", 0.0))
	g.seed = bid.hash() & 0xFFFF
	var cellsd: Dictionary = {}
	var rings: Array = bd.get("rings", [])
	for ri in rings.size():
		var pat: Array = rings[ri]
		if pat.is_empty():
			continue
		var hexes: Array[Vector2i] = Hex.ring(ri)
		for i in hexes.size():
			var t: String = String(pat[i % pat.size()]) if ri > 0 else String(pat[0])
			if t != "" and Content.cells.has(t):
				cellsd[hexes[i]] = t
	var seen: Dictionary = {Vector2i.ZERO: true}
	var stack: Array = [Vector2i.ZERO]
	while not stack.is_empty():
		var h: Vector2i = stack.pop_back()
		for d in Hex.DIRS:
			if cellsd.has(h + d) and not seen.has(h + d):
				seen[h + d] = true
				stack.append(h + d)
	for h in seen:
		if cellsd.has(h):
			g.cells.append([h.x, h.y, cellsd[h]])
	if g.cells.is_empty():
		g.cells = [[0, 0, "core"]]
	for m in bd.get("mutations", []):
		if Content.mutations.has(m):
			g.mutations.append(m)
	_genomes[key] = g
	return g


# ---------------------------------------------------------------- widgets

static func section(text: String) -> Label:
	return UI.label(text, 24, UI.ACCENT)


static func note(text: String, color: Color = UI.DIM) -> Label:
	return UI.label(text, 20, color, true)


## Card panel whose border weight follows the rarity (accessibility: not only colour).
static func card(rarity: String = "") -> PanelContainer:
	var p := PanelContainer.new()
	var bw: int = 1
	var col: Color = UI.LINE
	if rarity != "":
		col = rarity_color(rarity)
		bw = {"common": 1, "uncommon": 2, "rare": 4, "viral": 4}.get(rarity, 1)
	p.add_theme_stylebox_override("panel", UI.box(UI.PANEL, 20 if rarity != "viral" else 6, col, bw, 16))
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return p


## Icon + text chip.
static func chip(text: String, icon_id: String = "", color: Color = UI.ACCENT) -> Control:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", UI.box(Color(color.r, color.g, color.b, 0.14), 12, Color(color.r, color.g, color.b, 0.5), 1, 8))
	var h: HBoxContainer = UI.hbox(8)
	p.add_child(h)
	if icon_id != "":
		h.add_child(UI.icon(icon_id, 26.0, color))
	h.add_child(UI.label(text, 20, UI.TEXT))
	return p


static func empty_state(text: String, icon_id: String = "info") -> Control:
	var p: PanelContainer = UI.panel(true, 24)
	var v: VBoxContainer = UI.vbox(14)
	p.add_child(v)
	var ic: IconRect = UI.icon(icon_id, 56.0, UI.DIM)
	ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(ic)
	var l: Label = UI.label(text, 24, UI.DIM, true)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(l)
	return p


static func clean_text(s: String, max_len: int) -> String:
	var out: String = ""
	for i in s.length():
		var c: int = s.unicode_at(i)
		if c < 32 or c == 127 or (c >= 0x80 and c < 0xA0):
			continue
		out += s[i]
	return out.strip_edges().substr(0, max_len).strip_edges()


## Selectable tile (toggle button) with an icon, a title and a second line. Returns the Button.
static func tile(icon_id: String, title: String, sub: String, color: Color, min_h: float = 76.0) -> Button:
	var b := Button.new()
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_ALL
	b.custom_minimum_size = Vector2(0, min_h)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.clip_contents = true
	b.add_theme_stylebox_override("normal", UI.box(Color(color.r, color.g, color.b, 0.12), 14, Color(color.r, color.g, color.b, 0.45), 1, 8))
	b.add_theme_stylebox_override("hover", UI.box(Color(color.r, color.g, color.b, 0.2), 14, Color(color.r, color.g, color.b, 0.7), 1, 8))
	b.add_theme_stylebox_override("pressed", UI.box(Color(color.r, color.g, color.b, 0.32), 14, Color.WHITE, 3, 8))
	b.add_theme_stylebox_override("hover_pressed", UI.box(Color(color.r, color.g, color.b, 0.4), 14, Color.WHITE, 3, 8))
	var m := MarginContainer.new()
	m.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 8)
	b.add_child(m)
	var h: HBoxContainer = UI.hbox(10)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.add_child(h)
	var ic: IconRect = UI.icon(icon_id, 38.0, color)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(ic)
	var v: VBoxContainer = UI.vbox(0)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_child(v)
	var t: Label = UI.label(title, 22, UI.TEXT)
	t.clip_text = true
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(t)
	var s: Label = UI.label(sub, 20, UI.DIM)
	s.clip_text = true
	s.mouse_filter = Control.MOUSE_FILTER_IGNORE
	s.name = "Sub"
	v.add_child(s)
	return b


static func set_tile_sub(b: Button, text: String, color: Color = UI.DIM) -> void:
	var s: Label = b.find_child("Sub", true, false)
	if s != null:
		s.text = text
		s.add_theme_color_override("font_color", color)
