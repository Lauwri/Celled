extends Node
## Client application shell: owns settings/profile/audio, the screen stack, and the life cycle of
## a game (start, pause, save, finish, results). Identical on every platform, including the web.
##
## Screens live in res://src/ui/screens/<id>.gd (scripts extending Screen) and are opened by id, so
## this file never depends on a concrete menu.

const SCREEN_DIR: String = "res://src/ui/screens/"
const NET_CLIENT: String = "res://src/networking/net_client.gd"

const NET_COMMANDS: Array = ["connect", "quick", "create", "private", "join", "ready", "start", "leave", "disconnect", "drop"]

var opts: Dictionary = {}
var audio: AudioSys
var net: Node = null                 # NetClient (see src/networking/net_client.gd)
var game: Game = null                # the running game, or null while in menus
var backdrop: Game = null            # living world shown behind the menus
var run_info: Dictionary = {}        # {kind: solo|sandbox|daily|practice|online|replay, slot, challenge, ...}
var screens: Array[Screen] = []
var toast_log: Array = []
var world_root: Node
var ui_layer: CanvasLayer
var ui_root: Control
var _toasts: VBoxContainer
var _test_t: float = 0.0
var _finishing: bool = false
var _warned_storage: bool = false
var _update_offered: bool = false
var _poll_t: float = 0.0
var _save_failed: bool = false


func _ready() -> void:
	Content.ensure()
	Platform.init(opts)
	Settings.load()
	Profile.load(String(Settings.value("active_profile")))
	get_window().min_size = Vector2i(320, 420)
	get_tree().set_auto_accept_quit(false)
	audio = AudioSys.new()
	audio.name = "Audio"
	add_child(audio)
	world_root = Node.new()
	world_root.name = "World"
	add_child(world_root)
	ui_layer = CanvasLayer.new()
	ui_layer.layer = 20
	add_child(ui_layer)
	ui_root = Control.new()
	ui_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_root.theme = UI.theme()
	ui_layer.add_child(ui_root)
	var toast_layer := CanvasLayer.new()
	toast_layer.layer = 40
	add_child(toast_layer)
	_toasts = UI.vbox(8)
	_toasts.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_toasts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toasts.theme = UI.theme()
	toast_layer.add_child(_toasts)
	_apply_settings()
	Settings.listeners.append(_apply_settings)
	Platform.on_visibility(_on_visibility)
	if ResourceLoader.exists(NET_CLIENT):
		net = (load(NET_CLIENT) as Script).new()
		net.name = "Net"
		net.set("app", self)
		add_child(net)
	if opts.has("shots"):
		var shots: Node = (load("res://tools/shots.gd") as Script).new()
		shots.set("app", self)
		add_child(shots)
		return
	show_menu()
	_handle_route(Platform.route())
	if screens.is_empty() and game == null and not opts.has("client"):
		# menus are not available: go straight into a game so the build is still usable
		start_solo({})


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		save_game()
		Profile.save()
		get_tree().quit()
	elif what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if what == NOTIFICATION_APPLICATION_PAUSED:
			_on_visibility(false)
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		_on_visibility(true)


func _apply_settings() -> void:
	audio.set_volume("Music", float(Settings.value("music_volume")))
	audio.set_volume("Ambience", float(Settings.value("ambience_volume")))
	audio.set_volume("SFX", float(Settings.value("sfx_volume")))
	audio.haptics_enabled = bool(Settings.value("haptics"))
	get_window().content_scale_factor = clampf(float(Settings.value("ui_scale")), 0.8, 1.4)


## The page was hidden / the app went to the background: stop spending battery, keep progress safe.
func _on_visibility(visible: bool) -> void:
	if not visible:
		save_game()
		Profile.save()
		if game != null and game.session.can_pause() and screens.is_empty() and not game.session.is_finished():
			pause_game()
		AudioServer.set_bus_mute(0, true)
	else:
		AudioServer.set_bus_mute(0, false)
		if net != null and net.has_method("on_foreground"):
			net.call("on_foreground")


