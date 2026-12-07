class_name GameServer
extends RefCounted
## The authoritative multiplayer server logic. Transport-agnostic: it accepts NetPeers from any
## NetListener and is driven by update(delta) (the server entry node calls it every frame, tests
## call it manually). All timing uses the internal clock `now`, which only advances in update().

const TICK_CATCHUP: int = 3
const MAX_JOBS: int = 8
const MAX_FRAMES_PER_UPDATE: int = 64
const NAME_ATTEMPTS: int = 8
const NAME_WINDOW: float = 300.0

var cfg: ServerConfig
var listener: NetListener
var accounts := Accounts.new()
var store := ServerStore.new()
var health: HealthServer = null
var now: float = 0.0
var clients: Dictionary = {}          # connection id -> ServerClient
var by_account: Dictionary = {}       # account id -> ServerClient
var lobbies: Dictionary = {}          # code -> Lobby
var rooms: Array[MatchRoom] = []
var account_rooms: Dictionary = {}    # account id -> MatchRoom (match in progress, for reconnects)
var kicks: int = 0
var frames_rx: int = 0
var matches_started: int = 0
var matches_finished: int = 0
var last_end: Dictionary = {}         # info about the latest finished match (tests, logs)
var _jobs: Array = []
var _next_id: int = 1
var _next_room: int = 1
var _acc: float = 0.0
var _started_ms: int = 0
var _attempts: Dictionary = {}        # lower-case account name -> [timestamps]
var _dummy_salt: PackedByteArray = Password.random_salt()
var _tick_usec: int = 0
var _tick_n: int = 0
var _snap_usec: int = 0
var _quiet: bool = false


func _init(p_cfg: ServerConfig = null) -> void:
	cfg = p_cfg if p_cfg != null else ServerConfig.new()
	_started_ms = Time.get_ticks_msec()


func log_line(text: String) -> void:
	if not _quiet:
		print("[server] ", text)


func set_quiet(q: bool) -> void:
	_quiet = q


## Prepares storage and starts listening. Returns an error text ("" on success).
## A listener may be injected beforehand (tests use LoopListener).
func start() -> String:
	Content.ensure()
	var err: String = cfg.validate()
	if err != "":
		return err
	Store.root = cfg.data_dir
	DirAccess.make_dir_recursive_absolute(Store.abs_path("."))
	accounts.load_file()
	store.load_file()
	if listener == null:
		var wl := WsListener.new()
		wl.max_connections = cfg.max_clients
		wl.max_per_address = cfg.max_per_address
		if cfg.tls_cert != "":
			var terr: String = wl.configure_tls(cfg.tls_cert, cfg.tls_key)
			if terr != "":
				return terr
		var e: Error = wl.listen(cfg.port, cfg.bind)
		if e != OK:
			return "cannot listen on port %d (error %d)" % [cfg.port, e]
		listener = wl
		if cfg.health_port > 0:
			health = HealthServer.new()
			health.stats = stats
			if health.start(cfg.health_port, cfg.health_bind) != OK:
				log_line("health port %d unavailable" % cfg.health_port)
				health = null
	else:
		listener.listen(cfg.port, cfg.bind)
	log_line("ready: port %d, %s, transport %s, %d accounts" % [cfg.port, "production" if cfg.production else "development",
		"secure" if cfg.has_secure_transport() else "plain", accounts.accounts.size()])
	return ""


func stats() -> Dictionary:
	return {"status": "ok", "clients": clients.size(), "matches": rooms.size(), "uptime": int((Time.get_ticks_msec() - _started_ms) / 1000), "version": ServerConfig.VERSION}


func shutdown() -> void:
	for c in clients.values():
		c.send_json(Protocol.KICK, {"reason": "Server is restarting"})
		c.peer.close(1001, "server stopping")
	if listener != null:
		listener.poll()
		listener.stop()
	if health != null:
		health.stop()
	accounts.save_if_due(now, true)
	store.save()
	log_line("stopped")


func is_idle() -> bool:
	return rooms.is_empty()


# ---------------------------------------------------------------- main loop

func update(delta: float) -> void:
	if listener == null:
		return
	now += delta
	listener.poll()
	var p: NetPeer = listener.take_connection()
	while p != null:
		_accept(p)
		p = listener.take_connection()
	_poll_clients()
	_poll_jobs()
	_update_lobbies(delta)
	_step_rooms(delta)
	_pump_replays()
	_cleanup_closed()
	accounts.save_if_due(now)
	if store.dirty:
		store.save()
	if health != null:
		health.poll()


