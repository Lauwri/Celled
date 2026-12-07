extends TestCase
## Long headless runs through tools/simulate.gd (AI only): stability, ecology, evolution speed.

var Sim_tool: Script = load("res://tools/simulate.gd")


func _check_common(r: Dictionary, label: String) -> void:
	eq(r["problems"], [], "%s: invariant problems" % label)
	ok(r["max_orgs"] <= int(Content.b("organism_cap")) + 80, "%s: organism count %d within cap" % [label, r["max_orgs"]])
	ok(r["final_orgs"] > 0, "%s: someone is alive" % label)
	ok(r["max_cells"] <= int(Content.b("boss_max_cells")), "%s: cell cap" % label)
	for s in r["series"]:
		ok(float(s["nutrient"]) > 0.0, "%s: nutrients present at t=%d" % [label, s["t"]])
		ok(is_num_ok(float(s["nutrient"])), "%s: finite nutrient" % label)
	ok(r["avg_tick_ms"] < 40.0, "%s: average tick %.2f ms stays well under the 33 ms budget" % [label, r["avg_tick_ms"]])
	print("        [info] %s: %.0fs sim in %d ms wall, avg tick %.3f ms (max %.1f ms), orgs %d->%d (max %d), food max %d, max cells %d, max mutations %d, stages %s" % [
		label, r["sim_seconds"], r["wall_ms"], r["avg_tick_ms"], r["max_tick_ms"], r["series"][0]["orgs"], r["final_orgs"], r["max_orgs"], r["max_food"], r["max_cells"], r["max_mutations"], str(r["stages"])])


func _solo(seed_v: int) -> void:
	var r: Dictionary = Sim_tool.run("solo", seed_v, 240.0, {})
	_check_common(r, "solo seed %d" % seed_v)
	var start_orgs: int = int(r["series"][0]["orgs"])
	gt(r["final_orgs"], start_orgs * 0.5, "solo %d: population did not collapse (%d -> %d)" % [seed_v, start_orgs, r["final_orgs"]])
	gt(r["max_food"], 800.0, "solo %d: food exists" % seed_v)
	ok(r["max_food"] <= int(float(Content.b("food_cap")) + 200.0 + 400.0), "solo %d: food within cap" % seed_v)
	gt(r["final_food"], 600.0, "solo %d: world not stripped of food (%d)" % [seed_v, r["final_food"]])
	var first_nut: float = float(r["series"][0]["nutrient"])
	var last_nut: float = float(r["series"][r["series"].size() - 1]["nutrient"])
	gt(last_nut, first_nut * 0.4, "solo %d: nutrients did not vanish (%.0f -> %.0f)" % [seed_v, first_nut, last_nut])
	gt(int(r["events"].get("mutate", 0)), 10.0, "solo %d: organisms evolve mutations" % seed_v)
	gt(int(r["events"].get("divide", 0)), 20.0, "solo %d: organisms divide" % seed_v)
	gt(r["max_mutations"], 2.0)
	var species_alive: int = r["species"].size()
	gt(species_alive, 10.0, "solo %d: most archetypes still present (%d)" % [seed_v, species_alive])
	var gone: Array = []
	for sid in Content.species_ids:
		if not r["species"].has(sid):
			gone.append(sid)
	print("        [info] solo seed %d: extinct archetypes at end: %s | events %s" % [seed_v, str(gone), str(r["events"])])


func test_solo_seed_1() -> void:
	_solo(1)


func test_solo_seed_2() -> void:
	_solo(2)


func test_solo_seed_3() -> void:
	_solo(3)


func _dm(seed_v: int) -> void:
	var r: Dictionary = Sim_tool.run("deathmatch", seed_v, 600.0, {"bots": 20})
	_check_common(r, "deathmatch seed %d" % seed_v)
	ok(not r["result"].is_empty(), "deathmatch %d: the match finished" % seed_v)
	if not r["result"].is_empty():
		var res: Dictionary = r["result"]
		eq(res["rows"].size(), 20)
		ok(float(res["duration"]) <= 481.0, "match respects its duration (%.0f s)" % res["duration"])
		ok(int(res["winner"]) >= 1000, "a winner was declared")
		var places: Array = []
		for row in res["rows"]:
			places.append(int(row["placement"]))
		places.sort()
		var want: Array = []
		for i in 20:
			want.append(i + 1)
		eq(places, want, "placements are exactly 1..20")
		var kills: int = 0
		var biggest: int = 0
		for row in res["rows"]:
			kills += int(row["kills"])
			biggest = maxi(biggest, int(row["max_cells"]))
		print("        [info] deathmatch seed %d: outcome %s, duration %.0fs, kills %d, biggest body %d cells, winner %s" % [seed_v, res["outcome"], res["duration"], kills, biggest, str(res["rows"][0]["name"])])
		gt(biggest, 3.0, "bots evolved multicellular bodies")


func test_deathmatch_full_match_seed_1() -> void:
	_dm(1)


func test_deathmatch_full_match_seed_2() -> void:
	_dm(2)


func test_coop_world_runs_clean() -> void:
	var r: Dictionary = Sim_tool.run("coop", 4, 150.0, {})
	_check_common(r, "coop seed 4")
	gt(int(r["events"].get("divide", 0)), 5.0)


func test_player_sized_bot_in_solo_world_evolves() -> void:
	# one organism under AI control as the "player" so the full-detail path (viewers) is exercised too
	for seed_v in [7, 8, 9, 10]:
		var sim := Sim.new()
		sim.setup("solo", seed_v, {})
		var gm: GameMode = GameMode.create("solo", sim, {"permadeath": false})
		var p: Organism = gm.add_player(0, "Auto")
		gm.set_connected(0, false)
		var t0: int = Time.get_ticks_msec()
		var problems: Array = []
		var checkpoints: Array = []
		for i in 30 * 120:
			sim.step()
			gm.step()
			if i % 600 == 599:
				problems.append_array(sim.check_invariants())
				var o: Organism = gm.org_of(0)
				checkpoints.append("t=%d cells=%d mut=%d dna=%.0f" % [int(sim.time), o.cells.size() if o != null else 0, o.genome.mutations.size() if o != null else 0, o.dna if o != null else 0.0])
		eq(problems, [], "seed %d invariants" % seed_v)
		var fin: Organism = gm.org_of(0)
		ok(fin != null, "player lineage still exists")
		print("        [info] auto-player seed %d: deaths %d, respawns %d, %s | wall %d ms" % [seed_v, gm.players[0]["deaths"], (gm as SoloMode).respawns, str(checkpoints), Time.get_ticks_msec() - t0])
		gt(int(gm.players[0]["max_cells"]), 1.0, "auto-player grew")
