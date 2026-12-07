class_name Evolution
extends RefCounted
## The DNA tree (which traits can be unlocked and what they cost), cell division and body editing. All validated: the server and offline game share it.


static func owned_count(o: Organism) -> int:
	var n: int = 0
	for m in o.genome.mutations:
		if String(Content.mutations.get(m, {}).get("rarity", "viral")) != "viral":
			n += 1
	return n


## Each acquired mutation makes the next one dearer (quadratic, so late evolution is a real investment).
static func scale(o: Organism) -> float:
	var n: float = owned_count(o)
	return 1.0 + Content.b("evo_growth") * n + Content.b("evo_growth2") * n * n


## DNA price of a trait for this organism, right now. DNA is the only thing a trait costs.
static func cost(o: Organism, mid: String) -> float:
	return float(Content.mutations[mid]["dna"]) * scale(o) * (1.0 - clampf(float(o.stats.get("evo_discount", 0.0)), 0.0, 0.6))


## Price of the cheapest trait the organism could unlock next (the next evolutionary milestone).
static func threshold(o: Organism) -> float:
	_refresh(o)
	if o.evo_avail.is_empty():
		return Content.b("evo_base") * scale(o)
	return o.evo_next


# ---- the DNA tree -------------------------------------------------------------------------
# Every branch (category) is a tree: a trait names its parent in `requires`, roots name none.
# Any trait whose parent is owned can be unlocked with DNA; nothing is random.

static func parent_of(mid: String) -> String:
	var req: Array = Content.mutations.get(mid, {}).get("requires", [])
	return String(req[0]) if not req.is_empty() else ""


static func children_of(mid: String) -> Array:
	var out: Array = []
	for other in Content.mutation_ids:
		if parent_of(other) == mid and Content.mutations[other]["rarity"] != "viral":
			out.append(other)
	return out


static func depth_of(mid: String) -> int:
	var d: int = 0
	var p: String = parent_of(mid)
	while p != "" and d < 16:
		d += 1
		p = parent_of(p)
	return d


## Traits of one branch in tree order: each root followed by its descendants, depth first.
static func branch(cat: String) -> Array:
	var out: Array = []
	for mid in Content.mutation_ids:
		var m: Dictionary = Content.mutations[mid]
		if m["cat"] == cat and m["rarity"] != "viral" and parent_of(mid) == "":
			_walk(mid, out)
	return out


static func _walk(mid: String, out: Array) -> void:
	out.append(mid)
	for c in children_of(mid):
		_walk(c, out)


## Layout of a branch for drawing: [{id, parent, depth, col}], `col` in leaf-slot units (fractional
## for a parent centred over its children) plus the number of leaf slots under "width".
static func branch_layout(cat: String) -> Dictionary:
	var nodes: Array = []
	var next_col: Array = [0.0]
	var max_depth: int = 0
	for mid in Content.mutation_ids:
		var m: Dictionary = Content.mutations[mid]
		if m["cat"] == cat and m["rarity"] != "viral" and parent_of(mid) == "":
			_place(mid, 0, nodes, next_col)
	for n in nodes:
		max_depth = maxi(max_depth, int(n["depth"]))
	return {"nodes": nodes, "width": maxi(int(next_col[0]), 1), "depth": max_depth + 1}


static func _place(mid: String, depth: int, nodes: Array, next_col: Array) -> float:
	var kids: Array = children_of(mid)
	var col: float = 0.0
	var entry: Dictionary = {"id": mid, "parent": parent_of(mid), "depth": depth, "col": 0.0}
	nodes.append(entry)
	if kids.is_empty():
		col = next_col[0]
		next_col[0] = float(next_col[0]) + 1.0
	else:
		var first: float = 0.0
		var last: float = 0.0
		for i in kids.size():
			var c: float = _place(String(kids[i]), depth + 1, nodes, next_col)
			if i == 0:
				first = c
			last = c
		col = (first + last) * 0.5
	entry["col"] = col
	return col


static func eligible(o: Organism, mid: String) -> bool:
	var m: Dictionary = Content.mutations.get(mid, {})
	if m.is_empty() or m["rarity"] == "viral" or o.genome.mutations.has(mid):
		return false
	return compatible(o, mid, true)


## Prerequisite / exclusion check. `prereqs` false is used by gene vectors that bypass requirements.
static func compatible(o: Organism, mid: String, prereqs: bool) -> bool:
	var m: Dictionary = Content.mutations[mid]
	var owned: Array = o.genome.mutations
	if owned.has(mid):
		return false
	for ex in m["excludes"]:
		if owned.has(ex):
			return false
	for om in owned:
		if (Content.mutations.get(om, {}).get("excludes", []) as Array).has(mid):
			return false
	if not prereqs:
		return true
	for r in m["requires"]:
		if not owned.has(r):
			return false
	if not m["requires_any"].is_empty():
		var ok: bool = false
		for r in m["requires_any"]:
			if owned.has(r):
				ok = true
				break
		if not ok:
			return false
	return o.cells.size() >= int(m["requires_cells"])


