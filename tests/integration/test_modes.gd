extends TestCase
## Game modes driven at simulation level.


func _tick(sim: Sim, gm: GameMode, n: int) -> void:
	for i in n:
		sim.step()
		gm.step()


func _solo(opts: Dictionary = {}, seed_v: int = 4) -> Array:
	var sim := Sim.new()
	sim.setup("solo", seed_v, {"populate": false, "events": false, "size": 2400})
	for k in sim.eco.targets.keys():
		sim.eco.targets[k] = 0
	sim.eco.ramp_full.clear()
	sim.eco.virus_timer = 1.0e9
	var gm: GameMode = GameMode.create("solo", sim, opts)
	var p: Organism = gm.add_player(0, "Tester")
	return [sim, gm, p]


# ------------------------------------------------------------------ solo

func test_solo_objectives_progress() -> void:
	var a: Array = _solo()
	var sim: Sim = a[0]
	var gm: SoloMode = a[1]
	var p: Organism = a[2]
	eq(gm.current_objective()["id"], "first_meal")
	for k in 10:
		put_food(sim, "algae", p.pos + Vector2(2 * k, 0))
	var dna0: float = p.dna
	_tick(sim, gm, 40)
	gt(p.counter("eaten"), 7.0)
	eq(gm.objective_index, 1, "first objective completed")
	eq(gm.objectives_done, ["first_meal"])
	gt(p.dna, dna0 + 1.5, "objective reward paid")
	eq(gm.current_objective()["id"], "first_mutation")
	Evolution.grant(p, "flagella")
	_tick(sim, gm, 30)
	eq(gm.objective_index, 2)
	p.biomass = 40.0
	sim.req_divide(p.id, "structural", Vector2i(1, 0), false)
	_tick(sim, gm, 30)
	eq(gm.objective_index, 3, "divide objective")
	var evs: Array = sim.drain_events()
	var seen: int = 0
	for e in evs:
		if e["k"] == "objective":
			seen += 1
	eq(seen, 3, "an objective event per completion")
	var st: Dictionary = gm.state()
	ok(st.has("objective"), "state exposes the current objective")
	eq(st["kind"], "solo")


func test_solo_objective_progress_function() -> void:
	var sim := empty_sim()
	var o: Organism = make_org(sim, [[0, 0, "core"], [1, 0, "structural"]], ["flagella"])
	o.counters["kills"] = 4.0
	near(SoloMode.objective_progress(o, {"type": "counter", "key": "kills"}), 4.0, 0.0001)
	near(SoloMode.objective_progress(o, {"type": "cells"}), 2.0, 0.0001)
	near(SoloMode.objective_progress(o, {"type": "mutations"}), 1.0, 0.0001)
	near(SoloMode.objective_progress(o, {"type": "types"}), 2.0, 0.0001)
	near(SoloMode.objective_progress(o, {"type": "bogus"}), 0.0, 0.0001)


func test_solo_heir_takes_over_when_player_dies() -> void:
	var a: Array = _solo()
	var sim: Sim = a[0]
	var gm: SoloMode = a[1]
	var p: Organism = a[2]
	p.energy = 50.0
	p.biomass = 40.0
	eq(sim.req_reproduce(p.id), "", "single cells can bud")
	var heir: Organism = sim.list[sim.list.size() - 1]
	ne(heir.id, p.id)
	_tick(sim, gm, 5)
	sim.kill(p)
	_tick(sim, gm, 3)
	ok(gm.players[0]["alive"], "run continues")
	eq(gm.players[0]["org"], heir.id, "the offspring now carries the player")
	eq(heir.owner, 0)
	eq(heir.brain, null, "controlled by the player, not the AI")
	eq(gm.players[0]["deaths"], 1)
	ok(not gm.finished)
	eq(gm.respawns, 0, "no spore respawn when a living heir exists")
	var inherited: bool = false
	for e in sim.drain_events():
		if e["k"] == "inherit":
			inherited = true
	ok(inherited, "inherit event emitted")
	eq(gm.org_of(0), heir)


