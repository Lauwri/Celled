class_name GameMode
extends RefCounted
## Rules layered on top of the simulation: who plays, objectives, pressure, scoring and results.
## Shared by offline play and the authoritative server.

var sim: Sim
var kind: String = "solo"
var opts: Dictionary = {}
var players: Dictionary = {}     # slot -> record
var finished: bool = false
var outcome: String = ""          # "victory" | "defeat" | "time" | ""
var winner: int = -1
var next_bot_slot: int = 1000
var extra_viewers: Array[Vector2] = []   # camera positions that need full detail (spectating, menu backdrop)


static func create(p_kind: String, p_sim: Sim, p_opts: Dictionary = {}) -> GameMode:
	var m: GameMode
	match p_kind:
		"deathmatch":
			m = DeathmatchMode.new()
		"coop":
			m = CoopMode.new()
		_:
			m = SoloMode.new()
	m.kind = p_kind
	m.sim = p_sim
	m.opts = p_opts
	m._init_mode()
	return m


func _init_mode() -> void:
	pass


func new_record(slot: int, pname: String, bot: bool) -> Dictionary:
	return {"slot": slot, "name": pname, "org": -1, "alive": true, "bot": bot, "connected": true, "kills": 0, "deaths": 0,
		"max_cells": 1, "max_stage": 1, "mutations": 0, "placement": 0, "score": 0.0, "time_alive": 0.0, "consumed": 0,
		"species": "", "genome": "", "spectate": -1, "history": [], "lineage": -1, "boss_kills": 0, "team": 0}


func add_player(slot: int, pname: String, genome: Genome = null) -> Organism:
	var rec: Dictionary = new_record(slot, pname, false)
	players[slot] = rec
	return _spawn_for(rec, genome)


func _spawn_point(_rec: Dictionary) -> Vector2:
	return sim.safe_spawn_point(420.0, "sunlit")


func _spawn_for(rec: Dictionary, genome: Genome) -> Organism:
	if genome == null:
		genome = Genome.primitive(sim.rng.randi() & 0xFFFF, sim.rng.randf())
	var o: Organism = sim.spawn_player(int(rec["slot"]), genome, _spawn_point(rec), int(rec["team"]), String(rec["name"]))
	rec["org"] = o.id
	rec["alive"] = true
	# a fresh spawn cannot be hurt by (or hurt) other organisms for a few seconds
	var grace: float = Content.b("spawn_grace", 5.0)
	if grace > 0.0:
		o.effects["grace"] = grace
	if int(rec["lineage"]) >= 0:
		o.lineage = int(rec["lineage"])
	else:
		rec["lineage"] = o.lineage
	return o


func org_of(slot: int) -> Organism:
	var rec: Dictionary = players.get(slot, {})
	if rec.is_empty():
		return null
	return sim.orgs.get(int(rec["org"]))


## A human left: hand the organism to an AI so the match stays fair for everyone else.
func set_connected(slot: int, connected: bool) -> void:
	var rec: Dictionary = players.get(slot, {})
	if rec.is_empty():
		return
	rec["connected"] = connected
	var o: Organism = org_of(slot)
	if o == null:
		return
	if connected:
		o.brain = null
		o.input_move = Vector2.ZERO
	else:
		o.brain = stand_in_brain(o)


## An AI that keeps playing a human's organism sensibly (used on disconnect and for bots).
func stand_in_brain(o: Organism) -> Brain:
	var pool: Array = []
	var armed: bool = int(o.type_counts.get("offensive", 0)) > 0
	for sid in Content.species_ids:
		var sd: Dictionary = Content.species[sid]
		if sd.get("bot", false) and sd["tags"].has("predator") == armed:
			pool.append(sid)
	var base: Dictionary = Content.species[pool[sim.rng.randi() % pool.size()]].duplicate()
	base["biomes"] = {}
	base["max_cells"] = maxi(int(base["max_cells"]), 10)
	var br := Brain.new()
	br.setup(sim, o, base)
	br.is_bot = true
	return br


func announce(text: String, tone: String = "neutral", slot: int = -1) -> void:
	sim.emit("announce", {"text": text, "tone": tone, "slot": slot})


func step() -> void:
	_update_viewers()
	_track()
	_step_mode()


func _update_viewers() -> void:
	sim.viewers.clear()
	for slot in players:
		var rec: Dictionary = players[slot]
		if rec["bot"] and not opts.get("headless", false):
			continue
		var o: Organism = sim.orgs.get(int(rec["org"]))
		if o == null and int(rec["spectate"]) >= 0:
			o = sim.orgs.get(int(rec["spectate"]))
		if o != null:
			sim.viewers.append(o.pos)
	sim.viewers.append_array(extra_viewers)


