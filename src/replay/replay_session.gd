class_name ReplaySession
extends Session
## Plays a recorded snapshot stream back through the same presentation code as live play.

var mirror: Snapshot.Mirror
var header: Dictionary = {}
var frames: Array[PackedByteArray] = []
var times: PackedFloat32Array = PackedFloat32Array()
var highlights: Array = []
var t: float = 0.0               # playback position, seconds from the start of the recording
var length: float = 0.0
var speed: float = 1.0
var playing: bool = true
var _next: int = 0               # next frame to apply
var _t0: float = 0.0


## Returns a session, or null with `err[0]` set to a readable reason.
static func open(bytes: PackedByteArray, err: Array = []) -> ReplaySession:
	var r: Dictionary = ReplayRecorder.from_bytes(bytes)
	if not bool(r["ok"]):
		err.append(String(r["error"]))
		return null
	var s := ReplaySession.new()
	s.kind = "replay"
	s.header = r["header"]
	s.frames = r["frames"]
	s.mode_kind = String(s.header.get("mode", "solo"))
	for f in s.frames:
		s.times.append(ReplayRecorder.frame_time(f))
	s._t0 = s.times[0]
	s.length = maxf(s.times[s.times.size() - 1] - s._t0, 0.1)
	for h in s.header.get("highlights", []):
		if h is Dictionary and h.has("t"):
			s.highlights.append({"t": clampf(float(h["t"]) - s._t0, 0.0, s.length), "kind": String(h.get("kind", "")), "text": String(h.get("text", "")).left(60)})
	s.mirror = Snapshot.Mirror.new()
	var sim_mode: String = String(s.header.get("sim_mode", "solo"))
	if not Content.balance["worlds"].has(sim_mode):
		sim_mode = "solo"
	s.mirror.setup(sim_mode, int(s.header.get("seed", 0)), float(s.header["size"]))
	s.sim = s.mirror.sim
	if not s.seek(0.0):
		err.append("Replay is damaged")
		return null
	return s


func focus() -> Organism:
	var o: Organism = mirror.me()
	if o != null and spectate_id < 0:
		return o
	if spectate_id >= 0:
		var s: Organism = sim.orgs.get(spectate_id)
		if s != null and s.alive:
			return s
	return o


func _apply_next(keep_events: bool) -> bool:
	var ev: Variant = mirror.apply(frames[_next])
	_next += 1
	if ev == null:
		error = "Replay is damaged"
		playing = false
		return false
	if keep_events:
		_events.append_array(ev)
	return true


## Jumps to `to` seconds. Rebuilds the world from the nearest earlier keyframe.
func seek(to: float) -> bool:
	t = clampf(to, 0.0, length)
	var target: float = _t0 + t
	var k: int = 0
	for i in frames.size():
		if times[i] > target:
			break
		if ReplayRecorder.is_key(frames[i]):
			k = i
	_next = k
	_events = []
	while _next < frames.size() and (times[_next] <= target or _next == k):
		if not _apply_next(false):
			return false
	for o in sim.list:
		o.ppos = o.pos
		o.prot = o.rot
	alpha = 1.0
	return true


func update(delta: float) -> void:
	if error != "" or not playing or paused:
		return
	t = minf(t + delta * speed, length)
	var target: float = _t0 + t
	# the newest applied frame is _next-1; apply the following one once we pass the applied time
	while _next < frames.size() and times[_next - 1] <= target:
		if not _apply_next(true):
			return
	var a: float = times[maxi(_next - 2, 0)]
	var b: float = times[_next - 1]
	alpha = clampf((target - a) / maxf(b - a, 0.001), 0.0, 1.0) if _next < frames.size() or target < b else 1.0
	if t >= length:
		playing = false


func mode_state() -> Dictionary:
	return mirror.mode_state


func leaderboard() -> Array:
	return mirror.leaderboard


func is_finished() -> bool:
	return false


func can_pause() -> bool:
	return true


func status() -> Dictionary:
	return {"connected": true, "ping_ms": 0, "label": "Replay"}
