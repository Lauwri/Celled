class_name NetClient
extends Node
## Connection, account, lobby and match plumbing of the online client (node at `app.net`).
## Contract with the UI: docs/ARCHITECTURE.md ("Client"). Works without an App (bots, tests):
## then only `match_started` is emitted and `session` can be driven by the caller.

signal state_changed(state: String)
signal lobby_updated(lobby: Dictionary)
signal lobby_list(lobbies: Array)
signal match_started(session)
signal match_ended(results: Dictionary)
signal notice(text: String, tone: String)
signal leaderboard_received(board: String, rows: Array)
signal replay_received(id: String, bytes: PackedByteArray)
signal account_changed(account: Dictionary)

const TOKEN_FILE: String = "net/session.json"
const BACKOFF: Array = [1.0, 2.0, 4.0, 8.0, 15.0]
const GIVE_UP_AFTER: float = 60.0
const PING_EVERY: float = 2.0
const MAX_REPLAY_PARTS: int = 200

var app: Node = null
var state: String = "offline"
var last_error: String = ""
var ping_ms: int = 0
var secure: bool = false
var account: Dictionary = {"name": "", "guest": true}
var lobby: Dictionary = {}
var session: NetSession = null
var display_name: String = ""            # overrides the profile name (bots, tests)
var hue: float = -1.0
var peer_factory: Callable = Callable()  # func(url) -> NetPeer (tests inject in-memory peers)
var persist_tokens: bool = true
var tokens: Dictionary = {}              # server url -> session token (kept on disk when persist_tokens)
var last_replay_id: String = ""
var last_results: Dictionary = {}
var snapshots_received: int = 0
var url: String = ""
var content_override: String = ""       # tests: pretend to have different game data

var _peer: NetPeer = null
var _clock: float = 0.0
var _user_wanted: bool = false
var _hello_sent: bool = false
var _was_online: bool = false
var _attempt: int = 0
var _retry_at: float = -1.0
var _down_since: float = -1.0
var _next_ping: float = 0.0
var _connect_started: float = 0.0
var _kick_reason: String = ""
var _fatal: bool = false
var _replay_want: String = ""
var _replay_parts: Array = []
var _replay_bytes: int = 0
var _tokens_loaded: bool = false


func _process(delta: float) -> void:
	pump(delta)


# ---------------------------------------------------------------- public API

func connect_to(p_url: String = "") -> void:
	_load_tokens()
	url = p_url if p_url != "" else Platform.default_server_url()
	secure = url.begins_with("wss://") or Protocol.is_loopback(Protocol.url_host(url))
	_user_wanted = true
	_was_online = false
	_fatal = false
	_attempt = 0
	_down_since = -1.0
	last_error = ""
	_open()


func disconnect_from() -> void:
	_user_wanted = false
	_retry_at = -1.0
	_end_session()
	_close_peer()
	if not lobby.is_empty():
		lobby = {}
		lobby_updated.emit(lobby)
	_set_state("offline")


func quick_match(mode: String) -> void:
	if _need_online() and _need_mode(mode):
		_end_session()
		_send(Protocol.QUICK, {"mode": mode})


func create_lobby(mode: String, private: bool) -> void:
	if _need_online() and _need_mode(mode):
		_end_session()
		_send(Protocol.LOBBY_CREATE, {"mode": mode, "private": private})


func join_lobby(code: String) -> void:
	var c: String = code.strip_edges().to_upper()
	if not Protocol.valid_code(c):
		notice.emit("That is not a valid lobby code.", "bad")
		return
	if _need_online():
		_end_session()
		_send(Protocol.LOBBY_JOIN, {"code": c})


func leave_lobby() -> void:
	if state == "online":
		_send(Protocol.LOBBY_LEAVE, {})
	if not lobby.is_empty():
		lobby = {}
		lobby_updated.emit(lobby)


func set_ready(ready: bool) -> void:
	if _need_online():
		_send(Protocol.LOBBY_READY, {"ready": ready})


