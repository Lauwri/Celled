extends Node
## Scriptable stand-in for NetClient (see "Multiplayer / Client" in docs/ARCHITECTURE.md): the same
## properties, signals and methods, with no sockets. Tests assign it to `app.net`.
##
## Behaviour switches: `connect_behavior` ("online" | "fail" | "hang"), `join_behavior` ("ok" | "reject"),
## `replays` (id -> bytes served by request_replay). Every call is appended to `calls`.

signal state_changed(state: String)
signal lobby_updated(lobby: Dictionary)
signal lobby_list(lobbies: Array)
signal match_started(session)
signal match_ended(results: Dictionary)
signal notice(text: String, tone: String)
signal leaderboard_received(board: String, rows: Array)
signal replay_received(id: String, bytes: PackedByteArray)
signal account_changed(account: Dictionary)

var app: Node = null
var state: String = "offline"
var last_error: String = ""
var ping_ms: int = 0
var secure: bool = true
var account: Dictionary = {"name": "Guest", "guest": true}
var lobby: Dictionary = {}
var session: Object = null

var connect_behavior: String = "online"
var join_behavior: String = "ok"
var replays: Dictionary = {}
var calls: Array = []
var lobbies_to_list: Array = []


func _log(what: String, arg: Variant = null) -> void:
	calls.append([what, arg])


func called(what: String) -> Array:
	return calls.filter(func(c: Array) -> bool: return c[0] == what)


func set_state(s: String, err: String = "") -> void:
	state = s
	last_error = err
	state_changed.emit(s)


func make_lobby(code: String, mode: String = "deathmatch", players: int = 1, host: bool = true) -> Dictionary:
	var list: Array = []
	for i in players:
		list.append({"slot": i, "name": "Player %d" % (i + 1), "ready": i > 0, "host": i == 0, "you": (i == 0) == host})
	return {"code": code, "mode": mode, "private": true, "state": "waiting", "countdown": 0.0, "max_players": 6, "min_players": 2, "players": list}


func push_lobby(l: Dictionary) -> void:
	lobby = l
	lobby_updated.emit(l)


func connect_to(url: String = "") -> void:
	_log("connect_to", url)
	match connect_behavior:
		"online":
			set_state("connecting")
			set_state("online")
		"fail":
			set_state("connecting")
			set_state("failed", "Connection refused")
		_:
			set_state("connecting")


func disconnect_from() -> void:
	_log("disconnect_from")
	set_state("offline")


func quick_match(mode: String) -> void:
	_log("quick_match", mode)
	if state != "online":
		notice.emit("Not connected", "bad")
		return
	push_lobby(make_lobby("QUICK1", mode, 2, false))


func create_lobby(mode: String, is_private: bool) -> void:
	_log("create_lobby", [mode, is_private])
	if state != "online":
		notice.emit("Not connected", "bad")
		return
	push_lobby(make_lobby("ABC234", mode, 1, true))


func join_lobby(code: String) -> void:
	_log("join_lobby", code)
	if state != "online":
		notice.emit("Not connected", "bad")
		return
	if join_behavior == "reject":
		notice.emit("Lobby not found", "bad")
		return
	push_lobby(make_lobby(code, "deathmatch", 2, false))


func leave_lobby() -> void:
	_log("leave_lobby")
	push_lobby({})


func set_ready(ready: bool) -> void:
	_log("set_ready", ready)
	if lobby.is_empty():
		return
	var l: Dictionary = lobby.duplicate(true)
	for p in l["players"]:
		if bool(p["you"]):
			p["ready"] = ready
	push_lobby(l)


func start_lobby() -> void:
	_log("start_lobby")


func request_lobbies(mode: String) -> void:
	_log("request_lobbies", mode)
	lobby_list.emit(lobbies_to_list)


func request_leaderboard(board: String) -> void:
	_log("request_leaderboard", board)


func request_replay(id: String) -> void:
	_log("request_replay", id)
	replay_received.emit(id, replays.get(id, PackedByteArray()))


func login(name: String, password: String) -> void:
	_log("login", [name, password.length()])
	account = {"name": name, "guest": false}
	account_changed.emit(account)


func register(name: String, password: String) -> void:
	_log("register", [name, password.length()])
	account = {"name": name, "guest": false}
	account_changed.emit(account)


func logout() -> void:
	_log("logout")
	account = {"name": "Guest", "guest": true}
	account_changed.emit(account)


func leave_match() -> void:
	_log("leave_match")
