class_name CoopMode
extends GameMode
## Symbiosis: 2-4 players on one team share an ecosystem, complete cooperative objectives,
## may fuse into a temporary colony (by mutual consent) and fight boss organisms together.

const TEAM: int = 1

var stage_i: int = 0
var stage_t: float = 0.0
var boss_ids: Array = []
var boss_org: int = -1
var bosses_defeated: int = 0
var bosses_needed: int = 2
var respawn_at: Dictionary = {}   # slot -> time
var team_eaten: int = 0
var bond_time: float = 0.0
var started: bool = false


func _init_mode() -> void:
	bosses_needed = int(opts.get("bosses", 2))
	boss_ids = Content.boss_ids.duplicate()
	for i in range(boss_ids.size() - 1, 0, -1):
		var j: int = sim.rng.randi() % (i + 1)
		var tmp: String = boss_ids[i]
		boss_ids[i] = boss_ids[j]
		boss_ids[j] = tmp
	if opts.has("boss"):
		boss_ids.erase(opts["boss"])
		boss_ids.push_front(opts["boss"])


func begin() -> void:
	started = true
	announce("Symbiosis: work together. Share, bond, survive.", "good")


func new_record(slot: int, pname: String, bot: bool) -> Dictionary:
	var r: Dictionary = super.new_record(slot, pname, bot)
	r["team"] = TEAM
	return r


func _spawn_point(_rec: Dictionary) -> Vector2:
	for slot in players:
		var o: Organism = sim.orgs.get(int(players[slot]["org"]))
		if o != null:
			var p: Vector2 = o.pos + Vector2.from_angle(sim.rng.randf() * TAU) * 160.0
			return Vector2(clampf(p.x, 80.0, sim.size - 80.0), clampf(p.y, 80.0, sim.size - 80.0))
	return sim.safe_spawn_point(420.0, "sunlit")


func stages() -> Array:
	return Content.challenges.get("coop_stages", [])


func _team_orgs() -> Array:
	var out: Array = []
	for slot in players:
		var o: Organism = sim.orgs.get(int(players[slot]["org"]))
		if o != null and players[slot]["alive"]:
			out.append(o)
	return out


func stage_progress() -> Array:
	var st: Array = stages()
	if stage_i >= st.size():
		return [0.0, 1.0]
	var sd: Dictionary = st[stage_i]
	var team: Array = _team_orgs()
	match String(sd["type"]):
		"team_eat":
			var total: float = 0.0
			for slot in players:
				total += float(players[slot]["consumed"])
			return [total, float(sd["target"])]
		"all_cells":
			var least: float = 999.0
			for o in team:
				least = minf(least, float(o.cells.size()))
			return [least if not team.is_empty() else 0.0, float(sd["target"])]
		"bond_time":
			return [bond_time, float(sd["target"])]
		"boss":
			return [float(bosses_defeated), float(bosses_needed)]
		"transfer":
			var given: float = 0.0
			for o in team:
				given += o.counter("given")
			return [given, float(sd["target"])]
	return [0.0, 1.0]


func _step_mode() -> void:
	if not started or finished:
		return
	var team: Array = _team_orgs()
	for o in team:
		if not o.bonds.is_empty():
			bond_time += sim.dt / float(team.size())
			break
	# respawn fallen teammates while the team survives
	for slot in players:
		var rec: Dictionary = players[slot]
		if not rec["alive"] and respawn_at.has(slot) and sim.time >= float(respawn_at[slot]) and not team.is_empty():
			respawn_at.erase(slot)
			rec["lineage"] = -1
			var o: Organism = _spawn_for(rec, null)
			sim.emit("respawn", {"slot": slot, "id": o.id, "x": o.pos.x, "y": o.pos.y})
	if team.is_empty() and respawn_at.size() >= players.size() and players.size() > 0:
		var any_connected: bool = false
		for slot in players:
			if players[slot]["connected"]:
				any_connected = true
		finished = true
		outcome = "defeat"
		announce("The colony has perished." if any_connected else "Everyone left.", "bad")
		return
	if sim.tick % 15 != 0:
		return
	var st: Array = stages()
	if stage_i < st.size():
		var sd: Dictionary = st[stage_i]
		var pr: Array = stage_progress()
		if String(sd["type"]) == "boss":
			_boss_logic(team)
		if pr[0] >= pr[1]:
			stage_i += 1
			for o in team:
				o.dna += float(sd.get("reward_dna", 0.0))
			sim.emit("objective", {"id": sd["id"], "text": sd["text"], "reward": sd.get("reward_dna", 0), "slot": -1})
			if stage_i >= st.size():
				finished = true
				outcome = "victory"
				announce("Symbiosis complete. The colony thrives.", "good")
	if sim.time >= float(Content.balance["coop"]["duration"]) and not finished:
		finished = true
		outcome = "time"


func _boss_logic(team: Array) -> void:
	var b: Organism = sim.orgs.get(boss_org)
	if boss_org >= 0 and (b == null or not b.alive):
		boss_org = -1
		bosses_defeated += 1
		announce("Boss defeated!", "good")
		sim.emit("boss_down", {"count": bosses_defeated})
		stage_t = sim.time + 20.0
		return
	if boss_org < 0 and bosses_defeated < bosses_needed and sim.time >= stage_t and not team.is_empty():
		var centre := Vector2.ZERO
		for o in team:
			centre += o.pos
		centre /= float(team.size())
		var p: Vector2 = centre + Vector2.from_angle(sim.rng.randf() * TAU) * 900.0
		p = Vector2(clampf(p.x, 250.0, sim.size - 250.0), clampf(p.y, 250.0, sim.size - 250.0))
		var bid: String = boss_ids[bosses_defeated % boss_ids.size()]
		var boss: Organism = sim.eco.spawn_boss(sim, bid, p)
		boss_org = boss.id
		announce("%s approaches." % boss.name, "bad")


func _on_eliminated(rec: Dictionary) -> void:
	respawn_at[int(rec["slot"])] = sim.time + 12.0
	sim.emit("eliminated", {"slot": rec["slot"], "name": rec["name"], "placement": 0, "left": _team_orgs().size(), "respawn": 12.0})


func state() -> Dictionary:
	var s: Dictionary = super.state()
	var st: Array = stages()
	if stage_i < st.size():
		var pr: Array = stage_progress()
		s["objective"] = {"text": st[stage_i]["text"], "progress": pr[0], "target": pr[1]}
	s["boss"] = boss_org
	s["bosses_defeated"] = bosses_defeated
	s["time_left"] = maxf(float(Content.balance["coop"]["duration"]) - sim.time, 0.0)
	s["started"] = started
	return s