## Why a trait cannot be unlocked right now, in words for the player. "" when it can (DNA aside).
static func locked_reason(o: Organism, mid: String) -> String:
	var m: Dictionary = Content.mutations.get(mid, {})
	if m.is_empty():
		return "Unknown trait"
	var owned: Array = o.genome.mutations
	if owned.has(mid):
		return "Owned"
	if m["rarity"] == "viral":
		return "Only a virus can give this"
	for ex in m["excludes"]:
		if owned.has(ex):
			return "Cannot be combined with %s" % String(Content.mutations[ex]["name"])
	for om in owned:
		if (Content.mutations.get(om, {}).get("excludes", []) as Array).has(mid):
			return "Cannot be combined with %s" % String(Content.mutations[om]["name"])
	for r in m["requires"]:
		if not owned.has(r):
			return "Unlock %s first" % String(Content.mutations[r]["name"])
	if not m["requires_any"].is_empty():
		var ok: bool = false
		for r in m["requires_any"]:
			if owned.has(r):
				ok = true
		if not ok:
			return "Unlock %s first" % String(Content.mutations[m["requires_any"][0]]["name"])
	if o.cells.size() < int(m["requires_cells"]):
		return "Grow to %d cells first" % int(m["requires_cells"])
	return ""


## Node state for the tree screen: "owned", "ready" (can be unlocked now), "short" (reachable, not
## enough DNA yet), "locked" (a parent or a size requirement is missing) or "blocked" (excluded).
static func node_state(o: Organism, mid: String) -> String:
	if o.genome.mutations.has(mid):
		return "owned"
	if eligible(o, mid):
		return "ready" if o.dna >= cost(o, mid) else "short"
	var m: Dictionary = Content.mutations[mid]
	for ex in m["excludes"]:
		if o.genome.mutations.has(ex):
			return "blocked"
	for om in o.genome.mutations:
		if (Content.mutations.get(om, {}).get("excludes", []) as Array).has(mid):
			return "blocked"
	return "locked"


static func _refresh(o: Organism) -> void:
	if not o.evo_dirty:
		return
	o.evo_dirty = false
	o.evo_avail = []
	o.evo_next = INF
	for mid in Content.mutation_ids:
		if eligible(o, mid):
			o.evo_avail.append(mid)
			o.evo_next = minf(o.evo_next, cost(o, mid))
	o.evo_dna = -1.0


## Every trait the organism could unlock next, DNA aside, in content order.
static func available(o: Organism) -> Array:
	_refresh(o)
	return o.evo_avail


## Keeps `o.offers` equal to the traits that can be unlocked right now (reachable and affordable).
## Returns true when the first one becomes affordable, which is when the player is told.
static func update_offers(o: Organism, _rng: RandomNumberGenerator = null) -> bool:
	_refresh(o)
	if o.dna == o.evo_dna:
		return false
	o.evo_dna = o.dna
	var had: bool = not o.offers.is_empty()
	if o.dna < o.evo_next:
		if had:
			o.offers = []
		return false
	var out: Array = []
	for mid in o.evo_avail:
		if o.dna >= cost(o, mid):
			out.append(mid)
	o.offers = out
	return not had and not out.is_empty()


## Behavioural signals (0..1) that say which traits suit the way the organism has lived so far.
static func signals(o: Organism) -> Dictionary:
	var plant: float = o.counter("eaten_plant")
	var meat: float = o.counter("eaten_meat")
	var debris: float = o.counter("eaten_debris")
	var total: float = plant + meat + debris + 4.0
	var dealt: float = o.counter("dmg_dealt")
	var taken: float = o.counter("dmg_taken")
	var hunt: float = dealt / (dealt + 120.0)
	var hurt: float = taken / (taken + 120.0)
	var sz: float = clampf(o.cells.size() / 12.0, 0.0, 1.0)
	return {
		"plant": plant / total, "meat": meat / total, "debris": debris / total, "hunt": hunt, "hurt": hurt,
		"flee": hurt * (1.0 - hunt), "size": sz, "small": 1.0 - sz if o.cells.size() <= 4 else 0.0,
		"starve": o.counter("starve_time") / (o.counter("starve_time") + 15.0),
		"infected": o.counter("infections") / (o.counter("infections") + 1.5),
		"anoxia": o.counter("anoxia_time") / (o.counter("anoxia_time") + 10.0),
		"heat": o.counter("heat_time") / (o.counter("heat_time") + 6.0),
		"dark": float(o.visited.get("depths", 0.0)) / (float(o.visited.get("depths", 0.0)) + 30.0),
		"poisoned": o.counter("toxin_time") / (o.counter("toxin_time") + 6.0),
		"ally": o.counter("ally_time") / (o.counter("ally_time") + 20.0),
	}


