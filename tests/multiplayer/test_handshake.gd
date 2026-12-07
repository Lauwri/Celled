extends TestCase
## Handshake, version checks, guest accounts and session tokens.


func test_handshake_and_guest_welcome() -> void:
	var h := MpHarness.make()
	eq(h.start(), "", "server starts")
	var c: NetClient = h.online("Alice")
	eq(c.state, "online", "client online")
	eq(c.account["name"], "Alice", "display name")
	ok(c.account["guest"], "guest account")
	ok(c.secure, "loopback url counts as secure")
	ok(not c.account.has("id") and not c.account.has("token"), "account dict has no ids or tokens")
	ok(c.tokens.size() == 1, "a token was issued")
	h.pump(70)
	gt(c.ping_ms + 1, 0, "ping measured")
	h.finish()


func test_protocol_version_mismatch_is_rejected_readably() -> void:
	var h := MpHarness.make()
	h.start()
	var p: LoopPeer = h.raw()
	p.send(MpHarness.hello_frame("", "X", 999))
	h.pump(3)
	var msgs: Array = MpHarness.drain(p)
	ok(msgs.size() >= 1 and msgs[0]["type"] == Protocol.ERROR, "ERROR frame received")
	eq(msgs[0]["d"].get("code", ""), "proto", "code")
	ok(String(msgs[0]["d"].get("text", "")).length() > 10, "readable text")
	h.pump(2)
	p.poll()
	eq(p.state, NetPeer.State.CLOSED, "connection closed")
	h.finish()


func test_content_mismatch_is_rejected() -> void:
	var h := MpHarness.make()
	h.start()
	var p: LoopPeer = h.raw()
	p.send(MpHarness.hello_frame("", "X", Protocol.PROTOCOL_VERSION, "deadbeefdeadbeef"))
	h.pump(3)
	var msgs: Array = MpHarness.drain(p)
	eq(msgs[0]["d"].get("code", ""), "content", "content code")
	h.finish()


func test_client_surfaces_version_error() -> void:
	var h := MpHarness.make()
	h.start()
	var c: NetClient = h.client("Old")
	c.content_override = "0123456789abcdef"   # a client built from different data
	c.connect_to("ws://127.0.0.1:1")
	h.pump(10)
	eq(c.state, "failed", "failed")
	ok(c.last_error.contains("update"), "error mentions updating: %s" % c.last_error)
	h.finish()


func test_content_checksum_is_stable() -> void:
	var a: String = Protocol.content_checksum()
	Protocol._checksum = ""
	eq(Protocol.content_checksum(), a, "deterministic")
	eq(a.length(), 16, "length")


func test_guest_token_resumes_the_same_account_across_reconnect() -> void:
	var h := MpHarness.make()
	h.start()
	var c1: NetClient = h.online("Alice")
	var tokens: Dictionary = c1.tokens.duplicate()
	var accounts_before: int = h.server.accounts.accounts.size()
	c1.disconnect_from()
	h.pump(5)
	var c2: NetClient = h.client("Alice")
	c2.tokens = tokens
	c2.connect_to("ws://127.0.0.1:24565")
	h.pump_until(func(): return c2.state == "online", 60)
	eq(c2.state, "online", "second connection online")
	eq(h.server.accounts.accounts.size(), accounts_before, "no new account was created: the token resumed it")
	eq(c2.tokens.size(), 1, "still the same token entry")
	# unknown / garbage token gets a fresh guest
	var c3: NetClient = h.client("Bob")
	c3.tokens = {"ws://127.0.0.1:24565": "f".repeat(64)}
	c3.connect_to("ws://127.0.0.1:24565")
	h.pump_until(func(): return c3.state == "online", 60)
	eq(h.server.accounts.accounts.size(), accounts_before + 1, "unknown token creates a new guest")
	ne(c3.tokens["ws://127.0.0.1:24565"], "f".repeat(64), "client received a new token")
	h.finish()


func test_accounts_file_never_contains_raw_tokens_or_passwords() -> void:
	var h := MpHarness.make()
	h.start()
	var c: NetClient = h.online("Alice")
	c.register("AliceReg", "correct horse battery")
	h.pump_until(func(): return not c.account["guest"], 300)
	ok(not c.account["guest"], "registered")
	var token: String = String(c.tokens["ws://127.0.0.1:24565"])
	eq(token.length(), 64, "token is 32 bytes hex")
	h.server.accounts.save_if_due(0.0, true)
	var path: String = Store.abs_path("accounts.json")
	var text: String = FileAccess.get_file_as_string(path)
	ok(text.length() > 50, "file written")
	ok(not text.contains(token), "raw token not stored")
	ok(not text.contains("correct horse"), "password not stored")
	ok(text.contains(token.sha256_text()), "token hash is stored")
	var bak: String = FileAccess.get_file_as_string(path + ".bak") if FileAccess.file_exists(path + ".bak") else ""
	ok(not bak.contains(token), "backup has no raw token either")
	h.finish()


func test_messages_before_hello_are_ignored_and_handshake_times_out() -> void:
	var h := MpHarness.make()
	h.start()
	var p: LoopPeer = h.raw()
	p.send(Protocol.encode_json(Protocol.QUICK, {"mode": "deathmatch"}))
	h.pump(3)
	ok(h.server.lobbies.is_empty(), "no lobby without a handshake")
	h.pump(int(h.cfg.handshake_timeout * 30.0) + 10)
	p.poll()
	eq(p.state, NetPeer.State.CLOSED, "closed after the handshake timeout")
	h.finish()


func test_idle_connection_is_closed_and_ping_keeps_it_alive() -> void:
	var h := MpHarness.make(func(c: ServerConfig): c.idle_timeout = 4.0)
	h.start()
	var quiet: LoopPeer = h.raw()
	quiet.send(MpHarness.hello_frame())
	var lively: NetClient = h.online("Live")
	h.pump(30 * 6)
	quiet.poll()
	eq(quiet.state, NetPeer.State.CLOSED, "silent connection dropped")
	eq(lively.state, "online", "pinging client stays")
	h.finish()
