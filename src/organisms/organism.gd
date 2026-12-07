class_name Organism
extends RefCounted
## A living thing: a connected graph of cells sharing resources, driven by a genome.

var id: int = 0
var owner: int = -1            # controlling player slot, -1 for autonomous organisms
var species: String = ""       # AI archetype id ("" for player lineages)
var name: String = ""
var genome: Genome
var cells: Array[Cell] = []
var cell_map: Dictionary = {}  # Vector2i -> Cell
var next_cell_id: int = 1

var pos: Vector2 = Vector2.ZERO
var vel: Vector2 = Vector2.ZERO
var push: Vector2 = Vector2.ZERO   # decaying impulse velocity (dashes, knockback)
var rot: float = 0.0
var ppos: Vector2 = Vector2.ZERO   # previous-tick transform, for render interpolation
var prot: float = 0.0
var radius: float = 16.0

var biomass: float = 0.0
var energy: float = 0.0
var dna: float = 0.0
var stats: Dictionary = {}
var flags: Dictionary = {}
var type_counts: Dictionary = {}
var all_abilities: Array = []  # every active ability granted by the genome
var abilities: Array = []      # equipped (max 3)
var cooldowns: Dictionary = {}
var effects: Dictionary = {}   # status -> seconds remaining
var offers: Array = []         # traits on the DNA tree that can be unlocked right now (derived, see Evolution)
var evo_dirty: bool = true     # the caches below are stale: mutations or cell count changed
var evo_avail: Array = []      # traits whose requirements are met, DNA aside
var evo_next: float = INF      # price of the cheapest of them
var evo_dna: float = -1.0      # DNA when `offers` was last derived
var immune_memory: Array = []
var counters: Dictionary = {}
var history: Array = []        # evolution timeline entries {t, k, id}
var visited: Dictionary = {}   # biome id -> seconds spent
var missing: Dictionary = {}   # Vector2i -> seconds since lost (regrowth)

var input_move: Vector2 = Vector2.ZERO
var input_abilities: int = 0   # bitmask of ability slots pressed this tick
var brain: RefCounted = null

var alive: bool = true
var age: float = 0.0
var stage: int = 1
var max_stage: int = 1
var lineage: int = 0
var parent_id: int = -1
var generation: int = 0
var team: int = 0
var is_boss: bool = false
var boss_id: String = ""
var bonds: Array = []          # ids of organisms fused into a temporary colony with this one
var attach_to: int = -1        # host organism id when latched as a parasite
var attach_off: Vector2 = Vector2.ZERO
var last_hit_by: int = -1
var last_hit_t: float = -100.0
var last_hit_kind: String = ""     # kind of the most recent damage (bite, toxin, virus, starve, heat, env ...)
var div_cd: float = 0.0
var repro_cd: float = 0.0
var struct_ver: int = 0
var env: Dictionary = {}       # last sampled environment
var biome: String = "sunlit"
var starving: bool = false
var stress: float = 0.0        # environmental stress indicator 0..1
var hp_cache: float = 1.0
var score: float = 0.0
var scars: int = 0


static func create(p_id: int, p_genome: Genome, p_pos: Vector2) -> Organism:
	var o := Organism.new()
	o.id = p_id
	o.genome = p_genome
	o.pos = p_pos
	o.ppos = p_pos
	o.lineage = p_id
	for c in p_genome.cells:
		o._make_cell(Vector2i(int(c[0]), int(c[1])), String(c[2]))
	o.recalc()
	for c in o.cells:
		c.hp = c.max_hp
	o.energy = minf(Content.b("start_energy"), float(o.stats["energy_cap"]))
	o.biomass = Content.b("start_biomass")
	o.dna = Content.b("start_dna")
	o.update_world()
	return o


