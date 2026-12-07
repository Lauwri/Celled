extends TestCase
## The five boss organisms.


func _world() -> Sim:
	var sim := empty_sim(3, "solo")
	no_food(sim)
	return sim


func _player(sim: Sim, p: Vector2) -> Organism:
	var o: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"], [0, 1, "structural"], [-1, 1, "structural"]], ["reinforced_membrane", "chitin_armor", "rapid_regeneration"], p)
	o.energy = float(o.stats["energy_cap"])
	o.biomass = float(o.stats["biomass_cap"])
	return o


func test_each_boss_spawns_valid_and_connected() -> void:
	eq(Content.boss_ids.size(), 5)
	for bid in Content.boss_ids:
		var sim := _world()
		var b: Organism = sim.eco.spawn_boss(sim, bid, Vector2(1200, 1200))
		var bd: Dictionary = Content.bosses[bid]
		ok(b.is_boss and b.alive, bid)
		eq(b.boss_id, bid)
		eq(b.genome.mutations, bd["mutations"], "%s has exactly its listed mutations" % bid)
		ok(b.has_vital(), "%s has a core" % bid)
		ok(b.brain is BossBrain, "%s has a boss brain" % bid)
		var keys: Array = []
		for c in b.cells:
			keys.append(c.h)
		ok(Hex.connected(keys), "%s is a connected organism" % bid)
		gt(b.cells.size(), 12.0, "%s is big" % bid)
		ok(b.cells.size() <= int(Content.b("boss_max_cells")))
		eq(sim.check_invariants(), [], "%s passes invariants" % bid)
		# every cell type used by the pattern exists in the body (rings only get dropped when disconnected)
		var want: Dictionary = {}
		for ring in bd["rings"]:
			for t in ring:
				want[t] = true
		var have: Dictionary = b.type_counts
		var missing: Array = []
		for t in want:
			if not have.has(t):
				missing.append(t)
		eq(missing, [], "%s lost cell types in generation" % bid)
		for m in bd["mutations"]:
			ok(b.genome.mutations.has(m))
		for c in b.cells:
			near(c.hp, c.max_hp, 0.001)
		gt(b.total_max_hp(), 1000.0, "%s has serious hit points" % bid)


func test_bosses_are_not_instakilled_by_hazards_and_survive_idle() -> void:
	for bid in Content.boss_ids:
		var sim := _world()
		var b: Organism = sim.eco.spawn_boss(sim, bid, Vector2(1200, 700))
		run(sim, 20.0)
		ok(b.alive, "%s survives 20 s alone" % bid)
		gt(b.total_hp() / b.total_max_hp(), 0.9, "%s is healthy" % bid)
		eq(sim.check_invariants(), [])


func test_bosses_move_toward_a_player() -> void:
	for bid in ["devourer", "colony", "plague_carrier", "leviathan"]:
		var sim := _world()
		var b: Organism = sim.eco.spawn_boss(sim, bid, Vector2(1200, 700))
		var p: Organism = _player(sim, Vector2(1200, 1500))
		p.energy = 1e9
		sim.viewers.append(p.pos)
		var d0: float = b.pos.distance_to(p.pos)
		for i in 240:
			p.pos = Vector2(1200, 1500)
			p.vel = Vector2.ZERO
			sim.step()
		lt(b.pos.distance_to(p.pos), d0 - 60.0, "%s advanced on the player (%.0f -> %.0f)" % [bid, d0, b.pos.distance_to(p.pos)])


func test_devourer_telegraphs_its_charge() -> void:
	var sim := _world()
	var b: Organism = sim.eco.spawn_boss(sim, "devourer", Vector2(1200, 700))
	var p: Organism = _player(sim, Vector2(1200, 1250))
	sim.viewers.append(p.pos)
	var tele: int = 0
	var abil: int = 0
	for i in 600:
		p.pos = Vector2(1200, 1250)
		sim.step()
		for e in sim.drain_events():
			if e["k"] == "boss_telegraph":
				tele += 1
			if e["k"] == "ability" and int(e["id"]) == b.id:
				abil += 1
	gt(tele, 0.0, "boss_telegraph emitted before the charge")
	gt(abil, 0.0, "the charge uses burst/suction abilities")


