class_name Hud
extends Control
## In-game heads-up display and touch controls, drawn procedurally. One Control handles all
## pointers itself so that several fingers work at once (stick + ability + pinch), which ordinary
## buttons cannot do. Mouse, keyboard and gamepad go through Game.

const STICK_R: float = 78.0

var game: Game
var session: Session
var left_handed: bool = false
var sensitivity: float = 1.0
var touch_ui: bool = false           # show the stick base and larger buttons
var show_fps: bool = false

# pointer state
var follow: bool = true              # touch steering: true = swim toward the finger, false = floating joystick
var steer_active: bool = false       # follow mode: a finger is down on the world
var steer_pos: Vector2 = Vector2.ZERO
var stick_id: int = -1000
var stick_origin: Vector2 = Vector2.ZERO
var stick_vec: Vector2 = Vector2.ZERO
var _held: Dictionary = {}           # pointer id -> button id
var _free: Dictionary = {}           # pointer id -> position (pinch candidates)
var _pinch_d: float = 0.0
var _buttons: Array = []             # [{id, c: Vector2, r: float, rect: Rect2, on: bool}]
var _banners: Array = []             # [{text, tone, t}]
var _hint: String = ""
var _hint_t: float = 0.0
var _font: Font
var _panel: StyleBoxFlat
var _pill: StyleBoxFlat
var _pill_hot: StyleBoxFlat
var _mini: ImageTexture
var _mini_sim: Sim
var _pulse: float = 0.0
var _seeking: bool = false
var _warn: Array = []                # status chips this frame: [icon, text, color]
var _warn_t: float = 0.0
var _ins: Vector4 = Vector4.ZERO
var _ctx: Array = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font = ThemeDB.fallback_font
	_panel = UI.box(Color(0.02, 0.07, 0.10, 0.62), 16, Color(0.45, 0.94, 0.82, 0.18), 1, 10)
	_pill = UI.box(Color(0.03, 0.10, 0.14, 0.72), 30, Color(0.45, 0.94, 0.82, 0.35), 2, 8)
	_pill_hot = UI.box(Color(0.10, 0.42, 0.38, 0.92), 30, UI.ACCENT, 2, 8)


func banner(text: String, tone: String = "neutral") -> void:
	if text == "":
		return
	for b in _banners:
		if b["text"] == text:
			b["t"] = 0.0
			return
	_banners.append({"text": text, "tone": tone, "t": 0.0})
	if _banners.size() > 3:
		_banners.pop_front()


func hint(text: String, seconds: float = 6.0) -> void:
	_hint = text
	_hint_t = seconds


func reset_input() -> void:
	stick_id = -1000
	stick_vec = Vector2.ZERO
	steer_active = false
	_free.clear()
	_held.clear()
	_free.clear()
	_seeking = false


func _process(delta: float) -> void:
	_pulse += delta
	_hint_t -= delta
	for b in _banners:
		b["t"] += delta
	while not _banners.is_empty() and float(_banners[0]["t"]) > 4.2:
		_banners.pop_front()
	_warn_t -= delta
	if _warn_t <= 0.0:
		_warn_t = 0.25
		_update_status()
	_layout()
	queue_redraw()


# ---------------------------------------------------------------- layout

func _add(id: String, c: Vector2, r: float, on: bool = true, rect: Rect2 = Rect2()) -> void:
	_buttons.append({"id": id, "c": c, "r": r, "rect": rect, "on": on})


## Centres of the buttons currently shown, by id, for automated tests.
func test_buttons() -> Dictionary:
	var out: Dictionary = {}
	for b in _buttons:
		if bool(b["on"]):
			var r: Rect2 = b["rect"]
			var c: Vector2 = r.get_center() if r.size.x > 0.0 else b["c"]
			out[String(b["id"])] = [c.x, c.y]
	return out