func _make_cell(h: Vector2i, type: String) -> Cell:
	var d: Dictionary = Content.cells[type]
	var c := Cell.new()
	c.id = next_cell_id
	next_cell_id += 1
	c.type = type
	c.h = h
	c.rest = Hex.to_local(h, Content.b("hex_spacing", 24.0))
	c.orient = c.rest.angle() if h != Vector2i.ZERO else 0.0
	c.radius = float(d["radius"])
	c.max_hp = float(d["hp"])
	c.hp = c.max_hp
	c.upkeep = float(d["upkeep"])
	c.cost = float(d["cost"])
	c.mass = float(d["mass"])
	cells.append(c)
	cell_map[h] = c
	return c


## Adds a living cell (and records it in the genome blueprint when `to_blueprint`).
func add_cell(h: Vector2i, type: String, to_blueprint: bool = true) -> Cell:
	if cell_map.has(h):
		return null
	var c: Cell = _make_cell(h, type)
	if to_blueprint:
		var found: bool = false
		for bc in genome.cells:
			if int(bc[0]) == h.x and int(bc[1]) == h.y:
				bc[2] = type
				found = true
		if not found:
			genome.cells.append([h.x, h.y, type])
	missing.erase(h)
	recalc()
	c.hp = c.max_hp
	return c


func remove_cell(c: Cell) -> void:
	cells.erase(c)
	cell_map.erase(c.h)


func neighbors(c: Cell) -> Array[Cell]:
	var out: Array[Cell] = []
	for d in Hex.DIRS:
		var n: Cell = cell_map.get(c.h + d)
		if n != null:
			out.append(n)
	return out


## Free lattice positions adjacent to living cells (the organism's connection points).
func free_slots() -> Array[Vector2i]:
	var seen: Dictionary = {}
	var out: Array[Vector2i] = []
	for c in cells:
		for d in Hex.DIRS:
			var n: Vector2i = c.h + d
			if not cell_map.has(n) and not seen.has(n):
				seen[n] = true
				out.append(n)
	return out


func connection_points(c: Cell) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for d in Hex.DIRS:
		if not cell_map.has(c.h + d):
			out.append(c.h + d)
	return out


## Connected components of the cell graph.
func groups() -> Array:
	var seen: Dictionary = {}
	var out: Array = []
	for c in cells:
		if seen.has(c.h):
			continue
		var grp: Array[Cell] = []
		var stack: Array[Cell] = [c]
		seen[c.h] = true
		while not stack.is_empty():
			var cur: Cell = stack.pop_back()
			grp.append(cur)
			for d in Hex.DIRS:
				var n: Cell = cell_map.get(cur.h + d)
				if n != null and not seen.has(n.h):
					seen[n.h] = true
					stack.append(n)
		out.append(grp)
	return out


func has_vital() -> bool:
	for c in cells:
		if c.type == "core":
			return true
	return false


func core_cell() -> Cell:
	for c in cells:
		if c.type == "core":
			return c
	return cells[0] if not cells.is_empty() else null


func has_mutation(m: String) -> bool:
	return genome.mutations.has(m)


func flag(f: String) -> bool:
	return flags.has(f)


func total_hp() -> float:
	var s: float = 0.0
	for c in cells:
		s += c.hp
	return s


func total_max_hp() -> float:
	var s: float = 0.0
	for c in cells:
		s += c.max_hp
	return maxf(s, 1.0)


func infected_cells() -> int:
	var n: int = 0
	for c in cells:
		if not c.inf.is_empty():
			n += 1
	return n


func count(key: String, amount: float = 1.0) -> void:
	counters[key] = float(counters.get(key, 0.0)) + amount


func counter(key: String) -> float:
	return float(counters.get(key, 0.0))


func log_event(kind: String, what: String) -> void:
	if history.size() < 200:
		history.append({"t": snappedf(age, 0.1), "k": kind, "id": what})


func effect(e: String) -> float:
	return float(effects.get(e, 0.0))


