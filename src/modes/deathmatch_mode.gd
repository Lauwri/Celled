class_name DeathmatchMode
extends GameMode
## Natural selection: equal single-cell starts, bots fill the lobby, and instead of a shrinking
## circle the habitats themselves die one by one until the survivors share a single biome.

var duration: float = 480.0
var collapse_order: Array = []
var collapse_i: int = 0
var next_collapse: float = 90.0
var collapsing: String = ""
var collapse_t: float = 0.0
var warned: bool = false
var final_phase: bool = false
var final_t: float = 0.0
var started: bool = false
var total: int = 20


func _init_mode() -> void:
	var dm: Dictionary = Content.balance["deathmatch"]
	duration = float(opts.get("duration", dm["duration"]))
	next_collapse = float(opts.get("collapse_start", dm["collapse_start"]))
	total = clampi(int(opts.get("participants", dm["participants"])), 2, int(dm["max_participants"]))
	collapse_order = Content.biome_ids.duplicate()
	# seeded shuffle; the last biome in the order is the final habitat
	for i in range(collapse_order.size() - 1, 0, -1):
		var j: int = sim.rng.randi() % (i + 1)
		var tmp: String = collapse_order[i]
		collapse_order[i] = collapse_order[j]
		collapse_order[j] = tmp
	if int(opts.get("bots", -1)) >= 0:
		fill_bots(int(opts["bots"]))
		started = true


func _spawn_point(_rec: Dictionary) -> Vector2:
	# spread participants evenly so nobody starts on top of a rival
	var best := Vector2(sim.size * 0.5, sim.size * 0.5)
	var best_d: float = -1.0
	for _i in 40:
		var p := Vector2(sim.rng.randf_range(200.0, sim.size - 200.0), sim.rng.randf_range(200.0, sim.size - 200.0))
		var nearest: float = 1e12
		for slot in players:
			var o: Organism = sim.orgs.get(int(players[slot]["org"]))
			if o != null:
				nearest = minf(nearest, o.pos.distance_squared_to(p))
		for o2 in sim.query_orgs(p, 300.0):
			if float(o2.stats["power"]) > 3.0:
				nearest *= 0.3
			if o2.cells.size() > 1 and o2.pos.distance_to(p) < o2.radius + 140.0:
				nearest *= 0.1   # never start inside or right next to something that can swallow a single cell
		# a primitive cell cannot cope with the abyss or the vents: start everyone somewhere livable
		var bid: String = sim.map.biome_at(p)
		if bid == "depths":
			nearest *= 0.05
		elif bid == "vents":
			nearest *= 0.08
		if nearest > best_d:
			best_d = nearest
			best = p
	return best


func add_player(slot: int, pname: String, _genome: Genome = null) -> Organism:
	# identical primitive start for everyone: imported genomes and progression grant nothing here
	var rec: Dictionary = new_record(slot, pname, false)
	players[slot] = rec
	return _spawn_for(rec, Genome.primitive(sim.rng.randi() & 0xFFFF, sim.rng.randf()))


func add_bot() -> Organism:
	var slot: int = next_bot_slot
	next_bot_slot += 1
	var rec: Dictionary = new_record(slot, GameMode.bot_name(sim.rng), true)
	players[slot] = rec
	var o: Organism = _spawn_for(rec, Genome.primitive(sim.rng.randi() & 0xFFFF, sim.rng.randf()))
	var pool: Array = []
	for sid in Content.species_ids:
		if Content.species[sid].get("bot", false):
			pool.append(sid)
	var sd: Dictionary = Content.species[pool[sim.rng.randi() % pool.size()]].duplicate()
	sd["biomes"] = {}
	sd["max_cells"] = maxi(int(sd["max_cells"]), 10)
	var br := Brain.new()
	br.setup(sim, o, sd)
	br.is_bot = true
	br.aggr = maxf(br.aggr, 0.35)
	o.brain = br
	rec["persona"] = sd["id"]
	return o


func fill_bots(count: int = -1) -> void:
	var want: int = total - players.size() if count < 0 else count
	for _i in maxi(want, 0):
		add_bot()


