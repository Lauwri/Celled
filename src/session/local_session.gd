class_name LocalSession
extends Session
## Offline play: the device runs the authoritative simulation itself (solo, daily challenge, sandbox,
## local deathmatch against bots). Works without any network.

var mode: GameMode
var recorder: ReplayRecorder
var _acc: float = 0.0
var budget_usec: int = 9000       # per-frame simulation budget; exceeded -> shed far-away detail
var _load: float = 0.0
var autosave_cb: Callable = Callable()
var _autosave_t: float = 0.0


static func create(p_mode: String, seed_v: int, sim_opts: Dictionary, mode_opts: Dictionary, pname: String, genome: Genome = null) -> LocalSession:
	var s := LocalSession.new()
	s.kind = "local"
	s.mode_kind = p_mode
	s.sim = Sim.new()
	s.sim.setup(p_mode if p_mode != "daily" else "solo", seed_v, sim_opts)
	s.mode = GameMode.create(p_mode if p_mode != "daily" else "solo", s.sim, mode_opts)
	s.mode.add_player(0, pname, genome)
	if s.mode is DeathmatchMode:
		(s.mode as DeathmatchMode).begin()
	s._prime()
	return s


## A small living world with no player in it (menu backdrop).
static func ambient(seed_v: int) -> LocalSession:
	var s := LocalSession.new()
	s.kind = "local"
	s.mode_kind = "ambient"
	s.sim = Sim.new()
	s.sim.setup("sandbox", seed_v, {"size": 2000, "organisms": 22, "difficulty": "calm"})
	s.mode = GameMode.create("solo", s.sim, {"sandbox": true})
	s._prime()
	s.recorder = null
	return s


## Store migration hook: upgrades a save written by an older version of the game.
static func migrate_save(data: Dictionary, from_version: int) -> Variant:
	if from_version < 1:
		return null
	# v1 -> v2: fields added since then all have safe defaults when missing
	return data


## Restores a saved solo world. Returns null when the data is not a usable save.
static func from_save(d: Dictionary) -> LocalSession:
	if not (d.get("sim") is Dictionary) or not (d.get("mode") is Dictionary) or not (d["sim"].get("orgs") is Array or d["sim"].get("orgs") is Dictionary):
		return null
	var s := LocalSession.new()
	s.kind = "local"
	s.mode_kind = String(d.get("mode_kind", "solo"))
	s.sim = Sim.from_dict(d.get("sim", {}))
	var md: Dictionary = d.get("mode", {})
	s.mode = GameMode.create(String(md.get("kind", "solo")), s.sim, md.get("opts", {}))
	s.mode.load_dict(md)
	s._prime()
	return s


func _prime() -> void:
	if Platform.is_web() or OS.has_feature("mobile"):
		budget_usec = 5000    # scripts run slower in WebAssembly and on phones: shed distant detail sooner
	for o in sim.list:
		o.ppos = o.pos
		o.prot = o.rot
	recorder = ReplayRecorder.new()
	recorder.begin(sim, mode_kind)
	mode._update_viewers()


func to_save() -> Dictionary:
	var o: Organism = me()
	var summary: Dictionary = {"time": sim.time, "mode": mode_kind, "difficulty": sim.difficulty, "permadeath": bool(mode.opts.get("permadeath", false))}
	if o != null:
		summary["cells"] = o.cells.size()
		summary["stage"] = o.stage
		summary["mutations"] = o.genome.mutations.size()
		summary["species"] = o.genome.species_name()
		summary["biome"] = o.biome
	return {"summary": summary, "mode_kind": mode_kind, "sim": sim.to_dict(), "mode": mode.to_dict()}


func me() -> Organism:
	return mode.org_of(my_slot)


func update(delta: float) -> void:
	if paused or mode.finished:
		alpha = 1.0
		return
	_acc += minf(delta, 0.25)
	var steps: int = 0
	var t0: int = Time.get_ticks_usec()
	while _acc >= sim.dt and steps < 4:
		_acc -= sim.dt
		steps += 1
		for o in sim.list:
			o.ppos = o.pos
			o.prot = o.rot
		sim.step()
		mode.step()
		var ev: Array = sim.drain_events()
		if recorder != null:
			recorder.capture(sim, focus(), mode, ev)
		_events.append_array(ev)
		if mode.finished:
			break
	if steps == 4 and _acc >= sim.dt:
		_acc = 0.0   # we are too slow to keep up: drop time instead of spiralling
	# simulation update budget: when the device struggles, simulate distant life more coarsely
	if steps > 0:
		var used: float = float(Time.get_ticks_usec() - t0) / float(steps)
		_load = lerpf(_load, used, 0.05)
		if sim.tick % 60 == 0:
			if _load > budget_usec and sim._far_iv < 14:
				sim._far_iv += 2
			elif _load < budget_usec * 0.5 and sim._far_iv > int(Content.b("lod_far_interval")):
				sim._far_iv -= 1
	alpha = clampf(_acc / sim.dt, 0.0, 1.0)
	if autosave_cb.is_valid():
		_autosave_t += delta
		if _autosave_t >= 30.0:
			_autosave_t = 0.0
			autosave_cb.call()


func set_input(move: Vector2, abilities: int) -> void:
	var o: Organism = me()
	if o != null:
		sim.set_input(o.id, move, abilities)


func _req(err: String) -> String:
	return err


func evolve(mutation: String) -> String:
	var o: Organism = me()
	return sim.req_evolve(o.id, mutation) if o != null else "no organism"


func divide(type: String, slot: Vector2i, auto: bool) -> String:
	var o: Organism = me()
	return sim.req_divide(o.id, type, slot, auto) if o != null else "no organism"


func edit(op: String, slot: Vector2i, type: String) -> String:
	var o: Organism = me()
	return sim.req_edit(o.id, op, slot, type) if o != null else "no organism"


func loadout(abilities: Array) -> String:
	var o: Organism = me()
	return sim.req_loadout(o.id, abilities) if o != null else "no organism"


func reproduce() -> String:
	var o: Organism = me()
	return sim.req_reproduce(o.id) if o != null else "no organism"


func bond(target: int) -> String:
	var o: Organism = me()
	if o == null:
		return "no organism"
	var r: String = sim.req_bond(o.id, target)
	return "" if r == "pending" else r


func unbond() -> String:
	var o: Organism = me()
	return sim.req_unbond(o.id) if o != null else "no organism"


func transfer(target: int, res: String, amount: float) -> String:
	var o: Organism = me()
	return sim.req_transfer(o.id, target, res, amount) if o != null else "no organism"


func mode_state() -> Dictionary:
	return mode.state()


func leaderboard() -> Array:
	return mode.leaderboard()


func is_finished() -> bool:
	return mode.finished


func results() -> Dictionary:
	return mode.results()


func can_pause() -> bool:
	return true


func status() -> Dictionary:
	return {"connected": true, "ping_ms": 0, "label": "Offline"}
