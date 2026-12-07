class_name AutoGrid
extends GridContainer
## Grid whose column count follows its width: as many columns of at least `min_cell` px as fit.

var min_cell: float = 200.0
var max_columns: int = 6
var gap: int = 12


func _init(p_min_cell: float = 200.0, p_max_columns: int = 6, p_gap: int = 12) -> void:
	min_cell = p_min_cell
	max_columns = p_max_columns
	gap = p_gap
	columns = 1
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("h_separation", gap)
	add_theme_constant_override("v_separation", gap)
	child_entered_tree.connect(func(n: Node) -> void:
		if n is Control and (n as Control).size_flags_horizontal == Control.SIZE_FILL:
			(n as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED or what == NOTIFICATION_SORT_CHILDREN:
		var n: int = clampi(int((size.x + gap) / (min_cell + gap)), 1, max_columns)
		if n != columns:
			columns = n