func _process(delta: float) -> void:
	_poll_t += delta
	if _poll_t > 2.0:
		_poll_t = 0.0
		if Platform.update_available() and not _update_offered and game == null:
			_update_offered = true
			confirm("A new version of ORIGIN is ready.", func() -> void: Platform.apply_update(), "Update now", "Later")
	if Platform.test_mode:
		_test_t += delta
		for c in Platform.take_commands():
			test_command(String(c))
		if _test_t > 0.2:
			_test_t = 0.0
			Platform.publish_state(test_state())


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F11:
		Platform.toggle_fullscreen()


# ---------------------------------------------------------------- screens

## Opens res://src/ui/screens/<id>.gd on top of the stack. Returns null if no such screen exists.
func open(id: String, args: Dictionary = {}) -> Screen:
	var path: String = SCREEN_DIR + id + ".gd"
	if not id.is_valid_identifier() or not ResourceLoader.exists(path):
		push_warning("Unknown screen '%s'" % id)
		return null
	var s: Screen = (load(path) as Script).new()
	s.id = id
	s.args = args
	push_screen(s)
	return s


func push_screen(s: Screen) -> void:
	s.app = self
	if not screens.is_empty():
		screens[screens.size() - 1].visible = false
	screens.append(s)
	ui_root.add_child(s)
	_update_game_input()


func pop_screen() -> void:
	if screens.is_empty():
		return
	var s: Screen = screens.pop_back()
	s.on_close()
	s.queue_free()
	if not screens.is_empty():
		screens[screens.size() - 1].visible = true
	elif game == null:
		show_menu()
	elif game.session.paused:
		game.session.paused = false
	_update_game_input()


func top_screen() -> Screen:
	return screens[screens.size() - 1] if not screens.is_empty() else null


func clear_screens() -> void:
	for s in screens:
		s.on_close()
		s.queue_free()
	screens.clear()
	_update_game_input()


func _update_game_input() -> void:
	if game != null:
		game.set_ui_blocked(not screens.is_empty())


## Back to the main menu (with the living backdrop).
func show_menu() -> void:
	clear_screens()
	if game == null:
		_start_backdrop()
	audio.set_intensity(0.0)
	open("main_menu")


func toast(text: String, tone: String = "neutral") -> void:
	toast_log.append(text)
	if toast_log.size() > 20:
		toast_log.pop_front()
	var p: PanelContainer = UI.panel(false, 14)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var h: HBoxContainer = UI.hbox(10)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(h)
	h.add_child(UI.icon(tone if tone in ["good", "bad"] else "info", 28.0, UI.tone_color(tone)))
	var l: Label = UI.label(text, 22, UI.TEXT, true)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(l)
	var m := MarginContainer.new()
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ins: Vector4 = UI.safe_insets(get_viewport())
	m.add_theme_constant_override("margin_left", int(ins.x) + 20)
	m.add_theme_constant_override("margin_right", int(ins.z) + 20)
	m.add_theme_constant_override("margin_top", (int(ins.y) + (190 if game != null and screens.is_empty() else 12)) if _toasts.get_child_count() == 0 else 0)
	m.add_child(p)
	_toasts.add_child(m)
	while _toasts.get_child_count() > 3:
		var old: Node = _toasts.get_child(0)
		_toasts.remove_child(old)
		old.queue_free()
	var tw: Tween = m.create_tween()
	tw.tween_interval(3.2)
	tw.tween_property(m, "modulate:a", 0.0, 0.5)
	tw.tween_callback(m.queue_free)
	if tone == "bad":
		AudioSys.sfx("ui_error", 0.6)


func confirm(text: String, on_yes: Callable, yes_label: String = "OK", no_label: String = "Cancel", danger: bool = false) -> void:
	var d := Dialog.new()
	d.text = text
	d.on_yes = on_yes
	d.yes_label = yes_label
	d.no_label = no_label
	d.danger = danger
	d.show_back = false
	d.id = "dialog"
	push_screen(d)


# ---------------------------------------------------------------- starting games

func _start_backdrop() -> void:
	if backdrop != null or game != null:
		return
	backdrop = Game.new()
	backdrop.app = self
	backdrop.ambient = true
	backdrop.session = LocalSession.ambient(randi())
	world_root.add_child(backdrop)


func _stop_backdrop() -> void:
	if backdrop != null:
		backdrop.queue_free()
		backdrop = null