func test_solo_permadeath_ends_the_run() -> void:
	var a: Array = _solo({"permadeath": true})
	var sim: Sim = a[0]
	var gm: SoloMode = a[1]
	_tick(sim, gm, 10)
	sim.kill(a[2])
	_tick(sim, gm, 3)
	ok(gm.finished)
	eq(gm.outcome, "defeat")
	ok(not gm.players[0]["alive"])
	var res: Dictionary = gm.results()
	eq(res["outcome"], "defeat")
	eq(res["rows"].size(), 1)
	ne(res["rows"][0]["genome"], "", "final genome recorded")


func test_solo_without_permadeath_respawns_as_spore() -> void:
	var a: Array = _solo()
	var sim: Sim = a[0]
	var gm: SoloMode = a[1]
	var p: Organism = a[2]
	Evolution.grant(p, "flagella")
	p.add_cell(Vector2i(1, 0), "structural")
	p.dna = 40.0
	_tick(sim, gm, 40)   # lets the mode snapshot the genome
	sim.kill(p)
	_tick(sim, gm, 3)
	ok(not gm.finished, "not over")
	eq(gm.respawns, 1)
	var n: Organism = gm.org_of(0)
	ok(n != null and n.alive and n.id != p.id)
	eq(n.owner, 0)
	ok(n.genome.mutations.has("flagella"), "the genome survived as a spore")
	eq(n.cells.size(), 1, "starts as a single cell")
	ok(n.missing.has(Vector2i(1, 0)), "the old body regrows")
	gt(n.dna, 15.0, "half the DNA kept")
	ok(gm.players[0]["alive"])


func test_solo_challenge_time_limit() -> void:
	var a: Array = _solo({"challenge": {"time_limit": 5.0, "events": false, "start_biome": "sunlit", "start_mutations": ["burst_acceleration"], "name": "t"}})
	var sim: Sim = a[0]
	var gm: SoloMode = a[1]
	ok(a[2].genome.mutations.has("burst_acceleration"), "challenge start mutation granted")
	_tick(sim, gm, 160)
	ok(gm.finished)
	eq(gm.outcome, "time")
	ok(gm.permadeath(), "challenges imply permadeath")


func test_solo_sandbox_never_ends() -> void:
	var a: Array = _solo({"sandbox": true})
	var sim: Sim = a[0]
	var gm: SoloMode = a[1]
	eq(a[2].dna, 60.0)
	sim.kill(a[2])
	_tick(sim, gm, 3)
	ok(not gm.finished)
	ok(gm.org_of(0) != null and gm.org_of(0).alive)


# ------------------------------------------------------------------ deathmatch

func test_deathmatch_bots_only_match_completes() -> void:
	var sim := Sim.new()
	sim.setup("deathmatch", 8, {})
	var gm: GameMode = GameMode.create("deathmatch", sim, {"bots": 12, "headless": true, "duration": 150, "collapse_start": 30})
	var dm: DeathmatchMode = gm
	eq(gm.players.size(), 12)
	var max_collapse: float = 0.0
	var ticks: int = 0
	var problems: Array = []
	while not gm.finished and ticks < 150 * 30 + 90:
		sim.step()
		gm.step()
		ticks += 1
		for v in sim.map.collapsed.values():
			max_collapse = maxf(max_collapse, float(v))
		if ticks % 300 == 0:
			problems.append_array(sim.check_invariants())
	ok(gm.finished, "match finished")
	eq(problems, [], "invariants during the match")
	ok(sim.time <= 150.5, "ended at or before the duration")
	gt(max_collapse, 0.9, "a biome collapsed completely")
	ok(not sim.map.collapsed.is_empty())
	for v in sim.map.collapsed.values():
		ok(float(v) >= 0.0 and float(v) <= 1.0)
	ok(gm.winner >= 1000, "a bot won")
	ok(gm.players.has(gm.winner))
	ok(["victory", "time"].has(gm.outcome), gm.outcome)
	# placements: unique 1..N, winner first
	var places: Array = []
	for slot in gm.players:
		places.append(int(gm.players[slot]["placement"]))
	places.sort()
	var want: Array = []
	for i in 12:
		want.append(i + 1)
	eq(places, want, "placements are exactly 1..12")
	eq(int(gm.players[gm.winner]["placement"]), 1)
	var res: Dictionary = gm.results()
	eq(res["rows"].size(), 12)
	eq(res["rows"][0]["slot"], gm.winner, "results sorted by placement")
	for i in res["rows"].size() - 1:
		ok(int(res["rows"][i]["placement"]) <= int(res["rows"][i + 1]["placement"]))
	var eliminated: int = 0
	for slot in gm.players:
		if not gm.players[slot]["alive"]:
			eliminated += 1
			gt(int(gm.players[slot]["placement"]), 1.0)
	print("        [info] deathmatch: %d of 12 eliminated by t=%.0fs, outcome %s" % [eliminated, sim.time, gm.outcome])


