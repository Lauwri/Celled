class_name Infection
extends RefCounted
## Viruses: free particles, infection of cells, incubation, spread, immune response and outcomes.
## Fictionalised game mechanics, not a biological model.


static func spawn_particle(sim: Sim, vid: String, p: Vector2, gene: String = "") -> void:
	if sim.viruses.size() >= int(Content.b("virus_cap")):
		return
	var a: float = sim.rng.randf() * TAU
	sim.viruses.append({"x": clampf(p.x, 4.0, sim.size - 4.0), "y": clampf(p.y, 4.0, sim.size - 4.0), "vx": cos(a) * 9.0, "vy": sin(a) * 9.0,
		"v": vid, "ttl": float(Content.viruses[vid]["ttl"]) * sim.rng.randf_range(0.7, 1.2), "s": gene})


static func step_particles(sim: Sim) -> void:
	if sim.viruses.is_empty() or sim.tick % 2 != 0:
		return
	var d: float = sim.dt * 2.0
	var i: int = sim.viruses.size() - 1
	while i >= 0:
		var v: Dictionary = sim.viruses[i]
		v["ttl"] = float(v["ttl"]) - d
		var p := Vector2(float(v["x"]) + float(v["vx"]) * d, float(v["y"]) + float(v["vy"]) * d)
		if p.x < 4.0 or p.x > sim.size - 4.0:
			v["vx"] = -float(v["vx"])
		if p.y < 4.0 or p.y > sim.size - 4.0:
			v["vy"] = -float(v["vy"])
		v["x"] = clampf(p.x, 4.0, sim.size - 4.0)
		v["y"] = clampf(p.y, 4.0, sim.size - 4.0)
		var consumed: bool = float(v["ttl"]) <= 0.0
		if not consumed:
			for o in sim.query_orgs(p, 10.0):
				var best: Cell = null
				var bd: float = 1e12
				for c in o.cells:
					var dd: float = c.wpos.distance_squared_to(p)
					if dd < bd:
						bd = dd
						best = c
				if best != null and bd < pow(best.radius + 7.0, 2.0):
					try_infect(sim, o, best, String(v["v"]), String(v["s"]), 1.0)
					consumed = true
					break
		if consumed:
			sim.viruses.remove_at(i)
		i -= 1


static func immune_bonus(o: Organism, c: Cell) -> float:
	var n: float = 0.0
	if c.type == "immune":
		n += 0.5
	for d in Hex.DIRS:
		var nb: Cell = o.cell_map.get(c.h + d)
		if nb != null and nb.type == "immune" and nb.hp > 0.0:
			n += 0.25
	return minf(n, 0.75)


## Attempts to infect a cell. Returns true when the infection takes hold.
static func try_infect(sim: Sim, o: Organism, c: Cell, vid: String, gene: String, chance_mul: float) -> bool:
	if not Content.viruses.has(vid) or c.hp <= 0.0:
		return false
	var vd: Dictionary = Content.viruses[vid]
	if o.immune_memory.has(vid):
		if o.owner >= 0:
			sim.emit("immune", {"id": o.id, "v": vid, "x": c.wpos.x, "y": c.wpos.y})
		return false
	for inf in c.inf:
		if inf["v"] == vid:
			return false
	var chance: float = float(vd["infect_chance"]) * chance_mul * (1.0 - float(o.stats["immunity"])) * (1.0 - immune_bonus(o, c))
	if sim.rng.randf() > chance:
		o.count("infections_resisted")
		return false
	c.inf.append({"v": vid, "phase": 0, "t": 0.0, "st": 0.0, "s": gene})
	o.count("infections")
	o.log_event("infection", vid)
	sim.emit("infect", {"id": o.id, "v": vid, "x": c.wpos.x, "y": c.wpos.y})
	return true


## Organism-to-organism transmission through touching cells.
static func contact(sim: Sim, a: Organism, ca: Cell, b: Organism, cb: Cell, dt: float) -> void:
	if ca.inf.is_empty():
		return
	for inf in ca.inf:
		if int(inf["phase"]) != 1:
			continue
		var vd: Dictionary = Content.viruses[inf["v"]]
		var cs: float = float(vd.get("contact_spread", 0.0))
		if cs > 0.0 and sim.rng.randf() < cs * dt:
			try_infect(sim, b, cb, String(inf["v"]), "", 1.0)


static func on_cell_death(sim: Sim, _o: Organism, c: Cell) -> void:
	for inf in c.inf:
		var vd: Dictionary = Content.viruses[inf["v"]]
		if int(inf["phase"]) == 1:
			for _i in int(vd.get("burst_particles", 0)):
				spawn_particle(sim, String(inf["v"]), c.wpos + Vector2(sim.rng.randf_range(-12, 12), sim.rng.randf_range(-12, 12)))
	c.inf = []


