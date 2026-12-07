class_name ReplayRecorder
extends RefCounted
## Records what one viewpoint saw as a stream of binary snapshots (the same codec the network uses),
## with periodic keyframes for seeking and automatically detected highlights.
## Replays only contain public match data: display names, organisms and events. No account data.

const MAGIC: String = "ORPL"
const FORMAT: int = 1
const RATE: int = 3              # simulation ticks per recorded frame (10 Hz)
const KEY_EVERY: int = 50        # frames between keyframes (5 s)
const MAX_FRAMES: int = 6000     # rolling window: the last 10 minutes
const RADIUS: float = 1000.0
const MAX_BYTES: int = 48 * 1024 * 1024

var header: Dictionary = {}
var frames: Array[PackedByteArray] = []
var highlights: Array = []       # {t, kind, text, score}
var _danger_t: float = -1.0
var _danger_id: int = -1
var viewer := Snapshot.Viewer.new()
var slot: int = 0
var _ev: Array = []
var _center: Vector2 = Vector2.ZERO
var _n: int = 0
var _last_hl: Dictionary = {}


func begin(sim: Sim, mode_kind: String, p_slot: int = 0) -> void:
	slot = p_slot
	header = {"format": FORMAT, "codec": Snapshot.VERSION, "mode": mode_kind, "sim_mode": sim.mode, "seed": sim.seed, "size": sim.size,
		"difficulty": sim.difficulty, "started": int(Time.get_unix_time_from_system()), "t0": sim.time}
	_center = Vector2(sim.size * 0.5, sim.size * 0.5)


func capture(sim: Sim, focus: Organism, mode: GameMode, events: Array) -> void:
	var st: Dictionary = {}
	var due: bool = (sim.tick % RATE) == 0
	if due:
		st = mode.state()
		if _n % 30 == 0:
			st["lb"] = mode.leaderboard().slice(0, 12)
	capture_raw(sim, focus, st, events)


## Lower-level entry used by the server (it has no single local player).
func capture_raw(sim: Sim, focus: Organism, mode_state: Dictionary, events: Array) -> void:
	for e in events:
		_note(e, focus, sim)
		_ev.append(e)
	if sim.tick % RATE != 0:
		return
	_track_escape(focus, sim.time)
	if focus != null:
		_center = focus.pos
	if _n % KEY_EVERY == 0:
		viewer.reset = true
	frames.append(Snapshot.encode(sim, viewer, _center, RADIUS, focus, mode_state, _ev, slot))
	_ev = []
	_n += 1
	_trim()


## Client side of an online match: frames arrive already encoded by the server (which inserts a
## keyframe every few seconds), so recording is just keeping them.
func begin_remote(mode_kind: String, sim_mode: String, seed_v: int, size: float, p_slot: int) -> void:
	slot = p_slot
	header = {"format": FORMAT, "codec": Snapshot.VERSION, "mode": mode_kind, "sim_mode": sim_mode, "seed": seed_v, "size": size,
		"difficulty": "normal", "started": int(Time.get_unix_time_from_system()), "t0": 0.0}


func add_frame(bytes: PackedByteArray, events: Array, focus: Organism, sim: Sim) -> void:
	if frames.is_empty() and not is_key(bytes):
		return
	for e in events:
		_note(e, focus, sim)
	_track_escape(focus, sim.time)
	frames.append(bytes)
	_trim()


func _trim() -> void:
	if frames.size() <= MAX_FRAMES:
		return
	# drop from the front up to the next keyframe so the stream still starts on one
	var cut: int = 1
	while cut < frames.size() - 2 and not is_key(frames[cut]):
		cut += 1
	frames = frames.slice(cut)
	while not highlights.is_empty() and float(highlights[0]["t"]) < frame_time(frames[0]):
		highlights.pop_front()


static func frame_time(frame: PackedByteArray) -> float:
	return frame.decode_float(5) if frame.size() >= 9 else 0.0


static func is_key(frame: PackedByteArray) -> bool:
	return frame.size() >= 10 and frame[9] == 1


func _hl(t: float, kind: String, text: String, score: float) -> void:
	# keep the list short and avoid spamming the same kind of moment
	if _last_hl.has(kind) and t - float(_last_hl[kind]) < 6.0:
		return
	_last_hl[kind] = t
	highlights.append({"t": t, "kind": kind, "text": text.left(60), "score": score})
	if highlights.size() > 40:
		var worst: int = 0
		for i in highlights.size():
			if float(highlights[i]["score"]) < float(highlights[worst]["score"]):
				worst = i
		highlights.remove_at(worst)