func _track() -> void:
	for slot in players:
		var rec: Dictionary = players[slot]
		if not rec["alive"]:
			continue
		var o: Organism = sim.orgs.get(int(rec["org"]))
		if o == null or not o.alive:
			_snapshot_final(rec, _cache.get(slot))
			_cache.erase(slot)
			_on_death(rec)
			continue
		_cache[slot] = o
		rec["time_alive"] = float(rec["time_alive"]) + sim.dt
		if sim.tick % 15 == 0:
			rec["max_cells"] = maxi(int(rec["max_cells"]), o.cells.size())
			rec["max_stage"] = maxi(int(rec["max_stage"]), o.max_stage)
			rec["mutations"] = o.genome.mutations.size()
			rec["kills"] = int(o.counter("kills")) + int(rec.get("kills_prev", 0))
			rec["boss_kills"] = int(o.counter("boss_kills")) + int(rec.get("boss_prev", 0))
			rec["consumed"] = int(o.counter("eaten")) + int(rec.get("eaten_prev", 0))
			rec["score"] = o.score + float(rec.get("score_prev", 0.0))


## Finds a living descendant to continue the lineage with (offspring-based recovery).
func _heir(rec: Dictionary) -> Organism:
	var best: Organism = null
	for o in sim.list:
		if o.alive and o.owner < 0 and o.lineage == int(rec["lineage"]) and not o.is_boss:
			if best == null or o.cells.size() > best.cells.size():
				best = o
	return best


func _snapshot_final(rec: Dictionary, o: Organism) -> void:
	if o == null:
		return
	rec["genome"] = o.genome.encode()
	rec["species"] = o.genome.species_name()
	rec["history"] = o.history.duplicate(true)
	rec["kills_prev"] = int(rec.get("kills_prev", 0)) + int(o.counter("kills"))
	rec["boss_prev"] = int(rec.get("boss_prev", 0)) + int(o.counter("boss_kills"))
	rec["eaten_prev"] = int(rec.get("eaten_prev", 0)) + int(o.counter("eaten"))
	rec["score_prev"] = float(rec.get("score_prev", 0.0)) + o.score
	rec["counters"] = _merge_counters(rec.get("counters", {}), o.counters)
	rec["final_mutations"] = o.genome.mutations.duplicate()
	var types: Array = rec.get("cell_types", [])
	for t in o.type_counts:
		if not types.has(t):
			types.append(t)
	rec["cell_types"] = types
	var biomes: Array = rec.get("biomes", [])
	for b in o.visited:
		if not biomes.has(b):
			biomes.append(b)
	rec["biomes"] = biomes


static func _merge_counters(a: Dictionary, b: Dictionary) -> Dictionary:
	var out: Dictionary = a.duplicate()
	for k in b:
		out[k] = float(out.get(k, 0.0)) + float(b[k])
	return out


var _cache: Dictionary = {}   # slot -> live Organism (so the final state survives its removal from the sim)


func _on_death(rec: Dictionary) -> void:
	rec["deaths"] = int(rec["deaths"]) + 1
	var heir: Organism = _heir(rec)
	if heir != null:
		heir.owner = int(rec["slot"])
		heir.brain = null if rec["connected"] and not rec["bot"] else heir.brain
		heir.name = String(rec["name"])
		heir.input_move = Vector2.ZERO
		rec["org"] = heir.id
		sim.emit("inherit", {"slot": rec["slot"], "id": heir.id, "x": heir.pos.x, "y": heir.pos.y})
		if rec["bot"] and heir.brain != null:
			heir.brain.is_bot = true
		return
	rec["alive"] = false
	_on_eliminated(rec)


func _on_eliminated(_rec: Dictionary) -> void:
	pass


func _step_mode() -> void:
	pass


## Compact public state for HUD and network clients.
func state() -> Dictionary:
	return {"kind": kind, "time": sim.time, "finished": finished, "outcome": outcome}


func leaderboard() -> Array:
	var rows: Array = []
	for slot in players:
		var r: Dictionary = players[slot]
		rows.append({"slot": slot, "name": r["name"], "score": int(r["score"]), "alive": r["alive"], "bot": r["bot"], "kills": r["kills"], "cells": r["max_cells"], "placement": r["placement"]})
	rows.sort_custom(func(a, b):
		if a["alive"] != b["alive"]:
			return a["alive"]
		if not a["alive"] and a["placement"] != b["placement"]:
			return a["placement"] < b["placement"]
		return a["score"] > b["score"])
	return rows


