class_name SwipeScroll
extends ScrollContainer
## ScrollContainer that can be dragged with a finger from anywhere inside it, including on top of buttons and
## cards. Godot's own touch scrolling only works when the finger lands on a control that lets the event through,
## and every card and button here stops it. This tracks the touch itself (in _input, before the GUI), scrolls,
## keeps a little momentum, and cancels the button press that started under the finger once a drag begins.

const DEADZONE: float = 12.0
const FAR := Vector2(-100000.0, -100000.0)

var _touch: int = -1
var _start: Vector2 = Vector2.ZERO
var _dragging: bool = false
var _pos: float = 0.0
var _vel: float = 0.0
var _injecting: bool = false


func _ready() -> void:
	set_process(false)


func _horizontal() -> bool:
	return vertical_scroll_mode == SCROLL_MODE_DISABLED and horizontal_scroll_mode != SCROLL_MODE_DISABLED


func _get_scroll() -> float:
	return float(scroll_horizontal if _horizontal() else scroll_vertical)


func _set_scroll(v: float) -> void:
	var bar: ScrollBar = get_h_scroll_bar() if _horizontal() else get_v_scroll_bar()
	var top: float = maxf(bar.max_value - bar.page, 0.0)
	_pos = clampf(v, 0.0, top)
	if _horizontal():
		scroll_horizontal = int(round(_pos))
	else:
		scroll_vertical = int(round(_pos))


func is_dragging() -> bool:
	return _dragging


func _input(event: InputEvent) -> void:
	if _injecting or not is_visible_in_tree():
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			if _touch == -1 and get_global_rect().has_point(event.position):
				_touch = event.index
				_start = event.position
				_dragging = false
				_vel = 0.0
				_pos = _get_scroll()
				set_process(false)
		elif event.index == _touch:
			_touch = -1
			if _dragging:
				_dragging = false
				get_viewport().set_input_as_handled()
				if absf(_vel) > 40.0:
					set_process(true)
	elif event is InputEventScreenDrag and event.index == _touch:
		var d: Vector2 = event.position - _start
		var along: float = d.x if _horizontal() else d.y
		var across: float = d.y if _horizontal() else d.x
		if not _dragging and absf(along) > DEADZONE and absf(along) > absf(across):
			_dragging = true
			_pos = _get_scroll()
			_cancel_press()
		if _dragging:
			var step: float = event.relative.x if _horizontal() else event.relative.y
			_set_scroll(_pos - step)
			var v: float = -(event.velocity.x if _horizontal() else event.velocity.y)
			_vel = lerpf(_vel, v, 0.6)
			get_viewport().set_input_as_handled()
	elif _dragging and (event is InputEventMouseMotion or event is InputEventMouseButton) and event.device == InputEvent.DEVICE_ID_EMULATION:
		# the mouse events Godot synthesises from this finger must not reach the buttons while scrolling
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	# momentum after the finger lifts
	if _touch != -1 or absf(_vel) < 25.0:
		set_process(false)
		return
	var before: float = _pos
	_set_scroll(_pos + _vel * delta)
	_vel *= exp(-4.5 * delta)
	if is_equal_approx(before, _pos):
		_vel = 0.0


## The control under the finger already received a (synthesised) mouse press. Move that pointer far away and
## release it there, so the button lets go without firing.
func _cancel_press() -> void:
	_injecting = true
	var mm := InputEventMouseMotion.new()
	mm.position = FAR
	mm.global_position = FAR
	mm.button_mask = MOUSE_BUTTON_MASK_LEFT
	get_viewport().push_input(mm, true)
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = false
	mb.position = FAR
	mb.global_position = FAR
	get_viewport().push_input(mb, true)
	_injecting = false
