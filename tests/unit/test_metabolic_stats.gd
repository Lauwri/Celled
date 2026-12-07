extends TestCase
## Organism.recalc(): derived stats, additive stacking, caps and floors.


func _row(n: int, t: String = "structural") -> Array:
	var out: Array = [[0, 0, "core"]]
	for i in range(1, n):
		out.append([i, 0, t])
	return out


func test_bigger_body_higher_upkeep_lower_speed() -> void:
	var sim := empty_sim()
	var prev_up: float = -1.0
	var prev_sp: float = 1e9
	for n in [1, 2, 4, 8, 16]:
		var o: Organism = make_org(sim, _row(n))
		gt(float(o.stats["upkeep"]), prev_up, "upkeep rises with %d cells" % n)
		lt(float(o.stats["speed"]), prev_sp, "speed falls with %d cells" % n)
		prev_up = o.stats["upkeep"]
		prev_sp = o.stats["speed"]
		sim.kill(o)


func test_propulsion_raises_speed() -> void:
	var sim := empty_sim()
	var plain: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"], [-1, 0, "structural"]])
	var jet: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "propulsion"], [-1, 0, "propulsion"]])
	gt(float(jet.stats["speed"]), float(plain.stats["speed"]), "propulsion cells add speed")
	gt(float(jet.stats["accel"]), float(plain.stats["accel"]))
	gt(float(jet.stats["move_cost_f"]), float(plain.stats["move_cost_f"]) - 0.0001, "propulsion has an energy price")
	var fast: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "propulsion"], [-1, 0, "propulsion"]], ["flagella"])
	gt(float(fast.stats["speed"]), float(jet.stats["speed"]), "flagella boost propulsion")


func test_stacking_is_additive_not_exponential() -> void:
	var sim := empty_sim()
	var o: Organism = make_org(sim, [[0, 0, "core"]])
	var base: Dictionary = Content.balance["base_stats"]
	Evolution.grant(o, "cilia")
	near(float(o.stats["turn_scale"]), float(base["turn_scale"]) + 0.45, 0.0001)
	near(float(o.stats["accel_scale"]), float(base["accel_scale"]) + 0.35, 0.0001)
	Evolution.grant(o, "flagella")
	near(float(o.stats["thrust_scale"]), float(base["thrust_scale"]) + 0.22, 0.0001)
	near(float(o.stats["turn_scale"]), float(base["turn_scale"]) + 0.45 - 0.1, 0.0001, "mods sum, never multiply")
	var before: float = o.stats["speed"]
	Evolution.grant(o, "flagella")
	near(float(o.stats["speed"]), before, 0.0001, "granting the same mutation twice changes nothing")


func test_every_mutation_keeps_caps_floors_and_finiteness() -> void:
	var sim := empty_sim()
	var o: Organism = make_org(sim, all_types_cells())
	grant_all(o, true)
	var caps: Dictionary = Content.balance["stat_caps"]
	var floors: Dictionary = Content.balance["stat_floors"]
	for k in caps:
		if o.stats.has(k):
			ok(float(o.stats[k]) <= float(caps[k]) + 1e-6, "%s=%f exceeds cap %f" % [k, o.stats[k], caps[k]])
	for k in floors:
		if o.stats.has(k):
			ok(float(o.stats[k]) >= float(floors[k]) - 1e-6, "%s=%f below floor" % [k, o.stats[k]])
	for k in o.stats:
		ok(is_num_ok(float(o.stats[k])), "stat %s finite" % k)
	gt(float(o.stats["speed"]), 0.0, "still able to move")
	gt(float(o.stats["energy_cap"]), 0.0)
	gt(float(o.stats["hp_scale"]), 0.39)
	ok(float(o.stats["upkeep"]) > 0.0)
	for c in o.cells:
		ok(c.max_hp > 0.0 and is_num_ok(c.max_hp), "cell hp finite positive")
	ok(is_num_ok(o.radius) and o.radius > 0.0)


func test_cap_stats_saturate_on_full_stack() -> void:
	var sim := empty_sim()
	var o: Organism = make_org(sim, all_types_cells())
	grant_all(o, true)
	# these stacks exceed their cap on paper (armor 0.22 + 12*0.03 + 0.05*n ...), so the cap must be exactly hit
	near(float(o.stats["toxin_res"]), 0.7, 0.0001)
	lt(float(o.stats["armor"]), 0.700001)
	ok(float(o.stats["digest"]) <= 1.25 + 1e-6)
	ok(float(o.stats["max_cells"]) <= 48.0 + 1e-6, "max_cells capped (hard cap 48)")
	ok(Evolution.max_cells(o) <= int(Content.b("hard_max_cells")))