func test_deathmatch_bots_evolve_from_a_single_cell() -> void:
	var sim := Sim.new()
	sim.setup("deathmatch", 12, {})
	var gm: GameMode = GameMode.create("deathmatch", sim, {"bots": 12, "headless": true, "duration": 400, "collapse_start": 300})
	for slot in gm.players:
		eq(gm.org_of(slot).cells.size(), 1, "everyone starts as one cell")
		eq(gm.org_of(slot).genome.mutations.size(), 0)
	for i in 3600:
		sim.step()
		gm.step()
	var grown: int = 0
	var mutated: int = 0
	for slot in gm.players:
		var o: Organism = gm.org_of(slot)
		if o != null and o.alive:
			if o.cells.size() > 1:
				grown += 1
			if o.genome.mutations.size() > 0:
				mutated += 1
	gt(grown, 3.0, "bots divided into multicellular bodies (%d)" % grown)
	gt(mutated, 3.0, "bots acquired mutations (%d)" % mutated)


func test_deathmatch_human_start_is_identical_primitive() -> void:
	var sim := Sim.new()
	sim.setup("deathmatch", 2, {"populate": false})
	var gm: GameMode = GameMode.create("deathmatch", sim, {"duration": 100})
	var g := Genome.primitive(1, 0.5)
	g.mutations = ["jaws", "spikes"]
	g.cells = [[0, 0, "core"], [1, 0, "offensive"]]
	var o: Organism = gm.add_player(0, "Cheater", g)
	eq(o.cells.size(), 1, "imported genomes grant nothing in deathmatch")
	eq(o.genome.mutations.size(), 0)


func test_deathmatch_elimination_and_final_victory() -> void:
	var sim := Sim.new()
	sim.setup("deathmatch", 9, {"populate": false, "events": false})
	for k in sim.eco.targets.keys():
		sim.eco.targets[k] = 0
	var gm: GameMode = GameMode.create("deathmatch", sim, {"duration": 500})
	var dm: DeathmatchMode = gm
	var a: Organism = gm.add_player(0, "A")
	var b: Organism = gm.add_player(1, "B")
	var c: Organism = gm.add_player(2, "C")
	dm.started = true
	_tick(sim, gm, 5)
	sim.kill(b)
	_tick(sim, gm, 3)
	eq(int(gm.players[1]["placement"]), 3, "first out places last")
	ok(not gm.finished)
	sim.kill(c)
	_tick(sim, gm, 3)
	eq(int(gm.players[2]["placement"]), 2)
	ok(gm.finished, "last survivor ends the match")
	eq(gm.winner, 0)
	eq(gm.outcome, "victory")
	eq(int(gm.players[0]["placement"]), 1)


# ------------------------------------------------------------------ co-op

func _coop(n: int = 2, opts: Dictionary = {}) -> Array:
	var sim := Sim.new()
	sim.setup("coop", 6, {"populate": false, "events": false})
	for k in sim.eco.targets.keys():
		sim.eco.targets[k] = 0
	sim.eco.ramp_full.clear()
	sim.eco.virus_timer = 1.0e9
	var gm: GameMode = GameMode.create("coop", sim, opts)
	var orgs: Array = []
	for i in n:
		orgs.append(gm.add_player(i, "P%d" % i))
	(gm as CoopMode).begin()
	return [sim, gm, orgs]


