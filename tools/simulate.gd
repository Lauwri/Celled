extends Node
## Headless simulation tool.
##   godot --headless -- --simulate --mode=solo --seed=3 --seconds=300 [--bots=20] [--difficulty=normal] [--json]
## Runs the real simulation with AI only, checks invariants continuously and prints a report.

var opts: Dictionary = {}


func _ready() -> void:
	var mode: String = opts.get("mode", "solo")
	var seed_v: int = int(opts.get("seed", "1"))
	var seconds: float = float(opts.get("seconds", "120"))
	var res: Dictionary = run(mode, seed_v, seconds, opts)
	if opts.has("json"):
		print(JSON.stringify(res))
	else:
		print_report(res)
	get_tree().quit(0 if res["problems"].is_empty() else 1)


static func run(mode: String, seed_v: int, seconds: float, o: Dictionary = {}) -> Dictionary:
	var sim := Sim.new()
	var cfg: Dictionary = {"difficulty": o.get("difficulty", "normal")}
	if o.has("organisms"):
		cfg["organisms"] = int(o["organisms"])
	sim.setup(mode, seed_v, cfg)
	var bots: int = int(o.get("bots", "-1"))
	if mode == "deathmatch" and bots < 0:
		bots = int(Content.balance["deathmatch"]["participants"])
	var gm: GameMode = GameMode.create(mode, sim, {"bots": bots, "headless": true})
	var problems: Array = []
	var ticks: int = int(seconds / sim.dt)
	var t0: int = Time.get_ticks_msec()
	var max_orgs: int = 0
	var max_food: int = 0
	var max_tick_usec: int = 0
	var sum_usec: int = 0
	var series: Array = []
	var mem0: int = int(Performance.get_monitor(Performance.MEMORY_STATIC))
	var event_counts: Dictionary = {}
	var deaths: Array = []   # deaths of participant-owned organisms: when, why, where
	for i in ticks:
		sim.step()
		gm.step()
		for e in sim.drain_events():
			event_counts[e["k"]] = int(event_counts.get(e["k"], 0)) + 1
			if e["k"] == "die" and int(e.get("owner", -1)) >= 0 and deaths.size() < 200:
				var by_org: Organism = sim.orgs.get(int(e.get("by", -1)))
				deaths.append({"t": snappedf(sim.time, 0.1), "slot": int(e["owner"]), "cause": String(e.get("cause", "")),
					"by": (by_org.species if by_org.species != "" else "player") if by_org != null else "", "biome": sim.map.biome_at(Vector2(e["x"], e["y"]))})
		max_orgs = maxi(max_orgs, sim.list.size())
		max_food = maxi(max_food, sim.food.count)
		max_tick_usec = maxi(max_tick_usec, sim.perf_usec)
		sum_usec += sim.perf_usec
		if i % 150 == 0:
			for p in sim.check_invariants():
				if problems.size() < 20:
					problems.append("t=%.0f %s" % [sim.time, p])
		if i % 900 == 0:
			series.append({"t": int(sim.time), "orgs": sim.list.size(), "food": sim.food.count, "viruses": sim.viruses.size(), "nutrient": snappedf(sim.eco.total_nutrient(), 0.1)})
		if gm.finished:
			break
	var species: Dictionary = {}
	var stages: Dictionary = {}
	var cells_max: int = 0
	var muts_max: int = 0
	for org in sim.list:
		var key: String = org.species if org.species != "" else ("boss" if org.is_boss else "kin")
		species[key] = int(species.get(key, 0)) + 1
		stages[org.stage] = int(stages.get(org.stage, 0)) + 1
		cells_max = maxi(cells_max, org.cells.size())
		muts_max = maxi(muts_max, org.genome.mutations.size())
	return {
		"mode": mode, "seed": seed_v, "sim_seconds": snappedf(sim.time, 0.1), "ticks": sim.tick, "wall_ms": Time.get_ticks_msec() - t0,
		"avg_tick_ms": snappedf(sum_usec / 1000.0 / maxf(sim.tick, 1), 0.001), "max_tick_ms": snappedf(max_tick_usec / 1000.0, 0.01),
		"max_orgs": max_orgs, "max_food": max_food, "final_orgs": sim.list.size(), "final_food": sim.food.count,
		"species": species, "stages": stages, "max_cells": cells_max, "max_mutations": muts_max, "events": event_counts,
		"mem_growth_kb": (int(Performance.get_monitor(Performance.MEMORY_STATIC)) - mem0) / 1024, "series": series,
		"result": gm.results() if gm.finished else {}, "problems": problems, "perf": sim.perf, "deaths": deaths,
	}


static func print_report(r: Dictionary) -> void:
	print("== ORIGIN simulation: mode=%s seed=%d ==" % [r["mode"], r["seed"]])
	print("simulated %.0fs (%d ticks) in %d ms wall | avg tick %.3f ms, max %.2f ms" % [r["sim_seconds"], r["ticks"], r["wall_ms"], r["avg_tick_ms"], r["max_tick_ms"]])
	print("organisms final=%d max=%d | food final=%d max=%d | mem growth %d KB" % [r["final_orgs"], r["max_orgs"], r["final_food"], r["max_food"], r["mem_growth_kb"]])
	print("perf usec/tick: ", {"eco": r["perf"]["eco"] / r["ticks"], "think": r["perf"]["think"] / r["ticks"], "orgs": r["perf"]["orgs"] / r["ticks"], "collide": r["perf"]["collide"] / r["ticks"], "misc": r["perf"]["misc"] / r["ticks"]})
	print("species: ", r["species"])
	print("stages: ", r["stages"], " max_cells=", r["max_cells"], " max_mutations=", r["max_mutations"])
	print("events: ", r["events"])
	for s in r["series"]:
		print("  t=%4d orgs=%3d food=%4d viruses=%3d nutrient=%.1f" % [s["t"], s["orgs"], s["food"], s["viruses"], s["nutrient"]])
	if not r["result"].is_empty():
		print("result: ", r["result"])
	if r["problems"].is_empty():
		print("invariants: OK")
	else:
		print("PROBLEMS:")
		for p in r["problems"]:
			print("  ", p)
