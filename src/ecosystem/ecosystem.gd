class_name Ecosystem
extends RefCounted
## The living world around the organisms: food growth, nutrient cycling, wild populations,
## ambient viruses, environmental events and boss arrivals.

var zones: Array = []              # active / warning event zones
var nutrient: PackedFloat32Array   # coarse dissolved-nutrient grid
var ncols: int = 1
var ncell: float = 256.0
var counts: Dictionary = {}        # species id -> living count
var targets: Dictionary = {}       # species id -> desired count
var ramp_full: Dictionary = {}     # species id -> full predator count, reached once the opening calm is over
var ramp_start: float = 0.3        # share of the hunters present when the world begins
var ramp_time: float = 210.0       # seconds until all of them have arrived
var event_timer: float = 30.0
var virus_timer: float = 3.0
var pop_timer: float = 0.0
var boss_timer: float = 210.0
var scale_pop: float = 1.0
var events_enabled: bool = true
var _sim: WeakRef


func setup(sim: Sim, populate: bool) -> void:
	_sim = weakref(sim)
	ncols = int(ceil(sim.size / ncell))
	nutrient = PackedFloat32Array()
	nutrient.resize(ncols * ncols)
	for y in ncols:
		for x in ncols:
			var env: Dictionary = sim.map.sample(Vector2((x + 0.5) * ncell, (y + 0.5) * ncell), 0.0, [])
			nutrient[y * ncols + x] = float(env["nutrient"])
	var total_pop: float = 0.0
	for sid in Content.species_ids:
		total_pop += float(Content.species[sid]["pop"])
	scale_pop = float(sim.cfg.get("organisms", 120)) / maxf(total_pop, 1.0)
	for sid in Content.species_ids:
		var sd: Dictionary = Content.species[sid]
		var t: float = float(sd["pop"]) * scale_pop
		if sd["tags"].has("predator") or sd["tags"].has("parasite"):
			t *= float(sim.diff["predator_pop"])
			# every world opens calm and grows dangerous: hunters start scarce and reach full numbers over the early game
			if sim.mode == "deathmatch":
				t *= 0.5
				ramp_full[sid] = int(round(t))
				t *= ramp_start
			elif sim.mode == "solo" or sim.mode == "coop":
				ramp_start = Content.b("opening_calm_start", 0.35)
				ramp_time = Content.b("opening_calm_time", 180.0)
				ramp_full[sid] = int(round(t))
				t *= ramp_start
		targets[sid] = int(round(t))
	event_timer = sim.rng.randf_range(25.0, 40.0)
	events_enabled = bool(sim.cfg.get("events", true))
	if not populate:
		return
	for _i in 420:
		_spawn_food_attempts(sim, 30, true)
	for sid in Content.species_ids:
		for _i in int(targets[sid]):
			var p: Vector2 = _species_point(sim, Content.species[sid], false)
			make_species(sim, sid, p, sim.rng.randf_range(0.35, 1.0), false)


func _ni(p: Vector2) -> int:
	return clampi(int(p.y / ncell), 0, ncols - 1) * ncols + clampi(int(p.x / ncell), 0, ncols - 1)


func take_nutrient(p: Vector2, amount: float) -> float:
	var i: int = _ni(p)
	var got: float = minf(amount, nutrient[i] * 4.0)
	nutrient[i] = maxf(nutrient[i] - got * 0.02, 0.0)
	return got


func add_nutrient(p: Vector2, amount: float) -> void:
	var i: int = _ni(p)
	nutrient[i] = minf(nutrient[i] + amount * 0.02, 2.0)


func nutrient_at(p: Vector2) -> float:
	return nutrient[_ni(p)]


func total_nutrient() -> float:
	var s: float = 0.0
	for v in nutrient:
		s += v
	return s


# ---------------------------------------------------------------- step

