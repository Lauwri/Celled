extends TestCase
## Damage resolution: armor, pierce, thorns, destruction, drops and regrowth.


func _target(sim: Sim, muts: Array = []) -> Organism:
	return make_org(sim, [[0, 0, "core"], [1, 0, "structural"], [2, 0, "structural"]], muts, Vector2(1200, 300))


func test_plain_damage_is_exact() -> void:
	var sim := empty_sim()
	var o: Organism = _target(sim)
	var c: Cell = o.cell_map[Vector2i(1, 0)]
	var hp0: float = c.hp
	var dealt: float = Combat.damage(sim, o, c, 10.0, "contact", null)
	near(dealt, 10.0, 0.0001)
	near(c.hp, hp0 - 10.0, 0.0001)
	near(o.counter("dmg_taken"), 10.0, 0.0001)
	near(Combat.damage(sim, o, c, 0.0, "contact", null), 0.0, 0.0001, "zero damage does nothing")
	near(Combat.damage(sim, o, c, -5.0, "contact", null), 0.0, 0.0001, "negative damage does not heal")
	near(c.hp, hp0 - 10.0, 0.0001)


func test_damage_cannot_exceed_remaining_hp() -> void:
	var sim := empty_sim()
	var o: Organism = _target(sim)
	var c: Cell = o.cell_map[Vector2i(1, 0)]
	var dealt: float = Combat.damage(sim, o, c, 9999.0, "contact", null)
	near(dealt, c.max_hp, 0.0001)
	near(c.hp, 0.0, 0.0001)
	ok(sim.dirty.has(o.id), "destroyed cell marks the organism dirty")


func test_armor_reduces_contact_damage_not_toxin() -> void:
	var sim := empty_sim()
	var plain: Organism = _target(sim)
	var armored: Organism = _target(sim, ["chitin_armor"])
	var a1: float = Combat.damage(sim, plain, plain.cell_map[Vector2i(1, 0)], 10.0, "contact", null)
	var a2: float = Combat.damage(sim, armored, armored.cell_map[Vector2i(1, 0)], 10.0, "contact", null)
	near(a2, 10.0 * (1.0 - 0.22), 0.0001)
	lt(a2, a1)
	var t1: float = Combat.damage(sim, plain, plain.cell_map[Vector2i(2, 0)], 10.0, "toxin", null)
	var t2: float = Combat.damage(sim, armored, armored.cell_map[Vector2i(2, 0)], 10.0, "toxin", null)
	near(t1, t2, 0.0001, "armor does not stop toxins")
	var e: float = Combat.damage(sim, armored, armored.cell_map[Vector2i(2, 0)], 10.0, "env", null)
	near(e, 10.0, 0.0001, "armor does not stop the environment")


func test_defensive_cells_take_less() -> void:
	var sim := empty_sim()
	var o: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"], [0, 1, "defensive"]], ["reinforced_membrane"])
	var s: Cell = o.cell_map[Vector2i(1, 0)]
	var d: Cell = o.cell_map[Vector2i(0, 1)]
	var ds: float = Combat.damage(sim, o, s, 10.0, "contact", null)
	var dd: float = Combat.damage(sim, o, d, 10.0, "contact", null)
	lt(dd, ds, "defensive plate shrugs off more")
	near(dd, 10.0 * (1.0 - (0.05 + 0.45)), 0.0001)


func test_armor_is_clamped() -> void:
	var sim := empty_sim()
	var o: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "defensive"], [0, 1, "defensive"]])
	grant_all(o)
	var d: Cell = o.cell_map[Vector2i(1, 0)]
	d.hp = d.max_hp
	var dealt: float = Combat.damage(sim, o, d, 10.0, "contact", null)
	gt(dealt, 1.4, "even the best armor lets >=15% through")