func _layout() -> void:
	_buttons.clear()
	_ins = UI.safe_insets(get_viewport())
	var w: float = size.x
	var h: float = size.y
	var right: float = w - _ins.z - 22.0
	var left: float = _ins.x + 22.0
	var top: float = _ins.y + 16.0
	var bottom: float = h - _ins.w - 22.0
	_add("pause", Vector2((left + 34.0) if left_handed else (right - 34.0), top + 34.0), 34.0)
	if session.kind == "replay":
		var y: float = bottom - 40.0
		_add("r_play", Vector2(left + 36.0, y), 36.0)
		_add("r_speed", Vector2(left + 116.0, y), 36.0)
		_add("r_next", Vector2(right - 36.0, y), 36.0)
		_add("r_seek", Vector2.ZERO, 0.0, true, Rect2(left + 164.0, y - 30.0, maxf(right - left - 164.0 - 84.0, 60.0), 60.0))
		return
	var me: Organism = session.me()
	if me == null:
		if session.mode_kind != "ambient":
			_add("spec_prev", Vector2(w * 0.5 - 150.0, bottom - 40.0), 38.0)
			_add("spec_next", Vector2(w * 0.5 + 150.0, bottom - 40.0), 38.0)
		return
	# action cluster on the dominant-hand side
	var sx: float = -1.0 if not left_handed else 1.0
	var ax: float = right if not left_handed else left
	var ar: float = 50.0 if touch_ui else 42.0
	var pos: Array = [Vector2(ax + sx * 74.0, bottom - 64.0), Vector2(ax + sx * 190.0, bottom - 50.0), Vector2(ax + sx * 60.0, bottom - 182.0)]
	for i in 3:
		_add("ab%d" % i, pos[i], ar, i < me.abilities.size())
	var py: float = bottom - 290.0
	var pw: float = 190.0
	var px: float = (ax - pw) if not left_handed else ax
	_add("grow", Vector2.ZERO, 0.0, true, Rect2(px, py, pw, 62.0))
	_add("editor", Vector2(px + (-44.0 if not left_handed else pw + 44.0), py + 31.0), 31.0)
	py -= 74.0
	# the DNA tree is always one tap away; the button pulses when a trait can be unlocked
	Evolution.update_offers(me)
	_add("evolve", Vector2.ZERO, 0.0, true, Rect2(px, py, pw, 62.0))
	py -= 74.0
	_ctx = game.context_actions()
	for act in _ctx:
		_add("ctx:" + String(act[0]), Vector2.ZERO, 0.0, true, Rect2(px, py, pw, 62.0))
		py -= 74.0


func _hit(p: Vector2) -> String:
	for b in _buttons:
		if not b["on"]:
			continue
		if float(b["r"]) > 0.0:
			if p.distance_to(b["c"]) <= float(b["r"]) + 10.0:
				return b["id"]
		elif (b["rect"] as Rect2).grow(6.0).has_point(p):
			return b["id"]
	return ""


func _stick_zone(p: Vector2) -> bool:
	if session.me() == null or session.kind == "replay":
		return false
	var on_side: bool = p.x < size.x * 0.55 if not left_handed else p.x > size.x * 0.45
	return on_side and p.y > size.y * 0.32


# ---------------------------------------------------------------- pointers

