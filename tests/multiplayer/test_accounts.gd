extends TestCase
## Registration, login, secure-connection rules, rate limits and production start checks.

const URL: String = "ws://127.0.0.1:24565"


func _notices(c: NetClient) -> Array:
	var out: Array = []
	c.notice.connect(func(t: String, _tone: String): out.append(t))
	return out


func test_insecure_connection_cannot_register_or_login() -> void:
	var h := MpHarness.make()
	h.start()
	# the client itself refuses on a plain ws:// address that is not loopback
	var c: NetClient = h.client("Remote", "203.0.113.9", "ws://game.example.com:24565")
	var notes: Array = _notices(c)
	c.connect_to("ws://game.example.com:24565")
	h.pump_until(func(): return c.state == "online", 60)
	ok(not c.secure, "plain ws to a remote host is not secure")
	c.register("RemoteUser", "longenough1")
	ok(notes.size() == 1 and String(notes[0]).contains("secure"), "client refuses to send a password: %s" % str(notes))
	# a modified client that sends it anyway is refused by the server
	c.secure = true
	notes.clear()
	c.register("RemoteUser", "longenough1")
	h.pump(10)
	ok(notes.has("accounts need a secure connection"), "server refuses: %s" % str(notes))
	ok(h.server.accounts.find_registered("RemoteUser") == null, "nothing was created")
	h.finish()


func test_register_login_logout_on_secure_connection() -> void:
	var h := MpHarness.make()
	h.start()
	var c: NetClient = h.online("Guesty")
	var guest_token: String = String(c.tokens[URL])
	c.register("Alice", "hunter2hunter2")
	ok(h.pump_until(func(): return not c.account["guest"], 300), "registered")
	eq(c.account["name"], "Alice", "account name")
	var reg_token: String = String(c.tokens[URL])
	ne(reg_token, guest_token, "token rotated on register")
	# a second device logs in with the password
	var d: NetClient = h.online("Other")
	d.login("alice", "hunter2hunter2")   # names are case-insensitive
	ok(h.pump_until(func(): return not d.account["guest"], 300), "login works")
	eq(d.account["name"], "Alice", "login shows the registered name")
	ne(String(d.tokens[URL]), reg_token, "token rotated on login")
	# the first device was signed in elsewhere: duplicate login closes the older connection
	h.pump(5)
	ok(c.state == "failed" and c.last_error.contains("another place"), "older connection closed (%s / %s)" % [c.state, c.last_error])
	# the old token no longer works
	var e: NetClient = h.client("Replay")
	e.tokens = {URL: reg_token}
	e.connect_to(URL)
	h.pump_until(func(): return e.state == "online", 60)
	ok(e.account["guest"], "rotated-out token yields only a fresh guest")
	# logout rotates again and returns to a guest
	var old_tok: String = String(d.tokens[URL])
	d.logout()
	ok(h.pump_until(func(): return d.account["guest"], 100), "logged out")
	ne(String(d.tokens[URL]), old_tok, "token rotated on logout")
	var f: NetClient = h.client("Replay2")
	f.tokens = {URL: old_tok}
	f.connect_to(URL)
	h.pump_until(func(): return f.state == "online", 60)
	ok(f.account["guest"], "logged-out token is dead")
	h.finish()


func test_wrong_password_rejected_and_rate_limited() -> void:
	var h := MpHarness.make()
	h.start()
	var a: NetClient = h.online("Reg")
	a.register("Victim", "correct-password")
	h.pump_until(func(): return not a.account["guest"], 300)
	var c: NetClient = h.online("Attacker")
	var notes: Array = _notices(c)
	c.login("Victim", "wrong-password-1")
	h.pump_until(func(): return notes.size() >= 1, 300)
	ok(notes.has("Wrong name or password."), "wrong password: %s" % str(notes))
	ok(c.account["guest"], "still a guest")
	# unknown names look exactly the same (no account enumeration)
	notes.clear()
	c.login("Nobody", "wrong-password-1")
	h.pump_until(func(): return notes.size() >= 1, 300)
	eq(notes[0], "Wrong name or password.", "same message for unknown names")
	# per-connection limit: 5 attempts in a burst, then refused without hashing
	notes.clear()
	for i in 8:
		c.login("Victim", "wrong-password-%d" % i)
		h.pump(2)
		# hashing runs on a real worker thread: wait for it, or the next attempt is answered "busy" and not counted
		h.pump_until(func(): return h.server._jobs.is_empty(), 300)
	h.pump_until(func(): return h.server._jobs.is_empty(), 300)
	h.pump(5)
	ok(notes.has("Too many attempts. Wait a moment."), "connection rate limit: %s" % str(notes))
	# per-account limit holds across fresh connections
	var refused: int = 0
	for i in 12:
		var x: NetClient = h.online("Spray%d" % i)
		var nn: Array = _notices(x)
		x.login("Victim", "spray-password-%d" % i)
		h.pump_until(func(): return nn.size() >= 1, 300)
		if nn.size() > 0 and String(nn[0]).begins_with("Too many attempts for this account"):
			refused += 1
	gt(refused, 0, "account-level limit kicks in after repeated failures")
	# the real owner is locked out too during the window (documented trade-off), but succeeds after it
	h.pump(30 * 301)
	var owner: NetClient = h.online("Owner")
	owner.login("Victim", "correct-password")
	ok(h.pump_until(func(): return not owner.account["guest"], 300), "correct password works once the window passed")
	h.finish()


