class_name Dialog
extends Screen
## Small modal question. Created through App.confirm().

var text: String = ""
var yes_label: String = "OK"
var no_label: String = "Cancel"
var danger: bool = false
var on_yes: Callable = Callable()


func build() -> void:
	body.alignment = BoxContainer.ALIGNMENT_CENTER
	var p: PanelContainer = UI.panel(false, 24)
	body.add_child(p)
	var v: VBoxContainer = UI.vbox(18)
	p.add_child(v)
	v.add_child(UI.label(text, 26, UI.TEXT, true))
	var row: HBoxContainer = UI.hbox(12)
	v.add_child(row)
	if no_label != "":
		var no: Button = UI.button(no_label, func() -> void: app.pop_screen())
		no.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(no)
	var yes: Button = UI.button(yes_label, func() -> void:
		app.pop_screen()
		if on_yes.is_valid():
			on_yes.call(), "danger" if danger else "primary")
	yes.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(yes)
