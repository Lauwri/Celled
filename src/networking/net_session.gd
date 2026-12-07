class_name NetSession
extends Session
## Client side of an online match: a snapshot-driven world mirror with local prediction of the own
## organism (inputs are replayed on top of every authoritative state), interpolation of everyone
## else, and a recording of the received stream for replays.

const STEP: float = 1.0 / 30.0
const MAX_PENDING: int = 150
const SNAP_ERR: float = 150.0

var mirror := Snapshot.Mirror.new()
var recorder := ReplayRecorder.new()
var sink: Callable = Callable()          # func(bytes: PackedByteArray) -> bool
var status_cb: Callable = Callable()     # func() -> {connected: bool, ping_ms: int}
var on_fatal: Callable = Callable()      # func(reason: String)
var label: String = "Online"
var snapshots: int = 0
var bad_snapshots: int = 0
var keyframes: int = 0
var last_ack: int = 0
var seq: int = 0
var replay_id: String = ""
var _pending: Array = []                 # [seq, move, bits]
var _move: Vector2 = Vector2.ZERO
var _bits: int = 0
var _acc: float = 0.0
var _clock: float = 0.0
var _err: Vector2 = Vector2.ZERO
var _env: Dictionary = {}
var _step_n: int = 0
var _snap_clock: float = 0.0
var _snap_interval: float = 0.1
var _ms_hash: int = 0
var _ms_at: float = 0.0
var _bad_run: int = 0
var _finished: bool = false
var _results: Dictionary = {}


static func create(p_mode: String, sim_mode: String, seed_v: int, size: float, slot: int, p_sink: Callable, p_status: Callable) -> NetSession:
	var s := NetSession.new()
	s.kind = "net"
	s.mode_kind = p_mode
	s.my_slot = slot
	s.sink = p_sink
	s.status_cb = p_status
	s.mirror.setup(sim_mode, seed_v, size)
	s.sim = s.mirror.sim
	s.recorder.begin_remote(p_mode, sim_mode, seed_v, size, slot)
	return s


func me() -> Organism:
	return mirror.me()


## The stream restarts with a keyframe (reconnect): forget what was in flight.
func resume_stream() -> void:
	_pending.clear()
	_err = Vector2.ZERO
	_bad_run = 0


## Presents a server message as an in-game event (rejections arrive this way).
func push_notice(text: String, tone: String = "neutral") -> void:
	_events.append({"k": "notice", "text": text, "tone": tone})


func set_match_end(d: Dictionary) -> void:
	_finished = true
	_results = Protocol.intify(d.get("results", {}))
	_results["run"] = Protocol.intify(d.get("run", {}))
	replay_id = String(d.get("replay_id", ""))
	_results["replay_id"] = replay_id


# ---------------------------------------------------------------- frame update

func update(delta: float) -> void:
	delta = minf(delta, 0.25)
	_clock += delta
	_err = _err.lerp(Vector2.ZERO, 1.0 - exp(-12.0 * delta))
	if _finished:
		alpha = 1.0
		return
	_acc += delta
	var steps: int = 0
	while _acc >= STEP and steps < 4:
		_acc -= STEP
		steps += 1
		_local_step()
	if _acc >= STEP:
		_acc = 0.0
	alpha = clampf((_clock - _snap_clock) / maxf(_snap_interval, 0.02), 0.0, 1.0)


func _local_step() -> void:
	var o: Organism = me()
	if o == null or snapshots == 0:
		return
	seq = (seq + 1) & 0x7FFFFFFF
	var mv: Vector2 = _move
	var bits: int = _bits
	_bits = 0
	_pending.append([seq, mv, bits])
	if _pending.size() > MAX_PENDING:
		_pending.pop_front()
	if sink.is_valid():
		sink.call(Protocol.encode_input(seq, mv, bits))
	_step_n += 1
	if _env.is_empty() or _step_n % 5 == 0:
		_refresh_env(o)
	_predict(o, mv)
	# timers the server only reports with the next snapshot
	if o.div_cd > 0.0:
		o.div_cd = maxf(o.div_cd - STEP, 0.0)
	if o.repro_cd > 0.0:
		o.repro_cd = maxf(o.repro_cd - STEP, 0.0)
	for k in o.cooldowns.keys():
		o.cooldowns[k] = float(o.cooldowns[k]) - STEP
		if float(o.cooldowns[k]) <= 0.0:
			o.cooldowns.erase(k)


func _refresh_env(o: Organism) -> void:
	_env = sim.map.sample(o.pos, sim.time + (_clock - _snap_clock), sim.eco.zones)


func _predict(o: Organism, mv: Vector2) -> void:
	if o.attach_to >= 0 or _env.is_empty():
		return
	Sim.integrate_motion(o, mv, Sim.speed_of(o, _env), _env["cur"], STEP, sim.size)


func set_input(move: Vector2, abilities: int) -> void:
	_move = move.limit_length(1.0) if is_finite(move.x) and is_finite(move.y) else Vector2.ZERO
	_bits |= abilities & 7