func _note(e: Dictionary, focus: Organism, sim: Sim) -> void:
	var fid: int = focus.id if focus != null else -2
	var t: float = sim.time
	match String(e.get("k", "")):
		"die":
			if int(e.get("by", -1)) == fid and (int(e.get("owner", -1)) >= 0 or str(e.get("boss", "")) not in ["", "false"] or int(e.get("cells", 1)) >= 4):
				_hl(t, "kill", "Consumed %s" % String(e.get("name", "a rival")), 3.0 + float(e.get("cells", 1)) * 0.3)
			elif int(e.get("id", -1)) == fid:
				_hl(t, "death", "Lineage lost", 2.0)
		"stage":
			if int(e.get("id", -1)) == fid:
				_hl(t, "stage", "Reached stage %d" % int(e.get("stage", 1)), 5.0)
		"mutate":
			if int(e.get("id", -1)) == fid and String(e.get("rarity", "")) in ["rare", "apex", "viral"]:
				_hl(t, "mutation", "Evolved %s" % String(Content.mutations.get(e.get("m", ""), {}).get("name", "a mutation")), 2.5)
		"boss_spawn":
			_hl(t, "boss", "%s appeared" % String(e.get("name", "A boss")), 4.0)
		"boss_down":
			_hl(t, "boss_down", "Boss defeated", 8.0)
		"eliminated":
			if int(e.get("slot", -1)) == slot:
				_hl(t, "eliminated", "Eliminated", 3.0)
		"match_end":
			_hl(t, "end", "Match over", 6.0)
		"recover":
			if int(e.get("id", -1)) == fid:
				_hl(t, "recover", "Fought off an infection", 1.5)
		"objective":
			_hl(t, "objective", String(e.get("text", "Objective complete")), 2.0)
		"bond":
			if int(e.get("id", -1)) == fid or int(e.get("other", -1)) == fid:
				_hl(t, "bond", "Formed a colony", 4.0)


## A narrow escape: the focus organism dropped below a quarter of its health and recovered past 60% without dying.
func _track_escape(focus: Organism, t: float) -> void:
	if focus == null or not focus.alive or focus.id != _danger_id:
		_danger_t = -1.0
		_danger_id = focus.id if focus != null and focus.alive else -1
		return
	if focus.hp_cache < 0.25:
		_danger_t = t
	elif _danger_t >= 0.0 and focus.hp_cache > 0.6:
		if t - _danger_t < 45.0:
			_hl(t, "escape", "Narrow escape", 4.5)
		_danger_t = -1.0


func duration() -> float:
	if frames.size() < 2:
		return 0.0
	return frame_time(frames[frames.size() - 1]) - frame_time(frames[0])


## Serialises the recording. `meta` may add public result data (player name, placement, score...).
func to_bytes(meta: Dictionary = {}) -> PackedByteArray:
	var h: Dictionary = header.duplicate()
	for k in meta:
		h[k] = meta[k]
	h["duration"] = duration()
	h["highlights"] = highlights
	h["frames"] = frames.size()
	var body := StreamPeerBuffer.new()
	body.put_var(h)
	body.put_u32(frames.size())
	for f in frames:
		body.put_u32(f.size())
		body.put_data(f)
	var raw: PackedByteArray = body.data_array
	var out := StreamPeerBuffer.new()
	out.put_data(MAGIC.to_ascii_buffer())
	out.put_u8(FORMAT)
	out.put_u32(raw.size())
	out.put_data(raw.compress(FileAccess.COMPRESSION_ZSTD))
	return out.data_array


## Parses and validates a replay file. Returns {ok, header, frames, error}.
static func from_bytes(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() < 16 or bytes.size() > MAX_BYTES:
		return {"ok": false, "error": "Not a replay file"}
	if bytes.slice(0, 4).get_string_from_ascii() != MAGIC:
		return {"ok": false, "error": "Not a replay file"}
	if bytes[4] != FORMAT:
		return {"ok": false, "error": "This replay was made by a different version of the game"}
	var raw_size: int = bytes.decode_u32(5)
	if raw_size <= 0 or raw_size > MAX_BYTES:
		return {"ok": false, "error": "Replay is damaged"}
	var raw: PackedByteArray = bytes.slice(9).decompress(raw_size, FileAccess.COMPRESSION_ZSTD)
	if raw.size() != raw_size:
		return {"ok": false, "error": "Replay is damaged"}
	var b := StreamPeerBuffer.new()
	b.data_array = raw
	var h: Variant = b.get_var()
	if not (h is Dictionary) or int(h.get("codec", -1)) != Snapshot.VERSION:
		return {"ok": false, "error": "This replay was made by a different version of the game"}
	var size: float = float(h.get("size", 0.0))
	if size < 800.0 or size > 20000.0 or not (h.get("highlights", []) is Array):
		return {"ok": false, "error": "Replay is damaged"}
	var n: int = b.get_u32()
	if n < 2 or n > MAX_FRAMES + KEY_EVERY:
		return {"ok": false, "error": "Replay is damaged"}
	var out: Array[PackedByteArray] = []
	for _i in n:
		var len: int = b.get_u32()
		if len < 16 or len > 262144 or b.get_position() + len > raw.size():
			return {"ok": false, "error": "Replay is damaged"}
		var res: Array = b.get_data(len)
		out.append(res[1])
	if not is_key(out[0]):
		return {"ok": false, "error": "Replay is damaged"}
	return {"ok": true, "header": h, "frames": out, "error": ""}
