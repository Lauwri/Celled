class_name BioRarityMark
extends Control
## Rarity marker whose SHAPE differs per rarity (circle, diamond, star, hexagon), not only its colour.

var rarity: String = "common":
	set(v):
		rarity = v
		queue_redraw()


func _init(r: String = "common", px: float = 30.0) -> void:
	rarity = r
	custom_minimum_size = Vector2(px, px)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	var c: Vector2 = size * 0.5
	var r: float = minf(size.x, size.y) * 0.46
	var col: Color = Bio.rarity_color(rarity)
	match rarity:
		"uncommon":
			draw_colored_polygon(PackedVector2Array([c + Vector2(0, -r), c + Vector2(r, 0), c + Vector2(0, r), c + Vector2(-r, 0)]), col)
		"rare":
			var pts := PackedVector2Array()
			for i in 10:
				pts.append(c + Vector2.from_angle(-PI / 2.0 + PI * i / 5.0) * (r if i % 2 == 0 else r * 0.45))
			draw_colored_polygon(pts, col)
		"viral":
			var hx := PackedVector2Array()
			for i in 6:
				hx.append(c + Vector2.from_angle(PI / 6.0 + TAU * i / 6.0) * r)
			draw_colored_polygon(hx, col)
			draw_circle(c, r * 0.35, Color(0.02, 0.07, 0.1, 1.0))
		_:
			draw_circle(c, r * 0.8, col)