func step(dt: float) -> void:
	var sim: Sim = _sim.get_ref()
	if sim == null:
		return
	_spawn_food_attempts(sim, maxi(3, int(sim.food.cols * sim.food.cols * 0.012)), false)
	_decay(sim)
	if sim.tick % 15 == 0:
		_relax_nutrients(sim)
	_step_zones(sim, dt)
	pop_timer -= dt
	if pop_timer <= 0.0:
		pop_timer = 0.5
		if not ramp_full.is_empty():
			var k: float = lerpf(ramp_start, 1.0, clampf(sim.time / ramp_time, 0.0, 1.0))
			for sid in ramp_full:
				targets[sid] = int(round(float(ramp_full[sid]) * k))
		_population(sim)
	virus_timer -= dt
	if virus_timer <= 0.0:
		virus_timer = 2.0
		_ambient_virus(sim)
	if events_enabled:
		event_timer -= dt
		if event_timer <= 0.0:
			var iv: Array = Content.event_cfg["interval"]
			event_timer = sim.rng.randf_range(float(iv[0]), float(iv[1])) / float(sim.diff["event_rate"])
			if sim.mode == "deathmatch":
				event_timer *= 0.6
			_random_event(sim)
	if bool(sim.cfg.get("bosses", false)) and sim.mode == "solo":
		boss_timer -= dt
		if boss_timer <= 0.0:
			boss_timer = 280.0
			var alive_boss: bool = false
			for o in sim.list:
				if o.is_boss and o.parent_id < 0:
					alive_boss = true
			if not alive_boss and not sim.viewers.is_empty():
				var bid: String = Content.boss_ids[sim.rng.randi() % Content.boss_ids.size()]
				var around: Vector2 = sim.viewers[0] + Vector2.from_angle(sim.rng.randf() * TAU) * 1000.0
				spawn_boss(sim, bid, Vector2(clampf(around.x, 200.0, sim.size - 200.0), clampf(around.y, 200.0, sim.size - 200.0)))


func _spawn_food_attempts(sim: Sim, attempts: int, seeding: bool) -> void:
	var f: FoodField = sim.food
	for _i in attempts:
		var p := Vector2(sim.rng.randf() * sim.size, sim.rng.randf() * sim.size)
		var w: Array[float] = sim.map.weights(p)
		var bi: int = 0
		for k in 4:
			if w[k] > w[bi]:
				bi = k
		var b: Dictionary = sim.map._b[bi]
		var rate: float = 1.0
		var collapse: float = float(sim.map.collapsed.get(b["id"], 0.0))
		rate *= 1.0 - collapse * 0.9
		for z in zones:
			if z["active"] and z["fx"].has("food_rate") and float(z["fx"]["food_rate"]) < 1.0 and Vector2(z["x"], z["y"]).distance_squared_to(p) < float(z["r"]) * float(z["r"]):
				rate *= float(z["fx"]["food_rate"])
		if not seeding and sim.rng.randf() > float(b["regen"]) * 0.55 * rate:
			continue
		var ni: int = _ni(p)
		var fert: float = clampf(nutrient[ni] / maxf(float(b["nutrient"]), 0.05), 0.2, 1.6)
		var target: float = 1.65 * float(b["density"]) * fert * rate
		var have: int = f.count_in_cell(p)
		if float(have) + sim.rng.randf() > target:
			continue
		var mix: Dictionary = b["food"]
		var pick: float = sim.rng.randf()
		var ft: String = "nutrient"
		for k in mix:
			pick -= float(mix[k])
			if pick <= 0.0:
				ft = k
				break
		if ft == "algae":
			if nutrient[ni] < 0.12:
				continue
			nutrient[ni] -= 0.012
		f.spawn(Content.food_index[ft], p)


func _decay(sim: Sim) -> void:
	var f: FoodField = sim.food
	var n: int = f.px.size()
	if n == 0:
		return
	var debris: int = Content.food_index["debris"]
	var meat: int = Content.food_index["meat"]
	var gene: int = Content.food_index["gene"]
	for _i in 8:
		var i: int = sim.rng.randi() % n
		if f.alive[i] == 0:
			continue
		var t: int = f.type[i]
		if t == debris and sim.rng.randf() < 0.03:
			add_nutrient(f.pos(i), 2.0)   # decomposition returns matter to the water
			f.remove(i)
		elif t == meat and sim.rng.randf() < 0.05:
			var p: Vector2 = f.pos(i)
			f.remove(i)
			f.spawn(debris, p, true)
		elif t == gene and sim.rng.randf() < 0.02:
			f.remove(i)


func _relax_nutrients(sim: Sim) -> void:
	# slow mineral inflow toward each biome's baseline keeps the ecosystem from collapsing permanently
	for _i in 24:
		var x: int = sim.rng.randi() % ncols
		var y: int = sim.rng.randi() % ncols
		var base: float = float(sim.map._b[sim.map.biome_index(Vector2((x + 0.5) * ncell, (y + 0.5) * ncell))]["nutrient"])
		var i: int = y * ncols + x
		nutrient[i] += (base - nutrient[i]) * 0.08


# ---------------------------------------------------------------- populations

func recount(sim: Sim) -> void:
	counts = {}
	for o in sim.list:
		if o.alive and o.species != "" and not o.is_boss and (o.brain == null or not o.brain.is_bot):
			counts[o.species] = int(counts.get(o.species, 0)) + 1


