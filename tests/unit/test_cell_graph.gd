extends TestCase
## Hex connectivity, organism groups, free slots and division validation.


func test_hex_connected() -> void:
	ok(Hex.connected([]), "empty is connected")
	ok(Hex.connected([Vector2i(3, 3)]))
	ok(Hex.connected([Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, -1)]))
	ok(not Hex.connected([Vector2i(0, 0), Vector2i(2, 0)]), "gap")
	ok(not Hex.connected([Vector2i(0, 0), Vector2i(1, 1)]), "(1,1) is not a hex neighbour of (0,0)")
	ok(Hex.connected([Vector2i(0, 0), Vector2i(-1, 1)]), "(-1,1) is a neighbour")
	for d in Hex.DIRS:
		ok(Hex.connected([Vector2i.ZERO, d]), "every direction is adjacent")
		eq(Hex.dist(Vector2i.ZERO, d), 1)
	eq(Hex.dist(Vector2i(2, 0), Vector2i(-2, 0)), 4)
	eq(Hex.ring(3).size(), 18, "ring size 6r")
	for h in Hex.ring(2):
		eq(Hex.dist(h, Vector2i.ZERO), 2)


func test_groups_and_free_slots() -> void:
	var sim := empty_sim()
	var o: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"], [2, 0, "structural"]])
	eq(o.groups().size(), 1)
	eq(o.free_slots().size(), 10, "a straight row of 3 hexes touches 10 free slots")
	for s in o.free_slots():
		ok(not o.cell_map.has(s), "slot is free")
		var touching: bool = false
		for d in Hex.DIRS:
			if o.cell_map.has(s + d):
				touching = true
		ok(touching, "slot touches the body")
	# sever the middle cell by hand: two groups
	var mid: Cell = o.cell_map[Vector2i(1, 0)]
	o.remove_cell(mid)
	eq(o.groups().size(), 2)
	var sizes: Array = []
	for g in o.groups():
		sizes.append(g.size())
	sizes.sort()
	eq(sizes, [1, 1])


func test_division_rejects_bad_slots() -> void:
	var sim := empty_sim()
	var o: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"]])
	o.biomass = 40.0
	eq(sim.req_divide(o.id, "structural", Vector2i(0, 0), false), "invalid position", "occupied by core")
	eq(sim.req_divide(o.id, "structural", Vector2i(1, 0), false), "invalid position", "occupied")
	eq(sim.req_divide(o.id, "structural", Vector2i(3, 0), false), "invalid position", "non adjacent")
	eq(sim.req_divide(o.id, "structural", Vector2i(2, 5), false), "invalid position", "non adjacent far")
	eq(sim.req_divide(o.id, "structural", Vector2i(99, 0), false), "invalid position", "out of range")
	eq(sim.req_divide(o.id, "structural", Vector2i(-31, -31), false), "invalid position")
	eq(o.cells.size(), 2, "nothing was added")
	near(o.biomass, 40.0, 0.0001, "nothing was charged")
	eq(sim.req_divide(o.id, "structural", Vector2i(2, 0), false), "")
	eq(o.cells.size(), 3)


func test_division_rejects_by_rule() -> void:
	var sim := empty_sim()
	var o: Organism = make_org(sim, [[0, 0, "core"]])
	o.biomass = 40.0
	eq(sim.req_divide(o.id, "photosynthetic", Vector2i(1, 0), false), "cell type locked")
	eq(sim.req_divide(o.id, "offensive", Vector2i(1, 0), false), "cell type locked")
	eq(sim.req_divide(o.id, "nonsense", Vector2i(1, 0), false), "unknown cell type")
	eq(sim.req_divide(o.id, "core", Vector2i(1, 0), false), "extra cores need Distributed Vital Structures")
	eq(sim.req_divide(999999, "structural", Vector2i(1, 0), false), "no organism")
	o.biomass = 1.0
	eq(sim.req_divide(o.id, "structural", Vector2i(1, 0), false), "not enough biomass")
	o.biomass = 40.0
	eq(sim.req_divide(o.id, "structural", Vector2i(1, 0), false), "")
	eq(sim.req_divide(o.id, "structural", Vector2i(0, 1), false), "still dividing", "cooldown")
	near(o.div_cd, Content.b("div_cooldown"), 0.001)
	run(sim, Content.b("div_cooldown") + 0.2)
	o.biomass = 40.0
	eq(sim.req_divide(o.id, "structural", Vector2i(0, 1), false), "", "after cooldown")
	# unlocking with a mutation
	Evolution.grant(o, "photosynthesis")
	o.div_cd = 0.0
	o.biomass = 40.0
	eq(sim.req_divide(o.id, "photosynthetic", Vector2i(-1, 1), false), "")


func test_division_cost_charged_exactly() -> void:
	var sim := empty_sim()
	var o: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"]])
	o.biomass = 40.0
	var cost: float = Evolution.div_cost(o, "structural")
	near(cost, 7.0 * (1.0 + 0.07 * 2), 0.0001)
	eq(sim.req_divide(o.id, "structural", Vector2i(2, 0), false), "")
	near(o.biomass, 40.0 - cost, 0.0001)
	ok(o.genome.cells.size() == 3, "blueprint updated")


func test_cell_limit() -> void:
	var sim := empty_sim()
	var cells: Array = [[0, 0, "core"]]
	var hs: Array[Vector2i] = []
	for r in range(1, 4):
		hs.append_array(Hex.ring(r))
	for i in 23:
		cells.append([hs[i].x, hs[i].y, "structural"])
	var o: Organism = make_org(sim, cells)
	eq(o.cells.size(), 24)
	o.biomass = o.stats["biomass_cap"]
	eq(sim.req_divide(o.id, "structural", Vector2i.ZERO, true), "cell limit reached")
	Evolution.grant(o, "adhesion_proteins")
	o.biomass = o.stats["biomass_cap"]
	eq(sim.req_divide(o.id, "structural", Vector2i.ZERO, true), "", "adhesion proteins raise the limit")


func test_auto_slot_always_valid() -> void:
	var sim := empty_sim()
	var o: Organism = make_org(sim, [[0, 0, "core"]], ["photosynthesis", "spikes", "reinforced_membrane", "rapid_regeneration", "toxin_resistance", "photoreceptors", "rapid_division"])
	for i in 20:
		o.biomass = 50.0
		o.div_cd = 0.0
		var t: String = Content.cell_ids[(i * 5) % Content.cell_ids.size()]
		if t == "core":
			t = "structural"
		var err: String = sim.req_divide(o.id, t, Vector2i.ZERO, true)
		ok(err == "" or err == "cell type locked" or err == "cell limit reached", "auto divide err '%s'" % err)
		var keys: Array = []
		for c in o.cells:
			keys.append(c.h)
		ok(Hex.connected(keys), "body stays connected after auto-division %d" % i)
	ok(o.cells.size() > 5)