func begin() -> void:
	fill_bots()
	started = true
	announce("Natural selection begins. Evolve or be eaten.", "neutral")


func alive_count() -> int:
	var n: int = 0
	for slot in players:
		if players[slot]["alive"]:
			n += 1
	return n


func _on_eliminated(rec: Dictionary) -> void:
	rec["placement"] = alive_count() + 1
	sim.emit("eliminated", {"slot": rec["slot"], "name": rec["name"], "placement": rec["placement"], "left": alive_count()})


func _step_mode() -> void:
	if not started or finished:
		return
	# --- environmental pressure
	if collapsing != "":
		collapse_t += sim.dt
		sim.map.collapsed[collapsing] = clampf(collapse_t / 20.0, 0.0, 1.0)
		if collapse_t >= 20.0:
			collapsing = ""
	elif collapse_i < collapse_order.size() - 1:
		if not warned and sim.time >= next_collapse - 15.0:
			warned = true
			var bn: String = Content.biomes[collapse_order[collapse_i]]["name"]
			announce("%s will become uninhabitable in 15 seconds." % bn, "bad")
			sim.emit("collapse_warn", {"biome": collapse_order[collapse_i], "in": 15.0})
		if sim.time >= next_collapse:
			collapsing = collapse_order[collapse_i]
			collapse_t = 0.0
			collapse_i += 1
			warned = false
			next_collapse = sim.time + float(Content.balance["deathmatch"]["collapse_interval"])
			announce("%s is dying. Get out." % Content.biomes[collapsing]["name"], "bad")
			sim.emit("collapse", {"biome": collapsing})
	elif not final_phase and sim.time >= next_collapse - 30.0:
		final_phase = true
		announce("Final habitat: %s. Scarcity and plague are closing in." % Content.biomes[collapse_order[collapse_order.size() - 1]]["name"], "bad")
	if final_phase:
		final_t -= sim.dt
		if final_t <= 0.0:
			final_t = 14.0
			var alive: Array = []
			for slot in players:
				var o: Organism = sim.orgs.get(int(players[slot]["org"]))
				if o != null and players[slot]["alive"]:
					alive.append(o)
			if not alive.is_empty():
				var around: Organism = alive[sim.rng.randi() % alive.size()]
				sim.eco.start_event(sim, "viral_outbreak" if sim.rng.randf() < 0.5 else "nutrient_scarcity", around.pos, 0.8)
	# --- end conditions
	var n_alive: int = alive_count()
	if n_alive <= 1 and players.size() > 1 or sim.time >= duration:
		_finish()


func _finish() -> void:
	finished = true
	var best_slot: int = -1
	var best_score: float = -1.0
	var survivors: Array = []
	for slot in players:
		var r: Dictionary = players[slot]
		if r["alive"]:
			survivors.append(r)
			if float(r["score"]) > best_score:
				best_score = r["score"]
				best_slot = slot
	survivors.sort_custom(func(a, b): return a["score"] > b["score"])
	for i in survivors.size():
		survivors[i]["placement"] = i + 1
	winner = best_slot
	outcome = "time" if survivors.size() > 1 else "victory"
	if winner >= 0:
		announce("%s is the fittest." % players[winner]["name"], "good")
	sim.emit("match_end", {"winner": winner, "name": players[winner]["name"] if winner >= 0 else ""})


func state() -> Dictionary:
	var s: Dictionary = super.state()
	s["time_left"] = maxf(duration - sim.time, 0.0)
	s["alive"] = alive_count()
	s["total"] = players.size()
	s["collapsed"] = sim.map.collapsed.duplicate()
	s["next_collapse"] = maxf(next_collapse - sim.time, 0.0) if collapse_i < collapse_order.size() - 1 else -1.0
	s["next_biome"] = collapse_order[collapse_i] if collapse_i < collapse_order.size() - 1 else ""
	s["final_biome"] = collapse_order[collapse_order.size() - 1]
	s["started"] = started
	return s
