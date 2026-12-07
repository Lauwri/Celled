extends TestCase
## Feeding, upkeep, photosynthesis, chemosynthesis, caps and overflow.


func _lone(sim: Sim, muts: Array = [], cells: Array = [[0, 0, "core"]], at: Vector2 = Vector2.ZERO) -> Organism:
	var p: Vector2 = at if at != Vector2.ZERO else biome_pos(sim, "sunlit")
	var o: Organism = make_org(sim, cells, muts, p)
	o.energy = 20.0
	o.biomass = 10.0
	o.dna = 0.0
	return o


func test_eating_matches_data_times_digestion() -> void:
	var sim := empty_sim()
	no_food(sim)
	for kind in ["nutrient", "algae", "bacteria", "meat", "gene"]:
		var o: Organism = _lone(sim)
		var fd: Dictionary = Content.foods[Content.food_index[kind]]
		var i: int = put_food(sim, kind, o.pos)
		var digest: float = float(o.stats["digest"])
		var eff: float = digest
		if fd["kind"] == "meat":
			eff *= minf(1.25, 0.8 + (float(o.stats["scavenge"]) - 0.45) * 0.6)
		var b0: float = o.biomass
		var e0: float = o.energy
		sim.eat(o, i, false)
		near(o.biomass - b0, float(fd["biomass"]) * eff, 0.001, "%s biomass" % kind)
		near(o.energy - e0, float(fd["energy"]) * eff, 0.001, "%s energy" % kind)
		near(o.dna, float(fd["dna"]) * float(o.stats["dna_gain"]), 0.001, "%s dna" % kind)
		eq(sim.food.count, 0, "food item is consumed")
		o.alive = false   # keep the world free of further drops


func test_debris_uses_scavenge_stat() -> void:
	var sim := empty_sim()
	no_food(sim)
	var a: Organism = _lone(sim)
	var b: Organism = _lone(sim, ["scavenger_enzymes"])
	var fd: Dictionary = Content.foods[Content.food_index["debris"]]
	var b0a: float = a.biomass
	sim.eat(a, put_food(sim, "debris", a.pos), false)
	var b0b: float = b.biomass
	sim.eat(b, put_food(sim, "debris", b.pos), false)
	near(a.biomass - b0a, float(fd["biomass"]) * float(a.stats["digest"]) * float(a.stats["scavenge"]), 0.001)
	gt(b.biomass - b0b, a.biomass - b0a, "scavenger enzymes improve debris value")


func test_digestion_mutation_increases_gain() -> void:
	var sim := empty_sim()
	no_food(sim)
	var a: Organism = _lone(sim)
	var b: Organism = _lone(sim, ["efficient_digestion"])
	sim.eat(a, put_food(sim, "algae", a.pos), false)
	sim.eat(b, put_food(sim, "algae", b.pos), false)
	gt(b.energy, a.energy, "efficient digestion yields more energy")
	gt(b.biomass, a.biomass)


func test_eating_by_stepping_world() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = _lone(sim)
	for k in 5:
		put_food(sim, "algae", o.pos + Vector2(3, k))
	sim.step()
	eq(int(o.counter("eaten")), 5, "all nearby food eaten during the step")
	eq(sim.food.count, 0)


func test_caps_never_exceeded_when_eating() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = _lone(sim)
	o.energy = float(o.stats["energy_cap"]) - 0.1
	o.biomass = float(o.stats["biomass_cap"]) - 0.1
	for k in 6:
		sim.eat(o, put_food(sim, "meat", o.pos), false)
	near(o.energy, float(o.stats["energy_cap"]), 0.0001, "energy clamped to cap")
	near(o.biomass, float(o.stats["biomass_cap"]), 0.0001, "biomass clamped to cap")
	run(sim, 2.0)
	ok(o.energy <= float(o.stats["energy_cap"]) + 0.001 and o.biomass <= float(o.stats["biomass_cap"]) + 0.001, "caps hold while simulating")


func test_upkeep_drains_energy_at_stat_rate() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = _lone(sim, [], [[0, 0, "core"], [1, 0, "structural"], [0, 1, "storage"]])
	o.energy = 40.0
	var e0: float = o.energy
	run(sim, 4.0)
	var drained: float = e0 - o.energy
	near(drained, float(o.stats["upkeep"]) * 4.0, 0.05, "energy drain equals upkeep stat x time")
	gt(drained, 0.5, "an idle organism does burn energy")


func test_upkeep_grows_with_body_size() -> void:
	var sim := empty_sim()
	var small: Organism = make_org(sim, [[0, 0, "core"]])
	var big: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"], [0, 1, "structural"], [-1, 1, "structural"], [-1, 0, "structural"]])
	gt(float(big.stats["upkeep"]), float(small.stats["upkeep"]))