func can_breed(sim: Sim, species: String) -> bool:
	if species == "" or sim.list.size() >= int(Content.b("organism_cap")):
		return false
	return int(counts.get(species, 0)) < int(ceil(float(targets.get(species, 0)) * 1.4)) + 1


func _population(sim: Sim) -> void:
	recount(sim)
	if sim.list.size() >= int(Content.b("organism_cap")) - 10:
		return
	var worst: String = ""
	var worst_ratio: float = 0.85
	for sid in Content.species_ids:
		var t: int = int(targets[sid])
		if t <= 0:
			continue
		var ratio: float = float(counts.get(sid, 0)) / float(t)
		if ratio < worst_ratio:
			worst_ratio = ratio
			worst = sid
	if worst != "":
		var p: Vector2 = _species_point(sim, Content.species[worst], true)
		make_species(sim, worst, p, sim.rng.randf_range(0.2, 0.7), false)


func _species_point(sim: Sim, sd: Dictionary, avoid_viewers: bool) -> Vector2:
	var prefs: Dictionary = sd["biomes"]
	var best := Vector2(sim.rng.randf() * sim.size, sim.rng.randf() * sim.size)
	var best_w: float = -1.0
	for _i in 14:
		var p := Vector2(sim.rng.randf_range(80.0, sim.size - 80.0), sim.rng.randf_range(80.0, sim.size - 80.0))
		var bid: String = sim.map.biome_at(p)
		var w: float = float(prefs.get(bid, 0.0)) * sim.rng.randf_range(0.6, 1.0)
		if float(sim.map.collapsed.get(bid, 0.0)) > 0.3:
			w *= 0.05
		if avoid_viewers:
			for v in sim.viewers:
				if v.distance_squared_to(p) < 700.0 * 700.0:
					w = -1.0
		if w > best_w:
			best_w = w
			best = p
	return best


## Builds a wild organism of an archetype. `maturity` 0..1 = how much of its body plan is grown.
func make_species(sim: Sim, sid: String, p: Vector2, maturity: float, from_scratch: bool) -> Organism:
	var sd: Dictionary = Content.species[sid]
	var g: Genome = Genome.primitive(sim.rng.randi() & 0xFFFF, fposmod(float(sd["hue"]) + sim.rng.randf_range(-0.03, 0.03), 1.0))
	var o: Organism = sim.spawn(g, p, sid)
	o.name = sd["name"]
	var br := Brain.new()
	br.setup(sim, o, sd)
	o.brain = br
	if from_scratch:
		return o
	for m in sd["mutations"]:
		if not o.genome.mutations.has(m):
			o.genome.mutations.append(m)
	o.recalc()
	var plan: Array = sd["plan"]
	var grow: int = int(round(maturity * mini(plan.size(), int(sd["max_cells"]) - 1)))
	for i in grow:
		var t: String = plan[i]
		if not Evolution.unlocked(o, t):
			t = "structural"
		var slot: Vector2i = Evolution.auto_slot(o, t)
		if slot.x < 900:
			o.add_cell(slot, t)
	for c in o.cells:
		c.hp = c.max_hp
	o.energy = float(o.stats["energy_cap"]) * sim.rng.randf_range(0.5, 0.9)
	o.biomass = float(o.stats["biomass_cap"]) * sim.rng.randf_range(0.1, 0.4)
	o.history = []
	o.counters = {}
	o.update_world()
	return o


func spawn_boss(sim: Sim, bid: String, p: Vector2) -> Organism:
	var bd: Dictionary = Content.bosses[bid]
	var g := Genome.new()
	g.hue = float(bd["hue"])
	g.seed = sim.rng.randi() & 0xFFFF
	var rings: Array = bd["rings"]
	var cellsd: Dictionary = {}
	for ri in rings.size():
		var pat: Array = rings[ri]
		var hexes: Array[Vector2i] = Hex.ring(ri)
		var off: int = sim.rng.randi() % maxi(pat.size(), 1)
		for i in hexes.size():
			var t: String = pat[(i + off) % pat.size()] if ri > 0 else pat[0]
			if t != "":
				cellsd[hexes[i]] = t
	# keep only what is connected to the centre
	var seen: Dictionary = {Vector2i.ZERO: true}
	var stack: Array = [Vector2i.ZERO]
	while not stack.is_empty():
		var h: Vector2i = stack.pop_back()
		for d in Hex.DIRS:
			if cellsd.has(h + d) and not seen.has(h + d):
				seen[h + d] = true
				stack.append(h + d)
	for h in seen:
		g.cells.append([h.x, h.y, cellsd[h]])
	g.mutations = bd["mutations"].duplicate()
	var o := Organism.new()
	o.id = sim.new_id()
	o.genome = g
	o.pos = p
	o.lineage = o.id
	o.is_boss = true
	o.boss_id = bid
	o.name = bd["name"]
	o.species = ""
	for c in g.cells:
		o._make_cell(Vector2i(int(c[0]), int(c[1])), String(c[2]))
	o.biomass = 1e9
	o.energy = 1e9
	o.recalc()
	for c in o.cells:
		c.hp = c.max_hp
	o.energy = float(o.stats["energy_cap"])
	o.biomass = float(o.stats["biomass_cap"]) * 0.8
	o.dna = 0.0
	o.update_world()
	var br := BossBrain.new()
	br.setup_boss(sim, o, bd)
	o.brain = br
	sim.add_organism(o)
	sim.emit("boss_spawn", {"id": o.id, "boss": bid, "x": p.x, "y": p.y, "name": bd["name"]})
	return o