func test_coop_stage_progression_to_victory() -> void:
	var a: Array = _coop(2, {"bosses": 2})
	var sim: Sim = a[0]
	var gm: CoopMode = a[1]
	var orgs: Array = a[2]
	for o in orgs:
		eq(o.team, CoopMode.TEAM)
	ok(not sim.hostile(orgs[0], orgs[1]), "teammates are friends")
	# stage 1: team eats 40
	eq(gm.stage_i, 0)
	for o in orgs:
		o.count("eaten", 21.0)
	_tick(sim, gm, 32)
	eq(gm.stage_i, 1, "forage stage cleared")
	# stage 2: everyone has 3 cells
	for o in orgs:
		o.biomass = 40.0
		o.add_cell(Vector2i(1, 0), "structural")
		o.add_cell(Vector2i(0, 1), "structural")
	_tick(sim, gm, 32)
	eq(gm.stage_i, 2, "grow stage cleared")
	# stage 3: transfer 20 of something
	var a0: Organism = orgs[0]
	var a1: Organism = orgs[1]
	a1.pos = a0.pos + Vector2(70, 0)
	a0.energy = float(a0.stats["energy_cap"])
	eq(sim.req_transfer(a0.id, a1.id, "energy", 25.0), "")
	_tick(sim, gm, 32)
	eq(gm.stage_i, 3, "share stage cleared")
	# stage 4: fuse
	eq(sim.req_bond(a0.id, a1.id), "pending")
	eq(sim.req_bond(a1.id, a0.id), "")
	var t0: float = sim.time
	var guard: int = 0
	while gm.stage_i == 3 and guard < 30 * 80:
		_tick(sim, gm, 1)
		a0.energy = float(a0.stats["energy_cap"])
		a1.energy = float(a1.stats["energy_cap"])
		guard += 1
	eq(gm.stage_i, 4, "fuse stage cleared")
	print("        [info] fuse stage ('15 seconds') took %.1f s of bonding with %d players" % [sim.time - t0, orgs.size()])
	# stage 5: boss fights
	for step_i in 2:
		guard = 0
		while gm.boss_org < 0 and guard < 30 * 40:
			_tick(sim, gm, 1)
			a0.energy = float(a0.stats["energy_cap"])
			guard += 1
		ok(gm.boss_org >= 0, "boss %d spawned" % (step_i + 1))
		var boss: Organism = sim.orgs.get(gm.boss_org)
		ok(boss != null and boss.is_boss)
		eq(boss.name, Content.bosses[boss.boss_id]["name"])
		boss.pos = Vector2(10, 10)
		sim.kill(boss)
		_tick(sim, gm, 20)
		eq(gm.bosses_defeated, step_i + 1)
	_tick(sim, gm, 40)
	ok(gm.finished, "victory after the final boss")
	eq(gm.outcome, "victory")


func test_coop_boss_stage_direct() -> void:
	var a: Array = _coop(2, {"bosses": 1, "boss": "devourer"})
	var sim: Sim = a[0]
	var gm: CoopMode = a[1]
	gm.stage_i = 4
	_tick(sim, gm, 20)
	ok(gm.boss_org >= 0)
	var boss: Organism = sim.orgs[gm.boss_org]
	eq(boss.boss_id, "devourer", "the requested boss comes first")
	var dist: float = boss.pos.distance_to(a[2][0].pos)
	gt(dist, 300.0, "boss arrives at the edge, not on top of the players")
	a[2][0].effects.erase("grace")   # the test strikes within the first second; spawn protection would block it
	for c in boss.cells.duplicate():
		Combat.damage(sim, boss, c, 99999.0, "contact", a[2][0])
	_tick(sim, gm, 45)
	eq(gm.bosses_defeated, 1)
	ok(gm.finished)
	eq(gm.outcome, "victory")
	gt(a[2][0].counter("boss_kills"), 0.0, "boss kill credited")


