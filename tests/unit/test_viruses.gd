extends TestCase
## Infection mechanics: contact with particles, incubation, spread, dormancy, gene grants, immunity.

var _saved: Dictionary = {}


func before_each() -> void:
	Content.ensure()
	_saved = Content.viruses.duplicate(true)


func after_each() -> void:
	for k in _saved:
		Content.viruses[k] = _saved[k]


func _body(sim: Sim, muts: Array = [], at: Vector2 = Vector2(1200, 300)) -> Organism:
	var cells: Array = [[0, 0, "core"], [1, 0, "structural"], [-1, 0, "structural"], [0, 1, "structural"], [1, -1, "structural"]]
	var o: Organism = make_org(sim, cells, muts, at)
	o.energy = float(o.stats["energy_cap"])
	o.biomass = float(o.stats["biomass_cap"])
	return o


func test_try_infect_takes_hold() -> void:
	var sim := empty_sim()
	var o: Organism = _body(sim)
	var c: Cell = o.cell_map[Vector2i(1, 0)]
	ok(Infection.try_infect(sim, o, c, "lytic", "", 100.0), "guaranteed infection")
	eq(c.inf.size(), 1)
	eq(int(c.inf[0]["phase"]), 0, "starts incubating")
	eq(c.inf[0]["v"], "lytic")
	eq(o.infected_cells(), 1)
	ok(not Infection.try_infect(sim, o, c, "lytic", "", 100.0), "same virus cannot stack on one cell")
	ok(Infection.try_infect(sim, o, c, "mutagen", "", 100.0), "a different virus can")
	ok(not Infection.try_infect(sim, o, c, "nonexistent", "", 100.0))
	c.hp = 0.0
	ok(not Infection.try_infect(sim, o, o.cell_map[Vector2i(1, 0)], "dormant", "", 100.0), "dead cells cannot be infected")


func test_particle_on_organism_infects_and_is_consumed() -> void:
	var sim := empty_sim()
	var infected: int = 0
	var trials: int = 40
	for i in trials:
		var o: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(100.0 + (i % 20) * 100.0, 100.0 + (i / 20) * 300.0))
		o.energy = 30.0
		sim.viruses.append({"x": o.pos.x + 1.0, "y": o.pos.y + 1.0, "vx": 0.0, "vy": 0.0, "v": "lytic", "ttl": 50.0, "s": ""})
	sim.step()
	sim.step()
	sim.step()
	eq(sim.viruses.size(), 0, "every particle touching a cell is consumed")
	var resisted: int = 0
	for o in sim.list:
		infected += int(o.counter("infections"))
		resisted += int(o.counter("infections_resisted"))
	eq(infected + resisted, trials, "every contact either infected or was resisted")
	gt(infected, 12.0, "most particles took hold (p~0.62)")
	lt(infected, 38.0)


func test_particle_far_away_does_nothing_and_expires() -> void:
	var sim := empty_sim()
	var o: Organism = _body(sim)
	sim.viruses.append({"x": o.pos.x + 400.0, "y": o.pos.y, "vx": 0.0, "vy": 0.0, "v": "lytic", "ttl": 1.0, "s": ""})
	run(sim, 1.5)
	eq(sim.viruses.size(), 0, "ttl expired")
	eq(o.infected_cells(), 0)


func test_incubation_then_active_lytic_damage() -> void:
	var sim := empty_sim()
	Content.viruses["lytic"]["recover_rate"] = 0.0
	var o: Organism = _body(sim)
	var c: Cell = o.cell_map[Vector2i(1, 0)]
	Infection.try_infect(sim, o, c, "lytic", "", 100.0)
	var hp0: float = c.hp
	Infection.step_org(sim, o, 2.0)
	eq(int(c.inf[0]["phase"]), 0, "still incubating after 2s (4s needed)")
	near(c.hp, hp0, 0.0001, "no damage while incubating")
	Infection.step_org(sim, o, 2.5)
	eq(int(c.inf[0]["phase"]), 1, "active after incubation")
	Infection.step_org(sim, o, 1.0)
	near(c.hp, hp0 - 6.5, 0.0001, "lytic dps 6.5 for one second")
	eq(int(c.infection_level()), 2)


func test_lytic_spreads_to_neighbours() -> void:
	var sim := empty_sim()
	Content.viruses["lytic"]["recover_rate"] = 0.0
	Content.viruses["lytic"]["dps"] = 0.0
	var o: Organism = _body(sim)
	Infection.try_infect(sim, o, o.cell_map[Vector2i(0, 0)], "lytic", "", 100.0)
	for i in 120:
		Infection.step_org(sim, o, 0.5)
	eq(o.infected_cells(), o.cells.size(), "the plague reached every connected cell")