## Recomputes every derived characteristic from cells + genome. Call after any structural change.
func recalc() -> void:
	evo_dirty = true
	var bal: Dictionary = Content.balance
	var st: Dictionary = bal["base_stats"].duplicate()
	var cs: Dictionary = {}
	var mass: float = 0.0
	var upkeep: float = 0.0
	type_counts = {}
	for c in cells:
		var d: Dictionary = Content.cells[c.type]
		mass += c.mass
		upkeep += c.upkeep
		type_counts[c.type] = int(type_counts.get(c.type, 0)) + 1
		var ds: Dictionary = d["stats"]
		for k in ds:
			cs[k] = float(cs.get(k, 0.0)) + float(ds[k])
	flags = {}
	all_abilities = []
	for mid in genome.mutations:
		var m: Dictionary = Content.mutations.get(mid, {})
		if m.is_empty():
			continue
		var mods: Dictionary = m["mods"]
		for k in mods:
			st[k] = float(st.get(k, 0.0)) + float(mods[k])
		upkeep += float(m["upkeep"])
		var cm: Dictionary = m["cell_mods"]
		for ct in cm:
			var n: int = int(type_counts.get(ct, 0))
			if n > 0:
				for k in cm[ct]:
					cs[k] = float(cs.get(k, 0.0)) + float(cm[ct][k]) * n
		for f in m["flags"]:
			flags[f] = true
		if m["ability"] != "" and not all_abilities.has(m["ability"]):
			all_abilities.append(m["ability"])
	var spec: float = 1.0 + float(st.get("specialist", 0.0))
	for k in ["photo", "local_regen", "immunity", "sense", "contact_dmg"]:
		if cs.has(k):
			cs[k] = float(cs[k]) * spec
	for k in cs:
		st[k] = float(st.get(k, 0.0)) + float(cs[k])
	if scars > 0:
		st["hp_scale"] = float(st["hp_scale"]) - 0.06 * scars
	var caps: Dictionary = bal["stat_caps"]
	for k in caps:
		if st.has(k):
			st[k] = minf(float(st[k]), float(caps[k]))
	var floors: Dictionary = bal["stat_floors"]
	for k in floors:
		if st.has(k):
			st[k] = maxf(float(st[k]), float(floors[k]))
	st["hp_scale"] = maxf(float(st["hp_scale"]), 0.4)
	mass = maxf(mass, 0.5)
	st["mass"] = mass
	var eff_mass: float = 1.0 + maxf(mass - 1.0, 0.0) * (1.0 - clampf(float(st.get("mass_relief", 0.0)), 0.0, 0.6))
	st["speed"] = float(st["thrust"]) * float(st["thrust_scale"]) / pow(eff_mass, float(bal["mass_speed_exp"])) * float(st["speed_scale"])
	# small unarmed organisms are nimble: a young cell can outrun what it cannot yet fight
	var nimble_cells: float = float(bal.get("nimble_cells", 4.0))
	if not is_boss and float(cells.size()) < nimble_cells and nimble_cells > 1.0 and int(type_counts.get("offensive", 0)) == 0:
		st["speed"] = float(st["speed"]) * (1.0 + float(bal.get("nimble_bonus", 0.0)) * (nimble_cells - float(cells.size())) / (nimble_cells - 1.0))
	st["accel_f"] = float(st["accel"]) * float(st["accel_scale"])
	st["turn_f"] = float(st["turn"]) * float(st["turn_scale"]) / pow(mass, 0.3)
	st["upkeep"] = upkeep * float(st["upkeep_scale"])
	st["energy_cap"] = maxf(float(st["energy_cap"]) * float(st["energy_cap_scale"]), 10.0)
	st["biomass_cap"] = maxf(float(st["biomass_cap"]) * float(st["biomass_cap_scale"]), 10.0)
	st["sense_f"] = float(st["sense"]) * float(st["sense_scale"])
	st["move_cost_f"] = (float(bal["move_cost"]) + float(st.get("move_cost_add", 0.0))) * pow(mass, float(bal["move_cost_mass_exp"]))
	st["cell_contact"] = float(Content.cells["offensive"]["stats"]["contact_dmg"]) * spec * float(st["contact_scale"])
	st["photo"] = float(st.get("photo", 0.0)) * (1.0 + float(st.get("photo_scale", 0.0)))
	for k in ["chemo", "absorb", "bite", "thorns", "poison", "armor_pierce", "crush", "lure", "ram_res", "current_grip", "dark_sense", "light_sense", "local_regen", "engulf", "fertility", "core_contact", "stun_touch", "starve_res", "share", "cold_tol", "regrow_scale", "div_cd_scale", "evo_discount", "self_armor"]:
		if not st.has(k):
			st[k] = 0.0
	stats = st
	var hp_scale: float = float(st["hp_scale"])
	var rad: float = 10.0
	for c in cells:
		var new_max: float = float(Content.cells[c.type]["hp"]) * hp_scale
		if absf(new_max - c.max_hp) > 0.01:
			var frac: float = c.hp / maxf(c.max_hp, 0.001)
			c.max_hp = new_max
			c.hp = new_max * frac
		rad = maxf(rad, c.rest.length() + c.radius)
	radius = rad
	# equipped abilities
	abilities = []
	for a in genome.loadout:
		if all_abilities.has(a) and abilities.size() < 3 and not abilities.has(a):
			abilities.append(a)
	for a in all_abilities:
		if abilities.size() < 3 and not abilities.has(a):
			abilities.append(a)
	# evolutionary stage = biological complexity
	var distinct: int = type_counts.size()
	var nm: int = genome.mutations.size()
	stage = 1
	for sd in bal["stages"]:
		if cells.size() >= int(sd["cells"]) and distinct >= int(sd["types"]) and nm >= int(sd["mutations"]):
			stage = int(sd["stage"])
	max_stage = maxi(max_stage, stage)
	var n_off: int = int(type_counts.get("offensive", 0))
	st["power"] = total_max_hp() / 45.0 + n_off * float(st["cell_contact"]) / 5.0 + float(st["bite"]) / 7.0 * minf(n_off, 3) \
		+ float(st["core_contact"]) / 4.0 + all_abilities.size() * 1.2 + float(st["thorns"]) * 6.0 + float(st["armor"]) * 8.0 + float(st["engulf"]) * 0.6
	struct_ver += 1
	energy = minf(energy, float(st["energy_cap"]))
	biomass = minf(biomass, float(st["biomass_cap"]))