func start_lobby() -> void:
	if _need_online():
		_send(Protocol.LOBBY_START, {})


func request_lobbies(mode: String) -> void:
	if _need_online():
		_send(Protocol.LOBBY_LIST, {"mode": mode if Protocol.MODES.has(mode) else ""})


func request_leaderboard(board: String) -> void:
	if not Protocol.BOARDS.has(board):
		notice.emit("Unknown leaderboard.", "bad")
	elif _need_online():
		_send(Protocol.BOARD, {"board": board})


func request_replay(id: String) -> void:
	if not _need_online():
		return
	if not Protocol.valid_replay_id(id):
		replay_received.emit(id, PackedByteArray())
		return
	_replay_want = id
	_replay_parts = []
	_replay_bytes = 0
	_send(Protocol.REPLAY_GET, {"id": id})


func login(pname: String, password: String) -> void:
	if _credentials_ok(pname, password):
		_send(Protocol.LOGIN, {"name": pname, "password": password})


func register(pname: String, password: String) -> void:
	if _credentials_ok(pname, password):
		_send(Protocol.REGISTER, {"name": pname, "password": password})


func logout() -> void:
	if _need_online():
		_send(Protocol.LOGOUT, {})


func leave_match() -> void:
	if state == "online" and session != null and not session.is_finished():
		_send(Protocol.LEAVE_MATCH, {})
	_end_session()


## App came back to the foreground: do not wait for the back-off timer.
func on_foreground() -> void:
	if _user_wanted and (state == "reconnecting" or state == "failed"):
		_attempt = 0
		_down_since = -1.0
		_fatal = false
		_open()


## Automation hook (App.test_command): quick:deathmatch, create:coop, join:CODE, ready, start, connect:URL, leave, disconnect
func test_command(cmd: String, arg: String = "") -> void:
	match cmd:
		"connect":
			connect_to(arg)
		"quick":
			quick_match(arg if arg != "" else "deathmatch")
		"create":
			create_lobby(arg if arg != "" else "deathmatch", false)
		"private":
			create_lobby(arg if arg != "" else "deathmatch", true)
		"join":
			join_lobby(arg)
		"ready":
			set_ready(true)
		"start":
			start_lobby()
		"leave":
			leave_match()
		"disconnect":
			disconnect_from()
		"drop":
			# simulates a lost connection: the socket closes but the client still wants to be online, so it reconnects
			if _peer != null:
				_peer.close(4000, "test drop")


# ---------------------------------------------------------------- plumbing

func _need_online() -> bool:
	if state != "online":
		notice.emit("Not connected to the server.", "bad")
		return false
	return true


func _need_mode(mode: String) -> bool:
	if not Protocol.MODES.has(mode):
		notice.emit("Unknown game mode.", "bad")
		return false
	return true


func _credentials_ok(pname: String, password: String) -> bool:
	if not secure:
		notice.emit("Accounts need a secure connection (wss://).", "bad")
		return false
	if pname.strip_edges().length() < 3 or password.length() < Protocol.PASSWORD_MIN:
		notice.emit("Enter a name and a password of at least %d characters." % Protocol.PASSWORD_MIN, "bad")
		return false
	return _need_online()


func _set_state(s: String) -> void:
	if s != state:
		state = s
		state_changed.emit(s)


func _load_tokens() -> void:
	if _tokens_loaded or not persist_tokens:
		return
	_tokens_loaded = true
	var r: Dictionary = Store.load_json(TOKEN_FILE, 1)
	if r["ok"] and r["data"].get("tokens") is Dictionary:
		for k in r["data"]["tokens"]:
			if r["data"]["tokens"][k] is String and not tokens.has(k):
				tokens[k] = r["data"]["tokens"][k]


func _save_tokens() -> void:
	if persist_tokens:
		Store.save_json(TOKEN_FILE, {"tokens": tokens}, 1)


