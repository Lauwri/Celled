class_name Game
extends Node2D
## One running game: world rendering, HUD, input and presentation of simulation events.
## Plays any Session (offline, online, replay). With `ambient` it is the living menu backdrop.

const PAUSING_KINDS: Array = ["solo", "sandbox", "daily"]

var app: Node
var session: Session
var info: Dictionary = {}
var ambient: bool = false
var ui_blocked: bool = false
var view: WorldView
var hud: Hud
var zoom_user: float = 1.0           # >1 shows more of the world
var focus_env: Dictionary = {}
var test_move: Vector2 = Vector2.INF

var _cam: Vector2 = Vector2.ZERO
var _cam_ready: bool = false
var _bits: int = 0
var _finish_t: float = -1.0
var _env_t: float = 0.0
var _spec_t: float = 0.0
var _slow_t: float = 0.0
var _threat: float = 0.0
var _net_lost: bool = false
var _was_blocked: bool = false
var _keys: Dictionary = {}
var _mouse_move: bool = false
var _biome: String = ""
var _hinted: Dictionary = {}
var _bond_from: int = -1
var _bond_t: float = 0.0
var _auto_quality: bool = true
var _hl_i: int = 0
var _draw_ms: float = 0.0
var _frame_ms: float = 0.0


func _ready() -> void:
	view = WorldView.new()
	view.session = session
	add_child(view)
	if not ambient:
		var layer := CanvasLayer.new()
		layer.layer = 10
		add_child(layer)
		hud = Hud.new()
		hud.game = self
		hud.session = session
		layer.add_child(hud)
	_apply_settings()
	Settings.listeners.append(_apply_settings)
	var audio: AudioSys = AudioSys.instance
	if audio != null:
		audio.start_ambience()
		audio.start_music()
		audio.set_intensity(0.0)
	if not ambient and session.kind == "local" and Profile.lifetime("runs") < 1.0:
		hud.hint(("Touch and hold where you want to swim" if String(Settings.value("touch_control")) == "follow" else "Drag on the %s side to swim" % ("right" if bool(Settings.value("left_handed")) else "left")) if Platform.is_touch() else "Swim with %s %s %s %s" % [key_name("up"), key_name("left"), key_name("down"), key_name("right")], 9.0)


func _exit_tree() -> void:
	Settings.listeners.erase(_apply_settings)
	if AudioSys.instance != null:
		AudioSys.instance.set_movement(0.0)


func _apply_settings() -> void:
	if view == null:
		return
	var q: int = ["low", "medium", "high"].find(String(Settings.value("quality")))
	view.set_quality(maxi(q, 0))
	view.reduce_motion = bool(Settings.value("reduce_motion"))
	view.shape_cues = bool(Settings.value("shape_cues"))
	view.high_contrast = bool(Settings.value("high_contrast"))
	_keys = Settings.value("keybinds")
	_mouse_move = bool(Settings.value("mouse_move"))
	var look: Dictionary = {}
	var mem: Dictionary = Profile.equipped_params("membrane")
	var pal: Dictionary = Profile.equipped_params("palette")
	var glow: Dictionary = Profile.equipped_params("glow")
	look["thickness"] = float(mem.get("thickness", 1.0))
	look["hue_shift"] = float(pal.get("hue_shift", 0.0))
	look["saturation"] = float(pal.get("saturation", 1.0))
	if glow.has("color"):
		look["glow_color"] = String(glow["color"])
		look["glow_strength"] = float(glow.get("strength", 0.3))
		look["glow_pulse"] = float(glow.get("pulse", 0.0))
	view.look = look
	if hud != null:
		hud.left_handed = bool(Settings.value("left_handed"))
		hud.sensitivity = float(Settings.value("touch_sensitivity"))
		hud.follow = String(Settings.value("touch_control")) == "follow"
		hud.show_fps = bool(Settings.value("show_fps"))
		hud.touch_ui = Platform.is_touch()


func set_ui_blocked(blocked: bool) -> void:
	ui_blocked = blocked
	if hud != null:
		hud.visible = not blocked
		if blocked:
			hud.reset_input()


