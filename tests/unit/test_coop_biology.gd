extends TestCase
## Consent-based bonds, unbonding, transfers and friendly fire.


func _pair(sim: Sim, team: int = 1, gap: float = 60.0) -> Array:
	var a: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"]], [], Vector2(1200, 300), 0)
	var b: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"]], [], Vector2(1200.0 + gap, 300), 1)
	a.team = team
	b.team = team
	return [a, b]


func test_bond_needs_consent_from_both_sides() -> void:
	var sim := empty_sim()
	var p: Array = _pair(sim)
	var a: Organism = p[0]
	var b: Organism = p[1]
	eq(sim.req_bond(a.id, b.id), "pending", "first request waits for the other side")
	ok(a.bonds.is_empty() and b.bonds.is_empty(), "nothing bonded yet")
	eq(sim.req_bond(a.id, b.id), "pending", "asking twice is still not consent")
	ok(a.bonds.is_empty())
	eq(sim.req_bond(b.id, a.id), "", "the second party completes the handshake")
	eq(a.bonds, [b.id])
	eq(b.bonds, [a.id])
	eq(sim.req_bond(a.id, b.id), "already bonded")
	ok(not sim.hostile(a, b))


func test_pending_bond_request_expires() -> void:
	var sim := empty_sim()
	var p: Array = _pair(sim)
	eq(sim.req_bond(p[0].id, p[1].id), "pending")
	run(sim, 13.0)
	eq(sim.req_bond(p[1].id, p[0].id), "pending", "the old request timed out: this one is a fresh first request")
	ok(p[0].bonds.is_empty())


func test_bond_validation() -> void:
	var sim := empty_sim()
	var p: Array = _pair(sim)
	eq(sim.req_bond(p[0].id, p[0].id), "no target")
	eq(sim.req_bond(p[0].id, 9999), "no target")
	var far: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(1200, 900), 2)
	far.team = 1
	eq(sim.req_bond(p[0].id, far.id), "too far away")
	var foe: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(1230, 300), 3)
	foe.team = 2
	eq(sim.req_bond(p[0].id, foe.id), "target is not an ally")
	# symbiotic mutation allows bonding with non-allies
	var sym: Organism = make_org(sim, [[0, 0, "core"]], ["symbiotic_bonding"], Vector2(1230, 330), 4)
	sym.team = 2
	eq(sim.req_bond(p[0].id, sym.id), "pending")
	# at most three bonds
	var many: Array = []
	for i in 4:
		var m: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(1180.0 + i * 8.0, 330), 10 + i)
		m.team = 1
		many.append(m)
	for m in many:
		sim.req_bond(p[0].id, m.id)
		sim.req_bond(m.id, p[0].id)
	eq(p[0].bonds.size(), 3)
	eq(sim.req_bond(p[0].id, p[1].id), "too many bonds")


func test_bonded_organisms_stay_together_and_equalise_energy() -> void:
	var sim := empty_sim()
	no_food(sim)
	var p: Array = _pair(sim, 1, 120.0)
	var a: Organism = p[0]
	var b: Organism = p[1]
	sim.req_bond(a.id, b.id)
	eq(sim.req_bond(b.id, a.id), "")
	a.energy = float(a.stats["energy_cap"])
	b.energy = 5.0
	var gap0: float = a.pos.distance_to(b.pos)
	var total0: float = a.energy + b.energy
	var gap_e0: float = absf(a.energy / float(a.stats["energy_cap"]) - b.energy / float(b.stats["energy_cap"]))
	run(sim, 8.0)
	lt(a.pos.distance_to(b.pos), gap0 - 20.0, "tether pulls them together")
	lt(a.pos.distance_to(b.pos), a.radius + b.radius + 5.0)
	var fa: float = a.energy / float(a.stats["energy_cap"])
	var fb: float = b.energy / float(b.stats["energy_cap"])
	lt(absf(fa - fb), gap_e0 - 0.2, "energy fractions already converging (%.2f vs %.2f)" % [fa, fb])
	run(sim, 25.0)
	fa = a.energy / float(a.stats["energy_cap"])
	fb = b.energy / float(b.stats["energy_cap"])
	lt(absf(fa - fb), 0.2, "energy fractions converge (%.2f vs %.2f)" % [fa, fb])
	ok(a.energy + b.energy <= total0 + 0.01, "equalising creates no energy")
	gt(b.energy, 5.0)
	gt(a.counter("ally_time"), 5.0)