# ---------------------------------------------------------------- viruses

func random_gene(sim: Sim, p: Vector2) -> String:
	var near: Array[Organism] = sim.query_orgs(p, 500.0)
	if not near.is_empty():
		var o: Organism = near[sim.rng.randi() % near.size()]
		var opts: Array = []
		for m in o.genome.mutations:
			if Content.mutations[m]["rarity"] != "viral":
				opts.append(m)
		if not opts.is_empty():
			return opts[sim.rng.randi() % opts.size()]
	return ""


func pick_virus(sim: Sim, p: Vector2) -> String:
	var mix: Dictionary = Content.biomes[sim.map.biome_at(p)]["virus_mix"]
	var pick: float = sim.rng.randf()
	for k in mix:
		pick -= float(mix[k])
		if pick <= 0.0:
			return k
	return "lytic"


func _ambient_virus(sim: Sim) -> void:
	if sim.viruses.size() > int(Content.b("virus_cap") * 0.5):
		return
	var p := Vector2(sim.rng.randf() * sim.size, sim.rng.randf() * sim.size)
	if not sim.viewers.is_empty() and sim.rng.randf() < 0.5:
		var v: Vector2 = sim.viewers[sim.rng.randi() % sim.viewers.size()]
		p = v + Vector2.from_angle(sim.rng.randf() * TAU) * sim.rng.randf_range(450.0, 900.0)
		if p.x < 10.0 or p.y < 10.0 or p.x > sim.size - 10.0 or p.y > sim.size - 10.0:
			return
	var rate: float = float(Content.biomes[sim.map.biome_at(p)]["virus_rate"])
	if sim.rng.randf() > rate * 0.6:
		return
	var vid: String = pick_virus(sim, p)
	for _i in sim.rng.randi_range(1, 3):
		Infection.spawn_particle(sim, vid, p + Vector2(sim.rng.randf_range(-40, 40), sim.rng.randf_range(-40, 40)), random_gene(sim, p) if vid == "vector" else "")


# ---------------------------------------------------------------- events

func _random_event(sim: Sim) -> void:
	var p := Vector2(sim.rng.randf_range(200.0, sim.size - 200.0), sim.rng.randf_range(200.0, sim.size - 200.0))
	if not sim.viewers.is_empty() and sim.rng.randf() < 0.65:
		var v: Vector2 = sim.viewers[sim.rng.randi() % sim.viewers.size()]
		p = v + Vector2.from_angle(sim.rng.randf() * TAU) * sim.rng.randf_range(150.0, 600.0)
		p.x = clampf(p.x, 100.0, sim.size - 100.0)
		p.y = clampf(p.y, 100.0, sim.size - 100.0)
	var bid: String = sim.map.biome_at(p)
	var pool: Array = []
	var total: float = 0.0
	for eid in Content.events:
		var ed: Dictionary = Content.events[eid]
		if ed["biomes"].has(bid):
			pool.append(eid)
			total += float(ed["weight"])
	if pool.is_empty():
		return
	var pick: float = sim.rng.randf() * total
	for eid in pool:
		pick -= float(Content.events[eid]["weight"])
		if pick <= 0.0:
			start_event(sim, eid, p)
			return


func start_event(sim: Sim, eid: String, p: Vector2, radius_mul: float = 1.0) -> Dictionary:
	var ed: Dictionary = Content.events[eid]
	if zones.size() >= 6:
		return {}
	var z: Dictionary = {"id": eid, "x": p.x, "y": p.y, "r": float(ed["radius"]) * radius_mul * minf(1.0, sim.size / 4800.0 + 0.2),
		"a": sim.rng.randf() * TAU, "t": -float(ed["warn"]), "dur": float(ed["duration"]), "active": false, "fx": ed["fx"], "acc": 0.0}
	zones.append(z)
	sim.emit("env_warn", {"e": eid, "x": p.x, "y": p.y, "r": z["r"], "warn": float(ed["warn"])})
	return z


