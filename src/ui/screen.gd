class_name Screen
extends Control
## Base class for full-screen menus. Provides the standard frame: safe-area margins, a header with
## title and back button, and a `body` VBox to fill. Subclasses override `build()`.

var app: Node            # the App (untyped to avoid a cyclic dependency)
var id: String = ""      # file name under src/ui/screens (set by App.open)
var args: Dictionary = {}
var heading: String = ""
var show_back: bool = true
var dim_background: bool = true
var body: VBoxContainer
var header: HBoxContainer
var _margin: MarginContainer


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = UI.theme()
	if dim_background:
		var bg := ColorRect.new()
		bg.color = Color(0.01, 0.03, 0.05, 0.72)
		bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(bg)
	_margin = MarginContainer.new()
	_margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_margin)
	var center := HBoxContainer.new()
	center.alignment = BoxContainer.ALIGNMENT_CENTER
	_margin.add_child(center)
	var col: VBoxContainer = UI.vbox(14)
	col.custom_minimum_size = Vector2(0, 0)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_stretch_ratio = 1.0
	center.add_child(col)
	header = UI.hbox(12)
	col.add_child(header)
	if show_back:
		header.add_child(UI.button("", func() -> void: go_back(), "ghost", "back"))
	var tl: Label = UI.title(heading)
	tl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tl.clip_text = true
	header.add_child(tl)
	body = UI.vbox(14)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(body)
	_column = col
	get_viewport().size_changed.connect(_layout)
	_layout()
	build()


var _column: VBoxContainer


func _layout() -> void:
	if not is_inside_tree():
		return
	var ins: Vector4 = UI.safe_insets(get_viewport())
	var vis: Vector2 = get_viewport().get_visible_rect().size
	# keep content at a comfortable reading width on landscape / desktop
	var side: float = maxf((vis.x - 860.0) * 0.5, 0.0)
	_margin.add_theme_constant_override("margin_left", int(ins.x + 24 + side))
	_margin.add_theme_constant_override("margin_right", int(ins.z + 24 + side))
	_margin.add_theme_constant_override("margin_top", int(ins.y + 20))
	_margin.add_theme_constant_override("margin_bottom", int(ins.w + 20))


## Override: fill `body`.
func build() -> void:
	pass


## Override for cleanup; called when the screen is removed.
func on_close() -> void:
	pass


func go_back() -> void:
	AudioSys.sfx("ui_back", 0.6)
	app.pop_screen()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and show_back and app != null and app.top_screen() == self:
		get_viewport().set_input_as_handled()
		go_back()