func _begin(session: Session, info: Dictionary) -> void:
	_close_game()
	_stop_backdrop()
	clear_screens()
	_finishing = false
	run_info = info
	game = Game.new()
	game.app = self
	game.session = session
	game.info = info
	world_root.add_child(game)
	if session is LocalSession and String(info.get("kind", "")) == "solo":
		(session as LocalSession).autosave_cb = save_game
	AudioSys.sfx("transition", 0.7)
	_warn_storage_once()


func _close_game() -> void:
	if game != null:
		game.session.close()
		game.queue_free()
		game = null
	run_info = {}


func _warn_storage_once() -> void:
	if _warned_storage or not Platform.is_web():
		return
	_warned_storage = true
	if not Platform.storage_available():
		toast("This browser is not keeping saved data. Progress will be lost when the tab closes.", "bad")
	elif not Platform.storage_persistent():
		Platform.request_persistent_storage(func(granted: bool) -> void:
			if not granted:
				toast("The browser may clear saved progress. Export a backup from Save Management.", "neutral"))


func save_path(slot: String) -> String:
	return "%s/%s.json" % [Profile.saves_dir(), slot]


## New persistent solo world. o: {difficulty, permadeath, seed, slot, genome (Genome: continue this lineage)}
func start_solo(o: Dictionary = {}) -> void:
	var diff: String = String(o.get("difficulty", Settings.value("difficulty")))
	var perma: bool = bool(o.get("permadeath", Settings.value("permadeath")))
	var seed_v: int = int(o.get("seed", randi()))
	var slot: String = String(o.get("slot", "slot1"))
	var g: Genome = o.get("genome", null)
	var s: LocalSession = LocalSession.create("solo", seed_v, {"difficulty": diff}, {"permadeath": perma, "start_spore": g != null}, Profile.public_name(), g)
	_begin(s, {"kind": "solo", "slot": slot})
	save_game()


## Continues a saved solo world. Returns false (with a toast) when the save cannot be used.
func resume_solo(slot: String = "slot1") -> bool:
	var r: Dictionary = Store.load_json(save_path(slot), Sim.SAVE_VERSION, LocalSession.migrate_save)
	if not bool(r["ok"]):
		toast("That save could not be loaded: %s" % String(r.get("error", "unknown problem")), "bad")
		return false
	var s: LocalSession = LocalSession.from_save(r["data"])
	if s == null or s.me() == null and s.mode.finished:
		toast("That save could not be loaded.", "bad")
		return false
	if bool(r.get("recovered", false)):
		toast("The latest save was damaged. An earlier backup was restored.", "neutral")
	_begin(s, {"kind": "solo", "slot": slot})
	return true


func has_save(slot: String = "slot1") -> bool:
	return Store.exists(save_path(slot))


## Writes the running solo world to its slot (atomic, versioned). Safe to call at any time.
func save_game() -> void:
	if game == null or _finishing or String(run_info.get("kind", "")) != "solo" or not (game.session is LocalSession):
		return
	var s: LocalSession = game.session
	if s.mode.finished:
		return
	if not Store.save_json(save_path(String(run_info.get("slot", "slot1"))), s.to_save(), Sim.SAVE_VERSION):
		if not _save_failed:
			toast("Saving failed. Storage may be full or unavailable.", "bad")
		_save_failed = true
	else:
		_save_failed = false


## Free experimentation with any genome: no progression, instant respawn.
func start_sandbox(genome: Genome = null) -> void:
	var s: LocalSession = LocalSession.create("sandbox", randi(), {}, {"sandbox": true, "sandbox_genome": genome}, Profile.public_name(), genome.copy() if genome != null else null)
	_begin(s, {"kind": "sandbox"})


## Today's challenge (or the one for `date`, e.g. from a shared link): same seed and rules for everyone.
func start_daily(date: String = "") -> void:
	if date == "" or not Daily.valid_date(date):
		date = Daily.today()
	var ch: Dictionary = Daily.for_date(date)
	if ch.is_empty():
		toast("No challenge is available.", "bad")
		return
	var s: LocalSession = LocalSession.create("daily", int(ch["seed"]), {"difficulty": String(ch["difficulty"])}, {"challenge": ch}, Profile.public_name(), null)
	_begin(s, {"kind": "daily", "challenge": ch})


