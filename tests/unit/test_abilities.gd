extends TestCase
## The nine active abilities: effects, cooldowns, energy costs.

const MUT: Dictionary = {
	"burst": "burst_acceleration", "jet": "jet_propulsion", "discharge": "electric_discharge", "toxin_cloud": "toxin_production",
	"suction": "predatory_suction", "camouflage": "camouflage", "latch": "parasitic_attachment", "shed": "sacrificial_tissue", "mend": "symbiotic_bonding",
}


func _ab(sim: Sim, aid: String, at: Vector2 = Vector2(1200, 300), cells: Array = [], team: int = 0, slot: int = 0) -> Organism:
	if cells.is_empty():
		cells = [[0, 0, "core"], [1, 0, "structural"], [-1, 0, "structural"], [0, 1, "structural"]]
	var o: Organism = make_org(sim, cells, [MUT[aid]], at, slot)
	o.team = team
	o.energy = float(o.stats["energy_cap"])
	o.biomass = float(o.stats["biomass_cap"])
	return o


func test_nine_abilities_exist_and_map_to_mutations() -> void:
	eq(Content.abilities.size(), 9)
	for aid in MUT:
		ok(Content.abilities.has(aid), aid)
		eq(Content.mutations[MUT[aid]]["ability"], aid)


func test_cooldown_and_energy_cost_enforced_for_every_ability() -> void:
	for aid in MUT:
		var sim := empty_sim()
		no_food(sim)
		var ad: Dictionary = Content.abilities[aid]
		var o: Organism = _ab(sim, aid)
		ok(o.abilities.has(aid), "%s equipped" % aid)
		o.energy = float(ad["energy"]) - 0.5
		ok(not Combat.use_ability(sim, o, aid), "%s refused without energy" % aid)
		near(o.energy, float(ad["energy"]) - 0.5, 0.0001, "no energy charged on failure")
		o.energy = 40.0
		ok(Combat.use_ability(sim, o, aid), "%s fires" % aid)
		near(o.energy, 40.0 - float(ad["energy"]), 0.0001, "%s costs exactly its energy" % aid)
		if aid == "camouflage":
			ok(o.effects.has("camo"))
			continue   # camouflage toggles; see its own test
		near(float(o.cooldowns[aid]), float(ad["cd"]), 0.0001, "%s cooldown set" % aid)
		var e1: float = o.energy
		ok(not Combat.use_ability(sim, o, aid), "%s refused during cooldown" % aid)
		near(o.energy, e1, 0.0001)
		o.energy = 40.0
		run(sim, float(ad["cd"]) + 0.3)
		ok(not o.cooldowns.has(aid), "cooldown expired")
		o.energy = 40.0
		ok(Combat.use_ability(sim, o, aid), "%s usable again after cooldown" % aid)


func test_stunned_organism_cannot_use_abilities() -> void:
	var sim := empty_sim()
	var o: Organism = _ab(sim, "burst")
	o.effects["stun"] = 1.0
	ok(not Combat.use_ability(sim, o, "burst"))
	ok(not Combat.use_ability(sim, o, "nonsense"))
	var plain: Organism = make_org(sim, [[0, 0, "core"]])
	ok(not Combat.use_ability(sim, plain, "burst"), "cannot use an ability you do not own")


func test_ability_input_via_set_input_uses_slot_bits() -> void:
	var sim := empty_sim()
	var o: Organism = _ab(sim, "burst")
	sim.set_input(o.id, Vector2(1, 0), 1)
	sim.step()
	ok(o.effects.has("burst"), "slot 0 pressed")
	eq(o.input_abilities, 0, "input consumed")
	sim.set_input(o.id, Vector2(NAN, 1.0), 0xFF)
	eq(o.input_move, Vector2.ZERO, "non-finite movement is discarded")


func test_burst_speeds_up() -> void:
	var dist: Array = []
	for use in [false, true]:
		var sim := empty_sim()
		no_food(sim)
		var o: Organism = _ab(sim, "burst", Vector2(200, 1200))
		o.energy = 50.0
		if use:
			Combat.use_ability(sim, o, "burst")
		o.input_move = Vector2(1, 0)
		var x0: float = o.pos.x
		for i in 45:
			o.input_move = Vector2(1, 0)
			sim.step()
		dist.append(o.pos.x - x0)
	gt(float(dist[1]), float(dist[0]) * 1.4, "burst covers clearly more ground (%.0f vs %.0f)" % [dist[1], dist[0]])


