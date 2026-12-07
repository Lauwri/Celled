extends TestCase
## Mutation rules: the DNA tree (parents, exclusions, costs, choosing), effects and what is on offer.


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


func test_tree_parents_and_cell_requirements() -> void:
	var sim := empty_sim()
	var children: int = 0
	for mid in _non_viral():
		var m: Dictionary = Content.mutations[mid]
		# a body big enough for any cell requirement, no mutations
		var big: Organism = _plain(sim, 12)
		var parent: String = Evolution.parent_of(mid)
		if parent != "":
			children += 1
			ok(not Evolution.eligible(big, mid), "%s must be locked until its parent %s is owned" % [mid, parent])
			eq(Evolution.node_state(big, mid), "locked")
			eq(Evolution.locked_reason(big, mid), "Unlock %s first" % String(Content.mutations[parent]["name"]))
			big.genome.mutations.append(parent)
		else:
			ok(Evolution.eligible(big, mid), "%s is a root so it is open from the start" % mid)
		# owning the parent is all it takes, unless the parent itself closes this path
		var blocked: bool = false
		for o in big.genome.mutations:
			if Content.mutations[o]["excludes"].has(mid) or m["excludes"].has(o):
				blocked = true
		if not blocked:
			ok(Evolution.eligible(big, mid), "%s eligible once its parent is owned" % mid)
			eq(Evolution.locked_reason(big, mid), "")
		# cell requirement
		if int(m["requires_cells"]) > 1 and not blocked:
			var small: Organism = _plain(sim, int(m["requires_cells"]) - 1)
			if parent != "":
				small.genome.mutations.append(parent)
			ok(not Evolution.eligible(small, mid), "%s needs %d cells" % [mid, m["requires_cells"]])
			eq(Evolution.locked_reason(small, mid), "Grow to %d cells first" % int(m["requires_cells"]))
			var exact: Organism = _plain(sim, int(m["requires_cells"]))
			exact.genome.mutations = small.genome.mutations.duplicate()
			ok(Evolution.eligible(exact, mid), "%s ok at exactly %d cells" % [mid, m["requires_cells"]])
		sim.kill(big)
	gt(children, 30, "most traits hang under a parent (%d)" % children)


func test_every_branch_is_a_tree_that_fits_a_phone() -> void:
	var seen: Dictionary = {}
	eq(Content.mutation_cats.size(), 7, "seven branches")
	for cat in Content.mutation_cats:
		var order: Array = Evolution.branch(cat)
		gt(order.size(), 2, "branch %s has traits" % cat)
		eq(Evolution.parent_of(order[0]), "", "branch %s starts at a root" % cat)
		for mid in order:
			ok(not seen.has(mid), "%s appears once" % mid)
			seen[mid] = true
			eq(String(Content.mutations[mid]["cat"]), cat)
			var par: String = Evolution.parent_of(mid)
			if par != "":
				ok(order.find(par) < order.find(mid), "%s is listed after its parent" % mid)
				eq(Evolution.depth_of(mid), Evolution.depth_of(par) + 1)
				ok(Evolution.children_of(par).has(mid))
		var lay: Dictionary = Evolution.branch_layout(cat)
		eq(lay["nodes"].size(), order.size(), "layout places every trait of %s" % cat)
		ok(int(lay["width"]) <= 4, "branch %s is at most four traits wide (%d)" % [cat, lay["width"]])
		ok(int(lay["depth"]) <= 4, "branch %s is at most four tiers deep (%d)" % [cat, lay["depth"]])
		var by_id: Dictionary = {}
		for n in lay["nodes"]:
			by_id[n["id"]] = n
		for n in lay["nodes"]:
			for other in lay["nodes"]:
				if n["id"] != other["id"] and int(n["depth"]) == int(other["depth"]):
					ok(absf(float(n["col"]) - float(other["col"])) >= 0.999, "%s and %s do not overlap" % [n["id"], other["id"]])
			if String(n["parent"]) != "":
				eq(int(n["depth"]), int(by_id[n["parent"]]["depth"]) + 1, "%s sits one tier below its parent" % n["id"])
	eq(seen.size(), _non_viral().size(), "every non-viral mutation is on the tree")
	eq(Content.validate(), [], "content validates")