func test_acid_pierce_ignores_armor() -> void:
	var sim := empty_sim()
	var armored: Organism = _target(sim, ["chitin_armor"])
	var src: Organism = make_org(sim, [[0, 0, "core"]], ["acid_secretion"], Vector2(1500, 300))
	var plain_hit: float = Combat.damage(sim, armored, armored.cell_map[Vector2i(1, 0)], 10.0, "contact", null)
	var acid_hit: float = Combat.damage(sim, armored, armored.cell_map[Vector2i(2, 0)], 10.0, "contact", src)
	near(acid_hit, 10.0 * (1.0 - 0.22 * 0.5), 0.0001)
	gt(acid_hit, plain_hit, "acid pierces half of the armor")
	near(src.counter("dmg_dealt"), acid_hit, 0.0001, "attacker is credited")
	eq(armored.last_hit_by, src.id)


func test_ram_resistance_applies_to_bites() -> void:
	var sim := empty_sim()
	var o: Organism = _target(sim, ["elastic_membrane"])
	var c: Cell = o.cell_map[Vector2i(1, 0)]
	var bite: float = Combat.damage(sim, o, c, 10.0, "bite", null)
	near(bite, 10.0 * (1.0 - 0.55), 0.0001)
	var contact: float = Combat.damage(sim, o, c, 10.0, "contact", null)
	near(contact, 10.0, 0.0001, "elastic only protects against bites/crush/engulf")


func test_toxin_resistance_reduces_toxin() -> void:
	var sim := empty_sim()
	var o: Organism = _target(sim, ["toxin_resistance"])
	near(Combat.damage(sim, o, o.cell_map[Vector2i(1, 0)], 10.0, "toxin", null), 3.0, 0.0001)


func test_thorns_reflect_damage() -> void:
	# two overlapping hostile organisms; the attacker has an offensive cell, the defender thorns
	var att_hp: Array = []
	for thorns in [false, true]:
		var sim := empty_sim()
		var a: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "offensive"]], ["spikes"], Vector2(1200, 300))
		var b: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"], [-1, 0, "structural"]], ["reactive_spikes"] if thorns else [], Vector2(1236, 300), 1)
		a.rot = 0.0
		b.rot = 0.0
		a.update_world()
		b.update_world()
		for i in 15:
			a.pos = Vector2(1200, 300)
			b.pos = Vector2(1236, 300)
			sim.step()
		att_hp.append(a.counter("dmg_taken"))
		if thorns:
			gt(b.counter("dmg_taken"), 0.5, "defender was hit")
	near(float(att_hp[0]), 0.0, 1.5, "without thorns the attacker is mostly untouched")
	gt(float(att_hp[1]), float(att_hp[0]) + 1.0, "thorns reflect damage onto the attacker")


func test_destroyed_cell_is_removed_drops_chunks_and_goes_missing() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = _target(sim)
	var end: Cell = o.cell_map[Vector2i(2, 0)]
	Combat.damage(sim, o, end, 9999.0, "contact", null)
	var food0: int = sim.food.count
	sim.step()
	ok(not o.cell_map.has(Vector2i(2, 0)), "cell removed from the map")
	ok(not o.cells.has(end), "cell removed from the list")
	eq(o.cells.size(), 2)
	gt(sim.food.count, food0 - 1, "chunks dropped")
	ok(o.missing.has(Vector2i(2, 0)), "blueprint entry remembered for regrowth")
	eq(int(o.counter("cells_lost")), 1)
	var meat: int = Content.food_index["meat"]
	gt(sim.food.type_count[meat], 0, "dropped chunks are meat")
	ok(o.alive)


func test_lost_cell_regrows_given_biomass_and_time() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = _target(sim)
	var end: Cell = o.cell_map[Vector2i(2, 0)]
	Combat.damage(sim, o, end, 9999.0, "contact", null)
	sim.step()
	eq(o.cells.size(), 2)
	o.biomass = 0.0
	o.energy = float(o.stats["energy_cap"])
	run(sim, 12.0)
	eq(o.cells.size(), 2, "cannot regrow without biomass")
	o.biomass = 30.0
	var b0: float = o.biomass
	run(sim, 10.0)
	eq(o.cells.size(), 3, "regrown once biomass is available")
	ok(o.cell_map.has(Vector2i(2, 0)))
	lt(o.biomass, b0, "regrowth costs biomass")
	ok(not o.missing.has(Vector2i(2, 0)))
	gt(o.cell_map[Vector2i(2, 0)].hp, 0.0)


