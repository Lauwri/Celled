extends TestCase
## Structure resolution: bodies that split, detachable cells, distributed vitals, death.


func _chain(sim: Sim, muts: Array = []) -> Organism:
	# core - a - b - c in a straight line
	return make_org(sim, [[0, 0, "core"], [1, 0, "structural"], [2, 0, "structural"], [3, 0, "structural"]], muts, Vector2(1200, 300))


func test_bridge_destruction_without_detachable_kills_the_far_part() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = _chain(sim)
	var n_before: int = sim.list.size()
	Combat.damage(sim, o, o.cell_map[Vector2i(1, 0)], 9999.0, "contact", null)
	sim.step()
	ok(o.alive)
	eq(o.cells.size(), 1, "only the core remains: (1,0) died, (2,0) and (3,0) were cut off")
	eq(sim.list.size(), n_before, "no new organism appeared")
	gt(sim.food.count, 1, "the severed cells became food chunks")
	var keys: Array = []
	for c in o.cells:
		keys.append(c.h)
	ok(Hex.connected(keys))
	ok(o.missing.has(Vector2i(2, 0)) and o.missing.has(Vector2i(3, 0)), "severed cells can regrow")


func test_bridge_destruction_with_detachable_creates_new_organism() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = _chain(sim, ["detachable_cells"])
	o.energy = 40.0
	o.biomass = 20.0
	Combat.damage(sim, o, o.cell_map[Vector2i(1, 0)], 9999.0, "contact", null)
	sim.step()
	eq(sim.list.size(), 2, "the severed part lives on")
	var frag: Organism = null
	for x in sim.list:
		if x.id != o.id:
			frag = x
	ok(frag != null and frag.alive)
	eq(frag.cells.size(), 2)
	ok(frag.has_vital(), "fragment received a core")
	eq(frag.lineage, o.lineage, "same lineage -> not hostile to the parent")
	ok(not sim.hostile(frag, o))
	eq(frag.parent_id, o.id)
	eq(frag.generation, o.generation + 1)
	ok(frag.brain != null, "fragment gets a brain")
	gt(frag.energy, 0.0)
	ok(o.energy + frag.energy <= 40.0 + 10.0 + 0.01, "energy split, only the +10 start gift added")
	ok(o.biomass + frag.biomass <= 20.0 + 0.01, "biomass split without creation")
	eq(sim.check_invariants(), [])


func test_distributed_vital_promotes_new_core() -> void:
	var sim := empty_sim()
	no_food(sim)
	var cells: Array = [[0, 0, "core"]]
	for h in Hex.ring(1):
		cells.append([h.x, h.y, "structural"])
	var o: Organism = make_org(sim, cells, ["distributed_vital"])
	Combat.damage(sim, o, o.core_cell(), 9999.0, "contact", null)
	sim.step()
	ok(o.alive, "organism survives losing its core")
	ok(sim.orgs.has(o.id))
	ok(o.has_vital(), "a structural cell became the new core")
	eq(o.cells.size(), 6)
	eq(int(o.type_counts.get("core", 0)), 1)
	eq(sim.check_invariants(), [])


func test_without_distributed_vital_core_loss_is_fatal() -> void:
	var sim := empty_sim()
	var cells: Array = [[0, 0, "core"]]
	for h in Hex.ring(1):
		cells.append([h.x, h.y, "structural"])
	var o: Organism = make_org(sim, cells)
	Combat.damage(sim, o, o.core_cell(), 9999.0, "contact", null)
	sim.step()
	ok(not o.alive)
	ok(not sim.orgs.has(o.id))
	eq(sim.list.size(), 0)


func test_organism_without_vital_cell_dies() -> void:
	var sim := empty_sim()
	var o: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"]])
	var id: int = o.id
	# damage every cell at once
	for c in o.cells:
		Combat.damage(sim, o, c, 9999.0, "contact", null)
	sim.step()
	ok(not o.alive)
	ok(not sim.orgs.has(id))
	eq(sim.get_org(id), null)
	ok(sim.deaths.has(id), "recorded in deaths for modes")


func test_split_into_two_halves_core_side_survives() -> void:
	var sim := empty_sim()
	no_food(sim)
	# a ring (6 cells) around the core; break two opposite ring cells -> two groups, both touching the core
	var cells: Array = [[0, 0, "core"]]
	for h in Hex.ring(2):
		cells.append([h.x, h.y, "structural"])
	for h in Hex.ring(1):
		cells.append([h.x, h.y, "structural"])
	var o: Organism = make_org(sim, cells)
	var n0: int = o.cells.size()
	Combat.damage(sim, o, o.cell_map[Hex.ring(1)[0]], 9999.0, "contact", null)
	sim.step()
	var keys: Array = []
	for c in o.cells:
		keys.append(c.h)
	ok(Hex.connected(keys), "body remains connected after the step")
	eq(sim.check_invariants(), [])
	ok(o.cells.size() < n0)


func test_fragments_never_exceed_invariants_over_time() -> void:
	var sim := empty_sim()
	no_food(sim)
	var cells: Array = [[0, 0, "core"]]
	for r in range(1, 3):
		for h in Hex.ring(r):
			cells.append([h.x, h.y, "structural"])
	var o: Organism = make_org(sim, cells, ["detachable_cells", "rapid_regeneration"])
	var rng := RandomNumberGenerator.new()
	rng.seed = 4
	for i in 300:
		if o.alive and rng.randf() < 0.1 and not o.cells.is_empty():
			var c: Cell = o.cells[rng.randi() % o.cells.size()]
			Combat.damage(sim, o, c, 9999.0 if rng.randf() < 0.5 else 30.0, "contact", null)
		sim.step()
		if i % 25 == 0:
			eq(sim.check_invariants(), [], "invariants at step %d" % i)
	eq(sim.check_invariants(), [])
