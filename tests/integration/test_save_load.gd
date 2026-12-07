extends TestCase
## Sim.to_dict() -> JSON text -> Sim.from_dict().


func _world(seed_v: int = 11) -> Sim:
	var sim := Sim.new()
	sim.setup("sandbox", seed_v, {"populate": true, "events": true, "size": 2400, "organisms": 30})
	var gm: GameMode = GameMode.create("solo", sim, {})
	var p: Organism = gm.add_player(0, "Saver")
	Evolution.grant(p, "spikes")
	Evolution.grant(p, "sacrificial_tissue")
	p.add_cell(Vector2i(1, 0), "offensive")
	p.add_cell(Vector2i(0, 1), "structural")
	for i in 600:
		sim.step()
		gm.step()
	return sim


func _roundtrip(sim: Sim) -> Sim:
	var txt: String = JSON.stringify(sim.to_dict())
	var parsed: Variant = JSON.parse_string(txt)
	ok(parsed is Dictionary, "save is valid JSON")
	return Sim.from_dict(parsed)


func test_roundtrip_preserves_world_state() -> void:
	var sim := _world()
	sim.eco.start_event(sim, "toxic_zone", Vector2(900, 900))
	sim.eco.start_event(sim, "strong_current", Vector2(1500, 600))
	sim.map.collapsed["depths"] = 0.4
	sim.step()
	# infect a few cells so infections must be saved
	var infected: int = 0
	for o in sim.list:
		if infected < 3 and o.cells.size() > 1:
			Infection.try_infect(sim, o, o.cells[o.cells.size() - 1], "lytic", "", 100.0)
			infected += 1
	var loaded := _roundtrip(sim)
	eq(loaded.tick, sim.tick)
	near(loaded.time, sim.time, 0.0001)
	eq(loaded.mode, sim.mode)
	eq(loaded.seed, sim.seed)
	eq(loaded.next_id, sim.next_id)
	eq(loaded.list.size(), sim.list.size(), "same number of organisms")
	eq(loaded.food.count, sim.food.count, "same food count")
	eq(loaded.eco.zones.size(), sim.eco.zones.size(), "event zones preserved")
	for i in sim.eco.zones.size():
		eq(loaded.eco.zones[i]["id"], sim.eco.zones[i]["id"])
		near(float(loaded.eco.zones[i]["x"]), float(sim.eco.zones[i]["x"]), 0.01)
		eq(bool(loaded.eco.zones[i]["active"]), bool(sim.eco.zones[i]["active"]))
	near(float(loaded.map.collapsed.get("depths", 0.0)), 0.4, 0.0001)
	near(loaded.eco.total_nutrient(), sim.eco.total_nutrient(), 0.5, "nutrients preserved")
	var inf_orgs: int = 0
	for o in sim.list:
		var l: Organism = loaded.orgs.get(o.id)
		if not ok(l != null, "organism %d survived the roundtrip" % o.id):
			continue
		eq(l.cells.size(), o.cells.size(), "cell count of %d" % o.id)
		eq(l.genome.mutations, o.genome.mutations)
		eq(l.genome.cells.size(), o.genome.cells.size())
		eq(l.owner, o.owner)
		eq(l.species, o.species)
		eq(l.lineage, o.lineage)
		eq(l.team, o.team)
		near(l.pos.x, o.pos.x, 0.01)
		near(l.pos.y, o.pos.y, 0.01)
		near(l.energy, o.energy, 0.05)
		near(l.biomass, o.biomass, 0.05)
		near(l.dna, o.dna, 0.05)
		near(l.age, o.age, 0.2)
		eq(l.stage, o.stage)
		eq(l.missing.size(), o.missing.size())
		for c in o.cells:
			var lc: Cell = l.cell_map.get(c.h)
			if lc == null:
				fail("cell %s of org %d lost" % [str(c.h), o.id])
				continue
			eq(lc.type, c.type)
			near(lc.hp, c.hp, 0.02, "cell hp")
			eq(lc.inf.size(), c.inf.size(), "infections preserved")
			if not c.inf.is_empty():
				eq(lc.inf[0]["v"], c.inf[0]["v"])
				inf_orgs += 1
	gt(inf_orgs, 0.0, "the test did cover infections")
	eq(loaded.check_invariants(), [])
	ok(loaded.player_org(0) != null, "the player organism is still the player's")
	eq(loaded.player_org(0).brain, null, "player organisms get no AI")
	for o in loaded.list:
		if o.owner < 0:
			ok(o.brain != null, "wild organism %d regained its brain" % o.id)


func test_loaded_sim_keeps_running() -> void:
	var sim := _world(5)
	var loaded := _roundtrip(sim)
	for i in 900:
		loaded.step()
		if i % 150 == 0:
			eq(loaded.check_invariants(), [], "invariants after load + %d ticks" % i)
	eq(loaded.check_invariants(), [])
	gt(loaded.list.size(), 5.0)
	ok(loaded.time > sim.time)


