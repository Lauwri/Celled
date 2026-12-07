class_name Lobby
extends RefCounted
## A waiting room that becomes a match. Public lobbies are listed and used by quick match.

var code: String = ""
var kind: String = "deathmatch"
var is_private: bool = false
var host: ServerClient = null
var members: Array[ServerClient] = []
var ready: Dictionary = {}          # client id -> bool
var state: String = "waiting"       # waiting | countdown | playing
var countdown: float = 0.0
var min_players: int = 1
var max_players: int = 20
var dirty: bool = true
var _last_push: float = -100.0
var _busy_notified: bool = false


static func create(p_code: String, p_kind: String, p_private: bool) -> Lobby:
	var l := Lobby.new()
	l.code = p_code
	l.kind = p_kind
	l.is_private = p_private
	if p_kind == "coop":
		l.max_players = 4
		l.min_players = 1 if p_private else 2
	else:
		l.max_players = 20
		l.min_players = 1
	return l


func is_full() -> bool:
	return members.size() >= max_players


func add(c: ServerClient) -> void:
	members.append(c)
	ready[c.id] = false
	if host == null:
		host = c
	c.lobby = self
	dirty = true


func remove(c: ServerClient) -> void:
	members.erase(c)
	ready.erase(c.id)
	if c.lobby == self:
		c.lobby = null
	if host == c:
		host = members[0] if not members.is_empty() else null
	dirty = true


func all_ready() -> bool:
	# a public lobby needs at least two players to start early: a lone player waits for company until the countdown ends
	if members.size() < (min_players if is_private else maxi(min_players, 2)):
		return false
	for m in members:
		if not bool(ready.get(m.id, false)):
			return false
	return true


func public_info() -> Dictionary:
	return {"code": code, "mode": kind, "players": members.size(), "max_players": max_players}


## Lobby dictionary as one member sees it (the shape documented in ARCHITECTURE.md).
func view_for(c: ServerClient) -> Dictionary:
	var ps: Array = []
	for i in members.size():
		var m: ServerClient = members[i]
		ps.append({"slot": i, "name": m.display_name, "ready": bool(ready.get(m.id, false)), "host": m == host, "you": m == c})
	return {"code": code, "mode": kind, "private": is_private, "state": state, "countdown": snappedf(maxf(countdown, 0.0), 0.1),
		"max_players": max_players, "min_players": min_players, "players": ps}


func push(now: float, force: bool = false) -> void:
	if not (dirty or force or (state == "countdown" and now - _last_push >= 1.0)):
		return
	dirty = false
	_last_push = now
	for m in members:
		m.send_json(Protocol.LOBBY, view_for(m))
