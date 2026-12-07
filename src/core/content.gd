class_name Content
extends RefCounted
## Data-driven content database. Everything gameplay-relevant is loaded from res://data/*.json.

static var loaded: bool = false
static var balance: Dictionary = {}
static var cells: Dictionary = {}
static var cell_ids: Array = []
static var mutations: Dictionary = {}
static var mutation_ids: Array = []
static var mutation_cats: Array = []   # branches of the DNA tree, in display order
static var abilities: Dictionary = {}
static var viruses: Dictionary = {}
static var virus_ids: Array = []
static var biomes: Dictionary = {}
static var biome_ids: Array = []
static var biome_cfg: Dictionary = {}
static var events: Dictionary = {}
static var event_cfg: Dictionary = {}
static var species: Dictionary = {}
static var species_ids: Array = []
static var name_parts: Dictionary = {}
static var bosses: Dictionary = {}
static var boss_ids: Array = []
static var achievements: Array = []
static var cosmetics: Array = []
static var challenges: Dictionary = {}
static var foods: Array = []          # index -> food def
static var food_index: Dictionary = {} # name -> index


static func ensure() -> void:
	if loaded:
		return
	loaded = true
	balance = load_json("res://data/balance.json")
	_index(load_json("res://data/cells.json").get("cells", []), cells, cell_ids)
	var mut_file: Dictionary = load_json("res://data/mutations.json")
	_index(mut_file.get("mutations", []), mutations, mutation_ids)
	mutation_cats = mut_file.get("categories", [])
	_index(load_json("res://data/abilities.json").get("abilities", []), abilities, [])
	_index(load_json("res://data/viruses.json").get("viruses", []), viruses, virus_ids)
	biome_cfg = load_json("res://data/biomes.json")
	_index(biome_cfg.get("biomes", []), biomes, biome_ids)
	event_cfg = load_json("res://data/events.json")
	_index(event_cfg.get("events", []), events, [])
	var sp: Dictionary = load_json("res://data/species.json")
	_index(sp.get("species", []), species, species_ids)
	name_parts = sp.get("name_parts", {})
	_index(load_json("res://data/bosses.json").get("bosses", []), bosses, boss_ids)
	achievements = load_json("res://data/achievements.json").get("achievements", [])
	cosmetics = load_json("res://data/cosmetics.json").get("cosmetics", [])
	challenges = load_json("res://data/challenges.json")
	foods.clear()
	food_index.clear()
	for fname in balance.get("food_types", []):
		var fd: Dictionary = balance["foods"][fname].duplicate()
		fd["id"] = fname
		food_index[fname] = foods.size()
		foods.append(fd)
	for m in mutations.values():
		for k in ["requires", "requires_any", "excludes", "flags"]:
			if not m.has(k):
				m[k] = []
		for k in ["mods", "cell_mods", "affinity", "env"]:
			if not m.has(k):
				m[k] = {}
		if not m.has("ability"):
			m["ability"] = ""
		if not m.has("upkeep"):
			m["upkeep"] = 0.0
		if not m.has("requires_cells"):
			m["requires_cells"] = 0
		m["passive"] = m["ability"] == ""


static func _index(list: Array, into: Dictionary, ids: Array) -> void:
	into.clear()
	ids.clear()
	for d in list:
		into[d["id"]] = d
		ids.append(d["id"])


static func load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var txt: String = FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(txt)
	if parsed is Dictionary:
		return parsed
	push_error("Content: failed to parse %s" % path)
	return {}


static func b(key: String, default: float = 0.0) -> float:
	return float(balance.get(key, default))


## Structural validation of all definitions. Returns a list of human-readable problems.
static func validate() -> Array:
	ensure()
	var errs: Array = []
	for id in mutation_ids:
		var m: Dictionary = mutations[id]
		for k in ["name", "desc", "cat", "rarity", "dna", "biomass", "visual"]:
			if not m.has(k):
				errs.append("mutation %s lacks %s" % [id, k])
		for r in m["requires"] + m["requires_any"] + m["excludes"]:
			if not mutations.has(r):
				errs.append("mutation %s references unknown %s" % [id, r])
		if m["ability"] != "" and not abilities.has(m["ability"]):
			errs.append("mutation %s has unknown ability %s" % [id, m["ability"]])
		for ct in m["cell_mods"].keys():
			if not cells.has(ct):
				errs.append("mutation %s cell_mods unknown cell %s" % [id, ct])
		if m["mods"].is_empty() and m["cell_mods"].is_empty() and m["flags"].is_empty() and m["ability"] == "":
			errs.append("mutation %s has no gameplay effect" % id)
		# the DNA tree: at most one parent, in the same branch, and no cycles
		if not mutation_cats.has(m.get("cat", "")):
			errs.append("mutation %s is in unknown branch %s" % [id, m.get("cat", "")])
		if m["requires"].size() > 1 or not m["requires_any"].is_empty():
			errs.append("mutation %s must have a single parent on the DNA tree" % id)
		elif m["requires"].size() == 1 and mutations.has(m["requires"][0]):
			var par: Dictionary = mutations[m["requires"][0]]
			if par.get("cat", "") != m.get("cat", ""):
				errs.append("mutation %s has a parent in another branch" % id)
			if par.get("rarity", "") == "viral":
				errs.append("mutation %s hangs under a viral mutation" % id)
			var seen: Dictionary = {id: true}
			var cur: String = String(m["requires"][0])
			while cur != "":
				if seen.has(cur):
					errs.append("mutation %s is part of a cycle on the DNA tree" % id)
					break
				seen[cur] = true
				var req: Array = mutations.get(cur, {}).get("requires", [])
				cur = String(req[0]) if not req.is_empty() else ""
	for id in cell_ids:
		for r in cells[id].get("requires_any", []):
			if not mutations.has(r):
				errs.append("cell %s requires unknown mutation %s" % [id, r])
	for id in species_ids:
		var s: Dictionary = species[id]
		for ct in s.get("plan", []):
			if not cells.has(ct):
				errs.append("species %s plan unknown cell %s" % [id, ct])
		for mu in s.get("mutations", []) + s.get("wish", []):
			if not mutations.has(mu):
				errs.append("species %s unknown mutation %s" % [id, mu])
		for bi in s.get("biomes", {}).keys():
			if not biomes.has(bi):
				errs.append("species %s unknown biome %s" % [id, bi])
	for id in boss_ids:
		for ring in bosses[id].get("rings", []):
			for ct in ring:
				if ct != "" and not cells.has(ct):
					errs.append("boss %s unknown cell %s" % [id, ct])
		for mu in bosses[id].get("mutations", []):
			if not mutations.has(mu):
				errs.append("boss %s unknown mutation %s" % [id, mu])
	for id in virus_ids:
		for g in viruses[id].get("grants", []):
			if not mutations.has(g):
				errs.append("virus %s grants unknown %s" % [id, g])
	for bi in biome_ids:
		for f in biomes[bi].get("food", {}).keys():
			if not food_index.has(f):
				errs.append("biome %s unknown food %s" % [bi, f])
		for v in biomes[bi].get("virus_mix", {}).keys():
			if not viruses.has(v):
				errs.append("biome %s unknown virus %s" % [bi, v])
	return errs