func test_leviathan_telegraphs_and_shocks() -> void:
	var sim := _world()
	var b: Organism = sim.eco.spawn_boss(sim, "leviathan", Vector2(1200, 700))
	var p: Organism = _player(sim, Vector2(1200, 1100))
	p.energy = 1e9
	sim.viewers.append(p.pos)
	var kinds: Dictionary = {}
	for i in 900:
		sim.step()
		for e in sim.drain_events():
			if e["k"] == "boss_telegraph":
				kinds[e["kind"]] = true
		if not p.alive:
			break
	ok(kinds.has("charge") or kinds.has("shock"), "leviathan announces attacks: %s" % str(kinds.keys()))


func test_plague_carrier_spews_virus() -> void:
	var sim := _world()
	var b: Organism = sim.eco.spawn_boss(sim, "plague_carrier", Vector2(1200, 700))
	var p: Organism = _player(sim, Vector2(1200, 1200))
	sim.viewers.append(p.pos)
	var tele: bool = false
	var max_v: int = 0
	for i in 300:
		p.pos = Vector2(1200, 1200)
		sim.step()
		max_v = maxi(max_v, sim.viruses.size())
		for e in sim.drain_events():
			if e["k"] == "boss_telegraph" and e["kind"] == "spew":
				tele = true
	ok(tele, "spew is telegraphed")
	gt(max_v, 3.0, "virus particles were released")
	ok(sim.viruses.size() <= int(Content.b("virus_cap")), "respects the virus cap")


func test_parasite_queen_spawns_brood() -> void:
	var sim := _world()
	var b: Organism = sim.eco.spawn_boss(sim, "parasite_queen", Vector2(1200, 700))
	var p: Organism = _player(sim, Vector2(1200, 1300))
	p.energy = 1e9
	sim.viewers.append(p.pos)
	for i in 450:
		p.pos = Vector2(1200, 1300)
		sim.step()
	var brood: int = 0
	for o in sim.list:
		if o.parent_id == b.id and o.alive:
			brood += 1
	gt(brood, 0.0, "the queen released brood")
	ok(brood <= 9, "brood capped at brood_max (%d)" % brood)


func test_colony_splits_when_damaged() -> void:
	var sim := _world()
	var b: Organism = sim.eco.spawn_boss(sim, "colony", Vector2(1200, 700))
	var p: Organism = _player(sim, Vector2(1200, 1100))
	p.energy = 1e9
	sim.viewers.append(p.pos)
	var n0: int = b.cells.size()
	for c in b.cells:
		c.hp = c.max_hp * 0.5
	b.hp_cache = 0.5
	var frags: int = 0
	for i in 400:
		p.pos = Vector2(1200, 1100)
		sim.step()
		for c in b.cells:
			if c.hp < c.max_hp * 0.5:
				c.hp = c.max_hp * 0.5
		b.hp_cache = 0.5
	for o in sim.list:
		if o.parent_id == b.id:
			frags += 1
	gt(frags, 0.0, "damaged colony tore off fragments")
	lt(b.cells.size(), n0, "main body shrank")
	for o in sim.list:
		if o.parent_id == b.id:
			ok(o.has_vital(), "every fragment has a core")
	eq(sim.check_invariants(), [])


func test_boss_death_pays_out() -> void:
	var sim := _world()
	var b: Organism = sim.eco.spawn_boss(sim, "devourer", Vector2(1200, 700))
	var p: Organism = _player(sim, Vector2(1200, 760))
	var dna0: float = p.dna
	b.last_hit_by = p.id
	b.last_hit_t = sim.time
	sim.kill(b)
	gt(p.dna, dna0 + 60.0, "boss reward dna")
	eq(int(p.counter("boss_kills")), 1)
	gt(sim.food.type_count[Content.food_index["gene"]], 8.0, "boss drops gene fragments")


func test_boss_survives_save_and_load() -> void:
	for bid in Content.boss_ids:
		var sim := _world()
		var b: Organism = sim.eco.spawn_boss(sim, bid, Vector2(1200, 700))
		run(sim, 2.0)
		var l: Sim = Sim.from_dict(JSON.parse_string(JSON.stringify(sim.to_dict())))
		var lb: Organism = l.orgs.get(b.id)
		ok(lb != null, "%s saved" % bid)
		if lb == null:
			continue
		ok(lb.is_boss, "%s keeps its boss flag" % bid)
		eq(lb.boss_id, bid)
		ok(lb.brain is BossBrain, "%s regained its boss brain" % bid)
		eq(lb.cells.size(), b.cells.size())
		eq(lb.genome.mutations, b.genome.mutations)
		eq(l.check_invariants(), [], "%s loaded world is sane" % bid)
		for i in 60:
			l.step()
		ok(lb.alive)