func key_name(action: String) -> String:
	var code: int = int(_keys.get(action, 0))
	return OS.get_keycode_string(code) if code > 0 else ""


func _key(action: String) -> bool:
	var code: int = int(_keys.get(action, 0))
	return code > 0 and Input.is_key_pressed(code)


# ---------------------------------------------------------------- frame

func _process(delta: float) -> void:
	if session == null:
		return
	_draw_ms = lerpf(_draw_ms, WorldView.draw_usec / 1000.0, 0.1)
	WorldView.draw_usec = 0
	_frame_ms = lerpf(_frame_ms, delta * 1000.0, 0.1)
	session.update(delta)
	for e in session.take_events():
		_on_event(e)
	var me: Organism = session.me()
	var f: Organism = session.focus()
	# ---- input
	if not ambient:
		if ui_blocked or me == null:
			if not _was_blocked:
				session.set_input(Vector2.ZERO, 0)
			_was_blocked = true
			_bits = 0
		else:
			_was_blocked = false
			session.set_input(_read_move(me), _bits)
			_bits = 0
	# ---- spectating / ambient camera target
	if f == null and session.kind != "replay":
		_spec_t -= delta
		if _spec_t <= 0.0:
			_spec_t = 14.0 if ambient else 1.5
			session.spectate_next(1)
	elif ambient:
		_spec_t -= delta
		if _spec_t <= 0.0:
			_spec_t = 14.0
			session.spectate_next(1)
	# ---- camera
	var target: Vector2 = _cam
	var want_r: float = 520.0
	if f != null:
		target = session.view_pos(f)
		want_r = clampf(400.0 + f.radius * 2.6, 430.0, 760.0)
	elif not _cam_ready:
		target = Vector2(session.sim.size, session.sim.size) * 0.5
	if ambient:
		want_r = 420.0
	want_r = clampf(want_r * zoom_user, 300.0, 860.0)
	if not _cam_ready or _cam.distance_to(target) > 1400.0:
		_cam = target
		_cam_ready = true
	else:
		_cam = _cam.lerp(target, clampf(delta * (2.0 if ambient else 9.0), 0.0, 1.0))
	var half: float = view.screen.length() * 0.5
	var want_zoom: float = half / want_r
	view.zoom = lerpf(view.zoom, want_zoom, clampf(delta * 4.0, 0.0, 1.0)) if view.time > 0.2 else want_zoom
	view.cam = _cam
	if session is LocalSession:
		var ls: LocalSession = session
		ls.mode.extra_viewers.clear()
		if me == null:
			ls.mode.extra_viewers.append(_cam)
	# ---- environment at the focus, audio mood
	_env_t -= delta
	if _env_t <= 0.0 and f != null:
		_env_t = 0.25
		focus_env = f.env if not f.env.is_empty() else session.sim.map.sample(f.pos, session.sim.time, session.sim.eco.zones)
		view.light = float(focus_env.get("light", 1.0))
		view.vision = float(f.stats.get("sense_f", 360.0))
		var bid: String = String(focus_env.get("biome", f.biome))
		if bid != _biome:
			if _biome != "" and not ambient and not _hinted.has(bid):
				_hinted[bid] = true
				hud.banner(String(Content.biomes.get(bid, {}).get("name", "")), "neutral")
			_biome = bid
			if AudioSys.instance != null:
				AudioSys.instance.set_biome(bid)
		_update_threat(f)
	elif f == null:
		view.light = 1.0
	if AudioSys.instance != null and not ambient:
		AudioSys.instance.set_movement(clampf(me.vel.length() / 160.0, 0.0, 1.0) if me != null and not session.paused else 0.0)
	_bond_t -= delta
	# ---- adapt quality to the device
	if _auto_quality and not ambient and view.quality > 0 and view.time > 6.0:
		if Engine.get_frames_per_second() < 31.0:
			_slow_t += delta
			if _slow_t > 4.0:
				_slow_t = 0.0
				view.set_quality(view.quality - 1)
				app.toast("Graphics detail lowered to keep the game smooth.", "neutral")
		else:
			_slow_t = maxf(_slow_t - delta, 0.0)
	# ---- connection and end of game
	if session.kind == "net":
		var ok: bool = bool(session.status().get("connected", true))
		if not ok and not _net_lost and not session.is_finished():
			_net_lost = true
			app.open("net_status", {"reason": "Connection lost"})
		elif ok:
			_net_lost = false
	if not ambient and session.kind != "replay" and session.is_finished():
		if _finish_t < 0.0:
			_finish_t = 2.6
		_finish_t -= delta
		if _finish_t <= 0.0:
			set_process(false)
			app.finish_run()
			return
	view.update_view(delta)
	if session.kind != "local":
		# mirrored worlds are not stepped locally: fade hit flashes here
		for o in view.visible_orgs:
			for c in o.cells:
				if c.flash > 0.0:
					c.flash = maxf(c.flash - delta, 0.0)


