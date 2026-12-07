extends TestCase
## Mutation rules: prerequisites, exclusions, costs, choosing, effects and offers.


func _plain(sim: Sim, ncells: int = 1) -> Organism:
	var cells: Array = [[0, 0, "core"]]
	var hs: Array[Vector2i] = []
	for r in range(1, 5):
		hs.append_array(Hex.ring(r))
	for i in ncells - 1:
		cells.append([hs[i].x, hs[i].y, "structural"])
	return make_org(sim, cells)


func _non_viral() -> Array:
	var out: Array = []
	for m in Content.mutation_ids:
		if Content.mutations[m]["rarity"] != "viral":
			out.append(m)
	return out


func test_requires_requires_any_and_cells() -> void:
	var sim := empty_sim()
	var checked: int = 0
	for mid in _non_viral():
		var m: Dictionary = Content.mutations[mid]
		# a body big enough for any cell requirement, no mutations
		var big: Organism = _plain(sim, 12)
		var has_req: bool = not m["requires"].is_empty() or not m["requires_any"].is_empty()
		if has_req:
			ok(not Evolution.eligible(big, mid), "%s must be locked without its prerequisites" % mid)
			checked += 1
		else:
			ok(Evolution.eligible(big, mid), "%s has no prerequisites so it is eligible" % mid)
		for r in m["requires"]:
			big.genome.mutations.append(r)
		if not m["requires_any"].is_empty():
			if m["requires"].is_empty():
				ok(not Evolution.eligible(big, mid), "%s still locked" % mid)
			big.genome.mutations.append(m["requires_any"][0])
		# the prerequisite may itself exclude it
		var blocked: bool = false
		for o in big.genome.mutations:
			if Content.mutations[o]["excludes"].has(mid) or m["excludes"].has(o):
				blocked = true
		if not blocked:
			ok(Evolution.eligible(big, mid), "%s eligible after satisfying prerequisites" % mid)
		# cell requirement
		if int(m["requires_cells"]) > 1 and not blocked:
			var small: Organism = _plain(sim, int(m["requires_cells"]) - 1)
			for r in m["requires"]:
				small.genome.mutations.append(r)
			if not m["requires_any"].is_empty():
				small.genome.mutations.append(m["requires_any"][0])
			ok(not Evolution.eligible(small, mid), "%s needs %d cells" % [mid, m["requires_cells"]])
			var exact: Organism = _plain(sim, int(m["requires_cells"]))
			exact.genome.mutations = small.genome.mutations.duplicate()
			ok(Evolution.eligible(exact, mid), "%s ok at exactly %d cells" % [mid, m["requires_cells"]])
		sim.kill(big)
	gt(checked, 0, "at least one prerequisite chain exists (enhanced_vision)")


func test_exclusions_work_in_both_directions() -> void:
	var sim := empty_sim()
	var pairs: int = 0
	for a in _non_viral():
		for b in Content.mutations[a]["excludes"]:
			pairs += 1
			var o1: Organism = _plain(sim, 12)
			o1.genome.mutations.append(a)
			ok(not Evolution.eligible(o1, b), "%s owned must block %s" % [a, b])
			var o2: Organism = _plain(sim, 12)
			o2.genome.mutations.append(b)
			ok(not Evolution.eligible(o2, a), "%s owned must block %s (reverse direction)" % [b, a])
	gt(pairs, 2)
	var o: Organism = _plain(sim, 12)
	Evolution.grant(o, "chitin_armor")
	ok(not Evolution.eligible(o, "elastic_membrane"))
	Evolution.grant(o, "reinforced_membrane")
	ok(Evolution.eligible(o, "reactive_spikes"), "unrelated mutations stay available")


func test_exclusions_are_symmetric_in_data() -> void:
	for a in _non_viral():
		for b in Content.mutations[a]["excludes"]:
			ok(Content.mutations[b]["excludes"].has(a), "%s excludes %s but %s does not exclude %s back" % [a, b, b, a])