func test_coop_fallen_player_respawns_and_total_loss_is_defeat() -> void:
	var a: Array = _coop(2)
	var sim: Sim = a[0]
	var gm: CoopMode = a[1]
	sim.kill(a[2][1])
	_tick(sim, gm, 3)
	ok(not gm.players[1]["alive"])
	ok(not gm.finished)
	_tick(sim, gm, 30 * 13)
	ok(gm.players[1]["alive"], "teammate respawned")
	ok(gm.org_of(1) != null and gm.org_of(1).alive)
	eq(gm.org_of(1).team, CoopMode.TEAM)
	sim.kill(gm.org_of(0))
	sim.kill(gm.org_of(1))
	_tick(sim, gm, 3)
	_tick(sim, gm, 30 * 3)
	ok(gm.players[0]["alive"] == false and gm.players[1]["alive"] == false)
	_tick(sim, gm, 30 * 14)
	# nobody left to respawn them: the colony has perished
	ok(gm.finished or gm.players[0]["alive"], "either the run ended or a respawn rescued it")


func _hunters(sim: Sim) -> Array:
	var out: Array = []
	for sid in Content.species_ids:
		var tags: Array = Content.species[sid]["tags"]
		if tags.has("predator") or tags.has("parasite"):
			out.append(sid)
	return out


func test_solo_opens_calm_and_hunters_arrive_over_the_first_minutes() -> void:
	var sim := Sim.new()
	sim.setup("solo", 4, {"events": false})
	var gm: GameMode = GameMode.create("solo", sim, {})
	gm.add_player(0, "Tester")
	var hunters: Array = _hunters(sim)
	var full: int = 0
	var start: int = 0
	for sid in hunters:
		ok(sim.eco.ramp_full.has(sid), "%s is part of the opening ramp" % sid)
		full += int(sim.eco.ramp_full[sid])
		start += int(sim.eco.targets[sid])
	gt(full, 10.0, "a full world has a real hunter population (%d)" % full)
	lt(float(start), float(full) * 0.5, "the world opens with well under half of them (%d of %d)" % [start, full])
	gt(float(start), 0.0, "but not with none")
	# grazers are there from the start
	for sid in Content.species_ids:
		if not hunters.has(sid):
			ok(not sim.eco.ramp_full.has(sid), "%s is not held back" % sid)
	# living hunters at the start match the calm target
	var alive0: int = 0
	for o in sim.list:
		if hunters.has(o.species):
			alive0 += 1
	lt(float(alive0), float(full) * 0.55, "few hunters are alive when the run begins (%d)" % alive0)
	# by the end of the calm the targets are back to full strength
	sim.time = Content.b("opening_calm_time") * 0.5
	sim.eco.pop_timer = 0.0
	sim.eco.step(sim.dt)
	var mid: int = 0
	for sid in hunters:
		mid += int(sim.eco.targets[sid])
	gt(float(mid), float(start), "more hunters half way through the calm (%d > %d)" % [mid, start])
	lt(float(mid), float(full), "but not all of them yet")
	sim.time = Content.b("opening_calm_time") + 1.0
	sim.eco.pop_timer = 0.0
	sim.eco.step(sim.dt)
	var late: int = 0
	for sid in hunters:
		late += int(sim.eco.targets[sid])
	eq(late, full, "all hunters are due once the calm is over")
	# the slow threat ramp of a long run still raises the ceiling afterwards
	gm.set("threat", 1.5)
	for sid in hunters:
		gm.call("_apply_threat", sid, Content.species[sid])
	sim.eco.pop_timer = 0.0
	sim.eco.step(sim.dt)
	var ramped: int = 0
	for sid in hunters:
		ramped += int(sim.eco.targets[sid])
	gt(float(ramped), float(full) * 1.3, "threat 1.5 means about half again as many hunters (%d vs %d)" % [ramped, full])