func _step_rooms(delta: float) -> void:
	if rooms.is_empty():
		_acc = 0.0
		return
	_acc += minf(delta, 0.25)
	var dt: float = 1.0 / float(Content.balance["tick_rate"])
	var n: int = 0
	while _acc >= dt - 1e-6 and n < TICK_CATCHUP:
		_acc -= dt
		n += 1
		var t0: int = Time.get_ticks_usec()
		for r in rooms:
			r.step(now)
		_tick_usec += Time.get_ticks_usec() - t0
		_tick_n += 1
		_check_rooms()
	if _acc >= dt:
		_acc = 0.0   # cannot keep up: drop time instead of spiralling


func _check_rooms() -> void:
	for r in rooms.duplicate():
		if r.finished:
			_end_room(r)
		elif r.abandoned:
			_close_room(r, "abandoned")
	# players that stayed congested for too long are cut loose
	for c in clients.values():
		if c.congested_since >= 0.0 and now - c.congested_since > cfg.congestion_limit:
			_kick(c, "Connection too slow")


## Average milliseconds per simulation tick (all rooms) and per snapshot round.
func tick_stats() -> Dictionary:
	var sim_ms: float = 0.0
	var snap_ms: float = 0.0
	var n: int = 0
	for r in rooms:
		sim_ms += float(r.step_usec)
		snap_ms += float(r.snap_usec)
		n += r.steps
	return {"ticks": _tick_n, "avg_ms": float(_tick_usec) / maxf(float(_tick_n), 1.0) / 1000.0, "sim_ms": sim_ms / maxf(float(n), 1.0) / 1000.0, "snap_ms": snap_ms / maxf(float(n), 1.0) / 1000.0}


# ---------------------------------------------------------------- connections

func _accept(p: NetPeer) -> void:
	if clients.size() >= cfg.max_clients:
		p.close(1013, "server full")
		return
	if cfg.max_per_address > 0:
		var same: int = 0
		for c in clients.values():
			if c.address == p.remote_address:
				same += 1
		if same >= cfg.max_per_address:
			p.close(1013, "too many connections")
			return
	var c := ServerClient.new()
	c.id = _next_id
	_next_id += 1
	c.peer = p
	c.address = p.remote_address
	c.secure = cfg.connection_is_secure(p.remote_address)
	c.connected_at = now
	c.last_rx = now
	c.buckets = {
		"input": RateBucket.make(60.0, 90.0, now),
		"action": RateBucket.make(10.0, 15.0, now),
		"control": RateBucket.make(5.0, 10.0, now),
		"replay": RateBucket.make(0.2, 1.0, now),
	}
	c.login_bucket = RateBucket.make(1.0 / 12.0, 5.0, now)
	clients[c.id] = c


func _poll_clients() -> void:
	for c in clients.values():
		if c.closing:
			continue
		c.peer.poll()
		var n: int = 0
		for frame in c.peer.recv():
			n += 1
			if n > MAX_FRAMES_PER_UPDATE:
				_strike(c, 0.2)
				continue
			frames_rx += 1
			_on_frame(c, frame)
			if c.closing:
				break
		if c.closing:
			continue
		if c.peer.state == NetPeer.State.CLOSED:
			c.closing = true
		elif not c.hello_done and now - c.connected_at > cfg.handshake_timeout:
			c.peer.close(4004, "handshake timeout")
			c.closing = true
		elif now - c.last_rx > cfg.idle_timeout:
			c.peer.close(4004, "idle timeout")
			c.closing = true


func _cleanup_closed() -> void:
	for c in clients.values():
		if c.closing or c.peer.state == NetPeer.State.CLOSED:
			_drop(c)


func _drop(c: ServerClient) -> void:
	if not clients.has(c.id):
		return
	if c.lobby != null:
		_leave_lobby(c)
	if c.room != null:
		c.room.detach(c, false)
	if c.peer.state != NetPeer.State.CLOSED:
		c.peer.close(1000, "")
	clients.erase(c.id)
	var aid: String = String(c.account.get("id", ""))
	if by_account.get(aid) == c:
		by_account.erase(aid)
	c.closing = true