func test_step_toward_walks_up_to_the_first_missing_parent() -> void:
	var sim := empty_sim()
	var o: Organism = _plain(sim, 12)
	eq(Evolution.step_toward(o, "jet_propulsion"), "cilia", "nothing owned: start at the root")
	Evolution.grant(o, "cilia")
	eq(Evolution.step_toward(o, "jet_propulsion"), "burst_acceleration")
	Evolution.grant(o, "burst_acceleration")
	eq(Evolution.step_toward(o, "jet_propulsion"), "jet_propulsion")
	Evolution.grant(o, "jet_propulsion")
	eq(Evolution.step_toward(o, "jet_propulsion"), "", "owned: nothing left to do")
	eq(Evolution.step_toward(o, "no_such_trait"), "")
	eq(Evolution.step_toward(o, "viral_integration"), "", "viral traits are not on the tree")
	# a path closed by an exclusion cannot be walked
	Evolution.grant(o, "reinforced_membrane")
	Evolution.grant(o, "elastic_membrane")
	eq(Evolution.step_toward(o, "reactive_spikes"), "", "chitin armor is closed, so is what hangs under it")
	# a size requirement blocks rather than redirecting
	var tiny: Organism = _plain(sim, 1)
	Evolution.grant(tiny, "adhesion_proteins")
	eq(Evolution.step_toward(tiny, "distributed_vital"), "", "specialized differentiation needs four cells first")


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
	ok(Evolution.eligible(o, "reactive_spikes"), "what hangs under the chosen side stays available")
	eq(Evolution.node_state(o, "elastic_membrane"), "blocked")
	eq(Evolution.locked_reason(o, "elastic_membrane"), "Cannot be combined with %s" % String(Content.mutations["chitin_armor"]["name"]))


func test_exclusions_are_symmetric_in_data() -> void:
	for a in _non_viral():
		for b in Content.mutations[a]["excludes"]:
			ok(Content.mutations[b]["excludes"].has(a), "%s excludes %s but %s does not exclude %s back" % [a, b, b, a])


func test_cost_scales_with_owned_count() -> void:
	var sim := empty_sim()
	var o: Organism = _plain(sim, 12)
	var prev: float = Evolution.cost(o, "flagella")
	near(prev, 10.0, 0.0001, "first mutation costs its base dna")
	near(Evolution.threshold(o), 8.0, 0.0001, "the next milestone is the cheapest open trait")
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
	# hypermutation makes every trait cheaper
	Evolution.grant(o, "hypermutation")
	near(Evolution.cost(o, "flagella"), c0 * 0.85, 0.0001, "hypermutation takes 15% off")


func test_choose_validates_and_charges_exactly() -> void:
	var sim := empty_sim()
	var o: Organism = _plain(sim, 3)
	o.dna = 100.0
	o.biomass = 30.0
	eq(sim.req_evolve(o.id, "flagella"), "Unlock Cilia first", "a trait is locked until its parent is owned")
	eq(sim.req_evolve(o.id, "nonexistent"), "unknown trait")
	eq(o.genome.mutations.size(), 0)
	# unaffordable dna
	o.dna = 9.99
	eq(sim.req_evolve(o.id, "cilia"), "not enough DNA")
	eq(o.genome.mutations.size(), 0)
	# DNA is the only price: biomass is neither needed nor spent
	o.dna = 50.0
	o.biomass = 1.0
	var cost: float = Evolution.cost(o, "cilia")
	eq(sim.req_evolve(o.id, "cilia"), "")
	near(o.dna, 50.0 - cost, 0.0001, "exact dna deducted")
	near(o.biomass, 1.0, 0.0001, "biomass untouched")
	ok(o.genome.mutations.has("cilia"))
	eq(sim.req_evolve(o.id, "cilia"), "already owned")
	# the parent opened its children, at the next price step
	var c2: float = Evolution.cost(o, "flagella")
	gt(c2, 10.0, "the second trait costs more")
	eq(sim.req_evolve(o.id, "flagella"), "")
	near(o.dna, 50.0 - cost - c2, 0.0001)
	# one side of a fork closes the other
	Evolution.grant(o, "reinforced_membrane")
	Evolution.grant(o, "elastic_membrane")
	o.dna = 100.0
	eq(sim.req_evolve(o.id, "chitin_armor"), "Cannot be combined with %s" % String(Content.mutations["elastic_membrane"]["name"]))
	# a size requirement
	eq(sim.req_evolve(o.id, "contractile_tissue"), "", "three cells are enough")
	Evolution.grant(o, "adhesion_proteins")
	o.dna = 500.0
	eq(sim.req_evolve(o.id, "specialized_differentiation"), "Grow to 4 cells first")
	eq(sim.req_evolve(999, "cilia"), "no organism")
	o.alive = false
	eq(sim.req_evolve(o.id, "cilia"), "no organism")


func test_viral_mutations_cannot_be_chosen_or_offered() -> void:
	var sim := empty_sim()
	var o: Organism = _plain(sim, 6)
	o.dna = 500.0
	o.biomass = 40.0
	eq(Evolution.choose(o, "viral_integration"), "Only a virus can give this")
	Evolution.update_offers(o)
	for mid in o.offers:
		ne(String(Content.mutations[mid]["rarity"]), "viral")
	ok(not o.genome.mutations.has("viral_integration"))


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