func _input(event: InputEvent) -> void:
	if game == null or game.ui_blocked or game.ambient:
		return
	if event is InputEventScreenTouch:
		touch_ui = true
		if event.pressed:
			if _pointer_down(event.index, event.position):
				get_viewport().set_input_as_handled()
		else:
			_pointer_up(event.index, event.position)
	elif event is InputEventScreenDrag:
		_pointer_move(event.index, event.position)
	elif event is InputEventMouseButton and event.device != InputEvent.DEVICE_ID_EMULATION:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				var id: String = _hit(event.position)
				if id != "":
					_held[-1] = id
					_press(id, event.position)
					get_viewport().set_input_as_handled()
			else:
				if _held.has(-1):
					_held.erase(-1)
				_seeking = false
	elif event is InputEventMouseMotion and event.device != InputEvent.DEVICE_ID_EMULATION:
		if _seeking and (event.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
			_seek_to(event.position)


func _pointer_down(idx: int, p: Vector2) -> bool:
	var id: String = _hit(p)
	if id != "":
		_held[idx] = id
		_press(id, p)
		return true
	if not follow and stick_id == -1000 and _stick_zone(p):
		stick_id = idx
		stick_origin = p
		stick_vec = Vector2.ZERO
		return true
	_free[idx] = p
	if _free.size() == 2:
		var k: Array = _free.keys()
		_pinch_d = (_free[k[0]] as Vector2).distance_to(_free[k[1]])
	_update_steer()
	return follow and steer_active


func _pointer_move(idx: int, p: Vector2) -> void:
	if idx == stick_id:
		var d: Vector2 = p - stick_origin
		var r: float = STICK_R / maxf(sensitivity, 0.3)
		if d.length() > r * 1.35:
			# floating stick: the base follows a finger that travels far
			stick_origin = p - d.normalized() * r * 1.35
			d = p - stick_origin
		stick_vec = (d / r).limit_length(1.0)
		if stick_vec.length() < 0.12:
			stick_vec = Vector2.ZERO
	elif _held.get(idx, "") == "r_seek":
		_seek_to(p)
	elif _free.has(idx):
		_free[idx] = p
		_update_steer()
		if _free.size() == 2:
			var k: Array = _free.keys()
			var d2: float = (_free[k[0]] as Vector2).distance_to(_free[k[1]])
			if _pinch_d > 10.0 and d2 > 10.0:
				game.zoom_by(d2 / _pinch_d)
			_pinch_d = d2


func _pointer_up(idx: int, _p: Vector2) -> void:
	if idx == stick_id:
		stick_id = -1000
		stick_vec = Vector2.ZERO
	_held.erase(idx)
	_free.erase(idx)
	_update_steer()
	_seeking = false


## Follow mode: exactly one finger on the world steers toward it; two fingers pinch-zoom instead.
func _update_steer() -> void:
	steer_active = follow and _free.size() == 1 and session != null and session.me() != null and session.kind != "replay"
	if steer_active:
		steer_pos = _free.values()[0]


## Movement input from touch steering, given where the player's organism is on screen. Zero when idle.
func steer_vector(me_screen: Vector2, me_radius_px: float) -> Vector2:
	if not steer_active:
		return Vector2.ZERO
	var d: Vector2 = steer_pos - me_screen
	var dist: float = d.length()
	if dist < me_radius_px * 0.5 + 6.0:
		return Vector2.ZERO
	var full: float = 110.0 / maxf(sensitivity, 0.3)
	return d / dist * clampf(dist / full, 0.4, 1.0)


func _press(id: String, p: Vector2) -> void:
	match id:
		"pause":
			game.request_pause()
		"ab0", "ab1", "ab2":
			game.press_ability(int(id.substr(2)))
		"grow":
			game.quick_grow()
		"editor":
			game.open_editor()
		"evolve":
			game.open_evolve()
		"ctx:accept", "ctx:bond", "ctx:share", "ctx:unbond":
			game.do_context(id.substr(4))
		"spec_prev":
			session.spectate_next(-1)
		"spec_next":
			session.spectate_next(1)
		"r_play":
			var rs: ReplaySession = session as ReplaySession
			if rs.t >= rs.length - 0.05:
				rs.seek(0.0)
			rs.playing = not rs.playing
		"r_speed":
			var rs2: ReplaySession = session as ReplaySession
			rs2.speed = 2.0 if rs2.speed == 1.0 else (4.0 if rs2.speed == 2.0 else (0.5 if rs2.speed == 4.0 else 1.0))
		"r_next":
			game.replay_next_highlight()
		"r_seek":
			_seeking = true
			_seek_to(p)
	if id != "r_seek":
		AudioSys.sfx("ui_click", 0.4)


func _seek_to(p: Vector2) -> void:
	for b in _buttons:
		if b["id"] == "r_seek":
			var r: Rect2 = b["rect"]
			var rs: ReplaySession = session as ReplaySession
			rs.seek(clampf((p.x - r.position.x) / maxf(r.size.x, 1.0), 0.0, 1.0) * rs.length)
			game.view.clear_fx()


# ---------------------------------------------------------------- status

func _update_status() -> void:
	_warn.clear()
	var me: Organism = session.focus()
	if me == null:
		return
	var inf: int = 0
	var sym: int = 0
	for c in me.cells:
		var l: int = c.infection_level()
		if l > 0:
			inf += 1
		if l > 1:
			sym += 1
	if sym > 0:
		_warn.append(["burst_virus", "Infection spreading", UI.DANGER])
	elif inf > 0:
		_warn.append(["mutagen", "Infected", Color("d59bff")])
	if me.starving:
		_warn.append(["bolt", "Starving", UI.DANGER])
	var env: Dictionary = me.env if not me.env.is_empty() else game.focus_env
	if not env.is_empty():
		var bal: Dictionary = Content.balance
		var temp: float = float(env.get("temp", 0.5))
		if temp < float(bal["temp_ok_low"]) - float(me.stats.get("cold_tol", 0.0)):
			_warn.append(["depths", "Too cold", Color("8ec5ff")])
		elif temp > float(bal.get("temp_ok_high", 0.7)) + float(me.stats.get("heat_tol", 0.0)):
			_warn.append(["vents", "Too hot", Color("ffa25c")])
		if float(env.get("oxygen", 1.0)) < float(bal["oxygen_ok"]) and not me.flags.has("anaerobic"):
			_warn.append(["warning", "Low oxygen", UI.ACCENT2])
		if float(env.get("toxic", 0.0)) > 0.2:
			_warn.append(["toxin", "Toxic water", Color("b6f25c")])
	if me.effects.has("camo"):
		_warn.append(["hide", "Hidden", UI.DIM])
	if not me.bonds.is_empty():
		_warn.append(["people", "Bonded", UI.GOOD])
	if me.attach_to >= 0:
		_warn.append(["hook", "Latched on", UI.ACCENT2])


# ---------------------------------------------------------------- drawing

func _txt(p: Vector2, s: String, fs: int, col: Color = UI.TEXT, align: int = 0, outline: bool = true) -> float:
	var w: float = _font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var q: Vector2 = p
	if align == 1:
		q.x -= w * 0.5
	elif align == 2:
		q.x -= w
	if outline:
		draw_string_outline(_font, q, s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 5, Color(0, 0.02, 0.04, 0.75))
	draw_string(_font, q, s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
	return w


func _bar(r: Rect2, f: float, col: Color) -> void:
	draw_rect(r, Color(0, 0, 0, 0.5))
	draw_rect(Rect2(r.position, Vector2(r.size.x * clampf(f, 0.0, 1.0), r.size.y)), col)
	draw_rect(r, Color(1, 1, 1, 0.16), false, 1.0)


func _draw() -> void:
	if session == null or game.ambient:
		return
	var w: float = size.x
	var h: float = size.y
	var left: float = _ins.x + 16.0
	var right: float = w - _ins.z - 16.0
	var top: float = _ins.y + 14.0
	var bottom: float = h - _ins.w - 16.0
	var me: Organism = session.me()
	var f: Organism = session.focus()
	var px: float = left if not left_handed else left + 86.0
	# ---- vitals
	if f != null:
		var pr := Rect2(px, top, 262.0, 150.0)
		draw_style_box(_panel, pr)
		var st: Dictionary = f.stats
		var rows: Array = [["heart", f.hp_cache, Color("ff7b86")], ["bolt", f.energy / maxf(float(st.get("energy_cap", 1.0)), 1.0), Color("ffd45c")],
			["blob", f.biomass / maxf(float(st.get("biomass_cap", 1.0)), 1.0), Color("8df59a")]]
		for i in rows.size():
			var y: float = top + 22.0 + i * 28.0
			Icons.draw(self, rows[i][0], Vector2(px + 22.0, y), 10.0, rows[i][2])
			var low: bool = float(rows[i][1]) < 0.25 and i < 2
			var bc: Color = rows[i][2]
			if low and fmod(_pulse, 0.6) < 0.3:
				bc = Color.WHITE
			_bar(Rect2(px + 42.0, y - 7.0, 206.0, 14.0), float(rows[i][1]), bc)
		var yd: float = top + 22.0 + 3 * 28.0
		Icons.draw(self, "helix", Vector2(px + 22.0, yd), 10.0, Color("6ff0ff"))
		if me != null:
			var th: float = Evolution.threshold(me)
			_bar(Rect2(px + 42.0, yd - 7.0, 130.0, 14.0), me.dna / maxf(th, 1.0), Color("6ff0ff"))
			_txt(Vector2(px + 248.0, yd + 7.0), "%d" % int(me.dna), 20, Color("c8fbff"), 2, false)
		_txt(Vector2(px + 14.0, top + 138.0), "Stage %d   %d cells" % [f.stage, f.cells.size()], 18, UI.DIM, 0, false)
		# status chips
		var cy: float = top + 168.0
		for wn in _warn:
			var tw: float = _font.get_string_size(String(wn[1]), HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x
			draw_style_box(_panel, Rect2(px, cy, tw + 54.0, 34.0))
			Icons.draw(self, wn[0], Vector2(px + 20.0, cy + 17.0), 10.0, wn[2])
			_txt(Vector2(px + 40.0, cy + 23.0), wn[1], 18, wn[2], 0, false)
			cy += 40.0
	# ---- mode line
	var ms: Dictionary = session.mode_state()
	var line: String = ""
	var sub: String = ""
	if ms.has("alive") and ms.has("time_left"):
		line = "%d alive   %s" % [int(ms["alive"]), UI.mmss(float(ms["time_left"]))]
		if float(ms.get("next_collapse", -1.0)) >= 0.0 and String(ms.get("next_biome", "")) != "":
			sub = "%s collapses in %s" % [String(Content.biomes.get(ms["next_biome"], {}).get("name", "A biome")), UI.mmss(float(ms["next_collapse"]))]
	elif ms.has("time_left"):
		line = UI.mmss(float(ms["time_left"]))
	if ms.has("objective"):
		var ob: Dictionary = ms["objective"]
		sub = "%s  (%d/%d)" % [String(ob.get("text", "")), int(float(ob.get("progress", 0.0))), int(float(ob.get("target", 1.0)))]
	if ms.has("challenge") and String(ms["challenge"]) != "":
		sub = String(ms["challenge"])
	var cx: float = w * 0.5
	var ty: float = top + 26.0
	var narrow: bool = w < 900.0
	if narrow:
		ty = top + (214.0 + _warn.size() * 40.0 if f != null else 60.0)
	if line != "":
		_txt(Vector2(cx, ty), line, 26, UI.TEXT, 1)
		ty += 28.0
	if sub != "":
		_txt(Vector2(cx, ty), sub, 20, UI.DIM, 1)
		ty += 26.0
	# ---- banners
	ty += 16.0
	for b in _banners:
		var t: float = b["t"]
		var a: float = clampf(t * 4.0, 0.0, 1.0) * clampf((4.2 - t) * 2.0, 0.0, 1.0)
		var col: Color = UI.tone_color(String(b["tone"]))
		_txt(Vector2(cx, ty), String(b["text"]), 24, Color(col.r, col.g, col.b, a), 1)
		ty += 32.0
	if _hint_t > 0.0 and _hint != "":
		_txt(Vector2(cx, h * 0.72), _hint, 22, Color(1, 1, 1, clampf(_hint_t, 0.0, 1.0) * 0.9), 1)
	# ---- pause + minimap + connection
	for b in _buttons:
		if b["id"] == "pause":
			draw_circle(b["c"], 32.0, Color(0.02, 0.07, 0.10, 0.6))
			draw_arc(b["c"], 32.0, 0.0, TAU, 32, Color(0.45, 0.94, 0.82, 0.3), 2.0, true)
			Icons.draw(self, "pause" if session.kind != "replay" else "close", b["c"], 14.0, UI.TEXT)
	_draw_minimap(Vector2((right - 122.0) if not left_handed else left, top + 84.0), 122.0)
	var stt: Dictionary = session.status()
	if session.kind == "net":
		var ok: bool = bool(stt.get("connected", true))
		var ping: int = int(stt.get("ping_ms", 0))
		var pc: Color = UI.GOOD if ok and ping < 120 else (UI.ACCENT2 if ok else UI.DANGER)
		var sp := Vector2((right - 150.0) if not left_handed else left + 150.0, top + 40.0)
		Icons.draw(self, "wifi", sp, 12.0, pc)
		_txt(sp + Vector2(-18.0, 7.0), ("%d ms" % ping) if ok else "offline", 18, pc, 2)
	if show_fps:
		_txt(Vector2(right, bottom if session.kind == "replay" else top + 232.0), "%d fps" % Engine.get_frames_per_second(), 18, UI.DIM, 2)
	_draw_edge_markers(f)
	# ---- replay bar
	if session.kind == "replay":
		_draw_replay()
		return
	if me == null:
		if f != null:
			_txt(Vector2(cx, bottom - 96.0), "Spectating %s" % (f.name if f.name != "" else "organism"), 24, UI.TEXT, 1)
		for b in _buttons:
			if b["id"] == "spec_prev" or b["id"] == "spec_next":
				draw_circle(b["c"], 36.0, Color(0.02, 0.07, 0.10, 0.6))
				draw_arc(b["c"], 36.0, 0.0, TAU, 32, Color(0.45, 0.94, 0.82, 0.3), 2.0, true)
				var dir: float = -1.0 if b["id"] == "spec_prev" else 1.0
				var c: Vector2 = b["c"]
				draw_colored_polygon(PackedVector2Array([c + Vector2(12.0 * dir, 0), c + Vector2(-8.0 * dir, -12.0), c + Vector2(-8.0 * dir, 12.0)]), UI.TEXT)
		return
	# ---- touch steering target
	if follow and steer_active:
		draw_arc(steer_pos, 34.0, 0.0, TAU, 32, Color(0.45, 0.94, 0.82, 0.35), 2.5, true)
		draw_circle(steer_pos, 5.0, Color(0.45, 0.94, 0.82, 0.45))
	# ---- stick
	if follow:
		pass
	elif stick_id != -1000:
		draw_circle(stick_origin, STICK_R, Color(1, 1, 1, 0.07))
		draw_arc(stick_origin, STICK_R, 0.0, TAU, 40, Color(0.45, 0.94, 0.82, 0.4), 2.5, true)
		draw_circle(stick_origin + stick_vec * STICK_R, 30.0, Color(0.45, 0.94, 0.82, 0.55))
	elif touch_ui:
		var sp2 := Vector2((left + 120.0) if not left_handed else (right - 120.0), bottom - 120.0)
		draw_arc(sp2, STICK_R, 0.0, TAU, 40, Color(0.45, 0.94, 0.82, 0.16), 2.0, true)
		draw_circle(sp2, 26.0, Color(0.45, 0.94, 0.82, 0.12))
	# ---- abilities and actions
	for b in _buttons:
		var id: String = b["id"]
		if id.begins_with("ab"):
			var i: int = int(id.substr(2))
			var c2: Vector2 = b["c"]
			var r: float = b["r"]
			if i >= me.abilities.size():
				draw_arc(c2, r * 0.8, 0.0, TAU, 28, Color(1, 1, 1, 0.07), 2.0, true)
				continue
			var aid: String = me.abilities[i]
			var ad: Dictionary = Content.abilities[aid]
			var cd: float = float(me.cooldowns.get(aid, 0.0))
			var ready: bool = cd <= 0.0 and me.energy >= float(ad.get("energy", 0.0))
			draw_circle(c2, r, Color(0.03, 0.10, 0.14, 0.72))
			draw_arc(c2, r, 0.0, TAU, 40, UI.ACCENT if ready else Color(0.45, 0.94, 0.82, 0.25), 3.0 if ready else 2.0, true)
			Icons.draw(self, aid, c2 - Vector2(0, 5.0), r * 0.42, UI.TEXT if ready else UI.DIM)
			_txt(c2 + Vector2(0, r * 0.72), String(ad.get("name", aid)), 15, UI.TEXT if ready else UI.DIM, 1, false)
			if cd > 0.0:
				var fr: float = clampf(cd / maxf(float(ad.get("cd", 1.0)), 0.1), 0.0, 1.0)
				draw_arc(c2, r - 5.0, -PI * 0.5, -PI * 0.5 + TAU * fr, 32, Color(1, 1, 1, 0.55), 6.0, true)
			if not touch_ui:
				_txt(c2 + Vector2(r * 0.75, -r * 0.6), game.key_name("ability%d" % (i + 1)), 15, UI.DIM, 1)
		elif id == "grow":
			var err: String = game.grow_blocker()
			_pill_btn(b["rect"], "blob", "Grow", err == "", err if err != "" else "%d biomass" % int(ceil(game.grow_cost())), game.key_name("divide"))
		elif id == "evolve":
			var hot: bool = fmod(_pulse, 1.0) < 0.5
			if me.offers.is_empty():
				_pill_btn(b["rect"], "helix", "DNA tree", true, "%d / %d DNA" % [int(me.dna), int(ceil(Evolution.threshold(me)))], game.key_name("evolve"))
			else:
				_pill_btn(b["rect"], "helix", "Evolve", true, "%d ready" % me.offers.size(), game.key_name("evolve"), hot)
		elif id.begins_with("ctx:"):
			var lbl: String = ""
			for act in _ctx:
				if String(act[0]) == id.substr(4):
					lbl = String(act[1])
			_pill_btn(b["rect"], "people", lbl, true, "", game.key_name("interact") if _ctx.size() > 0 and String(_ctx[0][0]) == id.substr(4) else "")
		elif id == "editor":
			draw_circle(b["c"], 30.0, Color(0.03, 0.10, 0.14, 0.72))
			draw_arc(b["c"], 30.0, 0.0, TAU, 32, Color(0.45, 0.94, 0.82, 0.3), 2.0, true)
			Icons.draw(self, "structural", b["c"], 14.0, UI.TEXT)


func _pill_btn(r: Rect2, icon: String, label: String, enabled: bool, sub: String, key: String, hot: bool = false) -> void:
	draw_style_box(_pill_hot if hot else _pill, r)
	var col: Color = UI.TEXT if enabled else UI.DIM
	Icons.draw(self, icon, r.position + Vector2(30.0, r.size.y * 0.5), 13.0, UI.ACCENT if enabled else UI.DIM)
	_txt(r.position + Vector2(54.0, 28.0 if sub != "" else 39.0), label, 22, col, 0, false)
	if sub != "":
		_txt(r.position + Vector2(54.0, 50.0), sub.left(18), 15, UI.DIM if enabled else UI.ACCENT2, 0, false)
	if not touch_ui and key != "":
		_txt(r.position + Vector2(r.size.x - 12.0, 24.0), key, 15, UI.DIM, 2, false)


func _draw_minimap(p: Vector2, s: float) -> void:
	var sim: Sim = session.sim
	if size.y < 620.0:
		return
	if _mini_sim != sim:
		_mini_sim = sim
		var n: int = 40
		var img: Image = Image.create(n, n, false, Image.FORMAT_RGBA8)
		var cols: Array = []
		for bid in ["sunlit", "sediment", "vents", "depths"]:
			cols.append(Color(String(Content.biomes[bid]["color"])).lightened(0.12))
		for y in n:
			for x in n:
				var wt: Array[float] = sim.map.weights(Vector2((x + 0.5) / n * sim.size, (y + 0.5) / n * sim.size))
				var c := Color(0, 0, 0, 0.82)
				for i in 4:
					c.r += (cols[i] as Color).r * wt[i]
					c.g += (cols[i] as Color).g * wt[i]
					c.b += (cols[i] as Color).b * wt[i]
				img.set_pixel(x, y, c)
		_mini = ImageTexture.create_from_image(img)
	var r := Rect2(p, Vector2(s, s))
	draw_texture_rect(_mini, r, false)
	var k: float = s / sim.size
	for bid in sim.map.collapsed:
		if float(sim.map.collapsed[bid]) > 0.05:
			# collapsing biome: flag it with a red frame pulse (exact bands are visible in the world)
			draw_rect(r.grow(2.0), Color(1.0, 0.3, 0.3, 0.4 + 0.3 * sin(_pulse * 4.0)), false, 2.0)
	for z in sim.eco.zones:
		var tone: String = String(Content.events.get(z["id"], {}).get("tone", "neutral"))
		var zc: Color = WorldView.TONE_COL[tone]
		draw_arc(p + Vector2(z["x"], z["y"]) * k, maxf(float(z["r"]) * k, 3.0), 0.0, TAU, 16, Color(zc.r, zc.g, zc.b, 0.9), 1.5, true)
	var f: Organism = session.focus()
	for o in sim.list:
		if not o.alive or o == f:
			continue
		var q: Vector2 = p + o.pos * k
		if o.is_boss:
			draw_colored_polygon(PackedVector2Array([q + Vector2(0, -5), q + Vector2(5, 0), q + Vector2(0, 5), q + Vector2(-5, 0)]), Color(1.0, 0.35, 0.3))
		elif o.owner >= 0 and f != null:
			draw_circle(q, 3.0, Color(1.0, 0.75, 0.7) if sim.hostile(f, o) else UI.GOOD)
	if f != null:
		draw_circle(p + f.pos * k, 4.0, Color.WHITE)
		draw_arc(p + f.pos * k, 7.0, 0.0, TAU, 12, UI.ACCENT, 1.5, true)
	draw_rect(r, Color(0.45, 0.94, 0.82, 0.35), false, 1.5)


## Off-screen things worth knowing about: bosses, allies, dangerous hunters within sensing range.
func _draw_edge_markers(f: Organism) -> void:
	if f == null:
		return
	var sim: Sim = session.sim
	var view: WorldView = game.view
	var sense: float = float(f.stats.get("sense_f", 300.0)) * 1.6
	var rect := Rect2(Vector2(46, 46), size - Vector2(92, 92))
	var n: int = 0
	for o in sim.list:
		if n >= 6:
			break
		if not o.alive or o == f:
			continue
		var kind: int = 0
		var hostile: bool = sim.hostile(f, o)
		if o.is_boss:
			kind = 1
		elif not hostile and o.owner >= 0:
			kind = 2
		elif hostile and o.pos.distance_to(f.pos) < sense and not o.effects.has("camo") and float(o.stats.get("power", 0.0)) > float(f.stats.get("power", 0.0)) * 1.2 \
				and (int(o.type_counts.get("offensive", 0)) > 0 or o.owner >= 0):
			kind = 3
		if kind == 0:
			continue
		var sp: Vector2 = view.world_to_screen(session.view_pos(o))
		if rect.has_point(sp):
			continue
		n += 1
		var c: Vector2 = size * 0.5
		var d: Vector2 = (sp - c).normalized()
		var tx: float = (rect.size.x * 0.5) / maxf(absf(d.x), 0.001)
		var ty: float = (rect.size.y * 0.5) / maxf(absf(d.y), 0.001)
		var q: Vector2 = c + d * minf(tx, ty)
		var col: Color = Color(1.0, 0.4, 0.35) if kind != 2 else UI.GOOD
		var a: float = d.angle()
		if kind == 2:
			draw_arc(q, 10.0, 0.0, TAU, 14, col, 3.0, true)
		elif kind == 1:
			draw_colored_polygon(PackedVector2Array([q + Vector2(0, -13), q + Vector2(13, 0), q + Vector2(0, 13), q + Vector2(-13, 0)]), col)
		else:
			draw_colored_polygon(PackedVector2Array([q + Vector2.from_angle(a) * 14.0, q + Vector2.from_angle(a + 2.5) * 11.0, q + Vector2.from_angle(a - 2.5) * 11.0]), Color(col.r, col.g, col.b, 0.85))


func _draw_replay() -> void:
	var rs: ReplaySession = session as ReplaySession
	for b in _buttons:
		var id: String = b["id"]
		if id == "r_play" or id == "r_speed" or id == "r_next":
			draw_circle(b["c"], 34.0, Color(0.03, 0.10, 0.14, 0.75))
			draw_arc(b["c"], 34.0, 0.0, TAU, 32, Color(0.45, 0.94, 0.82, 0.35), 2.0, true)
			if id == "r_play":
				Icons.draw(self, "pause" if rs.playing else "play", b["c"], 14.0, UI.TEXT)
			elif id == "r_speed":
				_txt((b["c"] as Vector2) + Vector2(0, 8.0), ("%.1fx" % rs.speed) if rs.speed < 1.0 else ("%dx" % int(rs.speed)), 22, UI.TEXT, 1, false)
			else:
				Icons.draw(self, "star", b["c"], 14.0, UI.ACCENT2)
		elif id == "r_seek":
			var r: Rect2 = b["rect"]
			var y: float = r.position.y + r.size.y * 0.5
			draw_line(Vector2(r.position.x, y), Vector2(r.end.x, y), Color(1, 1, 1, 0.25), 6.0)
			var fx: float = r.position.x + r.size.x * clampf(rs.t / maxf(rs.length, 0.1), 0.0, 1.0)
			draw_line(Vector2(r.position.x, y), Vector2(fx, y), UI.ACCENT, 6.0)
			for hl in rs.highlights:
				var hx: float = r.position.x + r.size.x * clampf(float(hl["t"]) / maxf(rs.length, 0.1), 0.0, 1.0)
				draw_colored_polygon(PackedVector2Array([Vector2(hx, y - 16.0), Vector2(hx + 6.0, y - 26.0), Vector2(hx - 6.0, y - 26.0)]), UI.ACCENT2)
			draw_circle(Vector2(fx, y), 11.0, Color.WHITE)
			_txt(Vector2(r.end.x, y - 22.0), "%s / %s" % [UI.mmss(rs.t), UI.mmss(rs.length)], 18, UI.TEXT, 2)
