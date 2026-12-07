class_name UI
extends RefCounted
## UI kit: the shared visual language (dark translucent surfaces, restrained gradients) and
## small constructors so every screen is built the same way. All sizes are in 720-wide design units.

const BG := Color("03090f")
const PANEL := Color(0.04, 0.11, 0.15, 0.86)
const PANEL_SOFT := Color(0.06, 0.16, 0.21, 0.6)
const LINE := Color(0.45, 0.94, 0.82, 0.22)
const ACCENT := Color("6ff0d0")
const ACCENT2 := Color("ffc46b")
const DANGER := Color("ff6b6b")
const GOOD := Color("8df59a")
const TEXT := Color("e6f7f4")
const DIM := Color("8fb0b3")
const RARITY: Dictionary = {"common": Color("9fd8d0"), "uncommon": Color("7cc4ff"), "rare": Color("ffc46b"), "viral": Color("d59bff")}

static var _theme: Theme


static func tone_color(tone: String) -> Color:
	match tone:
		"good":
			return GOOD
		"bad":
			return DANGER
		"warn":
			return ACCENT2
	return ACCENT


static func box(bg: Color, radius: int = 18, border: Color = Color(0, 0, 0, 0), bw: int = 0, pad: int = 14) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(radius)
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.set_content_margin_all(pad)
	sb.anti_aliasing = true
	return sb


static func theme() -> Theme:
	if _theme != null:
		return _theme
	var t := Theme.new()
	t.default_font_size = 24
	t.set_color("font_color", "Label", TEXT)
	t.set_stylebox("panel", "PanelContainer", box(PANEL, 22, LINE, 1, 18))
	t.set_stylebox("panel", "Panel", box(PANEL, 22, LINE, 1, 18))
	for st in ["normal", "hover", "pressed", "disabled", "focus"]:
		var bgc: Color = Color(0.1, 0.26, 0.3, 0.9)
		var bc: Color = Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.45)
		match st:
			"hover":
				bgc = Color(0.13, 0.33, 0.37, 0.95)
			"pressed":
				bgc = Color(0.2, 0.5, 0.48, 0.95)
			"disabled":
				bgc = Color(0.08, 0.14, 0.17, 0.7)
				bc = Color(0.4, 0.5, 0.5, 0.2)
			"focus":
				bgc = Color(0, 0, 0, 0)
				bc = ACCENT
		t.set_stylebox(st, "Button", box(bgc, 16, bc, 2 if st == "focus" else 1, 16))
	t.set_color("font_color", "Button", TEXT)
	t.set_color("font_hover_color", "Button", Color.WHITE)
	t.set_color("font_pressed_color", "Button", Color.WHITE)
	t.set_color("font_disabled_color", "Button", Color(0.55, 0.65, 0.66, 0.7))
	t.set_font_size("font_size", "Button", 26)
	t.set_stylebox("normal", "LineEdit", box(Color(0.02, 0.07, 0.1, 0.9), 12, LINE, 1, 12))
	t.set_stylebox("focus", "LineEdit", box(Color(0.02, 0.07, 0.1, 0.9), 12, ACCENT, 2, 12))
	t.set_color("font_color", "LineEdit", TEXT)
	t.set_font_size("font_size", "LineEdit", 26)
	t.set_stylebox("normal", "TextEdit", box(Color(0.02, 0.07, 0.1, 0.9), 12, LINE, 1, 12))
	t.set_stylebox("focus", "TextEdit", box(Color(0.02, 0.07, 0.1, 0.9), 12, ACCENT, 2, 12))
	t.set_stylebox("slider", "HSlider", box(Color(0.1, 0.22, 0.26, 1.0), 6, Color(0, 0, 0, 0), 0, 6))
	t.set_stylebox("grabber_area", "HSlider", box(Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.7), 6, Color(0, 0, 0, 0), 0, 6))
	t.set_stylebox("grabber_area_highlight", "HSlider", box(ACCENT, 6, Color(0, 0, 0, 0), 0, 6))
	t.set_stylebox("background", "ProgressBar", box(Color(0.03, 0.1, 0.13, 0.9), 8, Color(0, 0, 0, 0), 0, 2))
	t.set_stylebox("fill", "ProgressBar", box(ACCENT, 8, Color(0, 0, 0, 0), 0, 2))
	t.set_stylebox("panel", "PopupPanel", box(PANEL, 18, LINE, 1, 14))
	t.set_stylebox("scroll", "VScrollBar", box(Color(0, 0, 0, 0.2), 4, Color(0, 0, 0, 0), 0, 3))
	t.set_stylebox("grabber", "VScrollBar", box(Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.4), 4, Color(0, 0, 0, 0), 0, 3))
	t.set_constant("separation", "VBoxContainer", 12)
	t.set_constant("separation", "HBoxContainer", 12)
	_theme = t
	return t