func test_jet_displaces() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = _ab(sim, "jet", Vector2(200, 1200))
	o.rot = 0.0
	var x0: float = o.pos.x
	Combat.use_ability(sim, o, "jet")
	gt(o.push.x, 200.0, "impulse applied along heading")
	run(sim, 1.0)
	gt(o.pos.x - x0, 80.0, "displaced forward")
	lt(absf(o.pos.y - 1200.0), 40.0)


func test_discharge_damages_and_stuns_hostiles_not_allies() -> void:
	var sim := empty_sim()
	no_food(sim)
	var a: Organism = _ab(sim, "discharge", Vector2(1200, 300), [], 1, 0)
	var enemy: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"]], [], Vector2(1260, 300), 1)
	enemy.team = 2
	var ally: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"]], [], Vector2(1200, 360), 2)
	ally.team = 1
	var far: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(1200, 700), 3)
	far.team = 3
	regrid(sim)
	var hp_e: float = enemy.total_hp()
	var hp_a: float = ally.total_hp()
	var hp_f: float = far.total_hp()
	ok(Combat.use_ability(sim, a, "discharge"))
	lt(enemy.total_hp(), hp_e - 15.0, "enemy damaged")
	ok(enemy.effects.has("stun"), "enemy stunned")
	near(float(enemy.effects["stun"]), 1.2, 0.001)
	near(ally.total_hp(), hp_a, 0.0001, "ally untouched")
	ok(not ally.effects.has("stun"))
	near(far.total_hp(), hp_f, 0.0001, "out of range untouched")
	near(a.total_hp(), a.total_max_hp(), 0.0001, "caster untouched")
	# a stunned organism cannot move
	enemy.input_move = Vector2(1, 0)
	var x0: float = enemy.pos.x
	for i in 20:
		enemy.input_move = Vector2(1, 0)
		sim.step()
	lt(absf(enemy.pos.x - x0), 30.0, "stun holds the enemy in place")


func test_discharge_slows_instead_of_stunning_bosses() -> void:
	var sim := empty_sim()
	var a: Organism = _ab(sim, "discharge", Vector2(1200, 300), [], 1)
	var boss: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"]], [], Vector2(1250, 300), 5)
	boss.team = 2
	boss.is_boss = true
	regrid(sim)
	Combat.use_ability(sim, a, "discharge")
	ok(not boss.effects.has("stun"))
	ok(boss.effects.has("slow"))


func test_toxin_cloud_damages_over_time() -> void:
	var sim := empty_sim()
	no_food(sim)
	var a: Organism = _ab(sim, "toxin_cloud", Vector2(1200, 300), [], 1)
	var enemy: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"]], [], Vector2(1230, 300), 1)
	enemy.team = 2
	var ally: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(1200, 340), 2)
	ally.team = 1
	enemy.energy = 50.0
	Combat.use_ability(sim, a, "toxin_cloud")
	eq(sim.clouds.size(), 1)
	var h0: float = enemy.total_hp()
	var hally: float = ally.total_hp()
	run(sim, 2.0)
	var d2: float = h0 - enemy.total_hp()
	gt(d2, 5.0, "cloud hurts")
	run(sim, 2.0)
	gt(h0 - enemy.total_hp(), d2 + 3.0, "damage keeps accumulating (lingering)")
	near(ally.total_hp(), hally, 0.01, "allies are not poisoned")
	near(a.total_hp(), a.total_max_hp(), 0.01, "owner is immune")
	run(sim, 4.0)
	eq(sim.clouds.size(), 0, "cloud dissipates after its duration")


func test_suction_pulls_food() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = _ab(sim, "suction", Vector2(1200, 300))
	o.rot = 0.0
	var idx: Array = []
	for k in 5:
		idx.append(put_food(sim, "nutrient", o.pos + Vector2(180.0, -20.0 + k * 10.0)))
	var d0: float = 0.0
	for i in idx:
		d0 += sim.food.pos(i).distance_to(o.pos)
	Combat.use_ability(sim, o, "suction")
	for t in 20:
		sim.step()
	var d1: float = 0.0
	for i in idx:
		if sim.food.alive[i] == 1:
			d1 += sim.food.pos(i).distance_to(o.pos)
	lt(d1, d0 - 50.0, "food drawn closer (or eaten): %.0f -> %.0f" % [d0, d1])
	gt(o.counter("eaten"), 0.0, "pulled food gets eaten")