func _strike(c: ServerClient, amount: float) -> void:
	c.strikes = maxf(c.strikes - (now - c.strike_t) / 20.0, 0.0) + amount
	c.strike_t = now
	if c.strikes >= cfg.strike_limit:
		_kick(c, "Too many protocol violations")


func _kick(c: ServerClient, reason: String) -> void:
	if c.closing:
		return
	kicks += 1
	c.send_json(Protocol.KICK, {"reason": reason})
	c.peer.close(4003, reason)
	c.closing = true


func _error_close(c: ServerClient, code: String, text: String, close_code: int) -> void:
	c.send_json(Protocol.ERROR, {"code": code, "text": text})
	c.peer.close(close_code, text)
	c.closing = true


# ---------------------------------------------------------------- message dispatch

func _class_of(t: int) -> String:
	match t:
		Protocol.INPUT:
			return "input"
		Protocol.ACTION:
			return "action"
		Protocol.REPLAY_GET:
			return "replay"
	return "control"


func _on_frame(c: ServerClient, bytes: PackedByteArray) -> void:
	c.last_rx = now
	var r: Dictionary = Protocol.decode_client(bytes)
	if not bool(r["ok"]):
		_strike(c, 3.0 if r.get("big", false) else 1.0)
		return
	var t: int = r["type"]
	if not c.hello_done and t != Protocol.HELLO:
		_strike(c, 1.0)
		return
	if not (c.buckets[_class_of(t)] as RateBucket).take(now):
		_strike(c, 0.1 if t == Protocol.INPUT else 0.5)
		return
	var d: Dictionary = r["d"]
	match t:
		Protocol.HELLO:
			_h_hello(c, d)
		Protocol.LOGIN:
			_h_credentials(c, d, false)
		Protocol.REGISTER:
			_h_credentials(c, d, true)
		Protocol.LOGOUT:
			_h_logout(c)
		Protocol.QUICK:
			_h_quick(c, String(d["mode"]))
		Protocol.LOBBY_CREATE:
			_h_create(c, String(d["mode"]), bool(d.get("private", false)))
		Protocol.LOBBY_JOIN:
			_h_join(c, String(d["code"]).to_upper())
		Protocol.LOBBY_LEAVE:
			if c.lobby != null:
				_leave_lobby(c)
		Protocol.LOBBY_READY:
			if c.lobby != null and c.lobby.state != "playing":
				c.lobby.ready[c.id] = bool(d["ready"])
				c.lobby.dirty = true
		Protocol.LOBBY_START:
			_h_start(c)
		Protocol.LOBBY_LIST:
			_h_list(c, String(d.get("mode", "")))
		Protocol.INPUT:
			if c.room != null:
				c.room.input(c, int(d["seq"]), d["move"], int(d["bits"]))
		Protocol.ACTION:
			_h_action(c, d)
		Protocol.PING:
			c.send_json(Protocol.PONG, {"t": d["t"]})
		Protocol.BOARD:
			c.send_json(Protocol.BOARD_DATA, {"board": d["board"], "rows": store.rows(String(d["board"]))})
		Protocol.REPLAY_GET:
			_h_replay(c, String(d["id"]))
		Protocol.LEAVE_MATCH:
			if c.room != null:
				c.room.detach(c, true)
		Protocol.RESYNC:
			c.viewer.reset = true


# ---------------------------------------------------------------- accounts

func _guest_name(raw: String) -> String:
	var n: String = Settings._strip(raw, Protocol.NAME_MAX)
	if n == "":
		n = "Guest%04d" % (Crypto.new().generate_random_bytes(2).decode_u16(0) % 10000)
	if accounts.name_taken(n):
		n += "#%04d" % (Crypto.new().generate_random_bytes(2).decode_u16(0) % 10000)
	return n


func _bind_account(c: ServerClient, rec: Dictionary) -> void:
	var aid: String = String(rec["id"])
	var old: Variant = by_account.get(aid)
	if old != null and old != c:
		_kick(old, "Signed in from another place")
		_drop(old)
	by_account[aid] = c
	c.account = rec


