extends TestCase
## Autonomous decision making.


func _wild(sim: Sim, sid: String, p: Vector2, maturity: float = 1.0) -> Organism:
	var o: Organism = sim.eco.make_species(sim, sid, p, maturity, false)
	return o


func _watch(sim: Sim) -> void:
	# organisms near a viewer are simulated and think at full rate
	sim.viewers.clear()
	for o in sim.list:
		sim.viewers.append(o.pos)


func test_hungry_grazer_moves_toward_food() -> void:
	var sim := empty_sim()
	no_food(sim)
	var g: Organism = _wild(sim, "driftgrazer", Vector2(1000, 300), 1.0)
	g.energy = float(g.stats["energy_cap"]) * 0.2
	g.biomass = 0.0
	var target := Vector2(1000, 300) + Vector2(220, 0)
	for k in 6:
		put_food(sim, "algae", target + Vector2(k * 6.0, (k % 3) * 8.0))
	_watch(sim)
	var d0: float = g.pos.distance_to(target)
	for i in 120:
		sim.step()
		g.energy = minf(g.energy, float(g.stats["energy_cap"]) * 0.3)
	ok(g.counter("eaten") > 0.0 or g.pos.distance_to(target) < d0 - 80.0, "grazer headed for the food (eaten %d, moved %.0f closer)" % [g.counter("eaten"), d0 - g.pos.distance_to(target)])
	gt(g.pos.x, 1000.0 + 30.0, "moved toward +x where the food is")


func test_prey_flees_armed_predator() -> void:
	var sim := empty_sim()
	no_food(sim)
	var prey: Organism = _wild(sim, "driftgrazer", Vector2(1200, 300), 1.0)
	var pred: Organism = _wild(sim, "gnasher", Vector2(1200 - 200, 300), 1.0)
	prey.energy = float(prey.stats["energy_cap"])
	pred.energy = float(pred.stats["energy_cap"])
	pred.brain = null   # a motionless threat: only the prey's decision is under test
	_watch(sim)
	var x0: float = prey.pos.x
	var fled: bool = false
	for i in 60:
		sim.step()
		if prey.brain.state == "flee":
			fled = true
	gt(prey.pos.x, x0 + 40.0, "prey ran away from the predator on its left (x %.0f -> %.0f)" % [x0, prey.pos.x])
	ok(fled, "decision state was flee")


func test_predator_approaches_weaker_prey() -> void:
	var sim := empty_sim()
	no_food(sim)
	var pred: Organism = _wild(sim, "gnasher", Vector2(1000, 300), 1.0)
	var prey: Organism = _wild(sim, "driftgrazer", Vector2(1000 + 250, 300), 0.3)
	prey.brain = null    # a sitting target
	pred.energy = float(pred.stats["energy_cap"]) * 0.5
	_watch(sim)
	var d0: float = pred.pos.distance_to(prey.pos)
	var best: float = d0
	for i in 150:
		sim.step()
		pred.energy = float(pred.stats["energy_cap"]) * 0.5
		if prey.alive:
			best = minf(best, pred.pos.distance_to(prey.pos))
	ok(not prey.alive or best < d0 - 60.0 or prey.total_hp() < prey.total_max_hp(), "predator closed in and attacked (closest %.0f from %.0f)" % [best, d0])


func test_ai_picks_mutations_and_divides_over_time() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = sim.eco.make_species(sim, "lancet", Vector2(1200, 300), 0.0, true)
	ok(o.brain != null)
	eq(o.cells.size(), 1)
	_watch(sim)
	for i in 900:
		sim.step()
		if i % 15 == 0:
			o.biomass = float(o.stats["biomass_cap"])
			o.energy = float(o.stats["energy_cap"])
			o.dna = maxf(o.dna, Evolution.threshold(o) + 25.0)
	gt(o.genome.mutations.size(), 0.0, "AI chose mutations (%s)" % str(o.genome.mutations))
	gt(o.cells.size(), 2.0, "AI divided (%d cells)" % o.cells.size())
	eq(sim.check_invariants(), [])
	for m in o.genome.mutations:
		ok(Content.mutations.has(m))


