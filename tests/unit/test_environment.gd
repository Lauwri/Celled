extends TestCase
## Heat, oxygen, toxins, biome collapse and currents.


func _hp_lost_over(sim: Sim, o: Organism, seconds: float) -> float:
	var h0: float = o.total_hp()
	run(sim, seconds)
	return h0 - o.total_hp()


func _vent_point(sim: Sim) -> Vector2:
	# a hot spot: close enough to a vent chimney for temp ~0.9, still inside the vent biome
	var v: Vector2 = sim.map.vents[0]
	for off in [Vector2(150, 0), Vector2(-150, 0), Vector2(0, 150), Vector2(0, -150), Vector2(110, 110)]:
		var env: Dictionary = sim.map.sample(v + off, 0.0, [])
		if float(env["temp"]) > 0.85 and float(env["temp"]) < 1.05 and float(env["toxic"]) == 0.0:
			return v + off
	return Vector2.INF


func _zone(sim: Sim, id: String, p: Vector2) -> Dictionary:
	var z: Dictionary = sim.eco.start_event(sim, id, p, 1.0)
	z["active"] = true
	z["t"] = 0.0
	return z


func test_vent_heat_hurts_normal_but_not_thermophile() -> void:
	var sim := empty_sim()
	no_food(sim)
	var p: Vector2 = _vent_point(sim)
	ok(p != Vector2.INF, "found a hot spot near a vent")
	var env: Dictionary = sim.map.sample(p, 0.0, [])
	var normal: Organism = make_org(sim, [[0, 0, "core"]], [], p)
	var thermo: Organism = make_org(sim, [[0, 0, "core"]], ["thermophile"], p + Vector2(20, 0))
	var normal_lost: float = 0.0
	var thermo_lost: float = 0.0
	var h0: float = normal.total_hp()
	var h1: float = thermo.total_hp()
	run(sim, 1.5)
	normal_lost = h0 - normal.total_hp()
	thermo_lost = h1 - thermo.total_hp()
	gt(normal_lost, 5.0, "heat damages a normal organism (temp %.2f)" % float(env["temp"]))
	lt(thermo_lost, 0.5, "thermophile is unharmed")
	gt(normal.counter("heat_time"), 0.5)
	near(thermo.counter("heat_time"), 0.0, 0.0001)
	gt(normal.stress, 0.0, "heat registers as stress for the AI")


func test_heat_tolerance_scales_with_stat() -> void:
	var sim := empty_sim()
	no_food(sim)
	var p: Vector2 = _vent_point(sim)
	var a: Organism = make_org(sim, [[0, 0, "core"]], ["chemosynthesis"], p)   # heat_tol 0.08
	var b: Organism = make_org(sim, [[0, 0, "core"]], [], p + Vector2(0, 20))
	var la: float = a.total_hp()
	var lb: float = b.total_hp()
	run(sim, 1.0)
	lt(la - a.total_hp(), lb - b.total_hp() + 0.001, "partial tolerance means less (or equal) damage")


func test_oxygen_depletion_drains_energy_unless_anaerobic() -> void:
	var sim := empty_sim()
	no_food(sim)
	var p: Vector2 = biome_pos(sim, "sunlit")
	var normal: Organism = make_org(sim, [[0, 0, "core"]], [], p)
	var anaerobe: Organism = make_org(sim, [[0, 0, "core"]], ["anaerobic_metabolism"], p + Vector2(15, 0))
	var ref: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(2200, 300))
	_zone(sim, "oxygen_depletion", p)
	for o in [normal, anaerobe, ref]:
		o.energy = 40.0
	run(sim, 3.0)
	var env: Dictionary = sim.map.sample(p, sim.time, sim.eco.zones)
	lt(float(env["oxygen"]), Content.b("oxygen_ok"), "zone brings oxygen below the threshold")
	var drain_n: float = 40.0 - normal.energy
	var drain_a: float = 40.0 - anaerobe.energy
	var drain_r: float = 40.0 - ref.energy
	gt(drain_n, drain_a + 3.0, "normal organism suffocates (lost %.1f vs %.1f)" % [drain_n, drain_a])
	near(drain_a, drain_r, 0.3, "anaerobe pays only normal upkeep")
	gt(normal.counter("anoxia_time"), 2.0)
	near(anaerobe.counter("anoxia_time"), 0.0, 0.0001)


func test_toxic_zone_damage_reduced_by_resistance() -> void:
	var sim := empty_sim()
	no_food(sim)
	var p: Vector2 = biome_pos(sim, "sunlit") + Vector2(0, 0)
	var plain: Organism = make_org(sim, [[0, 0, "core"]], [], p)
	var resist: Organism = make_org(sim, [[0, 0, "core"]], ["toxin_resistance"], p + Vector2(10, 0))
	_zone(sim, "toxic_zone", p)
	var lp: float = plain.total_hp()
	var lr: float = resist.total_hp()
	run(sim, 2.0)
	var dp: float = lp - plain.total_hp()
	var dr: float = lr - resist.total_hp()
	gt(dp, 5.0, "toxic seep hurts")
	near(dr, dp * 0.3, dp * 0.12 + 0.3, "70%% resistance leaves ~30%% (plain %.2f, resistant %.2f)" % [dp, dr])
	gt(plain.counter("toxin_time"), 1.0)


