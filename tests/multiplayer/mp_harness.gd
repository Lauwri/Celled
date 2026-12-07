class_name MpHarness
extends RefCounted
## Test rig: an in-process GameServer on a LoopListener plus NetClients on in-memory peers.
## Everything is pumped by hand with a fixed step, so tests are fast and deterministic.

const DT: float = 1.0 / 30.0

var server: GameServer
var listener := LoopListener.new()
var cfg: ServerConfig
var clients: Array[NetClient] = []
var dir: String = ""
var _old_root: String = ""
static var _counter: int = 0


static func make(tweak: Callable = Callable()) -> MpHarness:
	var h := MpHarness.new()
	h.cfg = ServerConfig.new()
	_counter += 1
	h.dir = "/tmp/origin_mp_%d_%d" % [OS.get_process_id(), _counter]
	h.cfg.data_dir = h.dir
	h.cfg.lobby_countdown = 3.0
	h.cfg.pbkdf2_iters = 2000
	h.cfg.sim_opts = {"organisms": 16}
	h.cfg.mode_opts = {"deathmatch": {"participants": 4, "duration": 40.0, "collapse_start": 25.0}, "coop": {"bosses": 1}}
	h.cfg.seed = 4242
	if tweak.is_valid():
		tweak.call(h.cfg)
	h._old_root = Store.root
	h.server = GameServer.new(h.cfg)
	h.server.set_quiet(true)
	h.server.listener = h.listener
	return h


## Starts the server. Returns "" or the refusal text.
func start() -> String:
	return server.start()


func finish() -> void:
	for c in clients:
		c.disconnect_from()
		c.free()
	clients.clear()
	if server.listener != null:
		server.listener.stop()
	Store.root = _old_root
	_remove_tree(dir)


static func _remove_tree(path: String) -> void:
	var d := DirAccess.open(path)
	if d == null:
		return
	for f in d.get_files():
		DirAccess.remove_absolute(path.path_join(f))
	for sub in d.get_directories():
		_remove_tree(path.path_join(sub))
	DirAccess.remove_absolute(path)


## A client on an in-memory peer. `address` is what the server sees as its address.
func client(pname: String = "Tester", address: String = "127.0.0.1", url: String = "ws://127.0.0.1:24565") -> NetClient:
	var c := NetClient.new()
	c.persist_tokens = false
	c.display_name = pname
	var l: LoopListener = listener
	c.peer_factory = func(_u: String) -> NetPeer: return l.connect_client(address)
	clients.append(c)
	c.set_meta("url", url)
	return c


func online(pname: String = "Tester", address: String = "127.0.0.1", url: String = "ws://127.0.0.1:24565") -> NetClient:
	var c: NetClient = client(pname, address, url)
	c.connect_to(url)
	pump_until(func(): return c.state == "online", 60)
	return c


## Raw protocol peer (no NetClient) for abuse and validation tests.
func raw(address: String = "127.0.0.1") -> LoopPeer:
	return listener.connect_client(address)


func pump(steps: int = 1, dt: float = DT) -> void:
	for _i in steps:
		step(dt)


func step(dt: float = DT) -> void:
	server.update(dt)
	for c in clients:
		c.pump(dt)
		if c.session != null:
			c.session.update(dt)
	if not server._jobs.is_empty():
		OS.delay_msec(2)


func pump_until(cond: Callable, max_steps: int = 600) -> bool:
	for _i in max_steps:
		if cond.call():
			return true
		step()
	return cond.call()


## Reads and decodes everything a raw peer has received: [{type, d}] (JSON messages only).
static func drain(p: LoopPeer) -> Array:
	var out: Array = []
	p.poll()
	for f in p.recv():
		if f.size() > 0 and f[0] != Protocol.SNAPSHOT and f[0] != Protocol.REPLAY_CHUNK:
			var r: Dictionary = Protocol.decode_server_json(f)
			if r["ok"]:
				out.append({"type": r["type"], "d": r["d"]})
		else:
			out.append({"type": f[0] if f.size() > 0 else -1, "d": {}, "raw": f})
	return out


static func hello_frame(token: String = "", pname: String = "Raw", proto: int = Protocol.PROTOCOL_VERSION, content: String = "") -> PackedByteArray:
	var d: Dictionary = {"proto": proto, "content": content if content != "" else Protocol.content_checksum(), "name": pname}
	if token != "":
		d["token"] = token
	return Protocol.encode_json(Protocol.HELLO, d)


## Pumps until a lobby-to-match transition happened for all given clients.
func start_match(kind: String, names: Array) -> Array:
	var cs: Array = []
	for n in names:
		cs.append(online(String(n)))
	cs[0].create_lobby(kind, true)
	pump_until(func(): return not (cs[0] as NetClient).lobby.is_empty(), 60)
	var code: String = String(cs[0].lobby.get("code", ""))
	for i in range(1, cs.size()):
		cs[i].join_lobby(code)
	pump_until(func(): return (cs[cs.size() - 1] as NetClient).lobby.get("players", []).size() == cs.size(), 60)
	cs[0].start_lobby()
	pump_until(func(): return cs.all(func(c): return c.session != null), 120)
	return cs
