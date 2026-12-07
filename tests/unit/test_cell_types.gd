extends TestCase
## Each of the 12 cell types has a measurable effect on the organism when it is added.

const UNLOCKS: Array = ["photosynthesis", "spikes", "reinforced_membrane", "rapid_regeneration", "toxin_resistance", "photoreceptors", "rapid_division"]


func _base(sim: Sim) -> Organism:
	var o: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"]], UNLOCKS)
	return o


func _delta(type: String, key: String) -> float:
	var sim := empty_sim()
	var o: Organism = _base(sim)
	var before: float = float(o.stats.get(key, 0.0))
	o.add_cell(Vector2i(0, 1), type)
	return float(o.stats.get(key, 0.0)) - before


func test_there_are_twelve_types() -> void:
	eq(Content.cell_ids.size(), 12)


func test_structural_adds_storage_and_mass() -> void:
	near(_delta("structural", "biomass_cap"), 10.0, 0.001)
	near(_delta("structural", "energy_cap"), 6.0, 0.001)
	near(_delta("structural", "mass"), 0.9, 0.001)


func test_digestive_improves_digestion_and_reach() -> void:
	near(_delta("digestive", "digest"), 0.1, 0.001)
	near(_delta("digestive", "eat_range"), 4.0, 0.001)
	near(_delta("digestive", "engulf"), 1.0, 0.001)


func test_photosynthetic_adds_photo() -> void:
	near(_delta("photosynthetic", "photo"), 1.5 * (1.0 + 0.12 * 0.0) * 1.0, 0.0001 + 0.5, "photo adds ~1.5 (+ scale)")
	gt(_delta("photosynthetic", "photo"), 1.4)


func test_propulsion_adds_thrust_and_speed() -> void:
	near(_delta("propulsion", "thrust"), 40.0, 0.001)
	gt(_delta("propulsion", "speed"), 0.0, "net speed rises despite added mass")
	near(_delta("propulsion", "move_cost_add"), 0.06, 0.001)


func test_sensory_adds_sense() -> void:
	near(_delta("sensory", "sense"), 110.0, 0.001)
	gt(_delta("sensory", "sense_f"), 100.0)


func test_defensive_adds_armor_and_self_armor() -> void:
	near(_delta("defensive", "armor"), 0.05, 0.001)
	near(_delta("defensive", "self_armor"), 0.45, 0.001)
	var sim := empty_sim()
	var o: Organism = _base(sim)
	var c: Cell = o.add_cell(Vector2i(0, 1), "defensive")
	gt(c.max_hp, 130.0, "defensive plate is the toughest cell")
	gt(float(o.stats["mass"]), 2.5)


func test_offensive_adds_contact_damage() -> void:
	near(_delta("offensive", "contact_dmg"), 13.0, 0.01)
	gt(_delta("offensive", "power"), 0.5, "offensive cells raise combat power")


func test_storage_adds_big_reserves() -> void:
	near(_delta("storage", "energy_cap"), 65.0, 0.001)
	near(_delta("storage", "biomass_cap"), 55.0, 0.001)


func test_regenerative_adds_regen() -> void:
	near(_delta("regenerative", "regen"), 0.5, 0.001)
	near(_delta("regenerative", "local_regen"), 1.6, 0.1)


func test_immune_adds_immunity() -> void:
	near(_delta("immune", "immunity"), 0.18, 0.01)


func test_reproductive_adds_fertility() -> void:
	near(_delta("reproductive", "fertility"), 1.0, 0.001)


func test_core_adds_a_second_vital_cell_with_distributed_vital() -> void:
	var sim := empty_sim()
	var o: Organism = _base(sim)
	Evolution.grant(o, "distributed_vital")
	o.biomass = 40.0
	var e0: float = o.stats["energy_cap"]
	eq(sim.req_divide(o.id, "core", Vector2i(0, 1), false), "")
	eq(int(o.type_counts["core"]), 2)
	gt(float(o.stats["energy_cap"]), e0, "a second core adds capacity")


func test_each_type_changes_something_via_division_request() -> void:
	# end-to-end: unlock via mutations, pay biomass, observe the stat snapshot move
	for t in Content.cell_ids:
		if t == "core":
			continue
		var sim := empty_sim()
		var o: Organism = _base(sim)
		var snap: Dictionary = o.stats.duplicate()
		var mass0: float = o.stats["mass"]
		o.biomass = 40.0
		var err: String = sim.req_divide(o.id, t, Vector2i(0, 1), false)
		eq(err, "", "divide %s" % t)
		var changed: int = 0
		for k in o.stats:
			if k != "power" and absf(float(o.stats[k]) - float(snap.get(k, 0.0))) > 1e-6:
				changed += 1
		gt(changed, 2, "%s changed several stats" % t)
		ok(float(o.stats["mass"]) != mass0)