func test_second_generation_roundtrip_is_stable() -> void:
	var sim := _world(9)
	var a: Dictionary = _roundtrip(sim).to_dict()
	var b: Dictionary = _roundtrip(Sim.from_dict(JSON.parse_string(JSON.stringify(a)))).to_dict()
	eq(a["orgs"].size(), b["orgs"].size())
	eq(a["tick"], b["tick"])
	eq(a["food"]["items"].size(), b["food"]["items"].size(), "food is stable across repeated saves")


func test_deterministic_continuation_matches_original() -> void:
	# two copies of the same save advance identically
	var sim := _world(21)
	var txt: String = JSON.stringify(sim.to_dict())
	var s1: Sim = Sim.from_dict(JSON.parse_string(txt))
	var s2: Sim = Sim.from_dict(JSON.parse_string(txt))
	for i in 300:
		s1.step()
		s2.step()
	eq(s1.list.size(), s2.list.size(), "same population after identical continuation")
	eq(s1.food.count, s2.food.count)
	for o in s1.list:
		var p: Organism = s2.orgs.get(o.id)
		if p == null:
			fail("organism %d diverged" % o.id)
		else:
			near(o.pos.x, p.pos.x, 0.001)


func test_garbage_and_partial_dictionaries_do_not_crash() -> void:
	var cases: Array = [
		{},
		{"v": 2},
		{"mode": "nonsense", "seed": "abc"},
		{"mode": "solo", "seed": 3, "cfg": {"size": 2000}},
		{"mode": "sandbox", "orgs": []},
		{"mode": "sandbox", "cfg": {"size": 2400}, "orgs": [{"id": 5}]},
		{"mode": "sandbox", "cfg": {"size": 2400}, "orgs": [{"id": 5, "genome": {}, "cells": []}]},
		{"mode": "sandbox", "cfg": {"size": 2400}, "orgs": [{"id": 5, "cells": [{"t": "bogus", "q": 0, "r": 0}]}]},
		{"mode": "sandbox", "cfg": {"size": 2400}, "orgs": [{"id": 5, "cells": [{"t": "structural", "q": 0, "r": 0}]}]},
		{"mode": "sandbox", "cfg": {"size": 2400}, "orgs": [{"id": 5, "genome": {"cells": [[0, 0, "core"]], "mutations": ["nonexistent"]}, "cells": [{"t": "core", "q": 0, "r": 0, "hp": -50}], "energy": -9, "biomass": 1e30, "dna": -5}]},
		{"mode": "sandbox", "cfg": {"size": 2400}, "food": {"items": [99, 5.0, 5.0, -3, 1.0, 1.0, 1]}, "eco": {"zones": [{"id": "bogus"}], "nutrient": [1, 2, 3]}},
		{"mode": "sandbox", "cfg": {"size": 2400}, "orgs": [{"id": 5, "genome": {"cells": [[0, 0, "core"]]}, "cells": [{"t": "core", "q": 0, "r": 0}], "px": 1e9, "py": -1e9, "boss": "bogus_boss"}]},
	]
	var n: int = 0
	for d in cases:
		var s: Sim = Sim.from_dict(d)
		ok(s != null, "case %d loads" % n)
		if s != null:
			for i in 30:
				s.step()
			var problems: Array = s.check_invariants()
			eq(problems, [], "case %d stays sane: %s" % [n, str(problems)])
		n += 1


func test_player_state_survives_with_resources() -> void:
	var sim := Sim.new()
	sim.setup("sandbox", 2, {"populate": false, "events": false, "size": 2400})
	var o: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "storage"], [0, 1, "offensive"]], ["spikes", "flagella"], Vector2(777, 555))
	o.energy = 33.3
	o.biomass = 21.5
	o.dna = 8.25
	o.cells[1].hp = 20.0
	o.counters["kills"] = 3.0
	o.history.append({"t": 1.0, "k": "mutation", "id": "x"})
	o.missing[Vector2i(2, 0)] = 1.5
	o.cooldowns["burst"] = 2.0
	var l: Sim = Sim.from_dict(JSON.parse_string(JSON.stringify(sim.to_dict())))
	var p: Organism = l.orgs[o.id]
	near(p.energy, 33.3, 0.01)
	near(p.biomass, 21.5, 0.01)
	near(p.dna, 8.25, 0.01)
	near(p.cell_map[Vector2i(1, 0)].hp, 20.0, 0.01)
	eq(int(p.counter("kills")), 3)
	eq(p.history.size(), 1)
	ok(p.missing.has(Vector2i(2, 0)))
	# what can be unlocked is derived from the restored state, not stored
	p.dna = 40.0
	o.dna = 40.0
	Evolution.update_offers(p)
	Evolution.update_offers(o)
	eq(p.offers, o.offers)
	ok(not p.offers.is_empty())
	near(float(p.cooldowns["burst"]), 2.0, 0.001)
	eq(p.genome.mutations, ["spikes", "flagella"])
	near(p.pos.x, 777.0, 0.01)
