extends TestCase
## Touch behaviour that only shows on a phone: dragging a scroll area that is covered in buttons, and steering
## by holding a finger on the world. Events are pushed in the order the engine produces them on a touchscreen
## (the mouse event it synthesises from a finger comes first, then the touch event).

var _host: Control
var _scroll: SwipeScroll
var _presses: Array = []


func before_each() -> void:
	_presses = []
	_host = Control.new()
	_host.set_anchors_preset(Control.PRESET_FULL_RECT)
	tree.root.add_child(_host)
	_scroll = SwipeScroll.new()
	_scroll.position = Vector2(20, 100)
	_scroll.size = Vector2(400, 500)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_host.add_child(_scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(box)
	for i in 30:
		var p := PanelContainer.new()   # cards stop pointer events, like every card in the game
		var b := Button.new()
		b.text = "Button %d" % i
		b.custom_minimum_size = Vector2(0, 70)
		b.pressed.connect(func() -> void: _presses.append(i))
		p.add_child(b)
		box.add_child(p)


func after_each() -> void:
	_host.queue_free()


func _frames(n: int) -> void:
	for i in n:
		await tree.process_frame


func _mouse_button(pos: Vector2, pressed: bool) -> void:
	var e := InputEventMouseButton.new()
	e.device = InputEvent.DEVICE_ID_EMULATION
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = pressed
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	e.position = pos
	e.global_position = pos
	tree.root.push_input(e, true)


func _touch(pos: Vector2, pressed: bool) -> void:
	_mouse_button(pos, pressed)
	var t := InputEventScreenTouch.new()
	t.index = 0
	t.pressed = pressed
	t.position = pos
	tree.root.push_input(t, true)


func _drag(from: Vector2, to: Vector2) -> void:
	var m := InputEventMouseMotion.new()
	m.device = InputEvent.DEVICE_ID_EMULATION
	m.button_mask = MOUSE_BUTTON_MASK_LEFT
	m.position = to
	m.global_position = to
	m.relative = to - from
	tree.root.push_input(m, true)
	var d := InputEventScreenDrag.new()
	d.index = 0
	d.position = to
	d.relative = to - from
	d.velocity = Vector2.ZERO
	tree.root.push_input(d, true)


func test_dragging_on_buttons_scrolls_and_does_not_press() -> void:
	await _frames(3)
	gt(_scroll.get_v_scroll_bar().max_value, 1500.0, "content is taller than the view")
	var start := Vector2(200, 480)   # on top of a button
	_touch(start, true)
	var p: Vector2 = start
	for i in 20:
		var q: Vector2 = p + Vector2(0, -10)
		_drag(p, q)
		p = q
	ok(_scroll.is_dragging(), "a vertical swipe becomes a scroll")
	_touch(p, false)
	await _frames(2)
	near(float(_scroll.scroll_vertical), 190.0, 12.0, "content followed the finger (200 px minus the dead zone)")
	eq(_presses.size(), 0, "the button under the finger was not pressed")
	# and back down again
	_touch(p, true)
	for i in 30:
		var q2: Vector2 = p + Vector2(0, 10)
		_drag(p, q2)
		p = q2
	_touch(p, false)
	await _frames(2)
	eq(_scroll.scroll_vertical, 0, "scrolls back and stops at the top")
	eq(_presses.size(), 0)


func test_tap_still_presses_and_small_wobble_is_a_tap() -> void:
	await _frames(3)
	var at := Vector2(200, 135)      # first button
	_touch(at, true)
	_touch(at, false)
	eq(_presses, [0], "a tap presses the button")
	_touch(at, true)
	_drag(at, at + Vector2(3, 5))    # a finger never lands perfectly still
	_touch(at + Vector2(3, 5), false)
	eq(_presses, [0, 0], "a wobble inside the dead zone is still a tap")
	eq(_scroll.scroll_vertical, 0)
	# after a scroll, buttons work again
	_touch(Vector2(200, 480), true)
	var p := Vector2(200, 480)
	for i in 10:
		_drag(p, p + Vector2(0, -12))
		p += Vector2(0, -12)
	_touch(p, false)
	await _frames(2)
	var n: int = _presses.size()
	_touch(Vector2(200, 300), true)
	_touch(Vector2(200, 300), false)
	eq(_presses.size(), n + 1, "tapping works after scrolling")


func test_touch_outside_and_hidden_scroll_are_ignored() -> void:
	await _frames(3)
	_touch(Vector2(200, 40), true)   # above the scroll area
	var p := Vector2(200, 40)
	for i in 10:
		_drag(p, p + Vector2(0, 30))
		p += Vector2(0, 30)
	_touch(p, false)
	eq(_scroll.scroll_vertical, 0, "a drag that starts outside does not scroll")
	_host.visible = false
	_touch(Vector2(200, 480), true)
	p = Vector2(200, 480)
	for i in 10:
		_drag(p, p + Vector2(0, -20))
		p += Vector2(0, -20)
	_touch(p, false)
	eq(_scroll.scroll_vertical, 0, "a hidden screen does not scroll")
	_host.visible = true


func test_follow_finger_steering_vector() -> void:
	var hud := Hud.new()
	hud.follow = true
	hud.steer_active = true
	hud.steer_pos = Vector2(500, 300)
	var me := Vector2(300, 300)
	var v: Vector2 = hud.steer_vector(me, 20.0)
	near(v.x, 1.0, 0.001, "full speed toward a distant finger")
	near(v.y, 0.0, 0.001)
	hud.steer_pos = Vector2(300, 240)
	v = hud.steer_vector(me, 20.0)
	lt(v.y, -0.39, "moves up toward the finger")
	lt(v.length(), 1.0, "slower when the finger is close")
	hud.steer_pos = Vector2(304, 303)
	eq(hud.steer_vector(me, 20.0), Vector2.ZERO, "stops when the finger is on the organism")
	hud.steer_active = false
	hud.steer_pos = Vector2(900, 900)
	eq(hud.steer_vector(me, 20.0), Vector2.ZERO, "no finger, no movement")
	hud.free()