func test_suction_pulls_smaller_organisms_but_not_elastic_ones() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = _ab(sim, "suction", Vector2(1200, 300), [[0, 0, "core"], [1, 0, "structural"], [-1, 0, "structural"], [0, 1, "structural"], [1, -1, "structural"], [-1, 1, "structural"]])
	o.rot = 0.0
	var small: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(1420, 300), 1)
	var elastic: Organism = make_org(sim, [[0, 0, "core"]], ["elastic_membrane"], Vector2(1420, 380), 2)
	small.team = 7
	elastic.team = 8
	var p0: Vector2 = small.pos
	var p1: Vector2 = elastic.pos
	Combat.use_ability(sim, o, "suction")
	for t in 15:
		regrid(sim)
		Combat.suction(sim, o, sim.dt)
	lt(small.pos.distance_to(o.pos), p0.distance_to(o.pos) - 40.0, "small prey dragged in")
	near(elastic.pos.distance_to(p1), 0.0, 0.001, "elastic organisms slip free")


func test_camouflage_hides_from_ai_and_breaks_on_attack() -> void:
	var sim := empty_sim()
	no_food(sim)
	var hunter: Organism = sim.eco.make_species(sim, "gnasher", Vector2(1200, 300), 1.0, false)
	hunter.energy = float(hunter.stats["energy_cap"])
	var prey: Organism = _ab(sim, "camouflage", Vector2(1200, 560), [[0, 0, "core"], [1, 0, "structural"]])
	prey.team = 3
	sim.viewers.append(hunter.pos)
	# visible: the predator takes notice (hunt)
	regrid(sim)
	hunter.brain.think(sim, hunter)
	ok(hunter.brain.target == prey.id or hunter.brain.state == "hunt", "visible prey is noticed (state %s)" % hunter.brain.state)
	hunter.brain.state = "wander"
	hunter.brain.target = -1
	# hidden
	ok(Combat.use_ability(sim, prey, "camouflage"))
	ok(prey.effects.has("camo"))
	prey.pos = Vector2(1200, 560)
	regrid(sim)
	hunter.brain.think(sim, hunter)
	ne(hunter.brain.state, "hunt", "camouflaged prey beyond 45 units is invisible to the AI")
	ne(hunter.brain.target, prey.id)
	# hit: camouflage breaks
	var c: Cell = prey.cells[0]
	Combat.damage(sim, prey, c, 1.0, "contact", hunter)
	ok(not prey.effects.has("camo"), "being hit breaks camouflage")
	# toggling off by hand costs nothing and starts the cooldown
	Combat.use_ability(sim, prey, "camouflage")
	ok(prey.effects.has("camo"))
	var e: float = prey.energy
	ok(Combat.use_ability(sim, prey, "camouflage"), "second press hides no more")
	ok(not prey.effects.has("camo"))
	near(prey.energy, e, 0.0001)


func test_camouflage_slows_and_drains_energy() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = _ab(sim, "camouflage", Vector2(200, 1200))
	o.energy = 40.0
	Combat.use_ability(sim, o, "camouflage")
	var e0: float = o.energy
	run(sim, 2.0)
	near(e0 - o.energy, 0.9 * 2.0 + float(o.stats["upkeep"]) * 2.0, 0.1, "drain 0.9/s plus upkeep")
	o.energy = 0.4
	run(sim, 0.2)
	ok(not o.effects.has("camo"), "camouflage fails when energy runs out")


func test_camouflage_ambush_bonus() -> void:
	var dmg: Array = []
	for hidden in [false, true]:
		var sim := empty_sim()
		no_food(sim)
		var a: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "offensive"]], ["camouflage", "spikes"], Vector2(1200, 300))
		a.energy = 40.0
		var b: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"], [-1, 0, "structural"]], [], Vector2(1236, 300), 1)
		a.rot = 0.0
		b.rot = 0.0
		if hidden:
			Combat.use_ability(sim, a, "camouflage")
		a.update_world()
		b.update_world()
		sim.step()
		dmg.append(b.counter("dmg_taken"))
		if hidden:
			ok(not a.effects.has("camo"), "attacking reveals the ambusher")
			gt(a.counter("ambushes"), 0.0)
			ok(a.cooldowns.has("camouflage"), "ambush starts the cooldown")
	gt(float(dmg[1]), float(dmg[0]) * 1.8, "ambush deals double damage (%.2f vs %.2f)" % [dmg[1], dmg[0]])


