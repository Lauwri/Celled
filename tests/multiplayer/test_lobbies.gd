extends TestCase
## Lobbies: create, join, list, ready, start, private codes, capacity and the public countdown.


func _notices(c: NetClient) -> Array:
	var out: Array = []
	c.notice.connect(func(t: String, _tone: String): out.append(t))
	return out


func test_private_lobby_create_join_ready_and_host_start() -> void:
	var h := MpHarness.make()
	h.start()
	var a: NetClient = h.online("Alice")
	var b: NetClient = h.online("Bob")
	a.create_lobby("deathmatch", true)
	ok(h.pump_until(func(): return not a.lobby.is_empty(), 60), "lobby received")
	var code: String = a.lobby["code"]
	eq(code.length(), 6, "6 character code")
	for i in code.length():
		ok(Protocol.CODE_ALPHABET.find(code[i]) >= 0, "code alphabet")
	for i in code.length():
		ok("ILO01".find(code[i]) < 0, "alphabet has no look-alikes")
	ok(a.lobby["private"] and a.lobby["state"] == "waiting", "private lobby waits")
	eq(a.lobby["players"].size(), 1, "one player")
	ok(a.lobby["players"][0]["host"] and a.lobby["players"][0]["you"], "host flag and you flag")
	# private lobbies are not listed
	b.request_lobbies("deathmatch")
	var listed: Array = []
	b.lobby_list.connect(func(l: Array): listed.assign(l))
	h.pump(5)
	eq(listed.size(), 0, "private lobby is not listed")
	b.join_lobby(code.to_lower())   # codes are case-insensitive
	ok(h.pump_until(func(): return b.lobby.get("players", []).size() == 2, 60), "joined with the code")
	ok(not b.lobby["players"][1]["host"] or not b.lobby["players"][0]["you"], "only one host")
	var bob_row: Dictionary = {}
	for p in b.lobby["players"]:
		if p["you"]:
			bob_row = p
	eq(bob_row["name"], "Bob", "own row")
	b.start_lobby()
	h.pump(5)
	ok(b.session == null and not b.lobby.is_empty(), "non-host cannot start")
	b.set_ready(true)
	h.pump(5)
	var ready_seen: bool = false
	for p in a.lobby["players"]:
		if p["name"] == "Bob" and p["ready"]:
			ready_seen = true
	ok(ready_seen, "ready state is broadcast")
	a.start_lobby()
	ok(h.pump_until(func(): return a.session != null and b.session != null, 120), "match started for both")
	eq(a.session.mode_kind, "deathmatch", "mode")
	ok(a.session.my_slot != b.session.my_slot, "different slots")
	ok(a.lobby.is_empty() and b.lobby.is_empty(), "lobby cleared")
	h.finish()


func test_wrong_code_and_private_lobby_not_used_by_quick_match() -> void:
	var h := MpHarness.make()
	h.start()
	var a: NetClient = h.online("Alice")
	var b: NetClient = h.online("Bob")
	var notes: Array = _notices(b)
	a.create_lobby("deathmatch", true)
	h.pump_until(func(): return not a.lobby.is_empty(), 60)
	b.join_lobby("ZZZZZZ")
	h.pump(5)
	ok(notes.has("No open lobby with that code."), "unknown code: %s" % str(notes))
	b.join_lobby("abc")
	ok(notes.has("That is not a valid lobby code."), "malformed code refused client side")
	b.quick_match("deathmatch")
	h.pump(5)
	ne(b.lobby.get("code", ""), a.lobby["code"], "quick match does not enter private lobbies")
	eq(h.server.lobbies.size(), 2, "quick match opened its own public lobby")
	h.finish()


func test_public_lobbies_are_listed_and_quick_match_joins_them() -> void:
	var h := MpHarness.make()
	h.start()
	var a: NetClient = h.online("Alice")
	a.create_lobby("coop", false)
	h.pump_until(func(): return not a.lobby.is_empty(), 60)
	var b: NetClient = h.online("Bob")
	var listed: Array = []
	b.lobby_list.connect(func(l: Array): listed.assign(l))
	b.request_lobbies("coop")
	h.pump(5)
	eq(listed.size(), 1, "one public coop lobby")
	eq(listed[0]["code"], a.lobby["code"], "code")
	eq(listed[0]["players"], 1, "player count")
	eq(listed[0]["max_players"], 4, "capacity")
	b.request_lobbies("deathmatch")
	h.pump(5)
	eq(listed.size(), 0, "mode filter")
	b.quick_match("coop")
	ok(h.pump_until(func(): return b.lobby.get("players", []).size() == 2, 60), "quick match joined the public lobby")
	eq(b.lobby["code"], a.lobby["code"], "same lobby")
	h.finish()


