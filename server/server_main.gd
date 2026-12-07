extends Node
## Headless server entry (see src/main.gd): godot --headless -- --server [--port=24565] ...
## Configuration comes from `--key=value` arguments with ORIGIN_* environment fallbacks.

var opts: Dictionary = {}
var server: GameServer = null


func _ready() -> void:
	var cfg: ServerConfig = ServerConfig.from_opts(opts)
	server = GameServer.new(cfg)
	var err: String = server.start()
	if err != "":
		printerr("[server] refusing to start: ", err)
		server = null
		get_tree().quit(2)
		return
	Engine.max_fps = 60
	get_tree().auto_accept_quit = false


func _process(delta: float) -> void:
	if server == null:
		return
	server.update(delta)
	if server.is_idle():
		OS.delay_msec(8)


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		if server != null:
			server.shutdown()
			server = null
		if what == NOTIFICATION_WM_CLOSE_REQUEST:
			get_tree().quit(0)