func test_starvation_burns_biomass_then_damages() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = _lone(sim)
	o.energy = 0.0
	o.biomass = 5.0
	run(sim, 1.0)
	lt(o.biomass, 5.0, "biomass is burnt to cover upkeep")
	o.biomass = 0.0
	o.energy = 0.0
	var hp0: float = o.total_hp()
	run(sim, 3.0)
	ok(o.starving or not o.alive or o.total_hp() < hp0, "an organism with nothing left starves")
	ok(o.energy >= 0.0 and o.biomass >= 0.0, "no negative resources while starving")


func test_photosynthesis_energy_in_light_not_in_depths() -> void:
	var sim := empty_sim()
	no_food(sim)
	var cells: Array = [[0, 0, "core"], [1, 0, "photosynthetic"], [0, 1, "photosynthetic"]]
	var sun: Organism = _lone(sim, ["photosynthesis"], cells, biome_pos(sim, "sunlit"))
	var deep: Organism = _lone(sim, ["photosynthesis"], cells, biome_pos(sim, "depths"))
	var plain: Organism = _lone(sim, [], [[0, 0, "core"]], biome_pos(sim, "sunlit") + Vector2(600, 0))
	sun.energy = 30.0
	deep.energy = 30.0
	plain.energy = 30.0
	var sun_light: float = float(sim.map.sample(sun.pos, 0.0, [])["light"])
	var deep_light: float = float(sim.map.sample(deep.pos, 0.0, [])["light"])
	lt(deep_light, 0.1, "depths are dark")
	gt(sun_light, 0.95, "sunlit is bright")
	run(sim, 6.0)
	var made_sun: float = sun.counter("energy_made")
	var made_deep: float = deep.counter("energy_made")
	near(made_sun, float(sun.stats["photo"]) * sun_light * 6.0, 0.15 * made_sun + 0.1, "energy made = photo x light x time")
	gt(made_sun, 10.0 * made_deep, "~no photosynthetic energy in the depths")
	near(plain.counter("energy_made"), 0.0, 0.0001, "no photosynthesis without the mutation")
	gt(float(sun.stats["photo"]), 2.0, "core+cells contribute photo")
	# net balance: positive in light, negative at depth
	gt(sun.energy, 30.0, "net energy gain in sunlight")
	lt(deep.energy, 30.0, "net energy loss in the dark")


func test_chemosynthesis_near_vent() -> void:
	var sim := empty_sim()
	no_food(sim)
	var vent: Vector2 = sim.map.vents[0]
	var chemo: Organism = _lone(sim, ["chemosynthesis", "thermophile"], [[0, 0, "core"]], vent + Vector2(170, 0))
	var plain: Organism = _lone(sim, [], [[0, 0, "core"]], biome_pos(sim, "sunlit"))
	var env: Dictionary = sim.map.sample(chemo.pos, 0.0, [])
	gt(float(env["chem"]), 0.2, "vent water carries chemistry")
	run(sim, 4.0)
	gt(chemo.counter("energy_made"), 2.0, "chemosynthesis produces energy near the vent")
	near(plain.counter("energy_made"), 0.0, 0.0001, "no energy without chemosynthesis")
	var far: Organism = _lone(sim, ["chemosynthesis"], [[0, 0, "core"]], biome_pos(sim, "depths") + Vector2(200, 0))
	var far_env: Dictionary = sim.map.sample(far.pos, 0.0, [])
	var made0: float = far.counter("energy_made")
	run(sim, 4.0)
	var far_made: float = far.counter("energy_made") - made0
	near(far_made, float(far.stats["chemo"]) * float(far_env["chem"]) * 4.0, 0.2 * far_made + 0.1, "chemo output scales with local chem")
	lt(far_made, chemo.counter("energy_made"), "less chemical energy away from vents")


func test_overflow_converts_to_biomass() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = _lone(sim, ["photosynthesis"], [[0, 0, "core"], [1, 0, "photosynthetic"], [0, 1, "photosynthetic"], [-1, 1, "photosynthetic"]])
	o.energy = float(o.stats["energy_cap"])
	o.biomass = 0.0
	run(sim, 3.0)
	near(o.energy, float(o.stats["energy_cap"]), 0.01, "energy pinned at cap")
	gt(o.biomass, 0.5, "surplus energy becomes biomass")
	var net: float = float(o.stats["photo"]) * 1.0 - float(o.stats["upkeep"])
	lt(o.biomass, net * 3.0 * 0.3 + 0.5, "conversion uses overflow_to_biomass fraction")


func test_nutrient_absorption_adds_biomass() -> void:
	var sim := empty_sim()
	no_food(sim)
	var a: Organism = _lone(sim, ["nutrient_absorption"])
	var b: Organism = _lone(sim, [], [[0, 0, "core"]], biome_pos(sim, "sunlit") + Vector2(700, 0))
	a.energy = 30.0
	b.energy = 30.0
	var n0: float = sim.eco.total_nutrient()
	run(sim, 5.0)
	gt(a.biomass, 10.0, "absorption grows biomass")
	near(b.biomass, 10.0, 0.001, "no absorption without the mutation")
	lt(sim.eco.total_nutrient(), n0, "absorbed nutrient leaves the water")