func test_full_lobby_refuses_more_players() -> void:
	var h := MpHarness.make()
	h.start()
	var cs: Array = []
	for i in 5:
		cs.append(h.online("P%d" % i))
	cs[0].create_lobby("coop", true)
	h.pump_until(func(): return not cs[0].lobby.is_empty(), 60)
	var code: String = cs[0].lobby["code"]
	for i in range(1, 4):
		cs[i].join_lobby(code)
	h.pump_until(func(): return cs[3].lobby.get("players", []).size() == 4, 60)
	eq(cs[0].lobby["max_players"], 4, "coop holds four")
	var notes: Array = _notices(cs[4])
	cs[4].join_lobby(code)
	h.pump(5)
	ok(notes.has("That lobby is full."), "fifth player refused: %s" % str(notes))
	ok(cs[4].lobby.is_empty(), "not in the lobby")
	h.finish()


func test_public_deathmatch_countdown_starts_with_first_player_and_launches_match() -> void:
	var h := MpHarness.make()
	h.start()
	var a: NetClient = h.online("Alice")
	a.quick_match("deathmatch")
	h.pump_until(func(): return a.lobby.get("state", "") == "countdown", 60)
	eq(a.lobby["state"], "countdown", "countdown started with a single player")
	var b: NetClient = h.online("Bob")
	b.quick_match("deathmatch")
	h.pump_until(func(): return b.lobby.get("players", []).size() == 2, 60)
	eq(b.lobby["code"], a.lobby["code"], "second player joined the same lobby")
	ok(h.pump_until(func(): return a.session != null and b.session != null, 30 * 6), "match starts when the countdown ends")
	eq(h.server.rooms.size(), 1, "one match room")
	# bots fill the field up to the configured participant count
	eq(h.server.rooms[0].mode.players.size(), 4, "bots fill to the participant count")
	h.finish()


func test_public_coop_countdown_needs_two_players() -> void:
	var h := MpHarness.make()
	h.start()
	var a: NetClient = h.online("Alice")
	a.quick_match("coop")
	h.pump(30 * 5)
	eq(a.lobby["state"], "waiting", "a lone co-op player keeps waiting")
	ok(a.session == null, "no match for one player in a public co-op lobby")
	var b: NetClient = h.online("Bob")
	b.quick_match("coop")
	h.pump_until(func(): return a.lobby.get("state", "") == "countdown", 60)
	eq(a.lobby["state"], "countdown", "countdown starts at two players")
	b.leave_lobby()
	h.pump(10)
	eq(a.lobby["state"], "waiting", "countdown cancelled when a player leaves")
	ok(b.lobby.is_empty(), "left lobby")
	h.finish()


func test_everyone_ready_starts_early_and_host_leaving_hands_over_the_lobby() -> void:
	var h := MpHarness.make()
	h.start()
	var a: NetClient = h.online("Alice")
	var b: NetClient = h.online("Bob")
	a.create_lobby("deathmatch", true)
	h.pump_until(func(): return not a.lobby.is_empty(), 60)
	b.join_lobby(a.lobby["code"])
	h.pump_until(func(): return b.lobby.get("players", []).size() == 2, 60)
	a.leave_lobby()
	h.pump(10)
	ok(b.lobby["players"].size() == 1 and b.lobby["players"][0]["host"], "host role handed to the remaining player")
	b.set_ready(true)
	ok(h.pump_until(func(): return b.session != null, 60), "a ready lobby of one starts a private match")
	h.finish()


func test_client_disconnect_empties_lobby() -> void:
	var h := MpHarness.make()
	h.start()
	var a: NetClient = h.online("Alice")
	a.create_lobby("deathmatch", true)
	h.pump_until(func(): return not a.lobby.is_empty(), 60)
	a.disconnect_from()
	h.pump(10)
	eq(h.server.lobbies.size(), 0, "empty lobby removed")
	h.finish()


func test_lone_player_in_a_public_lobby_waits_for_company_even_when_ready() -> void:
	var h := MpHarness.make()
	h.start()
	var a: NetClient = h.online("Alice")
	a.quick_match("deathmatch")
	h.pump_until(func(): return not a.lobby.is_empty(), 60)
	a.set_ready(true)
	h.pump(30)
	ok(a.session == null, "ready alone does not start a public match")
	var b: NetClient = h.online("Bob")
	b.quick_match("deathmatch")
	h.pump_until(func(): return b.lobby.get("players", []).size() == 2, 60)
	b.set_ready(true)
	ok(h.pump_until(func(): return a.session != null and b.session != null, 60), "both ready: starts at once")
	h.finish()
