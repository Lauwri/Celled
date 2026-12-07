class_name Session
extends RefCounted
## What the presentation layer plays against. Three implementations share this interface:
## LocalSession (offline authoritative sim), NetSession (server-driven mirror + prediction) and
## ReplaySession (recorded snapshots). `sim` always holds renderable organisms/food/viruses.

var sim: Sim
var kind: String = "local"          # local | net | replay
var mode_kind: String = "solo"
var my_slot: int = 0
var alpha: float = 1.0              # interpolation factor between Organism.ppos/prot and pos/rot
var paused: bool = false
var error: String = ""              # fatal problem (connection lost, ...) for the UI to surface
var spectate_id: int = -1
var _events: Array = []


## The organism this player controls right now (null when dead / spectating).
func me() -> Organism:
	return null


## The organism the camera should follow.
func focus() -> Organism:
	var o: Organism = me()
	if o != null:
		return o
	if spectate_id >= 0 and sim != null:
		var s: Organism = sim.orgs.get(spectate_id)
		if s != null and s.alive:
			return s
	return null


func update(_delta: float) -> void:
	pass


func set_input(_move: Vector2, _abilities: int) -> void:
	pass


# Requests return "" on success/accepted or a human-readable reason. Network sessions validate on
# the server and deliver rejections later as {"k": "notice", "text": ...} events.
func evolve(_mutation: String) -> String:
	return "unavailable"


func divide(_type: String, _slot: Vector2i, _auto: bool) -> String:
	return "unavailable"


func edit(_op: String, _slot: Vector2i, _type: String) -> String:
	return "unavailable"


func loadout(_abilities: Array) -> String:
	return "unavailable"


func reproduce() -> String:
	return "unavailable"


func bond(_target: int) -> String:
	return "unavailable"


func unbond() -> String:
	return "unavailable"


func transfer(_target: int, _res: String, _amount: float) -> String:
	return "unavailable"


func mode_state() -> Dictionary:
	return {}


func leaderboard() -> Array:
	return []


func is_finished() -> bool:
	return false


func results() -> Dictionary:
	return {}


## Presentation events since the last call (see Sim.emit kinds).
func take_events() -> Array:
	var e: Array = _events
	_events = []
	return e


## Cycle the spectated organism among living player/bot organisms.
func spectate_next(dir: int = 1) -> void:
	if sim == null:
		return
	var cands: Array = []
	for o in sim.list:
		if o.alive and (o.owner >= 0 or o.is_boss or (o.brain is Brain and (o.brain as Brain).is_bot)):
			cands.append(o.id)
	if cands.is_empty():
		for o in sim.list:
			if o.alive:
				cands.append(o.id)
	if cands.is_empty():
		spectate_id = -1
		return
	cands.sort()
	var i: int = cands.find(spectate_id)
	spectate_id = cands[posmod(i + dir, cands.size())]


func view_pos(o: Organism) -> Vector2:
	return o.ppos.lerp(o.pos, alpha)


func view_rot(o: Organism) -> float:
	return lerp_angle(o.prot, o.rot, alpha)


## {connected: bool, ping_ms: int, label: String}
func status() -> Dictionary:
	return {"connected": true, "ping_ms": 0, "label": "Offline"}


func can_pause() -> bool:
	return false


func close() -> void:
	pass