func _h_hello(c: ServerClient, d: Dictionary) -> void:
	if c.hello_done:
		_strike(c, 1.0)
		return
	if int(d["proto"]) != Protocol.PROTOCOL_VERSION:
		_error_close(c, "proto", "This server uses protocol %d, you have %d. Please update the game." % [Protocol.PROTOCOL_VERSION, int(d["proto"])], 4001)
		return
	if String(d["content"]) != Protocol.content_checksum():
		_error_close(c, "content", "Your game data does not match the server. Please update the game.", 4002)
		return
	var rec: Dictionary = {}
	var new_token: String = ""
	var tok: String = String(d.get("token", ""))
	if tok != "":
		var found: Variant = accounts.find_by_token(tok)
		if found != null:
			rec = found
	if rec.is_empty():
		var g: Array = accounts.create_guest()
		rec = g[0]
		new_token = g[1]
	c.hello_done = true
	c.hue = float(d.get("hue", -1.0))
	accounts.touch(rec)
	c.display_name = String(rec["name"]) if not bool(rec["guest"]) else _guest_name(String(d.get("name", "")))
	_bind_account(c, rec)
	var room: MatchRoom = account_rooms.get(String(rec["id"]))
	var slot: int = -1
	if room != null and not room.finished and rooms.has(room):
		slot = room.slot_of_account(String(rec["id"]))
	var w: Dictionary = {"proto": Protocol.PROTOCOL_VERSION, "account": {"name": c.display_name, "guest": bool(rec["guest"])}, "resume": slot >= 0, "version": ServerConfig.VERSION}
	if new_token != "":
		w["token"] = new_token
	c.send_json(Protocol.WELCOME, w)
	if slot >= 0:
		room.attach(c, slot, true)
		log_line("client %d resumed slot %d in match %d" % [c.id, slot, room.id])


func _busy(c: ServerClient) -> bool:
	if c.lobby != null or c.room != null:
		c.notice("Leave the lobby or match first.", "bad")
		return true
	return false


func _name_attempt_ok(key: String) -> bool:
	var list: Array = _attempts.get(key, [])
	var fresh: Array = []
	for t in list:
		if now - float(t) < NAME_WINDOW:
			fresh.append(t)
	if fresh.size() >= NAME_ATTEMPTS:
		_attempts[key] = fresh
		return false
	fresh.append(now)
	_attempts[key] = fresh
	if _attempts.size() > 4000:
		for k in _attempts.keys():
			var arr: Array = _attempts[k]
			if arr.is_empty() or now - float(arr[arr.size() - 1]) > NAME_WINDOW:
				_attempts.erase(k)
	return true


func _h_credentials(c: ServerClient, d: Dictionary, register: bool) -> void:
	if not c.secure:
		c.notice("accounts need a secure connection", "bad")
		return
	if _busy(c):
		return
	if c.hashing or _jobs.size() >= MAX_JOBS:
		c.notice("Server is busy, try again in a moment.", "bad")
		return
	if not c.login_bucket.take(now):
		c.notice("Too many attempts. Wait a moment.", "bad")
		return
	var pname: String = Settings._strip(String(d["name"]), Protocol.NAME_MAX)
	var pw: String = String(d["password"])
	var key: String = pname.to_lower()
	if not _name_attempt_ok(key):
		c.notice("Too many attempts for this account. Try again later.", "bad")
		return
	var job: Dictionary = {"client": c, "register": register, "name": pname, "out": [""], "salt": PackedByteArray(), "iters": cfg.pbkdf2_iters, "target": ""}
	if register:
		if not bool(c.account.get("guest", true)):
			c.notice("Log out before creating another account.", "bad")
			return
		if pname.length() < 3 or pname.contains("#") or pname.to_lower().begins_with("guest"):
			c.notice("Choose a name of 3 to 16 characters (no #, not starting with Guest).", "bad")
			return
		if pw.length() < Protocol.PASSWORD_MIN or pw.length() > Protocol.PASSWORD_MAX:
			c.notice("Password must be %d to %d characters." % [Protocol.PASSWORD_MIN, Protocol.PASSWORD_MAX], "bad")
			return
		if accounts.name_taken(pname):
			c.notice("That name is taken.", "bad")
			return
		job["salt"] = Password.random_salt()
	else:
		var rec: Variant = accounts.find_registered(pname)
		if rec != null:
			job["salt"] = String(rec["salt"]).hex_decode()
			job["iters"] = int(rec["iters"])
			job["target"] = String(rec["id"])
		else:
			job["salt"] = _dummy_salt   # same work for unknown names: no timing oracle
	c.hashing = true
	job["task"] = WorkerThreadPool.add_task(Password.hash_into.bind(job["out"], pw, job["salt"], int(job["iters"])), false, "pbkdf2")
	_jobs.append(job)


