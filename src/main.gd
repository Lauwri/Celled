extends Node
## Single entry point. Command-line user arguments (after `--`) select the run mode:
##   (none)            the game client
##   --server          headless authoritative server
##   --tests           automated test-suite
##   --simulate        headless ecosystem / match simulation tool
##   --bot             headless network bot client (integration testing)
##   --shots           scripted screenshot capture (needs a display)
##   --client          force the game client even without a display (smoke tests)


func _ready() -> void:
	Content.ensure()
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var opts: Dictionary = parse_args(args)
	var script_path: String = "res://src/app.gd"
	if opts.has("server") or DisplayServer.get_name() == "headless" and not (opts.has("tests") or opts.has("simulate") or opts.has("bot") or opts.has("client")):
		script_path = "res://server/server_main.gd"
	if opts.has("tests"):
		script_path = "res://tests/test_runner.gd"
	elif opts.has("simulate"):
		script_path = "res://tools/simulate.gd"
	elif opts.has("bot"):
		script_path = "res://tools/bot_client.gd"
	var scr: Script = load(script_path)
	if scr == null:
		push_error("Missing entry script %s" % script_path)
		get_tree().quit(2)
		return
	var node: Node = scr.new()
	node.name = "Root"
	node.set("opts", opts)
	add_child(node)


static func parse_args(args: PackedStringArray) -> Dictionary:
	var out: Dictionary = {}
	for a in args:
		if not a.begins_with("--"):
			continue
		var body: String = a.substr(2)
		var eq: int = body.find("=")
		if eq < 0:
			out[body] = "1"
		else:
			out[body.substr(0, eq)] = body.substr(eq + 1)
	return out
