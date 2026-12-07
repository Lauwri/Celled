extends TestCase
## Pure parts of the platform layer: route parsing and validation, link building, native fallbacks.


func test_parse_route_kinds() -> void:
	eq(Platform.parse_route("")["kind"], "")
	eq(Platform.parse_route("solo")["kind"], "solo")
	eq(Platform.parse_route("/play/")["kind"], "play")
	eq(Platform.parse_route("join/AB12"), {"kind": "join", "arg": "AB12"})
	eq(Platform.parse_route("/genome/Xy-9_z"), {"kind": "genome", "arg": "Xy-9_z"})
	eq(Platform.parse_route("challenge/2026-12-07"), {"kind": "challenge", "arg": "2026-12-07"})
	eq(Platform.parse_route("replay/abc123"), {"kind": "replay", "arg": "abc123"})
	eq(Platform.parse_route("JOIN/code")["kind"], "join", "kind is case-insensitive")
	eq(Platform.parse_route("#/join/AB12"), {"kind": "join", "arg": "AB12"})


func test_parse_route_rejects_bad_input() -> void:
	eq(Platform.parse_route("admin/panel")["kind"], "")
	eq(Platform.parse_route("../etc/passwd")["kind"], "")
	eq(Platform.parse_route("join/<script>alert(1)</script>"), {"kind": "join", "arg": "scriptalert1"})
	eq(Platform.parse_route("join/AB%2F..%2F12"), {"kind": "join", "arg": "AB12"})
	eq(Platform.parse_route("join/a b;c")["arg"], "abc", "unsafe characters are dropped")
	eq(Platform.parse_route("join/" + "A".repeat(2000))["kind"], "", "over-long input is dropped")
	eq(Platform.parse_route("join")["arg"], "")
	eq(Platform.parse_route("solo/ignored")["arg"], "")


func test_route_from_location() -> void:
	eq(Platform.route_from_location("/", "", ""), {"kind": "", "arg": ""})
	eq(Platform.route_from_location("/index.html", "", "")["kind"], "")
	eq(Platform.route_from_location("/join/ABCD", "?test=1", "")["arg"], "ABCD")
	eq(Platform.route_from_location("/", "?join=WXYZ", ""), {"kind": "join", "arg": "WXYZ"})
	eq(Platform.route_from_location("/", "?genome=abc%2Bdef", ""), {"kind": "genome", "arg": "abcdef"})
	eq(Platform.route_from_location("/", "?solo", "")["kind"], "solo")
	eq(Platform.route_from_location("/", "", "#/replay/r1"), {"kind": "replay", "arg": "r1"})
	eq(Platform.route_from_location("/sub/solo", "", "", "/sub/")["kind"], "solo", "base path is stripped")
	eq(Platform.route_from_location("/sub/", "?play=1", "", "/sub/")["kind"], "play")
	eq(Platform.route_from_location("/solo", "?join=X", "")["kind"], "solo", "path wins over query")


func test_parse_query() -> void:
	eq(Platform.parse_query("?a=1&b=two%20words&c"), {"a": "1", "b": "two words", "c": ""})
	eq(Platform.parse_query(""), {})
	eq(Platform.parse_query("?=x&&y=").size(), 1)


func test_route_path_round_trip() -> void:
	for raw in ["", "solo", "play", "join/AB12", "genome/Qw-1", "challenge/2026-01-02", "replay/x_y"]:
		eq(Platform.route_path(Platform.parse_route(raw)), raw)


func test_native_fallbacks() -> void:
	ok(not Platform.is_web())
	ok(Platform.storage_persistent())
	ok(Platform.online())
	ok(not Platform.can_install())
	ok(not Platform.update_available())
	ok(not Platform.is_standalone())
	eq(Platform.install_hint(), "")
	eq(Platform.css_inset("top"), 0.0)
	ok(not Platform.set_url("solo"))
	eq(Platform.take_commands(), [])
	eq(Platform.link("join", "AB12").begins_with("origin://") or Platform.link("join", "AB12").ends_with("/join/AB12"), true)


func test_valid_server_url() -> void:
	ok(Platform.valid_server_url("wss://play.example.org/ws"))
	ok(Platform.valid_server_url("ws://localhost:24565"))
	ok(not Platform.valid_server_url("http://x"))
	ok(not Platform.valid_server_url("javascript:alert(1)"))
	ok(not Platform.valid_server_url("wss://a b"))


func test_download_native() -> void:
	var msg: String = Platform.download("../bad name?.txt", "hello".to_utf8_buffer())
	ok(msg != "", "download writes a file")
	ok(msg.get_file().find("/") < 0 and msg.get_file().find("?") < 0)
	var shared: String = Platform.share("t", "text", "http://x")
	eq(shared, "copied", "no Web Share API on native")
	var picked: Array = []
	Platform.pick_file(null, ".json", func(n: String, b: PackedByteArray) -> void: picked.append([n, b.size()]))
	eq(picked, [["", 0]], "no host: callback with empty result")