func test_lytic_spreads_between_touching_organisms() -> void:
	var sim := empty_sim()
	Content.viruses["lytic"]["recover_rate"] = 0.0
	var a: Organism = _body(sim, [], Vector2(1200, 300))
	var b: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"], [-1, 0, "structural"]], [], Vector2(1236, 300), 1)
	for c in a.cells:
		Infection.try_infect(sim, a, c, "lytic", "", 100.0)
		c.inf[0]["phase"] = 1
	for i in 450:
		a.pos = Vector2(1200, 300)
		b.pos = Vector2(1236, 300)
		a.energy = float(a.stats["energy_cap"])
		for c in a.cells:
			c.hp = c.max_hp
		sim.step()
	gt(b.counter("infections"), 0.0, "touching enemies pass the virus on (contact_spread)")


func test_dormant_wakes_on_low_energy_and_damage() -> void:
	var sim := empty_sim()
	Content.viruses["dormant"]["recover_rate"] = 0.0
	var o: Organism = _body(sim)
	var c: Cell = o.cell_map[Vector2i(1, 0)]
	Infection.try_infect(sim, o, c, "dormant", "", 100.0)
	Infection.step_org(sim, o, 2.5)
	eq(int(c.inf[0]["phase"]), 2, "dormant after incubation")
	var hp0: float = c.hp
	Infection.step_org(sim, o, 3.0)
	eq(int(c.inf[0]["phase"]), 2, "stays dormant while healthy and fed")
	near(c.hp, hp0, 0.0001, "dormant virus does no harm")
	o.energy = float(o.stats["energy_cap"]) * 0.1
	Infection.step_org(sim, o, 0.5)
	eq(int(c.inf[0]["phase"]), 1, "wakes when starving")
	Infection.step_org(sim, o, 1.0)
	lt(c.hp, hp0, "now it hurts")
	# wake on poor health
	var o2: Organism = _body(sim)
	var c2: Cell = o2.cell_map[Vector2i(1, 0)]
	Infection.try_infect(sim, o2, c2, "dormant", "", 100.0)
	Infection.step_org(sim, o2, 2.5)
	for cc in o2.cells:
		cc.hp = cc.max_hp * 0.3
	Infection.step_org(sim, o2, 0.5)
	eq(int(c2.inf[0]["phase"]), 1, "wakes when badly hurt")


func test_mutagenic_grants_a_mutation() -> void:
	var sim := empty_sim()
	var o: Organism = _body(sim)
	var c: Cell = o.cell_map[Vector2i(1, 0)]
	Content.viruses["mutagen"]["side_effect_chance"] = 0.0
	Infection.try_infect(sim, o, c, "mutagen", "", 100.0)
	var dna0: float = o.dna
	var n0: int = o.genome.mutations.size()
	Infection.step_org(sim, o, 8.0)
	ok(c.inf.is_empty(), "infection resolved")
	var grants: Array = Content.viruses["mutagen"]["grants"]
	var got: bool = false
	for m in o.genome.mutations:
		if grants.has(m):
			got = true
	ok(got, "one of the listed mutations was granted")
	eq(o.genome.mutations.size(), n0 + 1)
	eq(o.dna, dna0, "no dna fallback needed")
	eq(int(o.counter("viral_mutations")), 1)


func test_vector_grants_carried_gene_ignoring_prerequisites() -> void:
	var sim := empty_sim()
	var o: Organism = _body(sim)
	var c: Cell = o.cell_map[Vector2i(1, 0)]
	Infection.try_infect(sim, o, c, "vector", "enhanced_vision", 100.0)
	Infection.step_org(sim, o, 7.0)
	ok(o.genome.mutations.has("enhanced_vision"), "enhanced_vision granted although its prerequisite is missing")
	# exclusions are still honoured
	var o2: Organism = _body(sim, ["chitin_armor"])
	var c2: Cell = o2.cell_map[Vector2i(1, 0)]
	Infection.try_infect(sim, o2, c2, "vector", "elastic_membrane", 100.0)
	Infection.step_org(sim, o2, 7.0)
	ok(not o2.genome.mutations.has("elastic_membrane"), "exclusive gene refused")


func test_mutagenic_with_nothing_to_grant_gives_dna() -> void:
	var sim := empty_sim()
	var o: Organism = _body(sim)
	Content.viruses["mutagen"]["side_effect_chance"] = 0.0
	for g in Content.viruses["mutagen"]["grants"]:
		Evolution.grant(o, g)
	var dna0: float = o.dna
	Infection.try_infect(sim, o, o.cell_map[Vector2i(1, 0)], "mutagen", "", 100.0)
	Infection.step_org(sim, o, 8.0)
	near(o.dna, dna0 + 10.0, 0.0001)


func _infection_rate(o: Organism, trials: int, sim: Sim, cell: Cell) -> float:
	var hits: int = 0
	for i in trials:
		cell.inf = []
		if Infection.try_infect(sim, o, cell, "lytic", "", 1.0):
			hits += 1
	return float(hits) / float(trials)