func _poll_jobs() -> void:
	var keep: Array = []
	for j in _jobs:
		if not WorkerThreadPool.is_task_completed(int(j["task"])):
			keep.append(j)
			continue
		WorkerThreadPool.wait_for_task_completion(int(j["task"]))
		var c: ServerClient = j["client"]
		c.hashing = false
		if c.closing or not clients.has(c.id):
			continue
		if bool(j["register"]):
			_finish_register(c, j)
		else:
			_finish_login(c, j)
	_jobs = keep


func _finish_register(c: ServerClient, j: Dictionary) -> void:
	var pname: String = String(j["name"])
	if accounts.name_taken(pname) or not bool(c.account.get("guest", true)):
		c.notice("That name is taken.", "bad")
		return
	var rec: Dictionary = c.account
	accounts.make_registered(rec, pname, (j["salt"] as PackedByteArray).hex_encode(), String(j["out"][0]), int(j["iters"]))
	var token: String = accounts.rotate_token(rec)
	c.display_name = pname
	accounts.save_if_due(now, true)
	c.send_json(Protocol.ACCOUNT, {"name": pname, "guest": false, "token": token})


func _finish_login(c: ServerClient, j: Dictionary) -> void:
	var rec: Variant = accounts.find_registered(String(j["name"]))
	var good: bool = rec != null and String(j["target"]) == String(rec["id"]) and Password.constant_time_equal(String(j["out"][0]), String(rec["pw"]))
	if not good:
		c.notice("Wrong name or password.", "bad")
		return
	_attempts.erase(String(j["name"]).to_lower())
	var old: Dictionary = c.account
	if String(old["id"]) != String(rec["id"]):
		if by_account.get(String(old["id"])) == c:
			by_account.erase(String(old["id"]))
		if bool(old.get("guest", true)):
			accounts.remove(String(old["id"]))
	_bind_account(c, rec)
	c.display_name = String(rec["name"])
	var token: String = accounts.rotate_token(rec)
	accounts.save_if_due(now, true)
	c.send_json(Protocol.ACCOUNT, {"name": c.display_name, "guest": false, "token": token})
	_resume_if_playing(c)


func _resume_if_playing(c: ServerClient) -> void:
	var room: MatchRoom = account_rooms.get(String(c.account["id"]))
	if room != null and not room.finished and rooms.has(room):
		var slot: int = room.slot_of_account(String(c.account["id"]))
		if slot >= 0:
			room.attach(c, slot, true)


func _h_logout(c: ServerClient) -> void:
	if bool(c.account.get("guest", true)):
		c.notice("You are not signed in.", "bad")
		return
	if _busy(c):
		return
	accounts.revoke_token(c.account)
	if by_account.get(String(c.account["id"])) == c:
		by_account.erase(String(c.account["id"]))
	var g: Array = accounts.create_guest()
	c.account = g[0]
	by_account[String(c.account["id"])] = c
	c.display_name = _guest_name("")
	accounts.save_if_due(now, true)
	c.send_json(Protocol.ACCOUNT, {"name": c.display_name, "guest": true, "token": g[1]})


# ---------------------------------------------------------------- lobbies

func _new_code() -> String:
	var crypto := Crypto.new()
	for _attempt in 20:
		var code: String = ""
		while code.length() < Protocol.CODE_LEN:
			var bytes: PackedByteArray = crypto.generate_random_bytes(16)
			for b in bytes:
				if b < 248 and code.length() < Protocol.CODE_LEN:    # rejection sampling: no modulo bias
					code += Protocol.CODE_ALPHABET[b % Protocol.CODE_ALPHABET.length()]
		if not lobbies.has(code):
			return code
	return ""


func _create_lobby(c: ServerClient, kind: String, is_private: bool) -> Lobby:
	var code: String = _new_code()
	if code == "":
		c.notice("Could not create a lobby.", "bad")
		return null
	var l: Lobby = Lobby.create(code, kind, is_private)
	lobbies[code] = l
	l.add(c)
	return l


func _leave_lobby(c: ServerClient) -> void:
	var l: Lobby = c.lobby
	if l == null:
		return
	l.remove(c)
	c.send_json(Protocol.LOBBY, {})
	if l.members.is_empty():
		lobbies.erase(l.code)