## Offline deathmatch against bots (works without a connection).
func start_practice() -> void:
	var s: LocalSession = LocalSession.create("deathmatch", randi(), {}, {}, Profile.public_name(), null)
	_begin(s, {"kind": "practice"})


## Online match: called by the network client when the server starts a match.
func start_online(session: Session, info: Dictionary = {}) -> void:
	var i: Dictionary = info.duplicate()
	i["kind"] = "online"
	_begin(session, i)


## Plays a replay file. Returns false (with a toast) when it is not valid.
func watch_replay(bytes: PackedByteArray) -> bool:
	var err: Array = []
	var s: ReplaySession = ReplaySession.open(bytes, err)
	if s == null:
		toast(String(err[0]) if not err.is_empty() else "Replay could not be opened.", "bad")
		return false
	_begin(s, {"kind": "replay"})
	return true


# ---------------------------------------------------------------- pause / leave / finish

func pause_game() -> void:
	if game == null or not screens.is_empty():
		return
	if game.session.can_pause():
		game.session.paused = true
	save_game()
	if open("pause") == null:
		game.session.paused = false


func resume_game() -> void:
	clear_screens()
	if game != null:
		game.session.paused = false


## Leave the current game without ending the run (solo worlds are saved and can be resumed).
func leave_game() -> void:
	save_game()
	if net != null and String(run_info.get("kind", "")) == "online" and net.has_method("leave_match"):
		net.call("leave_match")
	_close_game()
	show_menu()


## Ends the run now: records it in the profile and shows the results.
func finish_run() -> void:
	if game == null or _finishing:
		return
	_finishing = true
	var s: Session = game.session
	var kind: String = String(run_info.get("kind", "solo"))
	var results: Dictionary = s.results()
	var run: Dictionary = {}
	var rewards: Dictionary = {}
	var replay_file: String = ""
	if kind == "replay":
		_close_game()
		show_menu()
		open("replays")
		return
	if s is LocalSession:
		var ls: LocalSession = s
		run = ls.mode.run_summary(0)
		if ls.mode is SoloMode:
			run["discovered"] = (ls.mode as SoloMode).discovered.keys()
	else:
		run = results.get("run", {})
	if not run.is_empty():
		match kind:
			"daily":
				run["mode"] = "daily"
				run["daily_id"] = String(run_info.get("challenge", {}).get("id", ""))
				run["date"] = String(run_info.get("challenge", {}).get("date", ""))
			"sandbox":
				run["mode"] = "sandbox"
			"practice":
				run["mode"] = "deathmatch"
				run["participants"] = int(results.get("rows", []).size())
		run["date"] = String(run.get("date", Daily.today()))
		rewards = Profile.record_run(run)
		for a in rewards.get("achievements", []):
			AudioSys.sfx("achievement", 0.8)
			break
	var rec: ReplayRecorder = s.get("recorder")
	if rec != null and rec.frames.size() > 20 and kind != "sandbox":
		var meta: Dictionary = {"name": Profile.public_name(), "mode": kind, "score": int(run.get("score", 0)), "species": String(run.get("species", "")),
			"placement": int(run.get("placement", 0)), "date": Daily.today()}
		var bytes: PackedByteArray = rec.to_bytes(meta)
		replay_file = "profiles/%s/replays/%d.orpl" % [Profile.current, int(Time.get_unix_time_from_system())]
		if bool(Store.write_bytes(replay_file, bytes)):
			meta["file"] = replay_file
			meta["duration"] = rec.duration()
			meta["size"] = bytes.size()
			Profile.add_replay(meta)
		else:
			replay_file = ""
	if kind == "solo" and s is LocalSession and (s as LocalSession).mode.finished:
		Store.delete(save_path(String(run_info.get("slot", "slot1"))))
	elif kind == "solo":
		# the player retired this lineage: the world is over
		Store.delete(save_path(String(run_info.get("slot", "slot1"))))
	var outcome: String = String(run.get("outcome", results.get("outcome", "")))
	var won: bool = outcome == "victory" or (int(run.get("placement", 0)) == 1 and kind in ["online", "practice"] and String(run.get("mode", "")) == "deathmatch")
	AudioSys.sfx("victory" if won else "defeat", 0.8)
	var info: Dictionary = run_info.duplicate()
	_close_game()
	clear_screens()
	_start_backdrop()
	if open("results", {"run": run, "results": results, "rewards": rewards, "replay_file": replay_file, "info": info, "won": won}) == null:
		show_menu()