func test_regrowth_waits_after_combat() -> void:
	var sim := empty_sim()
	no_food(sim)
	var o: Organism = _target(sim)
	o.biomass = 30.0
	Combat.damage(sim, o, o.cell_map[Vector2i(2, 0)], 9999.0, "contact", null)
	sim.step()
	for i in 90:   # keep being hit: no regrowth during the fight
		Combat.damage(sim, o, o.cell_map[Vector2i(0, 0)], 0.01, "contact", null)
		sim.step()
	eq(o.cells.size(), 2, "no regrowth while under fire")


func test_killing_the_last_vital_cell_kills_the_organism() -> void:
	var sim := empty_sim()
	var o: Organism = _target(sim)
	Combat.damage(sim, o, o.core_cell(), 9999.0, "contact", null)
	sim.step()
	ok(not o.alive)
	ok(not sim.orgs.has(o.id), "removed from sim.orgs")
	ok(not sim.list.has(o), "removed from sim.list")
	ok(sim.food.count > 0, "corpse leaves food")


func test_spawn_grace_blocks_damage_both_ways_then_expires() -> void:
	var sim := empty_sim()
	var fresh: Organism = _target(sim)
	var rival: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "offensive"]], [], Vector2(1400, 300), 1)
	fresh.effects["grace"] = 1.0
	var c: Cell = fresh.cell_map[Vector2i(1, 0)]
	near(Combat.damage(sim, fresh, c, 10.0, "bite", rival), 0.0, 0.0001, "a protected newcomer takes no damage from others")
	near(Combat.damage(sim, rival, rival.cells[0], 10.0, "contact", fresh), 0.0, 0.0001, "and deals none")
	gt(Combat.damage(sim, fresh, c, 2.0, "heat", null), 0.0, "the environment still hurts")
	run(sim, 1.2)
	ok(not fresh.effects.has("grace"), "protection expires")
	gt(Combat.damage(sim, fresh, c, 5.0, "bite", rival), 0.0, "normal damage afterwards")


func test_mode_spawn_grants_grace() -> void:
	var sim := Sim.new()
	sim.setup("deathmatch", 5, {"populate": false, "events": false, "size": 2400})
	var gm: GameMode = GameMode.create("deathmatch", sim, {"bots": 0, "headless": true})
	var o: Organism = gm.add_player(0, "Tester")
	near(o.effect("grace"), Content.b("spawn_grace"), 0.001)
	gt(Content.b("spawn_grace"), 2.0)


func test_wild_plant_eaters_do_not_engulf_but_meat_eaters_do() -> void:
	var sim := empty_sim()
	var me: Organism = make_org(sim, [[0, 0, "core"]], [], Vector2(1200, 300))
	var c: Cell = me.cells[0]
	var grazer: Organism = sim.eco.make_species(sim, "sunleaf", Vector2(1400, 300), 1.0, false)
	var hunter: Organism = sim.eco.make_species(sim, "gnasher", Vector2(1600, 300), 1.0, false)
	ok(float(me.stats["mass"]) < float(grazer.stats["mass"]) * Content.b("engulf_mass_ratio"), "small enough to be swallowed by size alone")
	var gcore: Cell = grazer.cells[0]
	var hp0: float = c.hp
	Combat._strike(sim, grazer, gcore, me, c, 0.1)
	near(c.hp, hp0, 0.0001, "a plant eater leaves a tiny cell alone")
	var hcore: Cell = hunter.cells[0]
	for hc in hunter.cells:
		if hc.type == "core" or hc.type == "digestive":
			hcore = hc
	Combat._strike(sim, hunter, hcore, me, c, 0.1)
	lt(c.hp, hp0, "a meat eater swallows it")
