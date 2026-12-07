extends Node
## Headless network bot for integration tests:
##   godot --headless -- --bot --url=ws://127.0.0.1:24565 --mode=deathmatch|coop
##        [--join=CODE] [--create] [--private] [--wait=N] [--duration=30] [--name=Bot1]
## Joins a lobby, readies up, plays (wanders toward food, evolves, grows), prints one JSON line per
## second and a final `BOT_RESULT {...}` line. Exit code 0 when it played and received snapshots.

var opts: Dictionary = {}
var net: NetClient
var session: NetSession = null
var mode: String = "deathmatch"
var duration: float = 30.0
var lobby_timeout: float = 90.0
var phase: String = "connecting"
var clock: float = 0.0
var play_clock: float = 0.0
var _last_line: float = 0.0
var _think_t: float = 0.0
var _heading: float = 0.0
var _heading_t: float = 0.0
var _ready_sent: bool = false
var _start_sent: bool = false
var _evolve_t: float = 0.0
var _divide_t: float = 0.0
var _bond_t: float = 0.0
var _max_cells: int = 1
var _evolutions: int = 0
var _divisions: int = 0
var _notices: int = 0
var _done: bool = false
var _wait_players: int = 1


func _ready() -> void:
	mode = String(opts.get("mode", "deathmatch"))
	duration = float(opts.get("duration", 30.0))
	_wait_players = int(opts.get("wait", 1))
	lobby_timeout = float(opts.get("lobby-timeout", 90.0))
	if not Protocol.MODES.has(mode):
		_finish("bad mode", 2)
		return
	net = NetClient.new()
	net.persist_tokens = false
	net.display_name = String(opts.get("name", "Bot%d" % (OS.get_process_id() % 1000)))
	add_child(net)
	net.state_changed.connect(_on_state)
	net.lobby_updated.connect(_on_lobby)
	net.match_started.connect(_on_match)
	net.match_ended.connect(_on_match_end)
	net.notice.connect(func(_t: String, _tone: String) -> void: _notices += 1)
	net.connect_to(String(opts.get("url", "ws://127.0.0.1:24565")))
	_heading = randf() * TAU


func _on_state(s: String) -> void:
	if s == "online":
		phase = "lobby"
		if opts.has("join"):
			net.join_lobby(String(opts["join"]))
		elif opts.has("create"):
			net.create_lobby(mode, opts.has("private"))
		else:
			net.quick_match(mode)
	elif s == "failed":
		_finish("connection failed: %s" % net.last_error, 1)


func _on_lobby(l: Dictionary) -> void:
	if l.is_empty() or phase != "lobby":
		return
	if not _ready_sent:
		_ready_sent = true
		net.set_ready(true)
	if opts.has("create") and not _start_sent:
		var host: bool = false
		for p in l["players"]:
			if p["you"] and p["host"]:
				host = true
		if host and l["players"].size() >= _wait_players and bool(l["private"]):
			_start_sent = true
			net.start_lobby()


func _on_match(s: NetSession) -> void:
	session = s
	phase = "playing"
	play_clock = 0.0


func _on_match_end(_r: Dictionary) -> void:
	if phase == "playing":
		phase = "ended"
		_finish("", 0)


func _process(delta: float) -> void:
	if _done:
		return
	clock += delta
	if phase == "connecting" or phase == "lobby":
		if clock > lobby_timeout:
			_finish("no match started within %.0f s" % lobby_timeout, 1)
		return
	if session == null:
		return
	if phase == "playing":
		play_clock += delta
		session.update(delta)
		_think_t -= delta
		if _think_t <= 0.0:
			_think_t = 0.1
			_think(0.1)
		session.take_events()
		var me: Organism = session.me()
		if me != null:
			_max_cells = maxi(_max_cells, me.cells.size())
		if clock - _last_line >= 1.0:
			_last_line = clock
			print(JSON.stringify({"t": snappedf(play_clock, 0.1), "state": phase, "x": int(me.pos.x) if me != null else -1, "cells": me.cells.size() if me != null else 0,
				"ping": net.ping_ms, "snaps": session.snapshots}))
		if play_clock >= duration:
			_finish("", 0)
		elif net.state == "failed":
			_finish("connection lost: %s" % net.last_error, 1)


func _think(dt: float) -> void:
	var me: Organism = session.me()
	if me == null:
		session.set_input(Vector2.ZERO, 0)
		return
	var sim: Sim = session.sim
	var f: FoodField = sim.food
	var best: int = -1
	var best_d: float = 1e12
	for i in f.query(me.pos, 500.0):
		if f.alive[i] == 1:
			var d: float = Vector2(f.px[i], f.py[i]).distance_squared_to(me.pos)
			if d < best_d:
				best_d = d
				best = i
	var move: Vector2
	if best >= 0:
		move = (Vector2(f.px[best], f.py[best]) - me.pos).normalized()
	else:
		_heading_t -= dt
		if _heading_t <= 0.0:
			_heading_t = 2.0 + randf() * 3.0
			_heading += randf_range(-1.2, 1.2)
		# turn away from the world edge
		var centre := Vector2(sim.size * 0.5, sim.size * 0.5)
		if me.pos.distance_to(centre) > sim.size * 0.42:
			_heading = (centre - me.pos).angle()
		move = Vector2.from_angle(_heading)
	session.set_input(move, 0)
	_evolve_t -= dt
	_divide_t -= dt
	_bond_t -= dt
	if _evolve_t <= 0.0:
		_evolve_t = 2.0
		for m in me.offers:
			if me.dna >= Evolution.cost(me, m) and me.biomass >= float(Content.mutations[m]["biomass"]) and Evolution.eligible(me, m):
				session.evolve(m)
				_evolutions += 1
				break
	if _divide_t <= 0.0:
		_divide_t = 1.5
		for t in Content.cell_ids:
			if Evolution.unlocked(me, t) and Evolution.can_divide(me, t) == "":
				session.divide(t, Vector2i.ZERO, true)
				_divisions += 1
				break
	if mode == "coop" and _bond_t <= 0.0:
		_bond_t = 6.0
		for o in sim.list:
			if o.owner >= 0 and o.owner != session.my_slot and o.alive and o.pos.distance_to(me.pos) < 200.0:
				session.bond(o.id)
				break


func _finish(error: String, code: int) -> void:
	if _done:
		return
	_done = true
	var played: bool = session != null and session.snapshots > 0
	var me: Organism = session.me() if session != null else null
	var res: Dictionary = {"name": net.display_name if net != null else "", "mode": mode, "played": played, "snapshots": session.snapshots if session != null else 0,
		"bad_snapshots": session.bad_snapshots if session != null else 0, "duration": snappedf(play_clock, 0.1), "cells": me.cells.size() if me != null else 0,
		"max_cells": _max_cells, "evolutions": _evolutions, "divisions": _divisions, "ping_ms": net.ping_ms if net != null else 0,
		"finished": session != null and session.is_finished(), "alive": me != null, "notices": _notices, "error": error}
	if session != null and session.is_finished():
		var r: Dictionary = session.results()
		res["outcome"] = String(r.get("outcome", ""))
		res["replay_id"] = session.replay_id
	print("BOT_RESULT ", JSON.stringify(res))
	var exit_code: int = code
	if exit_code == 0 and not played:
		exit_code = 1
	if net != null and session != null and not session.is_finished():
		net.leave_match()
		await get_tree().create_timer(0.3).timeout
	get_tree().quit(exit_code)