func _token_key() -> String:
	return url.trim_suffix("/")


func _open() -> void:
	_close_peer()
	_retry_at = -1.0
	var p: NetPeer = null
	if peer_factory.is_valid():
		p = peer_factory.call(url)
	else:
		p = NetTransport.connect_client(url)
	if p == null:
		_fail("Invalid server address.")
		return
	_peer = p
	_hello_sent = false
	_connect_started = _clock
	_set_state("reconnecting" if _was_online or _attempt > 0 else "connecting")


func _close_peer() -> void:
	if _peer != null:
		_peer.close(1000, "")
		_peer.poll()
		_peer = null


func _fail(reason: String) -> void:
	last_error = reason
	_fatal = true
	_retry_at = -1.0
	_close_peer()
	_set_state("failed")


func _schedule_retry() -> void:
	if _down_since < 0.0:
		_down_since = _clock
	if _clock - _down_since > GIVE_UP_AFTER:
		_fail("Could not reach the server.")
		return
	_retry_at = _clock + float(BACKOFF[mini(_attempt, BACKOFF.size() - 1)])
	_attempt += 1
	_set_state("reconnecting")


func _send(type: int, d: Dictionary) -> bool:
	if _peer == null or _peer.state != NetPeer.State.OPEN:
		return false
	var b: PackedByteArray = Protocol.encode_json(type, d)
	if b.size() > Protocol.MAX_CLIENT_FRAME:
		return false
	return _peer.send(b)


func _send_raw(b: PackedByteArray) -> bool:
	if state != "online" or _peer == null or _peer.state != NetPeer.State.OPEN:
		return false
	return _peer.send(b)


func _status() -> Dictionary:
	return {"connected": state == "online", "ping_ms": ping_ms}


func _end_session() -> void:
	if session != null:
		session.close()
		session = null


## Drives the connection. Called from _process; tests call it directly with a fixed step.
func pump(delta: float) -> void:
	_clock += delta
	if _peer != null:
		_peer.poll()
		if _peer.state == NetPeer.State.OPEN and not _hello_sent:
			_send_hello()
		var frames: Array[PackedByteArray] = _peer.recv()
		for f in frames:
			_on_frame(f)
			if _peer == null:
				break
		if _peer != null and _peer.state == NetPeer.State.CLOSED:
			_on_closed()
		elif _peer != null and state != "online" and _clock - _connect_started > 15.0:
			_peer.close(1000, "")
			_on_closed()
		elif _peer != null and state == "online" and _clock >= _next_ping:
			_next_ping = _clock + PING_EVERY
			_send(Protocol.PING, {"t": Time.get_ticks_msec()})
	elif _retry_at >= 0.0 and _clock >= _retry_at:
		_open()


func _send_hello() -> void:
	_hello_sent = true
	var nm: String = display_name if display_name != "" else Profile.public_name()
	var d: Dictionary = {"proto": Protocol.PROTOCOL_VERSION, "content": content_override if content_override != "" else Protocol.content_checksum(), "name": Settings._strip(nm, Protocol.NAME_MAX)}
	var tok: String = String(tokens.get(_token_key(), ""))
	if tok != "":
		d["token"] = tok
	if hue >= 0.0:
		d["hue"] = hue
	_send(Protocol.HELLO, d)


func _on_closed() -> void:
	var code: int = _peer.close_code
	_peer = null
	if not _user_wanted or _fatal:
		return
	if _kick_reason != "":
		var reason: String = _kick_reason
		_kick_reason = ""
		if code != 1001:
			_fail(reason)
			return
	_schedule_retry()


# ---------------------------------------------------------------- incoming

func _on_frame(bytes: PackedByteArray) -> void:
	if bytes.size() < 2 or bytes.size() > Protocol.MAX_SERVER_FRAME:
		return
	var t: int = bytes[0]
	match t:
		Protocol.SNAPSHOT:
			_on_snapshot(bytes)
		Protocol.REPLAY_CHUNK:
			_on_replay_chunk(bytes)
		_:
			var r: Dictionary = Protocol.decode_server_json(bytes)
			if bool(r["ok"]):
				_on_message(t, r["d"])