func test_bond_snaps_when_pulled_far_apart() -> void:
	var sim := empty_sim()
	var p: Array = _pair(sim, 1, 60.0)
	sim.req_bond(p[0].id, p[1].id)
	sim.req_bond(p[1].id, p[0].id)
	p[1].pos = Vector2(1200.0 + 500.0, 300.0)
	sim.step()
	ok(p[0].bonds.is_empty() and p[1].bonds.is_empty(), "overstretched bond breaks on both sides")


func test_unbond_separates() -> void:
	var sim := empty_sim()
	no_food(sim)
	var p: Array = _pair(sim, 1, 60.0)
	sim.req_bond(p[0].id, p[1].id)
	sim.req_bond(p[1].id, p[0].id)
	eq(sim.req_unbond(p[0].id), "")
	ok(p[0].bonds.is_empty() and p[1].bonds.is_empty(), "both sides released")
	var d0: float = p[0].pos.distance_to(p[1].pos)
	run(sim, 1.0)
	gt(p[0].pos.distance_to(p[1].pos), d0 + 20.0, "pushed apart")
	eq(sim.req_unbond(p[0].id), "", "unbonding twice is harmless")
	eq(sim.req_unbond(12345), "no organism")


func test_death_releases_bonds() -> void:
	var sim := empty_sim()
	var p: Array = _pair(sim)
	sim.req_bond(p[0].id, p[1].id)
	sim.req_bond(p[1].id, p[0].id)
	sim.kill(p[0])
	ok(p[1].bonds.is_empty(), "survivor is not left bonded to a corpse")


func test_transfer_validation_and_conservation() -> void:
	var sim := empty_sim()
	var p: Array = _pair(sim, 1, 70.0)
	var a: Organism = p[0]
	var b: Organism = p[1]
	a.energy = 50.0
	a.biomass = 30.0
	b.energy = 5.0
	b.biomass = 0.0
	eq(sim.req_transfer(a.id, b.id, "gold", 5.0), "bad resource")
	eq(sim.req_transfer(a.id, b.id, "energy", 0.0), "bad amount")
	eq(sim.req_transfer(a.id, b.id, "energy", -5.0), "bad amount")
	eq(sim.req_transfer(a.id, b.id, "energy", NAN), "bad amount")
	eq(sim.req_transfer(a.id, b.id, "energy", INF), "bad amount")
	eq(sim.req_transfer(a.id, a.id, "energy", 5.0), "no target")
	eq(sim.req_transfer(a.id, 4242, "energy", 5.0), "no target")
	var far: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(1200, 800), 2)
	eq(sim.req_transfer(a.id, far.id, "energy", 5.0), "too far away")
	var e0: float = a.energy + b.energy
	eq(sim.req_transfer(a.id, b.id, "energy", 20.0), "")
	var eff: float = 0.75
	near(a.energy, 30.0, 0.0001)
	near(b.energy, 5.0 + 20.0 * eff, 0.0001, "recipient receives the efficiency-reduced amount")
	ok(a.energy + b.energy <= e0 + 1e-6, "no energy is created by gifting")
	eq(sim.req_transfer(a.id, b.id, "biomass", 10.0), "")
	near(a.biomass, 20.0, 0.0001)
	near(b.biomass, 7.5, 0.0001)
	# cannot give away the last reserve
	a.energy = 5.0
	eq(sim.req_transfer(a.id, b.id, "energy", 10.0), "not enough energy")
	a.biomass = 0.0
	eq(sim.req_transfer(a.id, b.id, "biomass", 10.0), "not enough biomass")
	# recipient cap is respected
	a.energy = 50.0
	b.energy = float(b.stats["energy_cap"]) - 1.0
	eq(sim.req_transfer(a.id, b.id, "energy", 40.0), "")
	near(b.energy, float(b.stats["energy_cap"]), 0.0001)
	gt(a.energy, 45.0, "only what fits is taken from the donor")
	near(a.counter("given"), 20.0 + 10.0 + (50.0 - a.energy), 0.001)