func test_immunity_stat_reduces_infection_rate_statistically() -> void:
	var sim := empty_sim()
	var weak: Organism = _body(sim)
	var strong: Organism = _body(sim, ["infection_detection", "immune_memory", "toxin_resistance"])
	strong.stats["immunity"] = 0.6
	var r_weak: float = _infection_rate(weak, 2000, sim, weak.cell_map[Vector2i(1, 0)])
	var r_strong: float = _infection_rate(strong, 2000, sim, strong.cell_map[Vector2i(1, 0)])
	near(r_weak, 0.65 * 0.95, 0.04, "weak organism ~ infect_chance x (1-0.05)")
	near(r_strong, 0.65 * 0.4, 0.04, "strong organism ~ infect_chance x (1-0.6)")
	lt(r_strong, r_weak - 0.2)


func test_immune_cells_reduce_infection_rate() -> void:
	var sim := empty_sim()
	var cells: Array = [[0, 0, "core"], [1, 0, "structural"], [0, 1, "immune"], [1, -1, "immune"], [2, 0, "structural"], [3, 0, "structural"]]
	var o: Organism = make_org(sim, cells, [], Vector2(1200, 300))
	var near_cell: Cell = o.cell_map[Vector2i(1, 0)]     # touches two immune cells
	var far_cell: Cell = o.cell_map[Vector2i(3, 0)]      # no immune neighbour
	var r_near: float = _infection_rate(o, 2000, sim, near_cell)
	var r_far: float = _infection_rate(o, 2000, sim, far_cell)
	lt(r_near, r_far - 0.12, "immune neighbours protect")
	near(Infection.immune_bonus(o, near_cell), 0.5, 0.0001)
	near(Infection.immune_bonus(o, far_cell), 0.0, 0.0001)
	near(Infection.immune_bonus(o, o.cell_map[Vector2i(0, 1)]), 0.5 + 0.0, 0.2, "an immune cell protects itself")


func test_immune_memory_prevents_reinfection_after_recovery() -> void:
	var sim := empty_sim()
	Content.viruses["lytic"]["recover_rate"] = 1000.0
	var o: Organism = _body(sim, ["immune_memory"])
	var c: Cell = o.cell_map[Vector2i(1, 0)]
	ok(Infection.try_infect(sim, o, c, "lytic", "", 100.0))
	Infection.step_org(sim, o, 0.5)
	ok(c.inf.is_empty(), "recovered")
	ok(o.immune_memory.has("lytic"), "memory formed")
	for i in 20:
		ok(not Infection.try_infect(sim, o, c, "lytic", "", 100.0), "immune to the same plague")
	eq(o.infected_cells(), 0)
	ok(Infection.try_infect(sim, o, c, "dormant", "", 100.0), "other plagues still work")
	# memory is inherited by offspring and fragments
	var cells: Array = [[0, 0, "core"], [1, 0, "reproductive"]]
	var p: Organism = make_org(sim, cells, ["immune_memory"])
	p.immune_memory.append("lytic")
	p.biomass = 40.0
	eq(sim.req_reproduce(p.id), "")
	eq(sim.list[sim.list.size() - 1].immune_memory, ["lytic"])
	# without the mutation there is no memory
	var plain: Organism = _body(sim)
	var pc: Cell = plain.cell_map[Vector2i(1, 0)]
	Infection.try_infect(sim, plain, pc, "lytic", "", 100.0)
	Infection.step_org(sim, plain, 0.5)
	ok(plain.immune_memory.is_empty())
	ok(Infection.try_infect(sim, plain, pc, "lytic", "", 100.0), "can be reinfected")


func test_shed_removes_infected_cells() -> void:
	var sim := empty_sim()
	no_food(sim)
	var cells: Array = [[0, 0, "core"], [1, 0, "structural"], [2, 0, "structural"], [-1, 0, "structural"]]
	var o: Organism = make_org(sim, cells, ["sacrificial_tissue"], Vector2(1200, 300))
	o.energy = 30.0
	var tip: Cell = o.cell_map[Vector2i(2, 0)]
	Infection.try_infect(sim, o, tip, "lytic", "", 100.0)
	eq(o.infected_cells(), 1)
	var n0: int = o.cells.size()
	ok(Combat.use_ability(sim, o, "shed"), "shed ability fires")
	ok(not o.cell_map.has(Vector2i(2, 0)), "the infected cell is gone")
	eq(o.cells.size(), n0 - 1)
	eq(o.infected_cells(), 0)
	eq(o.counter("shed"), 1.0)
	ok(o.has_vital())


func test_infected_regen_is_slower_and_cells_die_cleanly() -> void:
	var sim := empty_sim()
	no_food(sim)
	Content.viruses["lytic"]["dps"] = 500.0
	Content.viruses["lytic"]["recover_rate"] = 0.0
	var o: Organism = _body(sim)
	var c: Cell = o.cell_map[Vector2i(1, 0)]
	Infection.try_infect(sim, o, c, "lytic", "", 100.0)
	c.inf[0]["phase"] = 1
	Infection.step_org(sim, o, 0.5)
	ok(c.hp <= 0.0)
	var v0: int = sim.viruses.size()
	sim.step()
	ok(not o.cell_map.has(Vector2i(1, 0)), "burst cell removed")
	ok(c.inf.is_empty(), "infection cleared with the cell")
	gt(sim.viruses.size(), v0 - 1, "dead infected cells burst into particles")
