extends TestCase
## Budding offspring: cost, cooldown, lineage, genome and juvenile body.


func _parent(sim: Sim, muts: Array = ["rapid_division"]) -> Organism:
	var cells: Array = [[0, 0, "core"], [1, 0, "reproductive"], [0, 1, "structural"], [-1, 1, "structural"], [-1, 0, "propulsion"], [0, -1, "structural"]]
	var o: Organism = make_org(sim, cells, muts, Vector2(1200, 300))
	o.biomass = float(o.stats["biomass_cap"])
	return o


func test_cost_cooldown_and_rejections() -> void:
	var sim := empty_sim()
	var o: Organism = _parent(sim)
	var cost: float = sim.reproduce_cost(o)
	gt(cost, 20.0)
	var b0: float = o.biomass
	var n0: int = sim.list.size()
	eq(sim.req_reproduce(o.id), "")
	near(o.biomass, b0 - cost, 0.0001, "exact cost paid")
	eq(sim.list.size(), n0 + 1)
	near(o.repro_cd, Content.b("reproduce_cooldown"), 0.001)
	eq(sim.req_reproduce(o.id), "not ready")
	run(sim, Content.b("reproduce_cooldown") + 0.5)
	o.biomass = 3.0
	eq(sim.req_reproduce(o.id), "not enough biomass")
	eq(sim.req_reproduce(424242), "no organism")


func test_needs_reproductive_cell_when_larger_than_two() -> void:
	var sim := empty_sim()
	var o: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"], [0, 1, "structural"]])
	o.biomass = 40.0
	eq(sim.req_reproduce(o.id), "needs a reproductive cell")
	var tiny: Organism = make_org(sim, [[0, 0, "core"]])
	tiny.biomass = 40.0
	eq(sim.req_reproduce(tiny.id), "", "tiny organisms can bud without a germ cell")


func test_offspring_shares_lineage_and_genome() -> void:
	var sim := empty_sim()
	var o: Organism = _parent(sim, ["rapid_division", "flagella", "spikes"])
	eq(sim.req_reproduce(o.id), "")
	var child: Organism = null
	for x in sim.list:
		if x.id != o.id:
			child = x
	ok(child != null)
	eq(child.lineage, o.lineage)
	eq(child.parent_id, o.id)
	eq(child.generation, o.generation + 1)
	eq(child.genome.mutations, o.genome.mutations)
	eq(child.genome.cells, o.genome.cells, "child carries the full blueprint")
	ok(child.genome != o.genome, "genome is a copy, not shared")
	child.genome.mutations.append("cilia")
	ok(not o.genome.mutations.has("cilia"), "mutating the child does not alter the parent")
	ok(not sim.hostile(o, child))
	eq(child.owner, -1, "offspring is autonomous until inherited")
	ok(child.brain != null)
	eq(int(o.counter("offspring")), 1)


func test_juvenile_body_is_connected_with_core() -> void:
	var sim := empty_sim()
	var o: Organism = _parent(sim)
	eq(sim.req_reproduce(o.id), "")
	var child: Organism = sim.list[sim.list.size() - 1]
	ok(child.has_vital(), "has a core")
	lt(child.cells.size(), o.cells.size(), "juvenile is smaller")
	ok(child.cells.size() >= 1)
	var keys: Array = []
	for c in child.cells:
		keys.append(c.h)
	ok(Hex.connected(keys), "connected")
	eq(child.cells.size() + child.missing.size(), o.genome.cells.size(), "the rest is remembered for regrowth")
	for c in child.cells:
		near(c.hp, c.max_hp, 0.001)
	eq(sim.check_invariants(), [])
	gt(child.pos.distance_to(o.pos), o.radius, "budded outside the parent")


func test_juvenile_regrows_to_full_body_when_fed() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = _parent(sim)
	eq(sim.req_reproduce(o.id), "")
	var child: Organism = sim.list[sim.list.size() - 1]
	child.brain = null
	child.biomass = float(child.stats["biomass_cap"])
	for i in 8:
		run(sim, 8.0)
		child.biomass = float(child.stats["biomass_cap"])
	eq(child.cells.size(), o.genome.cells.size(), "child matured")


func test_blocked_when_world_full() -> void:
	var sim := empty_sim()
	var o: Organism = _parent(sim)
	var cap: int = int(Content.b("organism_cap")) + 40
	for i in cap:
		var f: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(100 + (i % 20) * 100, 100 + (i / 20) * 20))
		f.owner = -1
	eq(sim.req_reproduce(o.id), "ecosystem is full")


func test_reproduction_does_not_conjure_biomass_beyond_juvenile_gift() -> void:
	# value = biomass + sum(cell cost). A bud may start with at most its fixed 8-biomass seed beyond what the parent paid.
	var sim := empty_sim()
	var o: Organism = _parent(sim)
	var value0: float = o.biomass
	for c in o.cells:
		value0 += c.cost
	eq(sim.req_reproduce(o.id), "")
	var child: Organism = sim.list[sim.list.size() - 1]
	var value1: float = o.biomass + child.biomass
	for c in o.cells:
		value1 += c.cost
	for c in child.cells:
		value1 += c.cost
	var created: float = value1 - value0
	print("        [info] biomass-equivalent created by one budding: %.2f" % created)
	lt(created, 25.0, "a single budding must not create more than a modest seed worth of matter")