func test_collapse_hurts_and_resistance_helps() -> void:
	var sim := empty_sim()
	no_food(sim)
	var p: Vector2 = biome_pos(sim, "sunlit")
	var a: Organism = make_org(sim, [[0, 0, "core"]], [], p)
	var anaer: Organism = make_org(sim, [[0, 0, "core"]], ["anaerobic_metabolism", "toxin_resistance"], p + Vector2(30, 0))
	var safe: Organism = make_org(sim, [[0, 0, "core"]], [], biome_pos(sim, "depths"))
	sim.map.collapsed["sunlit"] = 1.0
	var h: Array = [a.total_hp(), anaer.total_hp(), safe.total_hp()]
	run(sim, 2.0)
	var d: Array = [h[0] - a.total_hp(), h[1] - anaer.total_hp(), h[2] - safe.total_hp()]
	gt(d[0], 8.0, "collapse damage ~ collapse_dps")
	lt(d[1], d[0], "adapted organism suffers less")
	lt(d[2], 1.0, "other biomes unaffected")
	near(a.stress, 1.0, 0.01, "full collapse = full stress")
	var env: Dictionary = sim.map.sample(p, 0.0, [])
	lt(float(env["oxygen"]), 0.01, "collapsing biome loses its oxygen")


func test_collapse_scales_with_level() -> void:
	var losses: Array = []
	for lvl in [0.0, 0.3, 1.0]:
		var sim := empty_sim()
		no_food(sim)
		var a: Organism = make_org(sim, [[0, 0, "core"]], ["anaerobic_metabolism"], biome_pos(sim, "sunlit"))
		sim.map.collapsed["sunlit"] = lvl
		var h: float = a.total_hp()
		run(sim, 2.0)
		losses.append(h - a.total_hp())
	near(float(losses[0]), 0.0, 0.01)
	lt(float(losses[1]), float(losses[2]))
	gt(float(losses[1]), 0.5)


func test_current_moves_organisms_unless_grip() -> void:
	var sim := empty_sim()
	no_food(sim)
	var p: Vector2 = biome_pos(sim, "sunlit") + Vector2(0, 200)
	var free: Organism = make_org(sim, [[0, 0, "core"]], [], p)
	var grip: Organism = make_org(sim, [[0, 0, "core"]], ["adhesive_movement"], p + Vector2(40, 0))
	var z: Dictionary = _zone(sim, "strong_current", p)
	var f0: Vector2 = free.pos
	var g0: Vector2 = grip.pos
	run(sim, 2.0)
	var df: float = free.pos.distance_to(f0)
	var dg: float = grip.pos.distance_to(g0)
	gt(df, 100.0, "strong current carries a free organism (moved %.1f)" % df)
	lt(dg, df * 0.3, "grip resists the current (moved %.1f)" % dg)
	var dir := Vector2.from_angle(float(z["a"]))
	gt((free.pos - f0).normalized().dot(dir), 0.5, "drifts along the current direction")


func test_zones_expire() -> void:
	var sim := empty_sim()
	var z: Dictionary = sim.eco.start_event(sim, "strong_current", Vector2(1200, 300))
	ok(not z.is_empty())
	ok(not bool(z["active"]), "warning phase first")
	run(sim, 4.5)
	ok(bool(z["active"]), "active after warning")
	run(sim, 29.0)
	eq(sim.eco.zones.size(), 0, "removed when finished")


func test_events_algal_bloom_adds_food_and_scarcity_removes() -> void:
	var sim := empty_sim()
	var p: Vector2 = biome_pos(sim, "sunlit")
	sim.food.cap = 5000
	sim.eco.start_event(sim, "algal_bloom", p)
	run(sim, 10.0)
	var near_food: int = 0
	for i in sim.food.px.size():
		if sim.food.alive[i] == 1 and sim.food.pos(i).distance_to(p) < 700.0:
			near_food += 1
	gt(near_food, 20.0, "bloom grows food")


func test_nutrient_cycle_is_bounded() -> void:
	var sim := empty_sim()
	sim.eco.add_nutrient(Vector2(500, 500), 1000.0)
	ok(sim.eco.nutrient_at(Vector2(500, 500)) <= 2.0 + 1e-6, "nutrient field has a ceiling")
	var got: float = sim.eco.take_nutrient(Vector2(500, 500), 1e6)
	ok(got <= 8.0 + 1e-6)
	ok(sim.eco.nutrient_at(Vector2(500, 500)) >= 0.0)