# ---------------------------------------------------------------- deep links

func _handle_route(r: Dictionary) -> void:
	var arg: String = String(r.get("arg", ""))
	match String(r.get("kind", "")):
		"solo":
			if has_save():
				resume_solo()
			else:
				start_solo({})
		"play":
			open("online")
		"join":
			open("online", {"join": arg})
		"genome":
			open("genome_library", {"import": arg})
		"challenge":
			open("daily", {"id": arg})
		"replay":
			open("replays", {"fetch": arg})


# ---------------------------------------------------------------- automation hooks (?test=1 / --test)

func test_state() -> Dictionary:
	var st: Dictionary = {"ready": true, "screen": top_screen().id if top_screen() != null else "", "screens": screens.size(),
		"in_game": game != null, "kind": String(run_info.get("kind", "")), "fps": Engine.get_frames_per_second(),
		"toasts": toast_log.slice(-5), "version": String(ProjectSettings.get_setting("application/config/version")),
		"storage_persistent": Platform.storage_persistent(), "storage": Platform.storage_available(), "update": Platform.update_available(),
		"has_save": has_save(), "level": Profile.level(), "profile": Profile.current, "genomes": Profile.genomes().size(),
		"mem": int(OS.get_static_memory_usage() / 1048576.0)}
	if top_screen() != null:
		for n in top_screen().find_children("*", "ScrollContainer", true, false):
			var sc: ScrollContainer = n
			if sc.is_visible_in_tree() and sc.vertical_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
				var bar: VScrollBar = sc.get_v_scroll_bar()
				st["scroll"] = sc.scroll_vertical
				st["scroll_max"] = int(maxf(bar.max_value - bar.page, 0.0))
				var r: Rect2 = sc.get_global_rect()
				st["scroll_rect"] = [r.position.x, r.position.y, r.size.x, r.size.y]
				for bn in sc.find_children("*", "Button", true, false):
					var btn: Button = bn
					if btn.is_visible_in_tree() and not btn.disabled and r.encloses(btn.get_global_rect()):
						var bc: Vector2 = btn.get_global_rect().get_center()
						st["button"] = [bc.x, bc.y, btn.text]
						break
				break
	var vs: Vector2 = get_viewport().get_visible_rect().size
	st["view"] = [vs.x, vs.y]
	if top_screen() != null and top_screen().has_method("test_info"):
		st["tree"] = top_screen().call("test_info")
	if net != null:
		st["net"] = String(net.get("state"))
		var lobby: Variant = net.get("lobby")
		if lobby is Dictionary and not lobby.is_empty():
			st["lobby"] = String(lobby.get("code", ""))
			st["lobby_players"] = (lobby.get("players", []) as Array).size()
	if game != null:
		st.merge(game.test_state())
	return st


func test_command(c: String) -> void:
	var parts: PackedStringArray = c.split(":", true, 1)
	var arg: String = parts[1] if parts.size() > 1 else ""
	match parts[0]:
		"solo":
			start_solo({"seed": int(arg) if arg.is_valid_int() else 4242})
		"resume":
			resume_solo()
		"practice":
			start_practice()
		"daily":
			start_daily()
		"sandbox":
			start_sandbox(null)
		"menu":
			if game != null:
				leave_game()
			else:
				show_menu()
		"finish":
			finish_run()
		"pause":
			pause_game()
		"resume_game":
			resume_game()
		"save":
			save_game()
		"open":
			open(arg)
		"back":
			pop_screen()
		"route":
			_handle_route(Platform.parse_route(arg))
		"hidden":
			_on_visibility(false)
		"visible":
			_on_visibility(true)
		_:
			if parts[0] in NET_COMMANDS:
				if net != null and net.has_method("test_command"):
					net.call("test_command", parts[0], arg)
			elif game != null:
				game.test_command(parts[0], arg)