func test_cost_scales_with_owned_count() -> void:
	var sim := empty_sim()
	var o: Organism = _plain(sim, 12)
	var prev: float = Evolution.cost(o, "flagella")
	near(prev, 10.0, 0.0001, "first mutation costs its base dna")
	var prev_thr: float = Evolution.threshold(o)
	var cand: Array = ["cilia", "efficient_digestion", "photosynthesis", "spikes", "reinforced_membrane", "toxin_resistance"]
	for m in cand:
		Evolution.grant(o, m)
		var c: float = Evolution.cost(o, "flagella")
		gt(c, prev, "cost grows with each owned mutation")
		gt(Evolution.threshold(o), prev_thr)
		prev = c
		prev_thr = Evolution.threshold(o)
	var n: float = cand.size()
	near(Evolution.cost(o, "flagella"), 10.0 * (1.0 + 0.35 * n + 0.06 * n * n), 0.0001)
	# viral mutations do not make the next one dearer
	var c0: float = Evolution.cost(o, "flagella")
	Evolution.grant(o, "viral_integration")
	near(Evolution.cost(o, "flagella"), c0, 0.0001, "viral mutations are free of the price curve")


func test_choose_validates_and_charges_exactly() -> void:
	var sim := empty_sim()
	var o: Organism = _plain(sim, 3)
	o.dna = 100.0
	o.biomass = 30.0
	eq(sim.req_evolve(o.id, "flagella"), "not offered")
	o.offers = ["flagella", "cilia", "jaws"]
	eq(sim.req_evolve(o.id, "spikes"), "not offered", "not on the offer list")
	eq(sim.req_evolve(o.id, "nonexistent"), "not offered")
	eq(sim.req_evolve(o.id, "jaws"), "", "jaws has no hard prerequisite here")
	o.genome.mutations.erase("jaws")
	o.recalc()
	# unaffordable dna
	o.offers = ["flagella"]
	o.dna = 9.99
	eq(sim.req_evolve(o.id, "flagella"), "not enough DNA")
	eq(o.genome.mutations.size(), 0)
	o.dna = 50.0
	o.biomass = 1.0
	eq(sim.req_evolve(o.id, "flagella"), "not enough biomass")
	o.biomass = 30.0
	var cost: float = Evolution.cost(o, "flagella")
	var bc: float = float(Content.mutations["flagella"]["biomass"])
	eq(sim.req_evolve(o.id, "flagella"), "")
	near(o.dna, 50.0 - cost, 0.0001, "exact dna deducted")
	near(o.biomass, 30.0 - bc, 0.0001, "exact biomass deducted")
	ok(o.offers.is_empty(), "offers cleared after choosing")
	ok(o.genome.mutations.has("flagella"))
	# an offered mutation that became ineligible is refused
	o.offers = ["cilia", "chitin_armor"]
	Evolution.grant(o, "elastic_membrane")
	o.dna = 100.0
	eq(sim.req_evolve(o.id, "chitin_armor"), "not eligible")
	eq(sim.req_evolve(999, "cilia"), "no organism")
	o.alive = false
	eq(sim.req_evolve(o.id, "cilia"), "no organism")


func test_viral_mutations_cannot_be_chosen_or_offered() -> void:
	var sim := empty_sim()
	var o: Organism = _plain(sim, 6)
	o.dna = 500.0
	o.biomass = 40.0
	o.offers = ["viral_integration"]
	eq(Evolution.choose(o, "viral_integration"), "not eligible")