func test_latch_attaches_and_drains() -> void:
	var sim := empty_sim()
	no_food(sim)
	var big_cells: Array = [[0, 0, "core"], [1, 0, "structural"], [-1, 0, "structural"], [0, 1, "structural"], [-1, 1, "structural"], [0, -1, "structural"], [1, -1, "structural"]]
	var host: Organism = make_org(sim, big_cells, [], Vector2(1200, 300), 1)
	host.team = 2
	var para: Organism = _ab(sim, "latch", Vector2(1215, 300), [[0, 0, "core"]])
	para.team = 1
	host.energy = 40.0
	host.biomass = 30.0
	para.energy = 10.0
	para.biomass = 1.0
	ok(Combat.use_ability(sim, para, "latch"))
	ok(para.effects.has("latch_window"))
	regrid(sim)
	for i in 10:
		sim.step()
	eq(para.attach_to, host.id, "latched onto the larger host")
	var he: float = host.energy
	var pe: float = para.energy
	run(sim, 3.0)
	lt(host.energy, he - 4.0, "host drained")
	gt(para.energy, pe, "parasite gains")
	gt(para.counter("drained"), 3.0)
	lt(para.pos.distance_to(host.pos), host.radius + 10.0, "rides along with the host")
	# a second press lets go
	ok(Combat.use_ability(sim, para, "latch"))
	eq(para.attach_to, -1)


func test_latch_refuses_smaller_hosts() -> void:
	var sim := empty_sim()
	var host: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(1200, 300), 1)
	host.team = 2
	var para: Organism = _ab(sim, "latch", Vector2(1210, 300))
	para.team = 1
	Combat.use_ability(sim, para, "latch")
	regrid(sim)
	for i in 10:
		sim.step()
	eq(para.attach_to, -1, "will not latch onto something lighter")


func test_shed_drops_cells() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = _ab(sim, "shed", Vector2(1200, 300), [[0, 0, "core"], [1, 0, "structural"], [2, 0, "structural"], [3, 0, "structural"], [-1, 0, "structural"]])
	for h in [Vector2i(3, 0), Vector2i(2, 0), Vector2i(-1, 0)]:
		o.cell_map[h].hp = o.cell_map[h].max_hp * 0.2
	var n0: int = o.cells.size()
	ok(Combat.use_ability(sim, o, "shed"))
	eq(o.cells.size(), n0 - 3, "sheds up to max_cells (3) damaged cells")
	ok(o.has_vital())
	eq(sim.list.size(), 1, "shed cells die without detachable_cells")
	sim.step()
	gt(sim.food.count, 0, "shed cells become chunks")
	# with detachable cells they live on
	var sim2 := empty_sim()
	var o2: Organism = make_org(sim2, [[0, 0, "core"], [1, 0, "structural"], [2, 0, "structural"], [3, 0, "structural"]], ["sacrificial_tissue", "detachable_cells"], Vector2(1200, 300))
	o2.energy = 30.0
	o2.cell_map[Vector2i(3, 0)].hp = 5.0
	Combat.use_ability(sim2, o2, "shed")
	eq(sim2.list.size(), 2, "detached cell became an organism")
	eq(sim2.check_invariants(), [])


func test_shed_does_not_split_the_body() -> void:
	var sim := empty_sim()
	var o: Organism = _ab(sim, "shed", Vector2(1200, 300), [[0, 0, "core"], [1, 0, "structural"], [2, 0, "structural"]])
	o.cell_map[Vector2i(1, 0)].hp = 1.0   # the bridge is the most damaged
	Combat.use_ability(sim, o, "shed")
	var keys: Array = []
	for c in o.cells:
		keys.append(c.h)
	ok(Hex.connected(keys), "only removable (non-bridge) cells are shed")
	ok(o.cell_map.has(Vector2i(1, 0)))


func test_mend_heals_self_and_allies_using_biomass() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = _ab(sim, "mend", Vector2(1200, 300), [], 1)
	var ally: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"]], [], Vector2(1300, 300), 1)
	ally.team = 1
	var enemy: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"]], [], Vector2(1200, 400), 2)
	enemy.team = 2
	for t in [o, ally, enemy]:
		for c in t.cells:
			c.hp = c.max_hp * 0.5
	regrid(sim)
	var b0: float = o.biomass
	var hs: float = o.total_hp()
	var ha: float = ally.total_hp()
	var he: float = enemy.total_hp()
	ok(Combat.use_ability(sim, o, "mend"))
	near(o.biomass, b0 - 5.0, 0.0001, "mend burns biomass")
	near(o.total_hp() - hs, 26.0, 0.01, "heals self by the data value")
	near(ally.total_hp() - ha, 26.0, 0.01, "heals the ally too")
	near(enemy.total_hp(), he, 0.0001, "never heals enemies")
	gt(o.counter("ally_healed"), 20.0)
	# no biomass -> no healing
	o.cooldowns.clear()
	o.biomass = 0.0
	var h2: float = o.total_hp()
	Combat.use_ability(sim, o, "mend")
	near(o.total_hp(), h2, 0.0001, "mend without biomass heals nothing")
	for c in o.cells:
		ok(c.hp <= c.max_hp + 0.0001, "never over-heals")