func _on_snapshot(bytes: PackedByteArray) -> void:
	if session == null:
		return
	if session.on_snapshot(bytes):
		snapshots_received += 1


func _s(d: Dictionary, k: String, default: String = "", max_len: int = 200) -> String:
	var v: Variant = d.get(k, default)
	return String(v).left(max_len) if v is String else default


func _on_message(t: int, d: Dictionary) -> void:
	match t:
		Protocol.WELCOME:
			_on_welcome(d)
		Protocol.ERROR:
			_fail(_s(d, "text", "The server refused the connection."))
		Protocol.KICK:
			_kick_reason = _s(d, "reason", "Disconnected by the server.")
		Protocol.ACCOUNT:
			_on_account(d)
		Protocol.NOTICE:
			var text: String = _s(d, "text")
			var tone: String = _s(d, "tone", "neutral", 10)
			if tone != "good" and tone != "bad":
				tone = "neutral"
			if _s(d, "ctx") == "action" and session != null:
				session.push_notice(text, tone)
			elif text != "":
				notice.emit(text, tone)
		Protocol.LOBBY:
			_on_lobby(d)
		Protocol.LOBBIES:
			_on_lobbies(d)
		Protocol.MATCH_START:
			_on_match_start(d)
		Protocol.MATCH_END:
			_on_match_end(d)
		Protocol.PONG:
			if d.get("t") is float or d.get("t") is int:
				var sample: int = clampi(Time.get_ticks_msec() - int(d["t"]), 0, 60000)
				ping_ms = sample if ping_ms == 0 else int(lerpf(float(ping_ms), float(sample), 0.5))
		Protocol.BOARD_DATA:
			_on_board(d)


func _on_welcome(d: Dictionary) -> void:
	var acc: Variant = d.get("account")
	if not (acc is Dictionary):
		_fail("Unexpected reply from the server.")
		return
	account = {"name": _s(acc, "name", "", 16), "guest": bool(acc.get("guest", true))}
	var tok: String = _s(d, "token", "", 64)
	if Protocol.valid_token_format(tok):
		tokens[_token_key()] = tok
		_save_tokens()
	var resume: bool = bool(d.get("resume", false))
	_was_online = true
	_attempt = 0
	_down_since = -1.0
	_next_ping = _clock
	_set_state("online")
	account_changed.emit(account)
	if not lobby.is_empty():
		lobby = {}
		lobby_updated.emit(lobby)
	if session != null and not resume and not session.is_finished():
		# the match ended while we were away
		session.error = "The match is no longer running."
		session.close()
		session = null
		match_ended.emit({})


func _on_account(d: Dictionary) -> void:
	account = {"name": _s(d, "name", "", 16), "guest": bool(d.get("guest", true))}
	var tok: String = _s(d, "token", "", 64)
	if Protocol.valid_token_format(tok):
		tokens[_token_key()] = tok
		_save_tokens()
	account_changed.emit(account)


func _on_lobby(d: Dictionary) -> void:
	if d.is_empty():
		lobby = {}
		lobby_updated.emit(lobby)
		return
	var players: Array = []
	var raw: Variant = d.get("players", [])
	if not (raw is Array) or (raw as Array).size() > 40:
		return
	for p in raw:
		if p is Dictionary:
			players.append({"slot": int(p.get("slot", 0)), "name": _s(p, "name", "", 24), "ready": bool(p.get("ready", false)),
				"host": bool(p.get("host", false)), "you": bool(p.get("you", false))})
	var code: String = _s(d, "code", "", 6)
	var mode: String = _s(d, "mode", "", 12)
	if not Protocol.valid_code(code) or not Protocol.MODES.has(mode):
		return
	lobby = {"code": code, "mode": mode, "private": bool(d.get("private", false)), "state": _s(d, "state", "waiting", 12),
		"countdown": float(d.get("countdown", 0.0)), "max_players": int(d.get("max_players", 1)), "min_players": int(d.get("min_players", 1)), "players": players}
	lobby_updated.emit(lobby)