func _h_quick(c: ServerClient, kind: String) -> void:
	if _busy(c):
		return
	var best: Lobby = null
	for l in lobbies.values():
		if not l.is_private and l.kind == kind and l.state != "playing" and not l.is_full():
			if best == null or l.members.size() > best.members.size():
				best = l
	if best == null:
		best = _create_lobby(c, kind, false)
	else:
		best.add(c)
	if best != null:
		best.push(now, true)


func _h_create(c: ServerClient, kind: String, is_private: bool) -> void:
	if _busy(c):
		return
	var l: Lobby = _create_lobby(c, kind, is_private)
	if l != null:
		l.push(now, true)


func _h_join(c: ServerClient, code: String) -> void:
	if _busy(c):
		return
	var l: Lobby = lobbies.get(code)
	if l == null or l.state == "playing":
		c.notice("No open lobby with that code.", "bad")
		return
	if l.is_full():
		c.notice("That lobby is full.", "bad")
		return
	l.add(c)
	l.push(now, true)


func _h_start(c: ServerClient) -> void:
	var l: Lobby = c.lobby
	if l == null:
		c.notice("You are not in a lobby.", "bad")
	elif l.host != c:
		c.notice("Only the host can start.", "bad")
	elif not l.is_private:
		c.notice("Public lobbies start automatically.", "bad")
	elif l.members.size() < l.min_players:
		c.notice("Not enough players.", "bad")
	else:
		_start_lobby(l)


func _h_list(c: ServerClient, kind: String) -> void:
	var out: Array = []
	for l in lobbies.values():
		if not l.is_private and l.state != "playing" and (kind == "" or l.kind == kind):
			out.append(l.public_info())
			if out.size() >= 30:
				break
	c.send_json(Protocol.LOBBIES, {"mode": kind, "lobbies": out})


func _update_lobbies(delta: float) -> void:
	for l in lobbies.values():
		if l.state == "playing":
			continue
		var n: int = l.members.size()
		if not l.is_private:
			if n >= l.min_players:
				if l.state == "waiting":
					l.state = "countdown"
					l.countdown = cfg.lobby_countdown
					l.dirty = true
			elif l.state == "countdown":
				l.state = "waiting"
				l.dirty = true
		if l.state == "countdown":
			l.countdown -= delta
		if l.all_ready() or (l.state == "countdown" and l.countdown <= 0.0):
			_start_lobby(l)
		else:
			l.push(now)


func _start_lobby(l: Lobby) -> void:
	if rooms.size() >= cfg.max_matches:
		l.countdown = 5.0
		if l.state == "countdown":
			for m in l.members:
				m.notice("All matches are busy, starting soon.", "neutral")
		return
	l.state = "playing"
	l.push(now, true)
	lobbies.erase(l.code)
	var members: Array = l.members.duplicate()
	for m in members:
		l.remove(m)
	var room: MatchRoom = MatchRoom.create(_next_room, l.kind, members, cfg, now)
	_next_room += 1
	rooms.append(room)
	matches_started += 1
	for m in members:
		account_rooms[String(m.account["id"])] = room
	log_line("match %d started: %s, %d players" % [room.id, l.kind, members.size()])


# ---------------------------------------------------------------- gameplay requests

func _h_action(c: ServerClient, d: Dictionary) -> void:
	var room: MatchRoom = c.room
	if room == null:
		return
	var a: String = String(d["a"])
	var o: Organism = room.mode.org_of(c.slot)
	if a == "spectate":
		room.pick_spectate(c.slot, int(d.get("dir", 1)))
		return
	if o == null or not o.alive:
		c.notice("You have no organism right now.", "bad", "action")
		return
	var sim: Sim = room.sim
	var err: String = ""
	match a:
		"evolve":
			err = sim.req_evolve(o.id, String(d["m"])) if Content.mutations.has(String(d["m"])) else "unknown mutation"
		"divide":
			var ty: String = String(d["type"])
			var has_slot: bool = d.has("q") and d.has("r")
			err = sim.req_divide(o.id, ty, Vector2i(int(d.get("q", 0)), int(d.get("r", 0))), bool(d.get("auto", not has_slot))) if Content.cells.has(ty) else "unknown cell type"
		"edit":
			var ety: String = String(d.get("type", ""))
			if String(d["op"]) == "convert" and not Content.cells.has(ety):
				err = "unknown cell type"
			else:
				err = sim.req_edit(o.id, String(d["op"]), Vector2i(int(d["q"]), int(d["r"])), ety)
		"loadout":
			var ids: Array = d["ids"]
			for id in ids:
				if not Content.abilities.has(id):
					err = "unknown ability"
			if err == "":
				err = sim.req_loadout(o.id, ids)
		"reproduce":
			err = sim.req_reproduce(o.id)
		"bond":
			err = sim.req_bond(o.id, int(d["target"]))
			if err == "pending":
				c.notice("Bond requested. The other player must accept too.", "neutral", "action")
				err = ""
		"unbond":
			err = sim.req_unbond(o.id)
		"transfer":
			err = sim.req_transfer(o.id, int(d["target"]), String(d["res"]), float(d["amount"]))
	if err != "":
		c.notice(err.substr(0, 1).to_upper() + err.substr(1), "bad", "action")