func test_upkeep_scale_floor() -> void:
	var sim := empty_sim()
	var o: Organism = make_org(sim, [[0, 0, "core"]])
	Evolution.grant(o, "reduced_metabolism")
	Evolution.grant(o, "pressure_adaptation")
	ok(float(o.stats["upkeep_scale"]) >= 0.45 - 1e-6)
	near(float(o.stats["upkeep_scale"]), 1.0 - 0.28 - 0.15, 0.0001)
	var expect: float = (0.3 + float(Content.mutations["reduced_metabolism"]["upkeep"]) + float(Content.mutations["pressure_adaptation"]["upkeep"])) * float(o.stats["upkeep_scale"])
	near(float(o.stats["upkeep"]), expect, 0.0001, "upkeep = (cells + mutation upkeep) x scale")


func test_scars_reduce_hp_but_not_below_floor() -> void:
	var sim := empty_sim()
	var o: Organism = make_org(sim, [[0, 0, "core"]])
	var hp0: float = o.cells[0].max_hp
	o.scars = 3
	o.recalc()
	lt(o.cells[0].max_hp, hp0)
	o.scars = 100
	o.recalc()
	ok(float(o.stats["hp_scale"]) >= 0.4 - 1e-6, "hp_scale floor")
	gt(o.cells[0].max_hp, 0.0)


func test_recalc_is_idempotent() -> void:
	var sim := empty_sim()
	var o: Organism = make_org(sim, all_types_cells(), ["flagella", "spikes", "photosynthesis", "chitin_armor"])
	var s1: Dictionary = o.stats.duplicate()
	o.recalc()
	o.recalc()
	for k in s1:
		if k == "power":
			continue
		ok(is_equal_approx(float(s1[k]), float(o.stats[k])), "stat %s drifted across recalc" % k)


func test_energy_and_biomass_clamped_after_recalc() -> void:
	var sim := empty_sim()
	var o: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "storage"]])
	o.energy = float(o.stats["energy_cap"])
	o.biomass = float(o.stats["biomass_cap"])
	o.cells.pop_back()
	o.cell_map.erase(Vector2i(1, 0))
	o.recalc()
	ok(o.energy <= float(o.stats["energy_cap"]) + 1e-6)
	ok(o.biomass <= float(o.stats["biomass_cap"]) + 1e-6)


func test_stage_progression_uses_cells_types_mutations() -> void:
	var sim := empty_sim()
	var o: Organism = make_org(sim, [[0, 0, "core"]])
	eq(o.stage, 1)
	o.add_cell(Vector2i(1, 0), "structural")
	eq(o.stage, 2)
	for h in [Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0), Vector2i(0, -1)]:
		o.add_cell(h, "structural")
	eq(o.stage, 2, "six cells of one type is still stage 2")


func test_small_unarmed_bodies_are_nimble() -> void:
	var sim := empty_sim()
	var bonus: float = Content.b("nimble_bonus")
	var limit: int = int(Content.b("nimble_cells"))
	gt(bonus, 0.0)
	var hs: Array[Vector2i] = []
	for r in range(1, 4):
		hs.append_array(Hex.ring(r))
	var prev_mul: float = 99.0
	for n in range(1, limit + 2):
		var cells: Array = [[0, 0, "core"]]
		for i in n - 1:
			cells.append([hs[i].x, hs[i].y, "structural"])
		var o: Organism = make_org(sim, cells)
		var st: Dictionary = o.stats
		var eff_mass: float = 1.0 + maxf(float(st["mass"]) - 1.0, 0.0)
		var plain: float = float(st["thrust"]) * float(st["thrust_scale"]) / pow(eff_mass, Content.b("mass_speed_exp")) * float(st["speed_scale"])
		var mul: float = float(st["speed"]) / plain
		if n < limit:
			near(mul, 1.0 + bonus * float(limit - n) / float(limit - 1), 0.0001, "%d cells" % n)
			lt(mul, prev_mul, "the bonus fades as the body grows")
		else:
			near(mul, 1.0, 0.0001, "no bonus from %d cells on" % limit)
		prev_mul = mul
		sim.kill(o)
	# a single cell gets the full bonus; a weapon gives it up
	var lone: Organism = make_org(sim, [[0, 0, "core"]])
	near(float(lone.stats["speed"]), float(Content.balance["base_stats"]["thrust"]) * (1.0 + bonus), 0.01)
	var armed: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "offensive"]], ["spikes"])
	var unarmed: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"]])
	lt(float(armed.stats["speed"]) * pow(float(armed.stats["mass"]), Content.b("mass_speed_exp")), float(unarmed.stats["speed"]) * pow(float(unarmed.stats["mass"]), Content.b("mass_speed_exp")), "an armed body is not nimble")
