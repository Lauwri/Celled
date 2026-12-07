class_name MatchRoom
extends RefCounted
## One running match on the server: its own Sim + GameMode, the connected players, per-client
## snapshot streaming with backpressure, and the director replay recording.

const SNAPSHOT_EVERY: int = 3            # ticks between snapshots per client (10 Hz)
const KEYFRAME_EVERY: int = 50           # snapshots between forced keyframes (client side replays)
const EVENT_LOG_MAX: int = 1200

var id: int = 0
var kind: String = "deathmatch"
var cfg: ServerConfig
var sim: Sim
var mode: GameMode
var clients: Dictionary = {}             # slot -> ServerClient (null while the player is away)
var names: Dictionary = {}               # slot -> display name
var account_ids: Dictionary = {}         # slot -> account id (never sent out)
var away_since: Dictionary = {}          # slot -> server time
var released: Dictionary = {}            # slot -> true once the slot will not come back
var now: float = 0.0
var finished: bool = false
var abandoned: bool = false
var recorder := ReplayRecorder.new()
var events_log: Array = []
var ev_base: int = 0
var step_usec: int = 0
var snap_usec: int = 0
var steps: int = 0
var snaps: int = 0
var _state_tick: int = -1
var _state: Dictionary = {}
var _lb: Array = []
var _rec_frames: int = 0
var _leader: int = -1


static func create(p_id: int, p_kind: String, members: Array, p_cfg: ServerConfig, p_now: float) -> MatchRoom:
	var r := MatchRoom.new()
	r.id = p_id
	r.kind = p_kind
	r.cfg = p_cfg
	r.now = p_now
	var seed_v: int = p_cfg.seed if p_cfg.seed >= 0 else int(Crypto.new().generate_random_bytes(4).decode_u32(0) & 0x7FFFFFFF)
	r.sim = Sim.new()
	r.sim.setup(p_kind, seed_v, p_cfg.sim_opts.duplicate())
	r.mode = GameMode.create(p_kind, r.sim, p_cfg.mode_opts.get(p_kind, {}).duplicate())
	for i in members.size():
		var c: ServerClient = members[i]
		var o: Organism = r.mode.add_player(i, c.display_name, null)
		if c.hue >= 0.0:
			o.genome.hue = c.hue
		r.names[i] = c.display_name
		r.account_ids[i] = String(c.account.get("id", ""))
	if r.mode is DeathmatchMode:
		(r.mode as DeathmatchMode).begin()
	elif r.mode is CoopMode:
		(r.mode as CoopMode).begin()
	for o in r.sim.list:
		o.ppos = o.pos
		o.prot = o.rot
	r.mode._update_viewers()
	r._lb = r.mode.leaderboard().slice(0, 12)
	r.recorder.begin(r.sim, p_kind, -1)
	for i in members.size():
		r.attach(members[i], i, false)
	return r


func humans_attached() -> int:
	var n: int = 0
	for s in clients:
		if clients[s] != null:
			n += 1
	return n


func slot_of_account(aid: String) -> int:
	for s in account_ids:
		if account_ids[s] == aid and not released.has(s):
			return s
	return -1


## Gives a client control of a slot (match start, or reconnect with a keyframe).
func attach(c: ServerClient, slot: int, resume: bool) -> void:
	clients[slot] = c
	away_since.erase(slot)
	c.room = self
	c.slot = slot
	c.lobby = null
	c.viewer = Snapshot.Viewer.new()
	c.viewer.reset = true
	c.phase = slot % SNAPSHOT_EVERY
	c.ev_cursor = ev_base + events_log.size()
	c.inputs.clear()
	c.ack_seq = 0
	c.last_move = Vector2.ZERO
	c.bw_tokens = cfg.bandwidth_bps
	c.congested_since = -1.0
	c.spectate_id = -1
	if resume:
		mode.set_connected(slot, true)
	c.send_json(Protocol.MATCH_START, {"mode": kind, "sim_mode": sim.mode, "seed": sim.seed, "size": sim.size, "slot": slot,
		"tick_rate": int(Content.balance["tick_rate"]), "snapshot_rate": int(Content.balance["tick_rate"]) / SNAPSHOT_EVERY, "resume": resume})


## `leave` = the player quit for good; otherwise the connection dropped and the slot is held.
func detach(c: ServerClient, leave: bool) -> void:
	var slot: int = c.slot
	if slot >= 0 and clients.get(slot) == c:
		clients[slot] = null
		mode.set_connected(slot, false)
		if leave:
			released[slot] = true
		else:
			away_since[slot] = now
	c.room = null
	c.slot = -1


func input(c: ServerClient, seq: int, move: Vector2, bits: int) -> void:
	c.inputs.append([seq, move, bits])
	if c.inputs.size() > 16:
		c.inputs.pop_front()


func _consume_inputs() -> void:
	for slot in clients:
		var c: ServerClient = clients[slot]
		if c == null:
			continue
		var o: Organism = mode.org_of(slot)
		if o == null or not o.alive:
			c.inputs.clear()
			continue
		while c.inputs.size() > 4:
			var skipped: Array = c.inputs.pop_front()
			c.ack_seq = int(skipped[0])
			c.last_move = skipped[1]
		var bits: int = 0
		if not c.inputs.is_empty():
			var inp: Array = c.inputs.pop_front()
			c.ack_seq = int(inp[0])
			c.last_move = inp[1]
			bits = int(inp[2])
		sim.set_input(o.id, c.last_move, bits)