static func step_org(sim: Sim, o: Organism, d: float) -> void:
	var any: bool = false
	for c in o.cells:
		if not c.inf.is_empty():
			any = true
			break
	if not any:
		return
	var imm: float = o.stats["immunity"]
	var hp_frac: float = o.total_hp() / o.total_max_hp()
	var e_frac: float = o.energy / float(o.stats["energy_cap"])
	var cells: Array = o.cells.duplicate()
	for c in cells:
		if c.inf.is_empty() or c.hp <= 0.0:
			continue
		var k: int = c.inf.size() - 1
		while k >= 0:
			var inf: Dictionary = c.inf[k]
			var vd: Dictionary = Content.viruses[inf["v"]]
			var kind: String = vd["kind"]
			var phase: int = int(inf["phase"])
			inf["t"] = float(inf["t"]) + d
			var cleared: bool = false
			# immune response (clearing). Mutagenic and vector infections run their course instead.
			var rec: float = float(vd["recover_rate"])
			if rec > 0.0 and phase != 2:
				var p: float = (rec + imm * 0.22 + immune_bonus(o, c) * 0.3) * d
				if sim.rng.randf() < p:
					cleared = true
					o.count("recoveries")
					if o.flags.has("immune_memory") and not o.immune_memory.has(inf["v"]):
						o.immune_memory.append(inf["v"])
					sim.emit("recover", {"id": o.id, "v": inf["v"], "x": c.wpos.x, "y": c.wpos.y})
			if not cleared:
				match kind:
					"lytic", "dormant":
						if phase == 0 and float(inf["t"]) >= float(vd["incubation"]):
							inf["phase"] = 2 if kind == "dormant" else 1
							inf["t"] = 0.0
							if kind == "lytic" and o.owner >= 0:
								sim.emit("symptom", {"id": o.id, "v": inf["v"], "x": c.wpos.x, "y": c.wpos.y})
						elif phase == 2:
							if e_frac < float(vd["wake_energy"]) or hp_frac < float(vd["wake_health"]) or o.stress > 0.6:
								inf["phase"] = 1
								inf["t"] = 0.0
								sim.emit("symptom", {"id": o.id, "v": inf["v"], "x": c.wpos.x, "y": c.wpos.y, "wake": true})
						elif phase == 1:
							Combat.damage(sim, o, c, float(vd["dps"]) * d, "virus", null)
							inf["st"] = float(inf["st"]) + d
							if float(inf["st"]) >= float(vd.get("spread_interval", 2.0)):
								inf["st"] = 0.0
								for nb in o.neighbors(c):
									try_infect(sim, o, nb, String(inf["v"]), "", float(vd["spread_chance"]) / maxf(float(vd["infect_chance"]), 0.01))
					"mutagenic", "vector":
						Combat.damage(sim, o, c, float(vd["dps"]) * d, "virus", null)
						if float(inf["t"]) >= float(vd["incubation"]):
							cleared = true
							_resolve_gene(sim, o, c, inf, vd)
			if cleared:
				c.inf.remove_at(k)
			k -= 1


static func _resolve_gene(sim: Sim, o: Organism, c: Cell, inf: Dictionary, vd: Dictionary) -> void:
	var options: Array = []
	var gene: String = String(inf.get("s", ""))
	if gene != "" and Content.mutations.has(gene) and Evolution.compatible(o, gene, false):
		options.append(gene)
	else:
		for g in vd.get("grants", []):
			if Evolution.compatible(o, g, false):
				options.append(g)
	var prev_stage: int = o.stage
	if options.is_empty():
		o.dna += 10.0
		sim.emit("viral_gift", {"id": o.id, "m": "", "x": c.wpos.x, "y": c.wpos.y})
	else:
		var pick: String = options[sim.rng.randi() % options.size()]
		Evolution.grant(o, pick)
		o.count("viral_mutations")
		sim.emit("mutate", {"id": o.id, "m": pick, "x": o.pos.x, "y": o.pos.y, "rarity": "viral", "viral": true})
	if o.stage > prev_stage:
		sim.emit("stage", {"id": o.id, "stage": o.stage, "x": o.pos.x, "y": o.pos.y})
	if o.flags.has("immune_memory") and not o.immune_memory.has(inf["v"]):
		o.immune_memory.append(inf["v"])
	if sim.rng.randf() < float(vd.get("side_effect_chance", 0.0)):
		var fx: Array = vd.get("side_effects", [])
		var e: String = fx[sim.rng.randi() % fx.size()]
		match e:
			"scar":
				o.scars = mini(o.scars + 1, 3)
				o.recalc()
			"lose_cell":
				if c.type != "core":
					Combat.damage(sim, o, c, c.hp + 1.0, "virus", null)
			"fever":
				o.effects["slow"] = 5.0
				o.energy *= 0.6
		o.log_event("side_effect", e)
		sim.emit("side_effect", {"id": o.id, "e": e, "x": c.wpos.x, "y": c.wpos.y})