func test_ai_escapes_a_collapsed_biome() -> void:
	var sim := empty_sim()
	no_food(sim)
	var start := Vector2(1200, 700)    # sunlit, close to the sediment boundary
	var o: Organism = _wild(sim, "driftgrazer", start, 1.0)
	o.energy = float(o.stats["energy_cap"])
	sim.map.collapsed["sunlit"] = 1.0
	_watch(sim)
	for i in 400:
		sim.step()
		if not o.alive:
			break
	ok(o.alive, "organism survived the collapse by leaving")
	ne(o.biome, "sunlit", "ended up outside the dying biome (at %s, biome %s)" % [str(o.pos), o.biome])


func test_ai_avoids_toxic_zone_when_stressed() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = _wild(sim, "driftgrazer", Vector2(1200, 300), 1.0)
	o.energy = float(o.stats["energy_cap"])
	var z: Dictionary = sim.eco.start_event(sim, "toxic_zone", Vector2(1200, 300), 1.0)
	z["active"] = true
	z["t"] = 0.0
	_watch(sim)
	for i in 150:
		sim.step()
	gt(o.pos.distance_to(Vector2(1200, 300)), 50.0, "moved out of the seep")


func test_wild_organisms_do_not_attack_their_own_kin() -> void:
	var sim := empty_sim()
	no_food(sim)
	var a: Organism = _wild(sim, "lancet", Vector2(1200, 300))
	var b: Organism = _wild(sim, "lancet", Vector2(1260, 300))
	a.lineage = b.lineage
	_watch(sim)
	for i in 90:
		sim.step()
	near(a.counter("dmg_taken"), 0.0, 0.5)
	ok(a.alive and b.alive)


func test_fragments_stay_near_their_parent() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"], [2, 0, "structural"], [3, 0, "structural"]], ["detachable_cells"], Vector2(1200, 300))
	Combat.damage(sim, o, o.cell_map[Vector2i(1, 0)], 999.0, "contact", null)
	sim.step()
	eq(sim.list.size(), 2)
	var frag: Organism = null
	for x in sim.list:
		if x.id != o.id:
			frag = x
	eq(frag.brain.kin_of, o.id)


## A player-owned body that swims straight away from a hunter starting `gap` away (edge to edge).
## Returns {alive, hunted, gap} after `seconds`.
func _flee_from(sid: String, maturity: float, cells: Array, gap: float, seconds: float) -> Dictionary:
	var sim := Sim.new()
	sim.setup("sandbox", 3, {"populate": false, "events": false, "size": 9000})
	for k in sim.eco.targets.keys():
		sim.eco.targets[k] = 0
	sim.eco.virus_timer = 1.0e9
	no_food(sim)
	var me: Organism = make_org(sim, cells, [], Vector2(2000, 2000))
	me.effects.erase("grace")
	var w: Organism = sim.eco.make_species(sim, sid, Vector2(1500, 2000), maturity, false)
	w.pos.x = 2000.0 - gap - w.radius - me.radius
	w.update_world()
	w.energy = float(w.stats["energy_cap"]) * 0.4
	sim.viewers.clear()
	sim.viewers.append(me.pos)
	var hunted: float = 0.0
	var last_hunt: float = 0.0
	var t: float = 0.0
	while t < seconds and me.alive and w.alive:
		me.input_move = Vector2(1, 0)
		me.energy = float(me.stats["energy_cap"])
		sim.viewers[0] = me.pos
		sim.step()
		t += sim.dt
		if w.brain.state == "hunt":
			hunted += sim.dt
			last_hunt = t
	return {"alive": me.alive, "hunted": hunted, "last_hunt": last_hunt, "gap": me.pos.distance_to(w.pos) - me.radius - w.radius, "hp": me.hp_cache, "bored": w.brain.bored_of == me.id}


