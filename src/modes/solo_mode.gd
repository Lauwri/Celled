class_name SoloMode
extends GameMode
## Primordial survival: persistent offline world, lineage, objectives, optional permadeath.
## Also drives daily challenges (shared seed + rules + time limit) and the genome sandbox.

var objective_index: int = 0
var objectives_done: Array = []
var discovered: Dictionary = {}     # species id / boss id -> true (run-local, merged into the profile)
var threat: float = 1.0
var ramp_t: float = 0.0
var respawns: int = 0


func _init_mode() -> void:
	if opts.has("challenge"):
		var ch: Dictionary = opts["challenge"]
		if ch.has("events") and not bool(ch["events"]):
			sim.eco.events_enabled = false


func permadeath() -> bool:
	return bool(opts.get("permadeath", false)) or opts.has("challenge")


func _spawn_point(_rec: Dictionary) -> Vector2:
	var biome: String = "sunlit"
	if opts.has("challenge"):
		biome = String(opts["challenge"].get("start_biome", "sunlit"))
	return sim.safe_spawn_point(420.0, biome)


func add_player(slot: int, pname: String, genome: Genome = null) -> Organism:
	# continuing a stored lineage: start as a spore that carries the genome and regrows as it feeds
	var body: Array = []
	if genome != null and bool(opts.get("start_spore", false)):
		genome = genome.copy()
		body = genome.cells.duplicate(true)
		genome.cells = [[0, 0, "core"]]
	var o: Organism = super.add_player(slot, pname, genome)
	if not body.is_empty():
		o.genome.cells = body
		for bc in body:
			var hx := Vector2i(int(bc[0]), int(bc[1]))
			if hx != Vector2i.ZERO:
				o.missing[hx] = 0.0
	if opts.has("challenge"):
		for m in opts["challenge"].get("start_mutations", []):
			Evolution.grant(o, m)
		o.history = []
	if bool(opts.get("sandbox", false)):
		o.energy = float(o.stats["energy_cap"])
		o.biomass = float(o.stats["biomass_cap"])
		o.dna = 60.0
	return o


func objectives() -> Array:
	return Content.challenges.get("solo_objectives", [])


func current_objective() -> Dictionary:
	var objs: Array = objectives()
	if objective_index < objs.size() and not opts.has("challenge") and not bool(opts.get("sandbox", false)):
		return objs[objective_index]
	return {}


static func objective_progress(o: Organism, obj: Dictionary) -> float:
	match String(obj.get("type", "")):
		"counter":
			return o.counter(String(obj["key"]))
		"stage":
			return float(o.max_stage)
		"cells":
			return float(o.cells.size())
		"mutations":
			return float(o.genome.mutations.size())
		"biomes":
			return float(o.visited.size())
		"types":
			return float(o.type_counts.size())
	return 0.0


func _step_mode() -> void:
	var rec: Dictionary = players.get(0, {})
	if rec.is_empty():
		return
	var o: Organism = sim.orgs.get(int(rec["org"]))
	if o != null and sim.tick % 15 == 0:
		# objectives double as a gentle tutorial and as progressive challenges
		var obj: Dictionary = current_objective()
		if not obj.is_empty() and objective_progress(o, obj) >= float(obj["target"]):
			objectives_done.append(obj["id"])
			objective_index += 1
			o.dna += float(obj.get("reward_dna", 0.0))
			sim.emit("objective", {"id": obj["id"], "text": obj["text"], "reward": obj.get("reward_dna", 0), "slot": 0})
		# species discovery: anything that comes close is recorded
		for t in sim.query_orgs(o.pos, 330.0):
			var key: String = t.boss_id if t.is_boss else t.species
			if key != "" and not discovered.has(key) and not t.effects.has("camo"):
				discovered[key] = true
				sim.emit("discover", {"what": key, "boss": t.is_boss, "slot": 0, "x": t.pos.x, "y": t.pos.y})
	# progressive pressure: the world slowly grows more dangerous
	ramp_t += sim.dt
	if ramp_t >= 120.0 and not bool(opts.get("sandbox", false)):
		ramp_t = 0.0
		if threat < 1.8:
			threat += 0.08
			for sid in Content.species_ids:
				var sd: Dictionary = Content.species[sid]
				if sd["tags"].has("predator") or sd["tags"].has("parasite"):
					_apply_threat(sid, sd)
	if opts.has("challenge"):
		var limit: float = float(opts["challenge"].get("time_limit", 300.0))
		if sim.time >= limit and not finished:
			finished = true
			outcome = "time"