func results() -> Dictionary:
	var rows: Array = []
	for slot in players:
		var r: Dictionary = players[slot]
		var o: Organism = sim.orgs.get(int(r["org"]))
		if o != null and r["alive"]:
			r["genome"] = o.genome.encode()
			r["species"] = o.genome.species_name()
			r["history"] = o.history.duplicate(true)
		rows.append({"slot": slot, "name": r["name"], "bot": r["bot"], "alive": r["alive"], "placement": r["placement"], "score": int(r["score"]),
			"kills": r["kills"], "boss_kills": r["boss_kills"], "max_cells": r["max_cells"], "max_stage": r["max_stage"], "mutations": r["mutations"],
			"time_alive": snappedf(float(r["time_alive"]), 0.1), "consumed": r["consumed"], "species": r["species"], "genome": r["genome"],
			"deaths": r["deaths"], "history": r["history"]})
	rows.sort_custom(func(a, b): return a["placement"] < b["placement"] if a["placement"] != b["placement"] else a["score"] > b["score"])
	return {"kind": kind, "outcome": outcome, "winner": winner, "duration": snappedf(sim.time, 0.1), "seed": sim.seed, "rows": rows}


## Everything the progression layer needs to know about one participant's run (see Profile.record_run).
func run_summary(slot: int) -> Dictionary:
	var rec: Dictionary = players.get(slot, {})
	if rec.is_empty():
		return {}
	var o: Organism = sim.orgs.get(int(rec["org"]))
	var counters: Dictionary = rec.get("counters", {}).duplicate()
	var muts: Array = rec.get("final_mutations", []).duplicate()
	var types: Array = rec.get("cell_types", []).duplicate()
	var biomes: Array = rec.get("biomes", []).duplicate()
	var genome_code: String = String(rec.get("genome", ""))
	var species: String = String(rec.get("species", ""))
	var history: Array = rec.get("history", [])
	if o != null and o.alive and rec["alive"]:
		counters = _merge_counters(counters, o.counters)
		muts = o.genome.mutations.duplicate()
		for t in o.type_counts:
			if not types.has(t):
				types.append(t)
		for b in o.visited:
			if not biomes.has(b):
				biomes.append(b)
		genome_code = o.genome.encode()
		species = o.genome.species_name()
		history = o.history
	var humans: int = 0
	for s in players:
		humans += 1
	# a run the player ends themselves (mode not finished) is "quit", never a win
	var result: String = outcome
	if result == "":
		result = "quit" if not finished else ("victory" if rec["alive"] else "defeat")
	return {"mode": kind, "outcome": result, "placement": int(rec["placement"]),
		"participants": humans, "score": int(rec["score"]), "time_alive": float(rec["time_alive"]), "max_cells": int(rec["max_cells"]),
		"max_stage": int(rec["max_stage"]), "mutations": muts, "cell_types": types, "biomes": biomes, "counters": counters,
		"species": species, "genome": genome_code, "discovered": [], "difficulty": sim.difficulty,
		"permadeath": bool(opts.get("permadeath", false)), "history": history.duplicate(true), "name": String(rec["name"]),
		"kills": int(rec["kills"]), "deaths": int(rec["deaths"]), "duration": sim.time}


func to_dict() -> Dictionary:
	return {"kind": kind, "players": players.duplicate(true), "finished": finished, "outcome": outcome, "opts": opts.duplicate(true)}


func load_dict(d: Dictionary) -> void:
	finished = bool(d.get("finished", false))
	outcome = String(d.get("outcome", ""))
	players = {}
	var pl: Dictionary = d.get("players", {})
	for k in pl:
		var rec: Dictionary = new_record(int(k), "", false)
		for f in pl[k]:
			rec[f] = pl[k][f]
		for f in ["slot", "org", "kills", "deaths", "max_cells", "max_stage", "mutations", "placement", "consumed", "spectate", "lineage", "boss_kills", "team"]:
			rec[f] = int(rec[f])
		players[int(k)] = rec


static func bot_name(rng: RandomNumberGenerator) -> String:
	var parts: Dictionary = Content.name_parts
	var pre: Array = parts.get("prefix", ["Proto"])
	var mid: Array = parts.get("mid", ["cyt"])
	return String(pre[rng.randi() % pre.size()]) + String(mid[rng.randi() % mid.size()])