static func label(text: String, size: int = 24, color: Color = TEXT, wrap: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


static func title(text: String) -> Label:
	var l: Label = label(text, 40, TEXT)
	l.add_theme_constant_override("outline_size", 0)
	return l


## kind: "primary" | "secondary" | "danger" | "ghost"
static func button(text: String, cb: Callable = Callable(), kind: String = "secondary", icon: String = "") -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 68)
	b.focus_mode = Control.FOCUS_ALL
	b.clip_text = true
	if kind == "primary":
		b.add_theme_stylebox_override("normal", box(Color(0.17, 0.55, 0.5, 0.95), 16, ACCENT, 1, 16))
		b.add_theme_stylebox_override("hover", box(Color(0.22, 0.65, 0.58, 1.0), 16, ACCENT, 1, 16))
		b.add_theme_color_override("font_color", Color.WHITE)
	elif kind == "danger":
		b.add_theme_stylebox_override("normal", box(Color(0.4, 0.13, 0.15, 0.9), 16, DANGER, 1, 16))
		b.add_theme_stylebox_override("hover", box(Color(0.5, 0.17, 0.19, 0.95), 16, DANGER, 1, 16))
	elif kind == "ghost":
		b.add_theme_stylebox_override("normal", box(Color(0, 0, 0, 0), 16, Color(0, 0, 0, 0), 0, 12))
		b.add_theme_stylebox_override("hover", box(Color(1, 1, 1, 0.06), 16, Color(0, 0, 0, 0), 0, 12))
	if icon != "":
		var ir := IconRect.new()
		ir.icon = icon
		ir.custom_minimum_size = Vector2(34, 34)
		ir.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ir.set_anchors_and_offsets_preset(Control.PRESET_CENTER_LEFT)
		ir.position = Vector2(16, -17)
		b.add_child(ir)
		if text == "":
			ir.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
			ir.position = Vector2(-17, -17)
			b.custom_minimum_size = Vector2(68, 68)
		else:
			# keep the label clear of the icon on narrow buttons
			for st in ["normal", "hover", "pressed", "disabled"]:
				var sb: StyleBox = b.get_theme_stylebox(st) if b.has_theme_stylebox_override(st) else theme().get_stylebox(st, "Button")
				var sb2: StyleBox = sb.duplicate()
				sb2.set_content_margin(SIDE_LEFT, 58)
				b.add_theme_stylebox_override(st, sb2)
	if cb.is_valid():
		b.pressed.connect(func() -> void:
			AudioSys.sfx("ui_click", 0.6)
			cb.call())
	return b


static func icon(id: String, size: float = 36.0, color: Color = ACCENT) -> IconRect:
	var ir := IconRect.new()
	ir.icon = id
	ir.color = color
	ir.custom_minimum_size = Vector2(size, size)
	ir.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return ir


static func vbox(sep: int = 12) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", sep)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return v


static func hbox(sep: int = 12) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", sep)
	return h


