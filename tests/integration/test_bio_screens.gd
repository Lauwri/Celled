extends TestCase
## Evolve, editor, genome library, encyclopedia, replays, online, lobby and net_status screens,
## driven through the real App with a real LocalSession or the scriptable fake network client.

const FAKE_NET: String = "res://tests/fixtures/fake_net.gd"

var app: Node
var fake: Node
var _old_root: String


func before_each() -> void:
	_old_root = Store.root
	Store.root = "user://test_bio_%d" % (randi() % 1000000)
	Settings.values = {}
	app = (load("res://src/app.gd") as Script).new()
	app.set("opts", {"client": "1"})
	tree.root.add_child(app)


func after_each() -> void:
	if fake != null:
		app.net = null
		fake.queue_free()
		fake = null
	app.queue_free()
	Store.delete_dir("")
	Store.root = _old_root
	Settings.values = {}


func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame


func _secs(t: float) -> void:
	await tree.create_timer(t).timeout


func _use_fake() -> Node:
	fake = (load(FAKE_NET) as Script).new()
	app.add_child(fake)
	app.net = fake
	return fake


func _find_button(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text and (node as Button).is_visible_in_tree():
		return node
	for c in node.get_children():
		var r: Button = _find_button(c, text)
		if r != null:
			return r
	return null


func _press(text: String) -> bool:
	var b: Button = _find_button(app.top_screen(), text)
	if b == null or b.disabled:
		return false
	b.pressed.emit()
	return true


func _accept_dialog() -> bool:
	var d: Screen = app.top_screen()
	if d is Dialog:
		var cb: Callable = (d as Dialog).on_yes
		app.pop_screen()
		if cb.is_valid():
			cb.call()
		return true
	return false


func _top_id() -> String:
	return String(app.top_screen().id) if app.top_screen() != null else ""


func _toasts_have(text: String) -> bool:
	for t in app.toast_log:
		if String(t).findn(text) >= 0:
			return true
	return false


func _start_solo() -> Organism:
	app.start_solo({"seed": 4242, "slot": "bio"})
	await _frames(5)
	return app.game.session.me()


func _tree(s: Screen) -> Dictionary:
	return s.call("test_info")


# ---------------------------------------------------------------- DNA tree

func test_tree_shows_a_branch_and_unlocking_spends_dna() -> void:
	var o: Organism = await _start_solo()
	o.dna = 60.0
	var s: Screen = app.open("evolve")
	await _frames(3)
	s.call("_show_branch", "movement", "")
	await _frames(2)
	var info: Dictionary = _tree(s)
	eq(info["branch"], "movement")
	eq(info["states"].size(), Evolution.branch("movement").size(), "one button per trait of the branch")
	eq(info["states"]["cilia"], "ready", "the root can be unlocked")
	eq(info["states"]["flagella"], "locked", "its children wait for it")
	eq(info["selected"], "cilia", "the first unlockable trait is preselected")
	eq(info["button_text"], "Evolve for 10 DNA")
	# every button is on screen and none overlap
	var vis: Vector2 = app.get_viewport().get_visible_rect().size
	var rects: Array = []
	for mid in info["rects"]:
		var r := Rect2(info["rects"][mid][0], info["rects"][mid][1], info["rects"][mid][2], info["rects"][mid][3])
		ok(r.position.x >= 0.0 and r.end.x <= vis.x + 0.5, "%s is inside the screen horizontally" % mid)
		gt(r.size.x, 90.0, "%s is wide enough to tap" % mid)
		for other in rects:
			ok(not r.intersects(other), "%s overlaps another trait" % mid)
		rects.append(r)
	var before: float = o.dna
	var cost: float = Evolution.cost(o, "cilia")
	s.call("_choose", "cilia")
	await _frames(2)
	ok(o.genome.mutations.has("cilia"), "trait added")
	near(o.dna, before - cost, 0.01, "DNA spent")
	eq(_top_id(), "evolve", "the tree stays open for the next choice")
	await _secs(0.4)
	info = _tree(s)
	eq(info["states"]["cilia"], "owned")
	ok(info["states"]["flagella"] in ["ready", "short"], "children opened: %s" % info["states"]["flagella"])
	ok(Evolution.parent_of(info["selected"]) == "cilia", "selection moved on to a child (%s)" % info["selected"])
	# a second purchase straight away
	o.dna = 200.0
	s.call("_select", "burst_acceleration")
	s.call("_choose", "burst_acceleration")
	await _frames(2)
	ok(o.genome.mutations.has("burst_acceleration"))
	ok(o.abilities.has("burst"), "the sprint is equipped")


func test_tree_explains_locked_and_unaffordable_traits() -> void:
	var o: Organism = await _start_solo()
	o.dna = 3.0
	var s: Screen = app.open("evolve")
	await _frames(3)
	s.call("_show_branch", "offensive", "")
	await _frames(2)
	eq(_tree(s)["states"]["spikes"], "short")
	eq(_tree(s)["button_text"], "Needs 8 more DNA")
	s.call("_choose", "spikes")
	await _frames(2)
	eq(_top_id(), "evolve", "still open")
	ok(not o.genome.mutations.has("spikes"), "nothing evolved")
	ok(_toasts_have("DNA"), "reason shown: %s" % str(app.toast_log))
	s.call("_select", "jaws")
	await _frames(1)
	eq(_tree(s)["button_text"], "Unlock Spikes first")
	s.call("_choose", "jaws")
	await _frames(2)
	ok(_toasts_have("Unlock Spikes first"), "locked reason shown: %s" % str(app.toast_log))
	ok(not o.genome.mutations.has("jaws"))
	# an exclusive fork closes the other side
	o.dna = 500.0
	Evolution.grant(o, "reinforced_membrane")
	Evolution.grant(o, "chitin_armor")
	s.call("_show_branch", "defensive", "elastic_membrane")
	await _secs(0.4)
	eq(_tree(s)["states"]["elastic_membrane"], "blocked")
	eq(_tree(s)["states"]["chitin_armor"], "owned")


func test_tree_tabs_keyboard_and_closing() -> void:
	var o: Organism = await _start_solo()
	o.dna = 100.0
	var s: Screen = app.open("evolve")
	await _frames(3)
	eq(_tree(s)["tabs"].size(), 7, "seven branches")
	# number keys switch branches
	var ev := InputEventKey.new()
	ev.keycode = KEY_3
	ev.pressed = true
	s._unhandled_input(ev)
	await _frames(2)
	eq(_tree(s)["branch"], "offensive")
	eq(_tree(s)["selected"], "spikes")
	# enter unlocks the selected trait
	var enter := InputEventKey.new()
	enter.keycode = KEY_ENTER
	enter.pressed = true
	s._unhandled_input(enter)
	await _frames(2)
	ok(o.genome.mutations.has("spikes"), "enter evolves the selected trait")
	# the tree reopens on the branch that was used last
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	s._unhandled_input(esc)
	await _frames(1)
	ne(_top_id(), "evolve", "escape closes")
	o.dna = 0.0
	var s2: Screen = app.open("evolve")
	await _frames(3)
	eq(_tree(s2)["branch"], "offensive", "remembers the branch")
	# the HUD button opens the tree even when nothing can be afforded
	app.pop_screen()
	await _frames(1)
	app.game.open_evolve()
	await _frames(2)
	eq(_top_id(), "evolve", "the tree can always be opened to plan ahead")
	# it closes by itself when the organism is gone
	app.game.session.sim.kill(o)
	await _secs(0.6)
	ne(_top_id(), "evolve", "closes when the organism dies")


# ---------------------------------------------------------------- editor

func test_editor_grow_convert_prune_loadout() -> void:
	var o: Organism = await _start_solo()
	o.biomass = 300.0
	o.div_cd = 0.0
	var n0: int = o.cells.size()
	var s: Screen = app.open("editor")
	await _frames(3)
	s.call("_on_type", "structural", true)
	# grow into a chosen free slot
	var slot: Vector2i = o.free_slots()[0]
	s.view.select(slot)
	s.call("_on_picked", slot, "slot")
	s.call("_grow", false)
	await _frames(1)
	eq(o.cells.size(), n0 + 1, "grow adds a cell")
	eq(o.cell_map[slot].type, "structural", "grown into the chosen slot")
	# auto grow (cooldown first)
	o.div_cd = 0.0
	s.call("_grow", true)
	eq(o.cells.size(), n0 + 2, "auto grow adds a cell")
	# convert
	s.view.select(slot)
	s.call("_on_type", "storage", true)
	s.call("_convert")
	eq(o.cell_map[slot].type, "storage", "convert changes the type")
	var genome_type: String = ""
	for bc in o.genome.cells:
		if Vector2i(int(bc[0]), int(bc[1])) == slot:
			genome_type = String(bc[2])
	eq(genome_type, "storage", "blueprint follows")
	# prune with confirmation
	s.view.select(slot)
	s.call("_prune")
	await _frames(1)
	ok(app.top_screen() is Dialog, "prune asks first")
	ok(o.cell_map.has(slot), "nothing removed before confirming")
	ok(_accept_dialog(), "confirmed")
	ok(not o.cell_map.has(slot), "prune removes the cell")
	# refused action surfaces the reason
	o.biomass = 0.0
	o.div_cd = 0.0
	s.call("_on_type", "structural", true)
	s.call("_grow", true)
	ok(_toasts_have("biomass"), "reason toast: %s" % str(app.toast_log))
	# loadout
	for m in ["jet_propulsion", "burst_acceleration", "toxin_production", "electric_discharge"]:
		Evolution.grant(o, m)
	await _frames(1)
	s.call("_refresh")
	eq(o.all_abilities.size(), 4, "four abilities available")
	var missing: String = ""
	for a in o.all_abilities:
		if not o.abilities.has(a):
			missing = String(a)
	ok(missing != "", "one ability not equipped")
	s.call("_equip", missing)
	ok(o.abilities.has(missing), "loadout swapped it in")
	eq(o.abilities.size(), 3, "still three equipped")


func test_editor_tap_selects_and_closes_on_death() -> void:
	var o: Organism = await _start_solo()
	var s: Screen = app.open("editor")
	await _frames(3)
	var view: BioHexView = s.view
	view.set_org(o)
	var h: Vector2i = o.free_slots()[0]
	var p: Vector2 = view.center_of(h)
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = p
	view._gui_input(ev)
	ok(view.has_selection and view.selection == h, "tap selects the slot")
	eq(view.kind_at(h), "slot", "slot kind")
	var core: Vector2i = o.core_cell().h
	view._gui_input(_click(view.center_of(core)))
	eq(view.kind_at(view.selection), "cell", "tap selects the cell")
	o.alive = false
	await _secs(0.6)
	ne(_top_id(), "editor", "editor closes when the organism dies")


func _click(p: Vector2) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = p
	return ev


# ---------------------------------------------------------------- genome library

func _good_code() -> String:
	var g: Genome = Genome.primitive(7, 0.4)
	g.cells.append([1, 0, "digestive"])
	g.cells.append([0, 1, "propulsion"])
	g.mutations = ["cilia"]
	return g.encode()


func test_genome_import_preview_and_save() -> void:
	await _frames(2)
	var code: String = _good_code()
	var s: Screen = app.open("genome_library", {"import": code})
	await _frames(2)
	ok(s.get("_pending_code") != "", "valid code previewed")
	ok(s.get("_preview_box").find_child("NameEdit", true, false) != null, "preview has the save form")
	eq(Profile.genomes().size(), 0, "nothing saved by previewing")
	s.call("_save_pending", "My cell")
	await _frames(1)
	eq(Profile.genomes().size(), 1, "saved after confirming")
	eq(String(Profile.genomes()[0]["label"]), "My cell", "label kept")


func test_genome_import_rejects_bad_codes() -> void:
	await _frames(2)
	var s: Screen = app.open("genome_library")
	await _frames(2)
	var good: String = _good_code()
	var flipped: String = good.substr(0, good.length() - 3) + ("0" if good[good.length() - 3] != "0" else "1") + good.substr(good.length() - 2)
	var bad: Array = ["", "hello world", "OG1-ZZZZZ", "OG2-AAAAA-AAAAA", flipped, good.substr(0, good.length() / 2), "OG1-" + "A".repeat(1500), "<script>alert(1)</script>"]
	for b in bad:
		s.call("_preview_text", b)
		eq(s.get("_pending_code"), "", "rejected: %s" % String(b).substr(0, 20))
		ok(s.get("_preview_box").find_child("NameEdit", true, false) == null, "no save form for bad code")
		s.call("_save_pending", "x")
	eq(Profile.genomes().size(), 0, "nothing saved from bad codes")
	# files
	s.call("import_bytes", PackedByteArray())
	s.call("import_bytes", PackedByteArray([0, 1, 2, 3, 200, 7]))
	var big := PackedByteArray()
	big.resize(5000)
	big.fill(65)
	s.call("import_bytes", big)
	eq(s.get("_pending_code"), "", "bad files rejected")
	s.call("import_bytes", good.to_utf8_buffer())
	ok(s.get("_pending_code") != "", "good file accepted")
	eq(Profile.genomes().size(), 0, "still nothing saved before confirming")


func test_genome_library_sandbox_rename_delete() -> void:
	await _frames(2)
	eq(Profile.save_genome(_good_code(), "Test"), "", "saved")
	var s: Screen = app.open("genome_library")
	await _frames(2)
	s.call("_rename", 0, "Renamed")
	eq(String(Profile.genomes()[0]["label"]), "Renamed", "rename persisted")
	s.call("_delete", 0, Profile.genomes()[0])
	ok(_accept_dialog(), "delete asked first")
	eq(Profile.genomes().size(), 0, "deleted")
	Profile.save_genome(_good_code(), "Again")
	app.open("genome_library")
	await _frames(2)
	ok(_press("Sandbox"), "sandbox button present")
	await _frames(3)
	eq(String(app.run_info.get("kind", "")), "sandbox", "sandbox started")
	ok(app.game.session.me().genome.mutations.has("cilia"), "with the library genome")


# ---------------------------------------------------------------- encyclopedia

func test_encyclopedia_every_tab() -> void:
	await _frames(2)
	var s: Screen = app.open("encyclopedia")
	await _frames(2)
	for t in ["cells", "mutations", "abilities", "viruses", "biomes", "events", "species", "bosses"]:
		s.call("show_tab", t)
		await _frames(1)
		gt(s.get("_list").get_child_count(), 0, "tab %s has entries" % t)
	s.set("category", "offensive")
	s.call("show_tab", "mutations")
	gt(s.get("_list").get_child_count(), 0, "category filter")
	ok(s.get("_list").get_child_count() < Content.mutation_ids.size(), "filter narrows the list")
	# undiscovered species are hidden, discovered ones named
	s.call("show_tab", "species")
	var hidden: int = 0
	for e in s.get("_list").get_children():
		if _has_text(e, "???"):
			hidden += 1
	eq(hidden, Content.species_ids.size(), "all species undiscovered")
	Profile.discover("species", "driftgrazer")
	s.call("show_tab", "species")
	var shown_name: bool = false
	for e in s.get("_list").get_children():
		if _has_text(e, "Driftgrazer"):
			shown_name = true
	ok(shown_name, "discovered species shows its name")
	s.call("show_tab", "bosses")
	ok(_has_text(s.get("_list"), "???"), "undiscovered boss hidden")


func _has_text(n: Node, text: String) -> bool:
	if n is Label and (n as Label).text == text:
		return true
	for c in n.get_children():
		if _has_text(c, text):
			return true
	return false


# ---------------------------------------------------------------- replays

func _record_replay() -> PackedByteArray:
	app.start_sandbox(null)
	await _frames(70)
	var bytes: PackedByteArray = app.game.session.recorder.to_bytes({"name": "T", "mode": "sandbox", "score": 12})
	app.leave_game()
	await _frames(2)
	return bytes


func test_replay_import_validates() -> void:
	var bytes: PackedByteArray = await _record_replay()
	gt(bytes.size(), 100, "recorded something")
	var s: Screen = app.open("replays")
	await _frames(2)
	ne(s.call("import_bytes", PackedByteArray()), "", "empty refused")
	ne(s.call("import_bytes", PackedByteArray([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17])), "", "garbage refused")
	var damaged: PackedByteArray = bytes.duplicate()
	damaged[20] = damaged[20] ^ 0xFF
	damaged.resize(damaged.size() - 40)
	ne(s.call("import_bytes", damaged), "", "damaged refused")
	eq(Profile.replays().size(), 0, "nothing stored from bad files")
	eq(s.call("import_bytes", bytes), "", "real recording accepted")
	eq(Profile.replays().size(), 1, "one replay listed")
	ok(Store.exists(String(Profile.replays()[0]["file"])), "file stored")
	ok(_press("Watch"), "watch button")
	await _frames(5)
	eq(String(app.run_info.get("kind", "")), "replay", "watching")
	app.leave_game()
	await _frames(2)


func test_replay_delete_and_offline_fetch() -> void:
	var bytes: PackedByteArray = await _record_replay()
	var s: Screen = app.open("replays")
	await _frames(2)
	s.call("import_bytes", bytes)
	var file: String = String(Profile.replays()[0]["file"])
	s.call("_delete", file)
	ok(_accept_dialog(), "delete asks first")
	eq(Profile.replays().size(), 0, "entry removed")
	ok(not Store.exists(file), "file removed")
	s.call("fetch", "abc123")
	ok(String(s.get("_status").text).findn("server") >= 0, "offline fetch explains: %s" % s.get("_status").text)
	s.call("fetch", "bad id!")
	ok(String(s.get("_status").text).findn("valid") >= 0, "invalid id refused")


func test_replay_fetch_from_fake_net() -> void:
	var bytes: PackedByteArray = await _record_replay()
	var net: Node = _use_fake()
	net.replays["good1"] = bytes
	net.replays["junk1"] = PackedByteArray([1, 2, 3])
	var s: Screen = app.open("replays", {"fetch": "nope99"})
	await _frames(2)
	ok(net.called("connect_to").size() == 1, "connected first")
	eq(net.called("request_replay")[0][1], "nope99", "requested by id")
	ok(String(s.get("_status").text).findn("not found") >= 0, "empty bytes -> not found")
	s.call("fetch", "junk1")
	ok(String(s.get("_status").text).findn("replay") >= 0 and app.game == null, "junk rejected, nothing playing")
	s.call("fetch", "good1")
	await _frames(5)
	eq(String(app.run_info.get("kind", "")), "replay", "shared replay plays")
	app.leave_game()
	await _frames(2)


# ---------------------------------------------------------------- online / lobby / net_status

func test_online_without_net_offers_practice() -> void:
	await _frames(2)
	var s: Screen = app.open("online")
	await _frames(2)
	ok(_has_text(s, "Practice vs bots") or _find_button(s, "Practice vs bots") != null, "practice offered")
	ok(_press("Practice vs bots"), "press practice")
	await _frames(5)
	eq(String(app.run_info.get("kind", "")), "practice", "practice running")


func test_online_quick_match_opens_lobby_and_leave_returns() -> void:
	var net: Node = _use_fake()
	await _frames(2)
	var s: Screen = app.open("online")
	await _frames(2)
	ok(_press("Quick match"), "quick match")
	await _frames(3)
	eq(net.called("connect_to").size(), 1, "connected on demand")
	eq(net.called("quick_match")[0][1], "deathmatch", "mode passed")
	eq(app.top_screen().id, "lobby", "lobby opened")
	var lob: Screen = app.top_screen()
	ok(_has_text(lob, "QUICK1"), "invite code shown")
	ok(_press("Ready") or _press("Not ready"), "ready toggles")
	eq(net.called("set_ready").size(), 1, "ready sent")
	ok(_find_button(lob, "Start match") == null, "non-host sees no start")
	ok(_press("Leave lobby"), "leave")
	await _frames(2)
	eq(net.called("leave_lobby").size(), 1, "leave sent")
	eq(app.top_screen(), s, "back on the online hub")


func test_lobby_host_and_remote_close() -> void:
	var net: Node = _use_fake()
	net.set_state("online")
	await _frames(2)
	var s: Screen = app.open("online", {"mode": "coop"})
	await _frames(2)
	ok(_press("Create private lobby"), "create")
	await _frames(3)
	eq(net.called("create_lobby")[0][1], ["coop", true], "mode preselected")
	var lob: Screen = app.top_screen()
	eq(lob.id, "lobby", "lobby open")
	var start: Button = _find_button(lob, "Start match")
	ok(start != null, "host has start")
	ok(start.disabled, "start waits for a second player")
	net.push_lobby(net.make_lobby("ABC234", "coop", 3, true))
	await _frames(3)
	ok(not _find_button(lob, "Start match").disabled, "start enabled with enough players")
	ok(_press("Start match"), "start")
	eq(net.called("start_lobby").size(), 1, "start sent")
	net.push_lobby({})
	await _frames(3)
	eq(app.top_screen(), s, "closed lobby returns to online")


func test_online_join_links_and_codes() -> void:
	var net: Node = _use_fake()
	await _frames(2)
	app.open("online", {"join": "ab12cd"})
	await _frames(3)
	eq(net.called("join_lobby")[0][1], "AB12CD", "join code normalised and used")
	eq(app.top_screen().id, "lobby", "joined lobby shown")
	app.clear_screens()
	net.calls.clear()
	net.push_lobby({})
	var s: Screen = app.open("online", {"join": "x!"})
	await _frames(3)
	eq(net.called("join_lobby").size(), 0, "invalid link code never sent")
	ok(String(s.get("_code_msg").text) != "", "invalid code reported")
	app.pop_screen()
	net.join_behavior = "reject"
	var s2: Screen = app.open("online", {"join": "ZZ99ZZ"})
	await _frames(3)
	eq(net.called("join_lobby").size(), 1, "valid code tried")
	eq(app.top_screen(), s2, "rejection keeps the hub open")
	ok(_toasts_have("not found"), "failure reported")
	# typed codes
	s2.get("_code_edit").text = "abc"
	s2.call("_join_typed")
	eq(net.called("join_lobby").size(), 1, "short code not sent")
	s2.get("_code_edit").text = "abcde1"
	s2.call("_join_typed")
	eq(net.called("join_lobby").size(), 2, "valid typed code sent")


func test_online_failure_retry_and_accounts() -> void:
	var net: Node = _use_fake()
	net.connect_behavior = "fail"
	await _frames(2)
	var s: Screen = app.open("online")
	await _frames(2)
	ok(_press("Connect"), "connect")
	await _frames(2)
	ok(String(s.get("_status").text).findn("failed") >= 0, "failure shown: %s" % s.get("_status").text)
	ok(_find_button(s, "Retry") != null, "retry offered")
	net.connect_behavior = "online"
	ok(_press("Retry"), "retry")
	await _frames(2)
	eq(String(net.state), "online", "online after retry")
	ok(_find_button(s, "Log in") != null, "secure connection offers accounts")
	net.secure = false
	s.call("_build_account")
	ok(_find_button(s, "Log in") == null, "insecure connection hides accounts")
	net.secure = true
	s.call("_build_account")
	s.call("_auth", false, "al", "x")
	eq(net.called("login").size(), 0, "short credentials not sent")
	s.call("_auth", true, "alice", "secret123")
	eq(net.called("register").size(), 1, "register sent")
	ok(_find_button(s, "Log out") != null, "logout shown for accounts")
	# lobby list
	net.lobbies_to_list = [{"code": "AAAAAA", "mode": "deathmatch", "players": 2, "max_players": 6}, {"code": "bad!", "mode": "coop", "players": 1, "max_players": 4}]
	s.call("_refresh_lobbies", true)
	ok(_find_button(s, "Join") != null, "public lobby listed")


func test_net_status_closes_on_reconnect() -> void:
	var net: Node = _use_fake()
	net.set_state("reconnecting")
	await _frames(2)
	var s: Screen = app.open("net_status", {"reason": "Connection lost"})
	await _frames(2)
	ok(String(s.get("_title").text).findn("Reconnecting") >= 0, "shows reconnecting")
	ok(_find_button(s, "Retry") == null or not _find_button(s, "Retry").visible, "no retry while reconnecting")
	net.set_state("failed", "Timed out")
	await _frames(2)
	ok(_find_button(s, "Retry") != null, "retry after failure")
	ok(String(s.get("_detail").text).findn("Timed out") >= 0, "shows the error")
	ok(_press("Retry"), "retry press")
	eq(net.called("connect_to").size(), 1, "retry reconnects")
	await _frames(2)
	ne(_top_id(), "net_status", "closed itself once online")


func test_net_status_leave_match() -> void:
	var net: Node = _use_fake()
	net.set_state("reconnecting")
	app.start_practice()
	await _frames(5)
	var s: Screen = app.open("net_status", {"reason": "x"})
	await _frames(2)
	ok(_press("Leave match"), "leave")
	await _frames(3)
	ok(app.game == null, "left the game")