## How well a trait fits the organism's behaviour and surroundings (used for the "suggested" hint).
static func fit(o: Organism, mid: String, sig: Dictionary) -> float:
	var m: Dictionary = Content.mutations[mid]
	var w: float = float(m["env"].get(o.biome, 1.0))
	var bonus: float = 0.0
	for k in m["affinity"]:
		bonus += float(m["affinity"][k]) * float(sig.get(k, 0.0))
	return w * (1.0 + 2.0 * bonus)


## The reachable trait that best fits how the organism has been living. A hint, never a rule.
static func suggested(o: Organism) -> String:
	var sig: Dictionary = signals(o)
	var best: String = ""
	var bw: float = 1.05   # nothing is suggested until behaviour or habitat points somewhere
	for mid in available(o):
		var w: float = fit(o, mid, sig)
		if w > bw:
			bw = w
			best = mid
	return best


## The next trait to unlock on the way to `mid`: `mid` itself when its parent is owned, otherwise the
## nearest missing ancestor. "" when the trait is owned or its path is closed.
static func step_toward(o: Organism, mid: String) -> String:
	if not Content.mutations.has(mid) or o.genome.mutations.has(mid):
		return ""
	var cur: String = mid
	var guard: int = 0
	while guard < 16:
		guard += 1
		if eligible(o, cur):
			return cur
		var p: String = parent_of(cur)
		if p == "" or o.genome.mutations.has(p):
			return ""   # blocked by an exclusion or a size requirement, not by a missing parent
		cur = p
	return ""


static func choose(o: Organism, mid: String) -> String:
	var m: Dictionary = Content.mutations.get(mid, {})
	if m.is_empty():
		return "unknown trait"
	if o.genome.mutations.has(mid):
		return "already owned"
	if not eligible(o, mid):
		var why: String = locked_reason(o, mid)
		return why if why != "" else "not available"
	var c: float = cost(o, mid)
	if o.dna < c:
		return "not enough DNA"
	o.dna -= c
	grant(o, mid)
	update_offers(o)
	return ""


## Adds a mutation without cost (used by `choose`, viruses and archetype setup).
static func grant(o: Organism, mid: String) -> void:
	if o.genome.mutations.has(mid) or not Content.mutations.has(mid):
		return
	o.genome.mutations.append(mid)
	o.recalc()
	o.count("mutations")
	o.log_event("mutation", mid)


static func unlocked(o: Organism, type: String) -> bool:
	var d: Dictionary = Content.cells.get(type, {})
	if d.is_empty():
		return false
	var req: Array = d.get("requires_any", [])
	if req.is_empty():
		return true
	for r in req:
		if o.genome.mutations.has(r):
			return true
	return false


static func max_cells(o: Organism) -> int:
	if o.is_boss:
		return int(Content.b("boss_max_cells"))
	return mini(int(o.stats["max_cells"]), int(Content.b("hard_max_cells")))


static func div_cost(o: Organism, type: String) -> float:
	return float(Content.cells[type]["cost"]) * (1.0 + Content.b("div_cost_growth") * o.cells.size()) * float(o.stats["div_cost"])


static func can_divide(o: Organism, type: String) -> String:
	if not Content.cells.has(type):
		return "unknown cell type"
	if type == "core" and not o.flag("distributed_vital"):
		return "extra cores need Distributed Vital Structures"
	if not unlocked(o, type):
		return "cell type locked"
	if o.cells.size() >= max_cells(o):
		return "cell limit reached"
	if o.div_cd > 0.0:
		return "still dividing"
	if o.biomass < div_cost(o, type):
		return "not enough biomass"
	return ""