func _read_move(me: Organism) -> Vector2:
	if test_move != Vector2.INF:
		return test_move
	var mv := Vector2.ZERO
	if _key("left") or Input.is_key_pressed(KEY_LEFT):
		mv.x -= 1.0
	if _key("right") or Input.is_key_pressed(KEY_RIGHT):
		mv.x += 1.0
	if _key("up") or Input.is_key_pressed(KEY_UP):
		mv.y -= 1.0
	if _key("down") or Input.is_key_pressed(KEY_DOWN):
		mv.y += 1.0
	if mv != Vector2.ZERO:
		return mv.normalized()
	if hud.stick_vec != Vector2.ZERO:
		return hud.stick_vec
	if hud.steer_active:
		return hud.steer_vector(view.world_to_screen(session.view_pos(me)), me.radius * view.zoom)
	var pad := Vector2(Input.get_joy_axis(0, JOY_AXIS_LEFT_X), Input.get_joy_axis(0, JOY_AXIS_LEFT_Y))
	if pad.length() > 0.2:
		return pad.limit_length(1.0)
	if not hud.touch_ui and (Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT) or (_mouse_move and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and hud._held.is_empty())):
		var d: Vector2 = get_viewport().get_mouse_position() - view.world_to_screen(session.view_pos(me))
		if d.length() > me.radius * view.zoom * 0.6:
			return d.normalized() * clampf(d.length() / 160.0, 0.3, 1.0)
	return Vector2.ZERO


func _unhandled_input(event: InputEvent) -> void:
	if ambient or ui_blocked or session == null:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var code: int = event.keycode
		var phys: int = event.physical_keycode
		for action in ["pause", "evolve", "divide", "editor", "interact", "ability1", "ability2", "ability3"]:
			var want: int = int(_keys.get(action, 0))
			if want > 0 and (want == code or want == phys):
				_do_action(action)
				get_viewport().set_input_as_handled()
				return
		if code == KEY_SPACE:
			press_ability(0)
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_by(1.1)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_by(1.0 / 1.1)
	elif event is InputEventMagnifyGesture:
		zoom_by(event.factor)
	elif event is InputEventJoypadButton and event.pressed:
		match event.button_index:
			JOY_BUTTON_A:
				press_ability(0)
			JOY_BUTTON_B:
				press_ability(1)
			JOY_BUTTON_X:
				press_ability(2)
			JOY_BUTTON_Y:
				open_evolve()
			JOY_BUTTON_RIGHT_SHOULDER:
				quick_grow()
			JOY_BUTTON_START:
				request_pause()


func _do_action(action: String) -> void:
	match action:
		"pause":
			request_pause()
		"evolve":
			open_evolve()
		"divide":
			quick_grow()
		"editor":
			open_editor()
		"interact":
			var acts: Array = context_actions()
			if not acts.is_empty():
				do_context(String(acts[0][0]))
		"ability1":
			press_ability(0)
		"ability2":
			press_ability(1)
		"ability3":
			press_ability(2)


## Pinch / wheel: factor > 1 zooms in.
func zoom_by(factor: float) -> void:
	zoom_user = clampf(zoom_user / maxf(factor, 0.01), 0.6, 1.5)


# ---------------------------------------------------------------- player actions

func request_pause() -> void:
	if session.kind == "replay":
		app.leave_game()
	else:
		app.pause_game()