func test_young_cells_can_outrun_every_common_hunter() -> void:
	# the complaint this guards against: a new cell that turned and fled was run down and killed
	var bodies: Array = [
		[[0, 0, "core"]],
		[[0, 0, "core"], [1, 0, "digestive"]],
		[[0, 0, "core"], [1, 0, "digestive"], [-1, 0, "propulsion"]],
	]
	for sid in ["lancet", "gnasher", "voltray", "siltlurker", "glowmaw", "clingworm"]:
		for maturity in [0.4, 1.0]:
			for cells in bodies:
				var r: Dictionary = _flee_from(sid, maturity, cells, 120.0, 30.0)
				ok(r["alive"], "%d-cell body fleeing a %s (maturity %.1f) from 120 away survives" % [cells.size(), sid, maturity])
				gt(float(r["hp"]), 0.6, "%d-cell body kept most of its health against %s (%.1f)" % [cells.size(), sid, maturity])
				gt(float(r["gap"]), 300.0, "%d-cell body got clear of %s (%.1f), gap %.0f" % [cells.size(), sid, maturity, r["gap"]])


func test_hunter_gives_up_a_chase_it_cannot_win() -> void:
	# a lancet chasing a faster single cell stops within a few seconds and leaves it alone for a while
	var r: Dictionary = _flee_from("lancet", 1.0, [[0, 0, "core"]], 120.0, 20.0)
	ok(r["alive"])
	gt(float(r["hunted"]), 0.2, "it did give chase (%.1f s)" % r["hunted"])
	lt(float(r["last_hunt"]), 8.0, "and gave up early (last hunting at %.1f s)" % r["last_hunt"])
	# patience grows with the size of the prize: an equal-sized target is worth a longer effort
	var sim := empty_sim()
	no_food(sim)
	var pred: Organism = _wild(sim, "gnasher", Vector2(1000, 300), 1.0)
	var small: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(1300, 300))
	small.effects.erase("grace")
	pred.energy = float(pred.stats["energy_cap"]) * 0.4
	_watch(sim)
	var gave_up_at: float = -1.0
	for i in 600:
		# the prey hovers just out of reach
		small.pos = pred.pos + Vector2(pred.radius + small.radius + 90.0, 0.0)
		small.update_world()
		sim.step()
		if pred.brain.bored_of == small.id and gave_up_at < 0.0:
			gave_up_at = sim.time
	gt(gave_up_at, 0.0, "the hunter lost interest in prey it could not reach")
	lt(gave_up_at, 12.0, "within seconds (%.1f s)" % gave_up_at)
	ne(pred.brain.state, "hunt", "it is doing something else now")
	# it stays bored for a while, then may try again
	var t0: float = sim.time
	var again: float = -1.0
	for i in 900:
		small.pos = pred.pos + Vector2(pred.radius + small.radius + 90.0, 0.0)
		small.update_world()
		sim.step()
		if pred.brain.state == "hunt" and again < 0.0:
			again = sim.time - t0
	gt(again, Content.b("chase_rest") * 0.5, "left alone for a good while (%.1f s)" % again)


func test_hunter_keeps_chasing_prey_it_is_hitting() -> void:
	var sim := empty_sim()
	no_food(sim)
	var pred: Organism = _wild(sim, "lancet", Vector2(1000, 300), 1.0)
	var prey: Organism = _wild(sim, "driftgrazer", Vector2(1000 + 260, 300), 1.0)
	prey.brain = null
	pred.energy = float(pred.stats["energy_cap"]) * 0.4
	_watch(sim)
	for i in 180:
		sim.step()
		if not prey.alive:
			break
	ok(prey.hp_cache < 0.9 or not prey.alive, "a target that stays in reach keeps getting hit (hp %.2f)" % prey.hp_cache)
	ne(pred.brain.bored_of, prey.id, "landing hits keeps the hunter interested")