func test_resource_sharing_makes_transfers_lossless() -> void:
	var sim := empty_sim()
	var a: Organism = make_org(sim, [[0, 0, "core"]], ["resource_sharing"], Vector2(1200, 300), 0)
	var b: Organism = make_org(sim, [[0, 0, "core"]], ["resource_sharing"], Vector2(1240, 300), 1)
	a.team = 1
	b.team = 1
	a.energy = 40.0
	b.energy = 0.0
	eq(sim.req_transfer(a.id, b.id, "energy", 10.0), "")
	near(b.energy, 10.0, 0.0001)


func test_bonded_organisms_may_transfer_at_range() -> void:
	var sim := empty_sim()
	var p: Array = _pair(sim, 1, 70.0)
	sim.req_bond(p[0].id, p[1].id)
	sim.req_bond(p[1].id, p[0].id)
	p[1].pos = p[0].pos + Vector2(300, 0)
	p[0].energy = 40.0
	eq(sim.req_transfer(p[0].id, p[1].id, "energy", 5.0), "")


func test_same_team_does_not_damage_each_other() -> void:
	for team_b in [1, 2]:
		var sim := empty_sim()
		var a: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "offensive"]], ["spikes", "jaws", "acid_secretion"], Vector2(1200, 300), 0)
		var b: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "offensive"], [-1, 0, "structural"]], ["spikes", "jaws"], Vector2(1236, 300), 1)
		a.team = 1
		b.team = team_b
		a.rot = 0.0
		b.rot = PI
		for i in 60:
			a.pos = Vector2(1200, 300)
			b.pos = Vector2(1236, 300)
			a.update_world()
			b.update_world()
			sim.step()
		if team_b == 1:
			near(a.counter("dmg_taken") + b.counter("dmg_taken"), 0.0, 0.0001, "teammates never hurt each other")
		else:
			gt(a.counter("dmg_taken") + b.counter("dmg_taken"), 3.0, "rival teams do")


func test_same_lineage_is_never_hostile() -> void:
	var sim := empty_sim()
	var a: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(1200, 300), 0)
	var b: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(1230, 300), 1)
	ok(sim.hostile(a, b))
	b.lineage = a.lineage
	ok(not sim.hostile(a, b))
	ok(not sim.hostile(a, a))


func test_toxin_cloud_spares_teammates() -> void:
	var sim := empty_sim()
	var a: Organism = make_org(sim, [[0, 0, "core"]], ["toxin_production"], Vector2(1200, 300), 0)
	a.team = 1
	a.energy = 40.0
	var mate: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(1230, 300), 1)
	mate.team = 1
	Combat.use_ability(sim, a, "toxin_cloud")
	var h: float = mate.total_hp()
	run(sim, 3.0)
	near(mate.total_hp(), h, 0.01)


func test_transfer_to_enemy_is_rejected() -> void:
	var sim := empty_sim()
	var a: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(1200, 300), 0)
	var b: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(1240, 300), 1)
	a.energy = 40.0
	eq(sim.req_transfer(a.id, b.id, "energy", 10.0), "target is not an ally")
	near(a.energy, 40.0, 0.0001, "nothing moved")