func press_ability(i: int) -> void:
	var me: Organism = session.me()
	if me == null or i >= me.abilities.size():
		return
	var aid: String = me.abilities[i]
	if float(me.cooldowns.get(aid, 0.0)) > 0.0:
		return
	if me.energy < float(Content.abilities[aid].get("energy", 0.0)):
		AudioSys.sfx("ui_error", 0.5)
		hud.banner("Not enough energy", "bad")
		return
	_bits |= 1 << i


func _open_ingame(id: String) -> void:
	if session.me() == null or app.top_screen() != null:
		return
	if session.can_pause() and String(info.get("kind", "")) in PAUSING_KINDS:
		session.paused = true
	if app.open(id) == null:
		session.paused = false


func open_evolve() -> void:
	var me: Organism = session.me()
	if me == null:
		return
	_open_ingame("evolve")


func open_editor() -> void:
	_open_ingame("editor")


## The cell type the quick Grow button would add: the unlocked type the body has least of.
func grow_type() -> String:
	var me: Organism = session.me()
	if me == null:
		return ""
	var best: String = ""
	var best_n: int = 1000000
	for t in Content.cell_ids:
		if t == "core" or not Evolution.unlocked(me, t):
			continue
		var n: int = int(me.type_counts.get(t, 0))
		if t == "structural":
			n += 2      # filler: only when nothing more useful is behind
		if n < best_n:
			best_n = n
			best = t
	return best


func grow_cost() -> float:
	var me: Organism = session.me()
	var t: String = grow_type()
	return Evolution.div_cost(me, t) if me != null and t != "" else 0.0


func grow_blocker() -> String:
	var me: Organism = session.me()
	var t: String = grow_type()
	if me == null or t == "":
		return "unavailable"
	var err: String = Evolution.can_divide(me, t)
	if err == "not enough biomass":
		return "need %d biomass" % int(ceil(Evolution.div_cost(me, t)))
	return err


func quick_grow() -> void:
	var me: Organism = session.me()
	if me == null:
		return
	var t: String = grow_type()
	var err: String = grow_blocker()
	if err == "":
		err = session.divide(t, Vector2i.ZERO, true)
	if err != "":
		AudioSys.sfx("ui_error", 0.5)
		hud.banner(err.capitalize(), "bad")


func _nearest_ally() -> Organism:
	var me: Organism = session.me()
	if me == null:
		return null
	var best: Organism = null
	var best_d: float = 1.0e9
	for o in view.visible_orgs:
		if o == me or not o.alive or o.is_boss:
			continue
		var ally: bool = (o.owner >= 0 and not session.sim.hostile(me, o)) or me.bonds.has(o.id)
		if not ally:
			continue
		var d: float = o.pos.distance_to(me.pos) - o.radius - me.radius
		if d < best_d:
			best_d = d
			best = o
	return best if best_d < 90.0 else null


## Situational actions: [[id, label], ...] (bonding, sharing, releasing).
func context_actions() -> Array:
	var me: Organism = session.me()
	var out: Array = []
	if me == null:
		return out
	if _bond_t > 0.0 and session.sim.orgs.has(_bond_from) and not me.bonds.has(_bond_from):
		out.append(["accept", "Accept bond"])
	var ally: Organism = _nearest_ally()
	if ally != null and not me.bonds.has(ally.id) and out.is_empty():
		out.append(["bond", "Bond"])
	if ally != null and (me.bonds.has(ally.id) or out.is_empty()):
		out.append(["share", "Give energy"])
	if not me.bonds.is_empty():
		out.append(["unbond", "Unbond"])
	return out.slice(0, 2)


func do_context(id: String) -> void:
	var me: Organism = session.me()
	if me == null:
		return
	var ally: Organism = _nearest_ally()
	var err: String = ""
	match id:
		"accept":
			err = session.bond(_bond_from)
			_bond_t = 0.0
		"bond":
			if ally != null:
				err = session.bond(ally.id)
				if err == "":
					hud.banner("Bond offered to %s" % ally.name, "neutral")
		"share":
			if ally != null:
				err = session.transfer(ally.id, "energy", maxf(me.energy * 0.25, 1.0))
		"unbond":
			err = session.unbond()
	if err != "":
		AudioSys.sfx("ui_error", 0.5)
		hud.banner(err.capitalize(), "bad")


