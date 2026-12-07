class_name BioPortrait
extends Control
## Organism portrait for lists: a genome drawn with OrganismDraw, a silhouette ("???") for
## undiscovered things, or a plain icon when there is no genome.

var genome: Genome:
	set(v):
		genome = v
		_sync()
var silhouette: bool = false:
	set(v):
		silhouette = v
		_sync()
var icon: String = "core":
	set(v):
		icon = v
		_sync()
var tint: Color = UI.ACCENT:
	set(v):
		tint = v
		_sync()

var _layer: _Layer


class _Layer extends Control:
	var owner_p: BioPortrait

	func _draw() -> void:
		var r: float = minf(size.x, size.y) * 0.5
		var c: Vector2 = size * 0.5
		if owner_p == null:
			return
		if owner_p.genome != null:
			OrganismDraw.draw_genome(self, owner_p.genome, c, r * 0.86, 0.0)
		else:
			Icons.draw(self, owner_p.icon, c, r * 0.62, owner_p.tint)


func _init(px: float = 96.0) -> void:
	custom_minimum_size = Vector2(px, px)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer = _Layer.new()
	_layer.owner_p = self
	_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_layer)


func _sync() -> void:
	if _layer == null:
		return
	_layer.modulate = Color(0.02, 0.05, 0.07, 0.95) if silhouette else Color.WHITE
	_layer.queue_redraw()
	queue_redraw()


func _draw() -> void:
	var r: float = minf(size.x, size.y) * 0.5
	draw_circle(size * 0.5, r, Color(0.02, 0.07, 0.1, 0.85))
	draw_arc(size * 0.5, r - 1.0, 0.0, TAU, 40, UI.LINE, 2.0, true)
	if silhouette:
		var f: Font = ThemeDB.fallback_font
		var fs: int = int(r * 0.9)
		var tw: Vector2 = f.get_string_size("?", HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(f, size * 0.5 + Vector2(-tw.x * 0.5, fs * 0.33), "?", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(UI.DIM.r, UI.DIM.g, UI.DIM.b, 0.8))
