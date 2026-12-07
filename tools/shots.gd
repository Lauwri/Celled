extends Node
## Scripted screenshots for visual checks. Needs a display (e.g. xvfb-run):
##   godot --path . -- --shots="solo:4242,wait:3,snap:solo,open:settings,wait:0.5,snap:settings" [--size=720x1280] [--out=build/shots]
## Steps: wait:<seconds>, snap:<name>, size:<W>x<H>, tap:<x>,<y>, key:<KEYNAME>, dna:<amount>, grant:<trait>, anything else is an
## App test command (see App.test_command: solo, practice, daily, sandbox, open:<screen>, back, menu...).

var app: Node


func _ready() -> void:
	var steps: PackedStringArray = String(app.opts.get("shots", "")).split(",", false)
	var out: String = String(app.opts.get("out", "res://build/shots"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out))
	if app.opts.has("size"):
		_resize(String(app.opts["size"]))
	await get_tree().process_frame
	app.show_menu()
	var i: int = 0
	while i < steps.size():
		var s: String = steps[i]
		i += 1
		var parts: PackedStringArray = s.split(":", true, 1)
		var arg: String = parts[1] if parts.size() > 1 else ""
		match parts[0]:
			"wait":
				await get_tree().create_timer(maxf(float(arg), 0.05)).timeout
			"snap":
				await RenderingServer.frame_post_draw
				var img: Image = get_viewport().get_texture().get_image()
				var path: String = "%s/%s.png" % [out, arg]
				img.save_png(ProjectSettings.globalize_path(path))
				print("[shot] %s (%dx%d)" % [path, img.get_width(), img.get_height()])
			"size":
				_resize(arg)
				await get_tree().process_frame
				await get_tree().process_frame
			"tap":
				# a second comma-separated value follows as the next step
				var x: float = float(arg)
				var y: float = float(steps[i]) if i < steps.size() else 0.0
				i += 1
				for pressed in [true, false]:
					var ev := InputEventMouseButton.new()
					ev.button_index = MOUSE_BUTTON_LEFT
					ev.pressed = pressed
					ev.position = Vector2(x, y)
					ev.global_position = ev.position
					Input.parse_input_event(ev)
					await get_tree().process_frame
			"dna":
				# screenshots only: hand the local player DNA so the tree can be shown in every state
				if app.game != null and app.game.session.me() != null:
					app.game.session.me().dna = float(arg)
			"grant":
				if app.game != null and app.game.session.me() != null:
					Evolution.grant(app.game.session.me(), arg)
			"key":
				for pressed in [true, false]:
					var kev := InputEventKey.new()
					kev.keycode = OS.find_keycode_from_string(arg)
					kev.physical_keycode = kev.keycode
					kev.pressed = pressed
					Input.parse_input_event(kev)
					await get_tree().process_frame
			_:
				app.test_command(s)
				await get_tree().process_frame
	get_tree().quit()


func _resize(spec: String) -> void:
	var wh: PackedStringArray = spec.split("x")
	if wh.size() == 2:
		get_window().size = Vector2i(int(wh[0]), int(wh[1]))