# ---------------------------------------------------------------- server data

## Applies one SNAPSHOT frame. Returns false when it was malformed (a resync was requested).
func on_snapshot(frame: PackedByteArray) -> bool:
	var h: Dictionary = Protocol.decode_snapshot(frame)
	if not bool(h["ok"]):
		_bad()
		return false
	var prev: Organism = mirror.me()
	var before: Vector2 = prev.pos if prev != null else Vector2.INF
	var ev: Variant = mirror.apply(h["blob"])
	if ev == null:
		_bad()
		return false
	_bad_run = 0
	snapshots += 1
	if (h["blob"] as PackedByteArray).size() > 9 and (h["blob"] as PackedByteArray)[9] == 1:
		keyframes += 1
	if snapshots > 1:
		_snap_interval = lerpf(_snap_interval, clampf(_clock - _snap_clock, 0.03, 0.5), 0.2)
	_snap_clock = _clock
	_events.append_array(ev)
	recorder.add_frame(h["blob"], ev, mirror.me(), sim)
	last_ack = int(h["ack"])
	spectate_id = int(h["spectate"])
	var hs: int = mirror.mode_state.hash()
	if hs != _ms_hash:
		_ms_hash = hs
		_ms_at = _clock
	var o: Organism = mirror.me()
	if o != null and (int(h["flags"]) & Protocol.FLAG_ALIVE) != 0:
		var visual_before: Vector2 = before + _err if before != Vector2.INF else Vector2.INF
		o.pos = h["pos"]
		o.vel = h["vel"]
		o.push = h["push"]
		while not _pending.is_empty() and _seq_le(int(_pending[0][0]), last_ack):
			_pending.pop_front()
		_refresh_env(o)
		for inp in _pending:
			_predict(o, inp[1])
		if visual_before != Vector2.INF:
			_err = visual_before - o.pos
			if _err.length() > SNAP_ERR:
				_err = Vector2.ZERO
	else:
		_pending.clear()
		_err = Vector2.ZERO
	return true


static func _seq_le(a: int, b: int) -> bool:
	return ((b - a) & 0xFFFFFFFF) < 0x80000000


func _bad() -> void:
	bad_snapshots += 1
	_bad_run += 1
	if sink.is_valid():
		sink.call(PackedByteArray([Protocol.RESYNC]))
	if _bad_run >= 5:
		error = "Lost sync with the server"
		if on_fatal.is_valid():
			on_fatal.call("sync")


# ---------------------------------------------------------------- Session interface

func _act(d: Dictionary) -> String:
	if me() == null:
		return "no organism"
	if sink.is_valid():
		sink.call(Protocol.encode_json(Protocol.ACTION, d))
	return ""


func evolve(mutation: String) -> String:
	return _act({"a": "evolve", "m": mutation})


func divide(type: String, slot: Vector2i, auto: bool) -> String:
	return _act({"a": "divide", "type": type, "q": slot.x, "r": slot.y, "auto": auto})


func edit(op: String, slot: Vector2i, type: String) -> String:
	return _act({"a": "edit", "op": op, "q": slot.x, "r": slot.y, "type": type})


func loadout(abilities: Array) -> String:
	return _act({"a": "loadout", "ids": abilities})


func reproduce() -> String:
	return _act({"a": "reproduce"})


func bond(target: int) -> String:
	return _act({"a": "bond", "target": target})


func unbond() -> String:
	return _act({"a": "unbond"})


func transfer(target: int, res: String, amount: float) -> String:
	return _act({"a": "transfer", "target": target, "res": res, "amount": amount})


func spectate_next(dir: int = 1) -> void:
	if sink.is_valid():
		sink.call(Protocol.encode_json(Protocol.ACTION, {"a": "spectate", "dir": clampi(dir, -1, 1)}))


func mode_state() -> Dictionary:
	var ms: Dictionary = mirror.mode_state.duplicate()
	var el: float = _clock - _ms_at
	for k in ["time_left", "next_collapse"]:
		if ms.has(k) and float(ms[k]) >= 0.0:
			ms[k] = maxf(float(ms[k]) - el, 0.0)
	return ms


func leaderboard() -> Array:
	return mirror.leaderboard


func is_finished() -> bool:
	return _finished


func results() -> Dictionary:
	return _results


func view_pos(o: Organism) -> Vector2:
	if o == mirror.me():
		return o.pos + _err
	return o.ppos.lerp(o.pos, alpha)


func view_rot(o: Organism) -> float:
	if o == mirror.me():
		return o.rot
	return lerp_angle(o.prot, o.rot, alpha)


func status() -> Dictionary:
	var s: Dictionary = status_cb.call() if status_cb.is_valid() else {"connected": false, "ping_ms": 0}
	s["label"] = label if bool(s.get("connected", false)) else "Reconnecting"
	return s


func can_pause() -> bool:
	return false