func _on_lobbies(d: Dictionary) -> void:
	var out: Array = []
	var raw: Variant = d.get("lobbies", [])
	if raw is Array:
		for l in raw:
			if l is Dictionary and Protocol.valid_code(_s(l, "code", "", 6)) and Protocol.MODES.has(_s(l, "mode", "", 12)):
				out.append({"code": _s(l, "code", "", 6), "mode": _s(l, "mode", "", 12), "players": int(l.get("players", 0)), "max_players": int(l.get("max_players", 0))})
	lobby_list.emit(out)


func _on_match_start(d: Dictionary) -> void:
	var mode: String = _s(d, "mode", "", 12)
	var sim_mode: String = _s(d, "sim_mode", "", 20)
	var size: float = float(d.get("size", 0.0))
	if not Protocol.MODES.has(mode) or not Content.balance["worlds"].has(sim_mode) or size < 800.0 or size > 20000.0:
		return
	var resume: bool = bool(d.get("resume", false))
	if not lobby.is_empty():
		lobby = {}
		lobby_updated.emit(lobby)
	if resume and session != null:
		session.resume_stream()
		return
	_end_session()
	session = NetSession.create(mode, sim_mode, int(d.get("seed", 0)), size, clampi(int(d.get("slot", 0)), 0, 63), _send_raw, _status)
	session.on_fatal = func(_why: String) -> void:
		if _peer != null:
			_peer.close(1000, "")
	snapshots_received = 0
	if app != null and app.has_method("start_online"):
		app.call("start_online", session, {"mode": mode})
	match_started.emit(session)


func _on_match_end(d: Dictionary) -> void:
	if not (d.get("results") is Dictionary) or not (d.get("run", {}) is Dictionary):
		return
	last_replay_id = _s(d, "replay_id", "", 16)
	if session != null:
		session.set_match_end(d)
		last_results = session.results()
	else:
		last_results = Protocol.intify(d["results"])
		last_results["run"] = Protocol.intify(d.get("run", {}))
	match_ended.emit(last_results)


func _on_board(d: Dictionary) -> void:
	var board: String = _s(d, "board", "", 24)
	if not Protocol.BOARDS.has(board) or not (d.get("rows") is Array):
		return
	var rows: Array = []
	for r in d["rows"]:
		if r is Dictionary and rows.size() < 100:
			rows.append({"name": _s(r, "name", "", 24), "score": int(r.get("score", 0)), "detail": _s(r, "detail", "", 40), "date": _s(r, "date", "", 24)})
	leaderboard_received.emit(board, rows)


func _on_replay_chunk(bytes: PackedByteArray) -> void:
	var c: Dictionary = Protocol.decode_replay_chunk(bytes)
	if not bool(c["ok"]) or String(c["id"]) != _replay_want:
		return
	var id: String = _replay_want
	var total: int = int(c["total"])
	if total == 0:
		_replay_want = ""
		replay_received.emit(id, PackedByteArray())
		return
	if total > MAX_REPLAY_PARTS or int(c["index"]) != _replay_parts.size():
		_replay_want = ""
		replay_received.emit(id, PackedByteArray())
		return
	_replay_bytes += (c["data"] as PackedByteArray).size()
	if _replay_bytes > Protocol.MAX_REPLAY_BYTES:
		_replay_want = ""
		replay_received.emit(id, PackedByteArray())
		return
	_replay_parts.append(c["data"])
	if _replay_parts.size() == total:
		var all := PackedByteArray()
		for part in _replay_parts:
			all.append_array(part)
		_replay_want = ""
		_replay_parts = []
		replay_received.emit(id, all)