# ---------------------------------------------------------------- matches

func _end_room(room: MatchRoom) -> void:
	var results: Dictionary = room.results_public()
	var winner: String = ""
	if room.mode.winner >= 0 and room.names.has(room.mode.winner):
		winner = String(room.names[room.mode.winner])
	var replay_id: String = store.save_replay(room.recorder.to_bytes({"name": "Match replay", "winner": winner, "match_mode": room.kind}))
	for slot in room.account_ids:
		if room.released.has(slot):
			continue
		var rec: Dictionary = room.mode.players.get(slot, {})
		if rec.is_empty():
			continue
		var key: String = String(room.account_ids[slot])
		var pname: String = String(room.names[slot])
		if room.kind == "deathmatch":
			if room.mode.winner == slot:
				store.submit("deathmatch_wins", key, pname, 1, "wins", true)
			store.submit("deathmatch_score", key, pname, float(rec["score"]), "place %d" % int(rec["placement"]), false)
		else:
			store.submit("coop_score", key, pname, float(rec["score"]), room.mode.outcome, false)
	store.save()
	for slot in room.clients:
		var c: ServerClient = room.clients[slot]
		if c == null:
			continue
		var d: Dictionary = {"results": results, "run": room.run_for(slot), "replay_id": replay_id}
		var frame: PackedByteArray = Protocol.encode_json(Protocol.MATCH_END, d)
		if frame.size() > Protocol.MAX_SERVER_FRAME:
			(d["run"] as Dictionary).erase("history")
			for row in d["results"]["rows"]:
				row.erase("genome")
			frame = Protocol.encode_json(Protocol.MATCH_END, d)
		c.send(frame)
		c.room = null
		c.slot = -1
	matches_finished += 1
	last_end = {"room": room.id, "kind": room.kind, "outcome": room.mode.outcome, "replay_id": replay_id, "winner": winner}
	log_line("match %d finished: %s after %.0f s" % [room.id, room.mode.outcome, room.sim.time])
	_remove_room(room)


func _close_room(room: MatchRoom, why: String) -> void:
	log_line("match %d closed (%s)" % [room.id, why])
	for slot in room.clients:
		var c: ServerClient = room.clients[slot]
		if c != null:
			c.room = null
			c.slot = -1
	_remove_room(room)


func _remove_room(room: MatchRoom) -> void:
	rooms.erase(room)
	for aid in account_rooms.keys():
		if account_rooms[aid] == room:
			account_rooms.erase(aid)


func _h_replay(c: ServerClient, id: String) -> void:
	if not c.replay_out.is_empty():
		c.notice("A replay is already being sent.", "bad")
		return
	var bytes: PackedByteArray = store.load_replay(id)
	if bytes.is_empty():
		c.send(Protocol.encode_replay_chunk(id, 0, 0, PackedByteArray()))
		return
	var total: int = int(ceil(float(bytes.size()) / float(Protocol.REPLAY_CHUNK_BYTES)))
	for i in total:
		c.replay_out.append(Protocol.encode_replay_chunk(id, i, total, bytes.slice(i * Protocol.REPLAY_CHUNK_BYTES, (i + 1) * Protocol.REPLAY_CHUNK_BYTES)))


func _pump_replays() -> void:
	for c in clients.values():
		if not c.replay_out.is_empty() and c.is_open() and c.peer.buffered() < 64 * 1024:
			c.send(c.replay_out.pop_front())