func replay_next_highlight() -> void:
	var rs: ReplaySession = session as ReplaySession
	if rs == null or rs.highlights.is_empty():
		return
	for h in rs.highlights:
		if float(h["t"]) > rs.t + 1.0:
			rs.seek(maxf(float(h["t"]) - 3.0, 0.0))
			rs.playing = true
			hud.banner(String(h["text"]), "good")
			view.clear_fx()
			return
	rs.seek(0.0)
	view.clear_fx()


# ---------------------------------------------------------------- mood

func _update_threat(f: Organism) -> void:
	var t: float = 0.0
	var sim: Sim = session.sim
	if sim.time - f.last_hit_t < 4.0:
		t = 0.8
	for o in view.visible_orgs:
		if o == f:
			continue
		if o.is_boss:
			t = maxf(t, 1.0)
		elif sim.hostile(f, o) and o.pos.distance_to(f.pos) < 420.0 and float(o.stats.get("power", 0.0)) > float(f.stats.get("power", 0.0)) and int(o.type_counts.get("offensive", 0)) > 0:
			t = maxf(t, 0.6)
	_threat = lerpf(_threat, t, 0.2)
	if AudioSys.instance != null:
		AudioSys.instance.set_intensity(_threat if not ambient else 0.0)


# ---------------------------------------------------------------- simulation events