func _on_eliminated(rec: Dictionary) -> void:
	if bool(opts.get("sandbox", false)):
		rec["lineage"] = -1
		var g: Genome = opts.get("sandbox_genome", null)
		_spawn_for(rec, g.copy() if g != null else null)
		var so: Organism = org_of(int(rec["slot"]))
		so.energy = float(so.stats["energy_cap"])
		return
	if permadeath():
		finished = true
		outcome = "defeat"
		return
	# no heirs: the lineage survives as a dormant spore carrying its genome (body regrows as it feeds)
	respawns += 1
	var last: Dictionary = rec.get("last_genome", {})
	var g2: Genome = Genome.from_dict(last) if not last.is_empty() else null
	rec["lineage"] = -1
	var o: Organism
	if g2 != null and g2.validate() == "":
		var body: Array = g2.cells.duplicate(true)
		g2.cells = [[0, 0, "core"]]
		o = _spawn_for(rec, g2)
		o.genome.cells = body
		for bc in body:
			var hx := Vector2i(int(bc[0]), int(bc[1]))
			if hx != Vector2i.ZERO:
				o.missing[hx] = 0.0
		o.dna = float(rec.get("last_dna", 0.0)) * 0.5
	else:
		o = _spawn_for(rec, null)
	o.log_event("respawn", "spore")
	sim.emit("respawn", {"slot": rec["slot"], "id": o.id, "x": o.pos.x, "y": o.pos.y})


func _track() -> void:
	super._track()
	if sim.tick % 30 == 0:
		for slot in players:
			var o: Organism = sim.orgs.get(int(players[slot]["org"]))
			if o != null:
				players[slot]["last_genome"] = o.genome.to_dict()
				players[slot]["last_dna"] = o.dna


func state() -> Dictionary:
	var s: Dictionary = super.state()
	var obj: Dictionary = current_objective()
	if not obj.is_empty():
		var o: Organism = org_of(0)
		s["objective"] = {"text": obj["text"], "target": obj["target"], "progress": objective_progress(o, obj) if o != null else 0.0}
	if opts.has("challenge"):
		s["time_left"] = maxf(float(opts["challenge"].get("time_limit", 300.0)) - sim.time, 0.0)
		s["challenge"] = opts["challenge"].get("name", "")
	s["threat"] = threat
	return s


func to_dict() -> Dictionary:
	var d: Dictionary = super.to_dict()
	d["objective_index"] = objective_index
	d["objectives_done"] = objectives_done.duplicate()
	d["discovered"] = discovered.keys()
	d["threat"] = threat
	d["respawns"] = respawns
	d["opts"].erase("sandbox_genome")
	return d


func load_dict(d: Dictionary) -> void:
	super.load_dict(d)
	objective_index = int(d.get("objective_index", 0))
	objectives_done = d.get("objectives_done", []).duplicate()
	for k in d.get("discovered", []):
		discovered[k] = true
	threat = float(d.get("threat", 1.0))
	if threat > 1.0:
		for sid in Content.species_ids:
			var sd: Dictionary = Content.species[sid]
			if sd["tags"].has("predator") or sd["tags"].has("parasite"):
				_apply_threat(sid, sd)
	respawns = int(d.get("respawns", 0))


## Hunter numbers for the current threat level. The opening calm scales this figure down while it lasts.
func _apply_threat(sid: String, sd: Dictionary) -> void:
	var n: int = int(round(float(sd["pop"]) * sim.eco.scale_pop * float(sim.diff["predator_pop"]) * threat))
	if sim.eco.ramp_full.has(sid):
		sim.eco.ramp_full[sid] = n
	else:
		sim.eco.targets[sid] = n