func test_offers_are_exactly_what_can_be_unlocked_now() -> void:
	var sim := empty_sim()
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var nonviral: Array = _non_viral()
	for trial in 120:
		var o: Organism = _plain(sim, 1 + rng.randi() % 14)
		for i in rng.randi() % 12:
			var m: String = nonviral[rng.randi() % nonviral.size()]
			if Evolution.compatible(o, m, false):
				Evolution.grant(o, m)
		if rng.randf() < 0.3:
			Evolution.grant(o, "hypermutation")
		o.dna = rng.randf() * 120.0
		Evolution.update_offers(o)
		var seen: Dictionary = {}
		for m in o.offers:
			ok(not seen.has(m), "duplicate offer %s" % m)
			seen[m] = true
			ok(not o.genome.mutations.has(m), "offered an owned mutation %s" % m)
			ok(Evolution.eligible(o, m), "offered ineligible %s" % m)
			ok(Content.mutations[m]["rarity"] != "viral", "offered viral %s" % m)
			ok(o.dna >= Evolution.cost(o, m), "offered unaffordable %s" % m)
			eq(Evolution.node_state(o, m), "ready")
		for m in nonviral:
			if Evolution.eligible(o, m) and o.dna >= Evolution.cost(o, m):
				ok(seen.has(m), "%s can be unlocked but is not on offer" % m)
		for m in Evolution.available(o):
			ok(Evolution.eligible(o, m))
		sim.kill(o)
	# the player is told once, when the first trait comes within reach
	var p: Organism = _plain(sim, 1)
	p.dna = 5.0
	ok(not Evolution.update_offers(p), "below the cheapest trait -> nothing to unlock")
	eq(p.offers, [])
	p.dna = 8.5
	ok(Evolution.update_offers(p), "first trait within reach")
	eq(p.offers, ["chemoreceptors"], "only the cheapest root is affordable")
	p.dna = 12.0
	ok(not Evolution.update_offers(p), "more of them: no second announcement")
	gt(p.offers.size(), 4.0)
	for m in p.offers:
		eq(Evolution.parent_of(m), "", "a new organism can only start at roots")
	# spending the DNA empties the list again
	eq(Evolution.choose(p, "cilia"), "")
	eq(p.offers, [], "2 DNA left buys nothing")
	# the list follows the body too: a size requirement met by growing
	var q: Organism = _plain(sim, 3)
	Evolution.grant(q, "adhesion_proteins")
	q.dna = 400.0
	q.biomass = 100.0
	Evolution.update_offers(q)
	ok(not q.offers.has("specialized_differentiation"))
	eq(sim.req_divide(q.id, "structural", Vector2i.ZERO, true), "")
	Evolution.update_offers(q)
	ok(q.offers.has("specialized_differentiation"), "growing a fourth cell opened it")


func test_whole_tree_can_be_unlocked() -> void:
	var sim := empty_sim()
	var o: Organism = _plain(sim, 12)
	var n: int = 0
	while n < 80:
		o.dna = 1.0e7
		Evolution.update_offers(o)
		if o.offers.is_empty():
			break
		eq(Evolution.choose(o, String(o.offers[0])), "")
		n += 1
	# everything except the far side of the two exclusive forks
	gt(n, 40, "nearly every trait can be collected by one body (got %d)" % n)
	for mid in _non_viral():
		if not o.genome.mutations.has(mid):
			ne(Evolution.node_state(o, mid), "ready", "%s left behind although it could be unlocked" % mid)
	for k in o.stats:
		ok(is_num_ok(float(o.stats[k])), "stat %s finite after %d mutations" % [k, n])


func test_suggestion_follows_behaviour_and_is_only_a_hint() -> void:
	var sim := empty_sim()
	var o: Organism = _plain(sim, 8)
	var s0: String = Evolution.suggested(o)
	ok(s0 == "" or Evolution.available(o).has(s0), "the hint is empty or an open trait (%s)" % s0)
	o.counters = {"dmg_dealt": 400.0, "eaten_meat": 30.0}
	var s1: String = Evolution.suggested(o)
	ok(Evolution.available(o).has(s1), "the suggestion is something that can be unlocked next (%s)" % s1)
	eq(s1, "spikes", "a hunter is pointed at the offense root")
	o.counters = {"infections": 6.0}
	var s2: String = Evolution.suggested(o)
	ne(s2, "spikes", "a different life, a different hint (%s)" % s2)
	ok(Evolution.available(o).has(s2), "still an open trait (%s)" % s2)
	# the hint only ever names a trait that is open, so it moves down the tree as traits are unlocked
	Evolution.grant(o, s2)
	ne(Evolution.suggested(o), s2)
	# never a rule: any open trait can still be taken
	o.dna = 100.0
	eq(Evolution.choose(o, "cilia"), "")