func _on_event(e: Dictionary) -> void:
	var k: String = String(e.get("k", ""))
	var p := Vector2(float(e.get("x", 0.0)), float(e.get("y", 0.0)))
	var f: Organism = session.focus()
	var fid: int = f.id if f != null else -1
	var mine: bool = int(e.get("id", -2)) == fid
	var my_slot: bool = e.has("slot") and int(e["slot"]) == session.my_slot
	var lp: Vector2 = view.cam
	var quiet: bool = ambient
	match k:
		"eat":
			var ft: int = int(e.get("f", 0))
			var col: Color = view._food_col[ft] if ft < view._food_col.size() else Color.WHITE
			view.spark(p, col, 3, 40.0, 2.0, 0.4)
			if mine and not quiet:
				if ft == 5:
					AudioSys.sfx("gene", 0.8)
					view.text(p, "+DNA", Color("9ff6ff"))
				else:
					AudioSys.sfx("eat_big" if ft == 4 else "eat", 0.55, 0.9 + randf() * 0.25)
		"hit":
			view.spark(p, Color(1.0, 0.85, 0.6), 4, 90.0, 2.2, 0.35)
			if quiet:
				return
			if mine:
				view.hurt = minf(view.hurt + 0.45, 1.0)
				view.shake = minf(view.shake + 0.25, 0.8)
				AudioSys.sfx("hurt", 0.7)
				if AudioSys.instance != null:
					AudioSys.instance.haptic(30)
			elif int(e.get("by", -2)) == fid:
				AudioSys.sfx("hit", 0.6)
		"cell_die":
			view.spark(p, OrganismDraw.type_color(String(e.get("t", "core"))), 9, 110.0, 3.0, 0.7)
			view.ring(p, Color(1, 1, 1, 0.5), 26.0, 0.4)
			if not quiet:
				AudioSys.sfx_at("cell_die", p, lp)
		"die":
			view.spark(p, Color(1.0, 0.7, 0.6), 18, 150.0, 3.5, 1.0)
			view.ring(p, Color(1.0, 0.6, 0.5, 0.7), 70.0, 0.7)
			if quiet:
				return
			AudioSys.sfx_at("die", p, lp)
			if int(e.get("by", -2)) == fid and (int(e.get("owner", -1)) >= 0 or String(e.get("boss", "")) != "" or int(e.get("cells", 1)) >= 3):
				hud.banner("Consumed %s" % String(e.get("name", "a rival")), "good")
		"divide":
			view.ring(p, Color(0.6, 1.0, 0.8, 0.8), 34.0, 0.5)
			if mine and not quiet:
				AudioSys.sfx("divide", 0.8)
		"regrow":
			view.ring(p, Color(1.0, 0.7, 0.9, 0.6), 20.0, 0.4)
		"mutate":
			view.ring(p, Color(0.5, 0.95, 1.0, 0.9), 60.0, 0.8)
			view.spark(p, Color(0.6, 1.0, 1.0), 12, 100.0, 2.5, 0.9)
			if mine and not quiet:
				var rare: bool = String(e.get("rarity", "")) in ["rare", "viral"]
				AudioSys.sfx("mutate_rare" if rare else "mutate", 0.9)
				hud.banner("Evolved: %s" % String(Content.mutations.get(e.get("m", ""), {}).get("name", "new trait")), "good")
		"stage":
			view.ring(p, Color(1.0, 0.9, 0.5, 0.9), 150.0, 1.2)
			view.ring(p, Color(1.0, 1.0, 1.0, 0.7), 90.0, 0.9)
			if mine and not quiet:
				AudioSys.sfx("stage_up", 1.0)
				hud.banner("Stage %d reached" % int(e.get("stage", 1)), "good")
		"offer":
			if mine and not quiet:
				AudioSys.sfx("objective", 0.5, 1.3)
				hud.banner("New trait ready: tap Evolve", "good")
		"infect":
			view.spark(p, Color(0.85, 0.55, 1.0), 6, 50.0, 2.0, 0.6)
			if mine and not quiet:
				AudioSys.sfx("infect", 0.8)
				hud.banner("Infected by %s" % String(Content.viruses.get(e.get("v", ""), {}).get("name", "a virus")), "bad")
		"symptom":
			view.spark(p, Color(1.0, 0.4, 0.6), 5, 60.0, 2.0, 0.5)
			if mine and not quiet:
				AudioSys.sfx("symptom", 0.6)
		"recover":
			view.ring(p, Color(0.6, 1.0, 0.7, 0.8), 30.0, 0.6)
			if mine and not quiet:
				AudioSys.sfx("recover", 0.8)
				hud.banner("Infection cleared", "good")
		"immune":
			view.ring(p, Color(0.95, 0.95, 1.0, 0.7), 18.0, 0.35)
		"viral_gift":
			if mine and not quiet:
				hud.banner("The virus rewrote your genes", "good")
		"side_effect":
			if mine and not quiet:
				hud.banner("Viral scarring", "bad")
		"heal":
			view.spark(p, Color(0.6, 1.0, 0.7), 8, 40.0, 2.5, 0.8)
			if mine and not quiet:
				AudioSys.sfx("heal", 0.7)
		"ability":
			_ability_fx(String(e.get("a", "")), p, float(e.get("r", 20.0)), mine, lp)
		"ambush":
			view.ring(p, Color(1.0, 0.3, 0.3, 0.9), 40.0, 0.4)
		"latch":
			view.ring(p, Color(1.0, 0.5, 0.7, 0.9), 30.0, 0.5)
		"fragment", "promote":
			view.ring(p, Color(1, 1, 1, 0.5), 30.0, 0.5)
		"reproduce":
			view.ring(p, Color(1.0, 0.75, 0.85, 0.9), 50.0, 0.8)
			if mine and not quiet:
				AudioSys.sfx("divide", 0.9, 0.8)
				hud.banner("Offspring released", "good")
		"bond":
			view.ring(p, Color(0.6, 1.0, 0.8, 0.9), 60.0, 0.8)
			if not quiet and (mine or int(e.get("other", -2)) == fid):
				AudioSys.sfx("bond", 0.9)
				hud.banner("Bonded", "good")
		"bond_request":
			if not quiet and int(e.get("other", -2)) == fid and session.me() != null:
				_bond_from = int(e.get("id", -1))
				_bond_t = 8.0
				var from: Organism = session.sim.orgs.get(_bond_from)
				hud.banner("%s wants to bond" % (from.name if from != null and from.name != "" else "An ally"), "good")
		"unbond":
			if not quiet and (mine or int(e.get("other", -2)) == fid):
				AudioSys.sfx("unbond", 0.8)
		"transfer":
			var p2 := Vector2(float(e.get("x2", p.x)), float(e.get("y2", p.y)))
			for i in 6:
				view.spark(p.lerp(p2, i / 5.0), Color(1.0, 0.9, 0.5), 1, 10.0, 3.0, 0.6)
		"env_warn":
			if not quiet and p.distance_to(lp) < float(e.get("r", 500.0)) + 900.0:
				var ed: Dictionary = Content.events.get(e.get("e", ""), {})
				AudioSys.sfx("env_warn", 0.7)
				hud.banner("%s approaching" % String(ed.get("name", "Something")), String(ed.get("tone", "neutral")))
		"env_start":
			if not quiet and f != null and p.distance_to(f.pos) < float(e.get("r", 500.0)) + 200.0:
				var tone: String = String(Content.events.get(e.get("e", ""), {}).get("tone", "neutral"))
				AudioSys.sfx("env_good" if tone == "good" else "env_bad", 0.7)
		"boss_spawn":
			if not quiet:
				AudioSys.sfx("boss_spawn", 1.0)
				hud.banner("%s has appeared" % String(e.get("name", "A boss")), "bad")
		"boss_telegraph":
			view.ring(p, Color(1.0, 0.25, 0.2, 0.9), 120.0, maxf(float(e.get("t", 0.6)), 0.3))
			var dir := Vector2(float(e.get("dx", 0.0)), float(e.get("dy", 0.0)))
			if dir != Vector2.ZERO:
				for i in 6:
					view.spark(p + dir * (60.0 + i * 50.0), Color(1.0, 0.3, 0.25), 1, 5.0, 5.0, 0.7)
			if not quiet:
				AudioSys.sfx_at("boss_telegraph", p, lp, 1400.0)
		"boss_down":
			if not quiet:
				AudioSys.sfx("victory", 0.9)
				hud.banner("Boss defeated", "good")
		"announce":
			if not quiet and (not e.has("slot") or int(e["slot"]) < 0 or my_slot):
				hud.banner(String(e.get("text", "")), String(e.get("tone", "neutral")))
		"objective":
			if not quiet:
				AudioSys.sfx("objective", 0.9)
				hud.banner("Objective complete: +%d DNA" % int(e.get("reward", 0)), "good")
		"discover":
			if not quiet and my_slot:
				var key: String = String(e.get("what", ""))
				var nm: String = String(Content.bosses.get(key, Content.species.get(key, {})).get("name", key))
				Profile.discover("boss" if bool(e.get("boss", false)) else "species", key)
				hud.banner("Discovered: %s" % nm, "neutral")
		"biome":
			if mine:
				Profile.discover("biome", String(e.get("biome", "")))
		"inherit":
			if not quiet and my_slot:
				AudioSys.sfx("respawn", 0.9)
				hud.banner("Your lineage lives on in your offspring", "good")
		"respawn":
			if not quiet and my_slot:
				AudioSys.sfx("respawn", 0.9)
				hud.banner("Reborn as a spore. Feed to regrow.", "neutral")
		"eliminated":
			if quiet:
				return
			if my_slot:
				AudioSys.sfx("defeat", 0.8)
				hud.banner("You were consumed", "bad")
			else:
				hud.banner("%s was eliminated" % String(e.get("name", "A rival")), "neutral")
		"collapse_warn":
			if not quiet:
				AudioSys.sfx("env_warn", 0.9)
				hud.banner("%s is about to collapse" % String(Content.biomes.get(e.get("biome", ""), {}).get("name", "A biome")), "bad")
		"collapse":
			if not quiet:
				AudioSys.sfx("env_bad", 0.9)
				hud.banner("%s is collapsing. Get out." % String(Content.biomes.get(e.get("biome", ""), {}).get("name", "A biome")), "bad")
		"match_end":
			if not quiet:
				hud.banner("%s wins" % String(e.get("name", "Nobody")) if String(e.get("name", "")) != "" else "Match over", "good")
		"notice":
			if not quiet:
				app.toast(String(e.get("text", "")), String(e.get("tone", "neutral")))