func test_every_mutation_changes_stat_flag_or_ability() -> void:
	for mid in _non_viral():
		var sim := empty_sim()
		var o: Organism = make_org(sim, all_types_cells())
		var stats: Dictionary = o.stats.duplicate()
		var flags: Dictionary = o.flags.duplicate()
		var abil: Array = o.all_abilities.duplicate()
		Evolution.grant(o, mid)
		var changed: bool = o.flags != flags or o.all_abilities != abil
		for k in o.stats:
			if absf(float(o.stats[k]) - float(stats.get(k, 0.0))) > 1e-9:
				changed = true
		ok(changed, "mutation %s has no observable effect on an organism with every cell type" % mid)
		ok(o.genome.mutations.has(mid))


func test_viral_mutations_also_have_effects() -> void:
	for mid in Content.mutation_ids:
		if Content.mutations[mid]["rarity"] != "viral":
			continue
		var sim := empty_sim()
		var o: Organism = make_org(sim, all_types_cells())
		var stats: Dictionary = o.stats.duplicate()
		var flags: Dictionary = o.flags.duplicate()
		Evolution.grant(o, mid)
		var changed: bool = o.flags != flags
		for k in o.stats:
			if absf(float(o.stats[k]) - float(stats.get(k, 0.0))) > 1e-9:
				changed = true
		ok(changed, "viral mutation %s has no observable effect" % mid)


func test_ability_mutations_grant_their_ability() -> void:
	var sim := empty_sim()
	for mid in _non_viral():
		var ab: String = String(Content.mutations[mid]["ability"])
		if ab == "":
			continue
		var o: Organism = _plain(sim, 3)
		Evolution.grant(o, mid)
		ok(o.all_abilities.has(ab), "%s grants %s" % [mid, ab])
		ok(o.abilities.has(ab), "%s is equipped" % ab)


func test_offers_are_clean() -> void:
	var sim := empty_sim()
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var nonviral: Array = _non_viral()
	for trial in 120:
		var o: Organism = _plain(sim, 1 + rng.randi() % 14)
		var owned: Array = []
		for i in rng.randi() % 12:
			var m: String = nonviral[rng.randi() % nonviral.size()]
			if Evolution.compatible(o, m, false):
				Evolution.grant(o, m)
				owned.append(m)
		if rng.randf() < 0.3:
			Evolution.grant(o, "hypermutation")
		o.biome = ["sunlit", "sediment", "vents", "depths"][rng.randi() % 4]
		o.counters = {"eaten_plant": rng.randf() * 30.0, "dmg_taken": rng.randf() * 200.0, "dmg_dealt": rng.randf() * 200.0}
		var offers: Array = Evolution.roll_offers(o, rng)
		var want: int = 3 + int(o.stats["offer_bonus"])
		ok(offers.size() <= want, "no more than %d offers" % want)
		var seen: Dictionary = {}
		for m in offers:
			ok(not seen.has(m), "duplicate offer %s" % m)
			seen[m] = true
			ok(not o.genome.mutations.has(m), "offered an owned mutation %s" % m)
			ok(Evolution.eligible(o, m), "offered ineligible %s" % m)
			ok(Content.mutations[m]["rarity"] != "viral", "offered viral %s" % m)
		sim.kill(o)
	# offers appear once enough DNA has been collected
	var p: Organism = _plain(sim, 1)
	p.dna = 5.0
	ok(not Evolution.update_offers(p, rng), "below threshold -> no offers")
	p.dna = 12.0
	ok(Evolution.update_offers(p, rng), "threshold reached -> offers")
	eq(p.offers.size(), 3)


func test_offer_pool_never_empties_unexpectedly() -> void:
	var sim := empty_sim()
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var o: Organism = _plain(sim, 12)
	var n: int = 0
	while n < 80:
		var offers: Array = Evolution.roll_offers(o, rng)
		if offers.is_empty():
			break
		Evolution.grant(o, offers[0])
		n += 1
	gt(n, 25, "a body can pick up dozens of distinct mutations before the pool runs dry (got %d)" % n)
	for k in o.stats:
		ok(is_num_ok(float(o.stats[k])), "stat %s finite after %d random mutations" % [k, n])