func update_world() -> void:
	var cr: float = cos(rot)
	var sr: float = sin(rot)
	for c in cells:
		var lx: float = c.rest.x + c.off.x
		var ly: float = c.rest.y + c.off.y
		c.wpos = Vector2(pos.x + lx * cr - ly * sr, pos.y + lx * sr + ly * cr)


## Re-centres the lattice so `origin` becomes (0,0); used when fragments become independent.
func recenter(origin: Cell) -> void:
	var shift: Vector2i = origin.h
	var new_pos: Vector2 = origin.wpos
	cell_map.clear()
	for c in cells:
		c.h -= shift
		c.rest = Hex.to_local(c.h, Content.b("hex_spacing", 24.0))
		c.orient = c.rest.angle() if c.h != Vector2i.ZERO else 0.0
		c.off = Vector2.ZERO
		cell_map[c.h] = c
	pos = new_pos
	missing.clear()
	sync_blueprint()


## Makes the genome blueprint match the living body (used for fragments and offspring).
func sync_blueprint() -> void:
	genome.cells = []
	for c in cells:
		genome.cells.append([c.h.x, c.h.y, c.type])


func to_dict() -> Dictionary:
	var cl: Array = []
	for c in cells:
		cl.append(c.to_dict())
	var miss: Array = []
	for k in missing:
		miss.append([k.x, k.y, missing[k]])
	return {
		"id": id, "owner": owner, "species": species, "name": name, "genome": genome.to_dict(), "cells": cl, "ncid": next_cell_id,
		"px": pos.x, "py": pos.y, "vx": vel.x, "vy": vel.y, "rot": rot, "biomass": biomass, "energy": energy, "dna": dna,
		"cd": cooldowns.duplicate(), "fx": effects.duplicate(), "imm": immune_memory.duplicate(),
		"counters": counters.duplicate(), "history": history.duplicate(true), "visited": visited.duplicate(), "missing": miss,
		"age": age, "max_stage": max_stage, "lineage": lineage, "parent": parent_id, "gen": generation, "team": team,
		"boss": boss_id, "bonds": bonds.duplicate(), "attach": attach_to, "ax": attach_off.x, "ay": attach_off.y,
		"div_cd": div_cd, "repro_cd": repro_cd, "score": score, "scars": scars,
	}