func _ability_fx(a: String, p: Vector2, r: float, mine: bool, lp: Vector2) -> void:
	match a:
		"burst", "jet":
			view.spark(p, Color(0.8, 0.95, 1.0), 10, 160.0, 2.5, 0.5)
		"discharge":
			var rad: float = float(Content.abilities["discharge"].get("radius", 110.0))
			view.ring(p, Color(0.7, 0.9, 1.0, 1.0), rad, 0.45)
			view.ring(p, Color(1, 1, 1, 0.9), rad * 0.6, 0.3)
			view.spark(p, Color(0.8, 0.95, 1.0), 16, 260.0, 2.5, 0.4)
		"toxin_cloud":
			view.spark(p, Color(0.6, 0.95, 0.3), 14, 70.0, 4.0, 1.2)
		"suction":
			view.ring(p, Color(0.8, 0.9, 1.0, 0.6), float(Content.abilities["suction"].get("radius", 200.0)), 0.6)
		"camouflage":
			view.ring(p, Color(0.5, 0.6, 0.7, 0.6), r + 20.0, 0.6)
		"shed":
			view.spark(p, Color(1, 1, 1), 10, 120.0, 3.0, 0.6)
		"mend":
			view.ring(p, Color(0.6, 1.0, 0.7, 0.8), float(Content.abilities["mend"].get("radius", 160.0)), 0.7)
		"latch":
			view.ring(p, Color(1.0, 0.5, 0.7, 0.8), r + 30.0, 0.4)
	if ambient:
		return
	if mine:
		AudioSys.sfx("ability_" + a, 0.9)
		if AudioSys.instance != null:
			AudioSys.instance.haptic(18)
	else:
		AudioSys.sfx_at("ability_" + a, p, lp)