func test_password_rules_and_name_rules() -> void:
	var h := MpHarness.make()
	h.start()
	var c: NetClient = h.online("Rules")
	var notes: Array = _notices(c)
	c.register("Shorty", "short")
	h.pump(5)
	ok(notes.size() == 1, "client side rejects short passwords: %s" % str(notes))
	# server side check for a hand-made frame
	var p: LoopPeer = h.raw()
	p.send(MpHarness.hello_frame())
	p.send(Protocol.encode_json(Protocol.REGISTER, {"name": "Shorty", "password": "short"}))
	h.pump(5)
	var msgs: Array = MpHarness.drain(p)
	var saw: bool = false
	for m in msgs:
		if m["type"] == Protocol.NOTICE and String(m["d"]["text"]).contains("Password must be"):
			saw = true
	ok(saw, "server enforces the password length")
	p.send(Protocol.encode_json(Protocol.REGISTER, {"name": "Guest99", "password": "longenough1"}))
	p.send(Protocol.encode_json(Protocol.REGISTER, {"name": "A#bc", "password": "longenough1"}))
	h.pump(8)
	ok(h.server.accounts.find_registered("Guest99") == null and h.server.accounts.find_registered("A#bc") == null, "reserved names refused")
	h.finish()


func test_guest_cannot_impersonate_registered_name() -> void:
	var h := MpHarness.make()
	h.start()
	var a: NetClient = h.online("Reg")
	a.register("Celeste", "longenough1")
	h.pump_until(func(): return not a.account["guest"], 300)
	var g: NetClient = h.online("celeste")
	ne(g.account["name"], "celeste", "name was changed")
	ok(String(g.account["name"]).begins_with("celeste#") and String(g.account["name"]).length() == 12, "suffix #dddd: %s" % g.account["name"])
	var ctl: NetClient = h.online("Bad\u0001Name  \n")
	ok(String(ctl.account["name"]) == "BadName", "control characters stripped: '%s'" % ctl.account["name"])
	var long: NetClient = h.online("ThisNameIsFarTooLongForTheGame")
	eq(String(long.account["name"]).length(), 16, "names are cut to 16 characters")
	h.finish()


func test_production_requires_secure_transport() -> void:
	var h := MpHarness.make(func(c: ServerConfig): c.production = true)
	var err: String = h.start()
	ok(err.contains("secure transport"), "refuses to start: %s" % err)
	h.finish()
	var h2 := MpHarness.make(func(c: ServerConfig):
		c.production = true
		c.secure_transport = true)
	eq(h2.start(), "", "starts when the operator asserts a TLS proxy")
	# behind the proxy every connection is trusted to be encrypted, even from a public address
	var c: NetClient = h2.client("Proxy", "198.51.100.7", "wss://game.example.com/ws")
	c.connect_to("wss://game.example.com/ws")
	h2.pump_until(func(): return c.state == "online", 60)
	ok(c.secure, "wss is secure on the client")
	c.register("ProxyUser", "longenough1")
	ok(h2.pump_until(func(): return not c.account["guest"], 300), "register accepted through the proxy")
	h2.finish()
	# production without the assertion does not trust loopback either
	var h3 := MpHarness.make(func(c2: ServerConfig):
		c2.production = false
		c2.tls_cert = "")
	h3.start()
	ok(h3.cfg.connection_is_secure("127.0.0.1"), "development trusts loopback")
	ok(not h3.cfg.connection_is_secure("203.0.113.5"), "development does not trust remote peers")
	h3.cfg.production = true
	ok(not h3.cfg.connection_is_secure("127.0.0.1"), "production never trusts loopback by itself")
	h3.finish()
	var cfg := ServerConfig.new()
	cfg.production = true
	cfg.tls_cert = "/x/cert.pem"
	ok(cfg.validate().contains("both"), "cert without key is refused")
	cfg.tls_key = "/x/key.pem"
	eq(cfg.validate(), "", "cert + key counts as secure transport")


func test_password_hash_matches_rfc_vectors() -> void:
	eq(Password.pbkdf2("password".to_utf8_buffer(), "salt".to_utf8_buffer(), 1).hex_encode(), "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b", "PBKDF2-HMAC-SHA256 c=1")
	eq(Password.pbkdf2("password".to_utf8_buffer(), "salt".to_utf8_buffer(), 4096).hex_encode(), "c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a", "PBKDF2-HMAC-SHA256 c=4096")
	ok(Password.constant_time_equal("abcd", "abcd") and not Password.constant_time_equal("abcd", "abce") and not Password.constant_time_equal("abcd", "abc"), "constant time compare")
	ok(Password.DEFAULT_ITERATIONS >= 60000, "default iteration count")
