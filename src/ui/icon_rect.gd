class_name IconRect
extends Control
## Control that draws one procedural icon (see Icons).

var icon: String = "core":
	set(v):
		icon = v
		queue_redraw()
var color: Color = UI.ACCENT:
	set(v):
		color = v
		queue_redraw()


func _draw() -> void:
	Icons.draw(self, icon, size * 0.5, minf(size.x, size.y) * 0.45, color)