static func grid(columns: int, sep: int = 12) -> GridContainer:
	var g := GridContainer.new()
	g.columns = columns
	g.add_theme_constant_override("h_separation", sep)
	g.add_theme_constant_override("v_separation", sep)
	g.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return g


static func panel(soft: bool = false, pad: int = 18) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", box(PANEL_SOFT if soft else PANEL, 22, LINE, 1, pad))
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return p


## Scroll container with a vertical content box; returns [scroll, content].
static func scroll() -> Array:
	var s := ScrollContainer.new()
	s.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	s.size_flags_vertical = Control.SIZE_EXPAND_FILL
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var v: VBoxContainer = vbox(12)
	s.add_child(v)
	return [s, v]


static func spacer(h: float = 12.0, expand: bool = false) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, h)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if expand:
		c.size_flags_vertical = Control.SIZE_EXPAND_FILL
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return c


static func slider(from: float, to: float, value: float, cb: Callable, step: float = 0.01) -> HSlider:
	var s := HSlider.new()
	s.min_value = from
	s.max_value = to
	s.step = step
	s.value = value
	s.custom_minimum_size = Vector2(240, 48)
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.value_changed.connect(cb)
	return s


static func toggle(text: String, value: bool, cb: Callable) -> CheckButton:
	var c := CheckButton.new()
	c.text = text
	c.button_pressed = value
	c.custom_minimum_size = Vector2(0, 60)
	c.add_theme_font_size_override("font_size", 24)
	c.toggled.connect(cb)
	return c


## Segmented choice. options: Array of [value, label]. cb(value).
static func choice(options: Array, current: Variant, cb: Callable) -> HBoxContainer:
	var h: HBoxContainer = hbox(8)
	h.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var group := ButtonGroup.new()
	for opt in options:
		var b := Button.new()
		b.text = str(opt[1])
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = opt[0] == current
		b.custom_minimum_size = Vector2(0, 60)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 22)
		var val: Variant = opt[0]
		b.pressed.connect(func() -> void: cb.call(val))
		h.add_child(b)
	return h


static func line_edit(text: String, placeholder: String = "", max_len: int = 64) -> LineEdit:
	var e := LineEdit.new()
	e.text = text
	e.placeholder_text = placeholder
	e.max_length = max_len
	e.custom_minimum_size = Vector2(0, 64)
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return e


static func bar(value: float, color: Color = ACCENT, height: float = 14.0) -> ProgressBar:
	var p := ProgressBar.new()
	p.min_value = 0.0
	p.max_value = 1.0
	p.value = value
	p.show_percentage = false
	p.custom_minimum_size = Vector2(60, height)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.add_theme_stylebox_override("fill", box(color, 7, Color(0, 0, 0, 0), 0, 2))
	p.add_theme_stylebox_override("background", box(Color(0.14, 0.27, 0.31, 1.0), 7, Color(0, 0, 0, 0), 0, 2))
	return p


## A "label: value" row.
static func row(left: String, right: String, right_color: Color = TEXT) -> HBoxContainer:
	var h: HBoxContainer = hbox(8)
	h.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var l: Label = label(left, 22, DIM)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(l)
	h.add_child(label(right, 22, right_color))
	return h


## Safe-area insets (left, top, right, bottom) in design units for notches and rounded corners.
static func safe_insets(vp: Viewport) -> Vector4:
	var win: Vector2 = Vector2(DisplayServer.window_get_size())
	if win.x <= 0.0 or win.y <= 0.0:
		return Vector4.ZERO
	var safe: Rect2i = DisplayServer.get_display_safe_area()
	var vis: Vector2 = vp.get_visible_rect().size
	var sx: float = vis.x / win.x
	var sy: float = vis.y / win.y
	if safe.size.x <= 0 or safe.size.y <= 0 or OS.has_feature("web") or not (OS.has_feature("mobile")):
		return Vector4(Platform.css_inset("left") * sx, Platform.css_inset("top") * sy, Platform.css_inset("right") * sx, Platform.css_inset("bottom") * sy)
	var l: float = maxf(float(safe.position.x), 0.0) * sx
	var t: float = maxf(float(safe.position.y), 0.0) * sy
	var r: float = maxf(win.x - float(safe.position.x + safe.size.x), 0.0) * sx
	var b: float = maxf(win.y - float(safe.position.y + safe.size.y), 0.0) * sy
	return Vector4(l, t, r, b)