# ---------------------------------------------------------------- automation

func test_state() -> Dictionary:
	var st: Dictionary = {"mode": session.mode_kind, "session": session.kind, "t": snappedf(session.sim.time, 0.01), "orgs": session.sim.list.size(),
		"finished": session.is_finished(), "paused": session.paused, "quality": view.quality, "zoom": snappedf(view.zoom, 0.01)}
	st["draw_ms"] = snappedf(_draw_ms, 0.01)
	st["frame_ms"] = snappedf(_frame_ms, 0.01)
	if session is LocalSession:
		st["sim_ms"] = snappedf((session as LocalSession)._load / 1000.0, 0.01)
		st["far_iv"] = session.sim._far_iv
	var me: Organism = session.me()
	st["alive"] = me != null
	if me != null:
		Evolution.update_offers(me)
		st.merge({"cells": me.cells.size(), "energy": snappedf(me.energy, 0.1), "biomass": snappedf(me.biomass, 0.1), "dna": snappedf(me.dna, 0.1),
			"stage": me.stage, "offers": me.offers.size(), "mutations": me.genome.mutations.size(), "x": snappedf(me.pos.x, 0.1), "y": snappedf(me.pos.y, 0.1),
			"abilities": me.abilities.size(), "name": me.name})
	var f: Organism = session.focus()
	if f != null and me == null:
		st["spectating"] = f.name
	if hud != null:
		st["hud"] = hud.test_buttons()
	var stt: Dictionary = session.status()
	st["connected"] = bool(stt.get("connected", true))
	st["ping"] = int(stt.get("ping_ms", 0))
	return st


func test_command(cmd: String, arg: String) -> void:
	var me: Organism = session.me()
	match cmd:
		"move":
			var xy: PackedStringArray = arg.replace(";", ",").split(",")
			test_move = Vector2(float(xy[0]), float(xy[1])) if xy.size() == 2 else Vector2.INF
		"stop":
			test_move = Vector2.INF
		"evolve":
			# "evolve:<trait id>" unlocks that trait; "evolve:<n>" the n-th trait that is ready
			if me != null:
				Evolution.update_offers(me)
				if Content.mutations.has(arg):
					session.evolve(arg)
				elif not me.offers.is_empty():
					session.evolve(String(me.offers[clampi(int(arg), 0, me.offers.size() - 1)]))
		"grow":
			quick_grow()
		"ability":
			press_ability(int(arg))
		"zoom":
			zoom_user = clampf(float(arg), 0.6, 1.5)
		"spectate":
			session.spectate_next(1)
		"quality":
			_auto_quality = false
			view.set_quality(int(arg))