func step(p_now: float) -> void:
	now = p_now
	var t0: int = Time.get_ticks_usec()
	_consume_inputs()
	sim.step()
	mode.step()
	var ev: Array = sim.drain_events()
	events_log.append_array(ev)
	if events_log.size() > EVENT_LOG_MAX:
		var cut: int = events_log.size() - EVENT_LOG_MAX
		events_log = events_log.slice(cut)
		ev_base += cut
	if sim.tick % 30 == 0:
		_housekeeping()
	_record(ev)
	finished = mode.finished
	var t1: int = Time.get_ticks_usec()
	step_usec += t1 - t0
	steps += 1
	for slot in clients:
		var c: ServerClient = clients[slot]
		if c != null and c.is_open():
			c.bw_tokens = minf(cfg.bandwidth_bps * 2.0, c.bw_tokens + cfg.bandwidth_bps * sim.dt)
			if finished or (sim.tick + c.phase) % SNAPSHOT_EVERY == 0:
				send_snapshot(c, finished)
	snap_usec += Time.get_ticks_usec() - t1
	snaps += 1


func _housekeeping() -> void:
	_lb = mode.leaderboard().slice(0, 12)
	for slot in away_since.keys():
		var o: Organism = mode.org_of(slot)
		if o != null and o.brain == null:
			mode.set_connected(slot, false)
		if now - float(away_since[slot]) > cfg.reconnect_grace:
			away_since.erase(slot)
			released[slot] = true
	# nobody left who could come back: the match is abandoned
	if humans_attached() == 0 and away_since.is_empty():
		abandoned = true
	# the director camera follows the current leader
	_leader = -1
	for row in _lb:
		if bool(row["alive"]):
			_leader = int(mode.players[int(row["slot"])]["org"])
			break


func _record(ev: Array) -> void:
	var st: Dictionary = {}
	if sim.tick % ReplayRecorder.RATE == 0:
		st = mode.state()
		if _rec_frames % 30 == 0:
			st["lb"] = _lb
		_rec_frames += 1
	recorder.capture_raw(sim, sim.orgs.get(_leader), st, ev)


func _public_state() -> Dictionary:
	if _state_tick != sim.tick:
		_state_tick = sim.tick
		_state = mode.state()
	return _state


func events_since(cursor: int) -> Array:
	return events_log.slice(maxi(cursor - ev_base, 0))


func _own_org(slot: int) -> Organism:
	var o: Organism = mode.org_of(slot)
	return o if o != null and o.alive else null


## Encodes and sends one snapshot. Returns false when it was skipped (backpressure) or failed.
func send_snapshot(c: ServerClient, force: bool = false) -> bool:
	var p: NetPeer = c.peer
	if not force:
		if p.buffered() > cfg.snapshot_buffer_limit:
			c.snaps_skipped += 1
			if c.congested_since < 0.0:
				c.congested_since = now
			return false
		c.congested_since = -1.0
		if c.bw_tokens <= 0.0:
			c.snaps_skipped += 1
			return false
	var slot: int = c.slot
	var me: Organism = _own_org(slot)
	var center := Vector2(sim.size * 0.5, sim.size * 0.5)
	var spec: int = -1
	if me != null:
		center = me.pos
		(mode.players[slot] as Dictionary)["spectate"] = -1
	else:
		var rec: Dictionary = mode.players[slot]
		var t: Organism = sim.orgs.get(int(rec["spectate"]))
		if t == null or not t.alive:
			pick_spectate(slot, 1)
			t = sim.orgs.get(int(rec["spectate"]))
		if t != null and t.alive:
			center = t.pos
			spec = t.id
	if c.snaps_sent > 0 and c.snaps_sent % KEYFRAME_EVERY == 0:
		c.viewer.reset = true
	var ms: Dictionary = _public_state().duplicate()
	if (c.viewer.count + 1) % 10 == 1:
		ms["lb"] = _lb
	var blob: PackedByteArray = Snapshot.encode(sim, c.viewer, center, Content.b("interest_radius"), me, ms, events_since(c.ev_cursor), slot)
	var motion: Array = [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]
	var flags: int = 0
	if me != null:
		motion = [me.pos, me.vel, me.push]
		flags |= Protocol.FLAG_ALIVE
	elif spec >= 0:
		flags |= Protocol.FLAG_SPECTATING
	var frame: PackedByteArray = Protocol.encode_snapshot(c.ack_seq, motion, flags, spec, blob)
	if frame.size() > Protocol.MAX_SERVER_FRAME:
		c.viewer.reset = true
		return false
	if not p.send(frame):
		c.viewer.reset = true   # the client did not get it: the baseline is no longer valid
		return false
	c.ev_cursor = ev_base + events_log.size()
	c.bytes_sent += frame.size()
	c.bw_tokens -= frame.size()
	c.snaps_sent += 1
	return true


func pick_spectate(slot: int, dir: int) -> void:
	var rec: Dictionary = mode.players.get(slot, {})
	if rec.is_empty() or _own_org(slot) != null:
		return
	var cands: Array = []
	for o in sim.list:
		if o.alive and not o.is_boss and (o.owner >= 0 or (o.brain is Brain and (o.brain as Brain).is_bot)):
			cands.append(o.id)
	if cands.is_empty():
		rec["spectate"] = -1
		return
	cands.sort()
	var i: int = cands.find(int(rec["spectate"]))
	rec["spectate"] = cands[posmod(i + dir, cands.size())] if i >= 0 else cands[0 if dir >= 0 else cands.size() - 1]


## Public results for MATCH_END (no per-organism histories: those would blow the frame size).
func results_public() -> Dictionary:
	var r: Dictionary = mode.results()
	for row in r["rows"]:
		row.erase("history")
	return r


func run_for(slot: int) -> Dictionary:
	var run: Dictionary = mode.run_summary(slot)
	var h: Array = run.get("history", [])
	if h.size() > 150:
		run["history"] = h.slice(h.size() - 150)
	return run