static func mmss(seconds: float) -> String:
	var s: int = int(maxf(seconds, 0.0))
	return "%d:%02d" % [s / 60, s % 60]


# ---- generic helpers added for the menu screens ---------------------------------------------

## Section heading inside a scrolling page.
static func section(text: String, color: Color = ACCENT) -> Label:
	var l: Label = label(text, 28, color)
	l.add_theme_constant_override("line_spacing", 0)
	return l


## Dim, wrapped explanatory text (20 px minimum).
static func note(text: String, color: Color = DIM) -> Label:
	return label(text, 20, color, true)


## Wrapping horizontal flow (tabs, tags).
static func flow(sep: int = 8) -> HFlowContainer:
	var f := HFlowContainer.new()
	f.add_theme_constant_override("h_separation", sep)
	f.add_theme_constant_override("v_separation", sep)
	f.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return f


## Wrapping tab strip. options: Array of [value, label]. cb(value).
static func tabs(options: Array, current: Variant, cb: Callable) -> HFlowContainer:
	var f: HFlowContainer = flow(8)
	var group := ButtonGroup.new()
	for opt in options:
		var b := Button.new()
		b.text = str(opt[1])
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = opt[0] == current
		b.custom_minimum_size = Vector2(88, 64)
		b.add_theme_font_size_override("font_size", 22)
		var val: Variant = opt[0]
		b.pressed.connect(func() -> void: cb.call(val))
		f.add_child(b)
	return f


## Puts a scroll area filling the rest of `body` and returns its content box.
static func body_scroll(body: Control) -> VBoxContainer:
	var sc: Array = scroll()
	body.add_child(sc[0])
	var content: VBoxContainer = sc[1]
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return content


## A panel holding a vertical box; returns [panel, box].
static func card(soft: bool = false, pad: int = 16, sep: int = 10) -> Array:
	var p: PanelContainer = panel(soft, pad)
	var v: VBoxContainer = vbox(sep)
	p.add_child(v)
	return [p, v]


## Label + control row that wraps nicely on narrow screens (label above control).
static func field(caption: String, control: Control) -> VBoxContainer:
	var v: VBoxContainer = vbox(6)
	v.add_child(label(caption, 22, DIM, true))
	v.add_child(control)
	return v


## Pairs of "when" text like "3 Jan 2026" from a unix time.
static func date_text(unix: Variant) -> String:
	var t: int = int(unix)
	if t <= 0:
		return "unknown date"
	var d: Dictionary = Time.get_datetime_dict_from_unix_time(t)
	var months: PackedStringArray = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
	return "%d %s %d" % [int(d["day"]), months[clampi(int(d["month"]) - 1, 0, 11)], int(d["year"])]


## Number with thousands separators.
static func num(v: Variant) -> String:
	var s: String = str(int(v))
	var neg: bool = s.begins_with("-")
	if neg:
		s = s.substr(1)
	var out: String = ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-" if neg else "") + s + out


## A whole-card button: returns [button, content HBox]. Children of the box ignore the mouse so the
## button receives the tap. cb is called on press.
static func tap_card(min_height: float, cb: Callable, toggle_mode: bool = false) -> Array:
	var b := Button.new()
	b.custom_minimum_size = Vector2(0, min_height)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.toggle_mode = toggle_mode
	var m := MarginContainer.new()
	m.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 10)
	b.add_child(m)
	var h: HBoxContainer = hbox(12)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.add_child(h)
	if cb.is_valid():
		b.pressed.connect(func() -> void:
			AudioSys.sfx("ui_click", 0.6)
			cb.call())
	return [b, h]