func _step_zones(sim: Sim, dt: float) -> void:
	var i: int = zones.size() - 1
	while i >= 0:
		var z: Dictionary = zones[i]
		z["t"] = float(z["t"]) + dt
		var zp := Vector2(z["x"], z["y"])
		var zr: float = z["r"]
		var fx: Dictionary = z["fx"]
		if not z["active"] and float(z["t"]) >= 0.0:
			z["active"] = true
			sim.emit("env_start", {"e": z["id"], "x": z["x"], "y": z["y"], "r": zr})
			if fx.has("spawn_predators"):
				var preds: Array = []
				var bid: String = sim.map.biome_at(zp)
				for sid in Content.species_ids:
					var sd: Dictionary = Content.species[sid]
					if sd["tags"].has("predator") and float(sd["biomes"].get(bid, 0.0)) > 0.0:
						preds.append(sid)
				for _k in int(fx["spawn_predators"]):
					if preds.is_empty() or sim.list.size() >= int(Content.b("organism_cap")):
						break
					var sp: Vector2 = zp + Vector2.from_angle(sim.rng.randf() * TAU) * zr
					sp.x = clampf(sp.x, 60.0, sim.size - 60.0)
					sp.y = clampf(sp.y, 60.0, sim.size - 60.0)
					var o: Organism = make_species(sim, preds[sim.rng.randi() % preds.size()], sp, 0.9, false)
					o.brain.migrate_to = zp
					o.brain.migrate_t = 30.0
		if z["active"]:
			if fx.has("food_rate") and float(fx["food_rate"]) > 1.0:
				var ft: int = Content.food_index[fx.get("food_type", "nutrient")]
				for _k in 3:
					var fp: Vector2 = zp + Vector2.from_angle(sim.rng.randf() * TAU) * sqrt(sim.rng.randf()) * zr
					if fp.x > 4.0 and fp.y > 4.0 and fp.x < sim.size - 4.0 and fp.y < sim.size - 4.0 and sim.food.count_in_cell(fp) < int(float(fx["food_rate"])) + 1:
						sim.food.spawn(ft, fp)
			if fx.has("gene_rate") and sim.rng.randf() < float(fx["gene_rate"]) * dt:
				sim.food.spawn(Content.food_index["gene"], zp + Vector2.from_angle(sim.rng.randf() * TAU) * sqrt(sim.rng.randf()) * zr)
			if fx.has("food_decay"):
				var n: int = sim.food.px.size()
				for _k in 10:
					if n == 0:
						break
					var fi: int = sim.rng.randi() % n
					if sim.food.alive[fi] == 1 and sim.food.pos(fi).distance_squared_to(zp) < zr * zr and sim.rng.randf() < 0.5:
						sim.food.remove(fi)
			if fx.has("virus_rate"):
				z["acc"] = float(z["acc"]) + dt
				if float(z["acc"]) > 0.45:
					z["acc"] = 0.0
					var vp: Vector2 = zp + Vector2.from_angle(sim.rng.randf() * TAU) * sqrt(sim.rng.randf()) * zr
					Infection.spawn_particle(sim, "lytic" if sim.rng.randf() < 0.7 else pick_virus(sim, vp), vp)
			if float(z["t"]) >= float(z["dur"]):
				sim.emit("env_end", {"e": z["id"], "x": z["x"], "y": z["y"]})
				zones.remove_at(i)
		i -= 1


func to_dict() -> Dictionary:
	var zl: Array = []
	for z in zones:
		var zc: Dictionary = z.duplicate()
		zc.erase("fx")
		zl.append(zc)
	return {"zones": zl, "nutrient": Array(nutrient), "event_timer": event_timer, "virus_timer": virus_timer, "boss_timer": boss_timer}


func load_dict(d: Dictionary) -> void:
	zones = []
	for z in d.get("zones", []):
		if Content.events.has(z.get("id", "")):
			var zc: Dictionary = z.duplicate()
			zc["fx"] = Content.events[z["id"]]["fx"]
			zc["active"] = bool(zc.get("active", false))
			zones.append(zc)
	var nl: Array = d.get("nutrient", [])
	if nl.size() == nutrient.size():
		for i in nl.size():
			nutrient[i] = float(nl[i])
	event_timer = float(d.get("event_timer", 30.0))
	virus_timer = float(d.get("virus_timer", 2.0))
	boss_timer = float(d.get("boss_timer", 200.0))