## Automatic placement: picks a sensible free slot for the given cell type (front = +x in body space).
static func auto_slot(o: Organism, type: String) -> Vector2i:
	var slots: Array[Vector2i] = o.free_slots()
	if slots.is_empty():
		return Vector2i(999, 999)
	# prefer regrowing an unfilled blueprint position of the same type
	var bp: Dictionary = o.genome.blueprint_map()
	for s in slots:
		if bp.get(s, "") == type:
			return s
	var best: Vector2i = slots[0]
	var best_score: float = -1e9
	var sp: float = Content.b("hex_spacing", 24.0)
	for s in slots:
		var p: Vector2 = Hex.to_local(s, sp) / sp
		var dist: float = p.length()
		var nb: int = 0
		for d in Hex.DIRS:
			if o.cell_map.has(s + d):
				nb += 1
		var sc: float = 0.0
		match type:
			"propulsion":
				sc = -p.x * 2.0 - absf(p.y) * 0.4 - dist * 0.3
			"offensive":
				sc = p.x * 1.6 + dist * 0.5 - absf(p.y) * 0.2
			"sensory":
				sc = p.x * 1.2 + dist * 0.3
			"digestive":
				sc = p.x * 1.0 - dist * 0.6
			"defensive":
				sc = dist * 1.0 + p.x * 0.3 - nb * 0.1
			"photosynthetic":
				sc = dist * 0.5 - absf(p.x) * 0.2 + nb * 0.1
			_:
				sc = -dist * 1.5 + nb * 0.5
		sc += (s.x * 0.013 + s.y * 0.007)  # deterministic tie-break
		if sc > best_score:
			best_score = sc
			best = s
	return best


static func divide(o: Organism, type: String, slot: Vector2i, auto: bool) -> String:
	var err: String = can_divide(o, type)
	if err != "":
		return err
	if auto:
		slot = auto_slot(o, type)
	if absi(slot.x) > 30 or absi(slot.y) > 30 or not o.free_slots().has(slot):
		return "invalid position"
	o.biomass -= div_cost(o, type)
	var cdm: float = maxf(1.0 + float(o.stats["div_cd_scale"]), 0.3)
	o.div_cd = Content.b("div_cooldown") * cdm
	o.add_cell(slot, type)
	o.count("divisions")
	o.log_event("cell", type)
	return ""


## Editor: change the type of an existing cell (pays the difference, minimum 40% of the new cell's cost).
static func convert(o: Organism, slot: Vector2i, type: String) -> String:
	var c: Cell = o.cell_map.get(slot)
	if c == null:
		return "no cell there"
	if c.type == type:
		return "already that type"
	if not unlocked(o, type):
		return "cell type locked"
	if type == "core" and not o.flag("distributed_vital"):
		return "extra cores need Distributed Vital Structures"
	if c.type == "core":
		var cores: int = int(o.type_counts.get("core", 0))
		if cores <= 1:
			return "cannot convert the only core"
	var price: float = maxf(div_cost(o, type) - c.cost * 0.5, div_cost(o, type) * 0.4)
	if o.biomass < price:
		return "not enough biomass"
	o.biomass -= price
	var frac: float = c.hp / c.max_hp
	o.remove_cell(c)
	for bc in o.genome.cells:
		if int(bc[0]) == slot.x and int(bc[1]) == slot.y:
			bc[2] = type
	var nc: Cell = o.add_cell(slot, type)
	nc.hp = nc.max_hp * frac
	o.log_event("convert", type)
	return ""


## Editor: remove a cell from the body and blueprint (refunds 35%). Must keep the organism connected and vital.
static func prune(o: Organism, slot: Vector2i) -> String:
	var c: Cell = o.cell_map.get(slot)
	if c == null:
		# allow removing a not-yet-regrown blueprint entry
		for i in o.genome.cells.size():
			var bc: Array = o.genome.cells[i]
			if int(bc[0]) == slot.x and int(bc[1]) == slot.y:
				o.genome.cells.remove_at(i)
				o.missing.erase(slot)
				return ""
		return "no cell there"
	if o.cells.size() <= 1:
		return "cannot remove the last cell"
	if c.type == "core" and int(o.type_counts.get("core", 0)) <= 1:
		return "cannot remove the only core"
	var keys: Array = []
	for other in o.cells:
		if other != c:
			keys.append(other.h)
	if not Hex.connected(keys):
		return "would split the organism"
	o.remove_cell(c)
	for i in o.genome.cells.size():
		var bc: Array = o.genome.cells[i]
		if int(bc[0]) == slot.x and int(bc[1]) == slot.y:
			o.genome.cells.remove_at(i)
			break
	o.missing.erase(slot)
	o.recalc()
	o.biomass = minf(o.biomass + c.cost * 0.35, float(o.stats["biomass_cap"]))
	return ""


static func set_loadout(o: Organism, wanted: Array) -> String:
	var out: Array = []
	for a in wanted:
		if not (a is String) or not o.all_abilities.has(a) or out.has(a) or out.size() >= 3:
			return "invalid loadout"
		out.append(a)
	o.genome.loadout = out
	o.recalc()
	return ""
