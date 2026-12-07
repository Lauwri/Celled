class_name Game
extends Node2D
## One running game: world rendering, HUD, input and presentation of simulation events.
## Plays any Session (offline, online, replay). With `ambient` it is the menu backdrop.

var app: Node
var session: Session
var info: Dictionary = {}
var ambient: bool = false
var ui_blocked: bool = false


func set_ui_blocked(blocked: bool) -> void:
	ui_blocked = blocked


func _process(delta: float) -> void:
	if session != null:
		session.update(delta)
		session.take_events()


func test_state() -> Dictionary:
	return {}


func test_command(_cmd: String, _arg: String) -> void:
	pass