static func from_dict(d: Dictionary) -> Organism:
	var o := Organism.new()
	o.id = int(d["id"])
	o.owner = int(d.get("owner", -1))
	o.species = String(d.get("species", ""))
	o.name = String(d.get("name", ""))
	o.genome = Genome.from_dict(d.get("genome", {}))
	for cd in d.get("cells", []):
		var hh := Vector2i(int(cd["q"]), int(cd["r"]))
		if not Content.cells.has(cd["t"]) or o.cell_map.has(hh):
			continue
		var c: Cell = o._make_cell(hh, String(cd["t"]))
		c.id = int(cd.get("id", c.id))
		c.hp = float(cd.get("hp", c.max_hp))
		c.inf = cd.get("inf", []).duplicate(true)
		c.mutations = cd.get("mu", []).duplicate()
		c.age = float(cd.get("age", 0.0))
	o.next_cell_id = maxi(int(d.get("ncid", 1)), o.next_cell_id)
	o.pos = Vector2(float(d.get("px", 0.0)), float(d.get("py", 0.0)))
	o.vel = Vector2(float(d.get("vx", 0.0)), float(d.get("vy", 0.0)))
	o.rot = float(d.get("rot", 0.0))
	o.scars = int(d.get("scars", 0))
	o.max_stage = int(d.get("max_stage", 1))
	var saved_hp: Array = []
	for c in o.cells:
		saved_hp.append(c.hp)
	o.biomass = 1e9
	o.energy = 1e9
	o.recalc()
	for i in o.cells.size():
		o.cells[i].hp = clampf(float(saved_hp[i]), 0.01, o.cells[i].max_hp)
	o.biomass = clampf(float(d.get("biomass", 0.0)), 0.0, float(o.stats["biomass_cap"]))
	o.energy = clampf(float(d.get("energy", 0.0)), 0.0, float(o.stats["energy_cap"]))
	o.dna = maxf(float(d.get("dna", 0.0)), 0.0)
	o.cooldowns = d.get("cd", {}).duplicate()
	o.effects = d.get("fx", {}).duplicate()
	o.immune_memory = d.get("imm", []).duplicate()
	o.counters = d.get("counters", {}).duplicate()
	o.history = d.get("history", []).duplicate(true)
	o.visited = d.get("visited", {}).duplicate()
	for m in d.get("missing", []):
		o.missing[Vector2i(int(m[0]), int(m[1]))] = float(m[2])
	o.age = float(d.get("age", 0.0))
	o.lineage = int(d.get("lineage", o.id))
	o.parent_id = int(d.get("parent", -1))
	o.generation = int(d.get("gen", 0))
	o.team = int(d.get("team", 0))
	o.boss_id = String(d.get("boss", ""))
	o.is_boss = o.boss_id != ""
	o.bonds = d.get("bonds", []).duplicate()
	for i in o.bonds.size():
		o.bonds[i] = int(o.bonds[i])
	o.attach_to = int(d.get("attach", -1))
	o.attach_off = Vector2(float(d.get("ax", 0.0)), float(d.get("ay", 0.0)))
	o.div_cd = float(d.get("div_cd", 0.0))
	o.repro_cd = float(d.get("repro_cd", 0.0))
	o.score = float(d.get("score", 0.0))
	o.update_world()
	return o
