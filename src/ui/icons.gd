class_name Icons
extends RefCounted
## Procedural vector icons. Fonts on the web build carry no symbol glyphs, so every pictogram in
## the game is drawn from primitives. Shapes differ per meaning (not only by colour).

const ALIAS: Dictionary = {
	"toxin_cloud": "toxin", "camouflage": "hide", "mutagenic": "mutagen", "lytic": "burst_virus", "vector": "helix",
	"dormant": "sleep", "organization": "structural", "adaptation": "helix", "metabolism": "digestive", "movement": "propulsion",
	"good": "check", "bad": "warning", "neutral": "info", "biomass": "blob", "dna": "helix", "health": "heart", "energy": "bolt",
	"discharge": "bolt", "mend": "regenerative", "latch": "hook", "suction": "spiral", "jet": "dash", "burst": "chevrons",
	"shed": "split", "achievement": "trophy", "profile": "person", "coop": "people", "deathmatch": "skull", "solo": "core",
}


static func _pt(c: Vector2, r: float, a: float, k: float = 1.0) -> Vector2:
	return c + Vector2.from_angle(a) * r * k


static func _poly(ci: CanvasItem, c: Vector2, r: float, n: int, col: Color, rot: float = -PI / 2.0, k: float = 1.0) -> void:
	var pts := PackedVector2Array()
	for i in n:
		pts.append(_pt(c, r, rot + TAU * i / n, k))
	ci.draw_colored_polygon(pts, col)


static func _ring(ci: CanvasItem, c: Vector2, r: float, col: Color, w: float, from: float = 0.0, to: float = TAU) -> void:
	ci.draw_arc(c, r, from, to, 28, col, w, true)


static func _star(ci: CanvasItem, c: Vector2, r: float, n: int, inner: float, col: Color) -> void:
	var pts := PackedVector2Array()
	for i in n * 2:
		pts.append(_pt(c, r, -PI / 2.0 + PI * i / n, 1.0 if i % 2 == 0 else inner))
	ci.draw_colored_polygon(pts, col)


## Draws icon `id` centred at `c` fitting a circle of radius `r`.
static func draw(ci: CanvasItem, id: String, c: Vector2, r: float, col: Color) -> void:
	id = ALIAS.get(id, id)
	var w: float = maxf(r * 0.16, 1.5)
	var dim := Color(col.r, col.g, col.b, col.a * 0.35)
	match id:
		"core":
			_ring(ci, c, r * 0.85, col, w)
			ci.draw_circle(c, r * 0.4, col)
		"structural":
			var pts := PackedVector2Array()
			for i in 7:
				pts.append(_pt(c, r * 0.88, PI / 6.0 + TAU * i / 6.0))
			ci.draw_polyline(pts, col, w, true)
		"digestive":
			_ring(ci, c, r * 0.8, col, w, 0.5, TAU - 0.5)
			ci.draw_circle(c + Vector2(r * 0.15, 0), r * 0.22, col)
		"photosynthetic":
			for i in 6:
				ci.draw_line(_pt(c, r, TAU * i / 6.0, 0.35), _pt(c, r, TAU * i / 6.0, 0.95), col, w, true)
			ci.draw_circle(c, r * 0.3, col)
		"propulsion":
			_poly(ci, c + Vector2(r * 0.15, 0), r * 0.75, 3, col, 0.0)
			ci.draw_line(c + Vector2(-r * 0.9, -r * 0.35), c + Vector2(-r * 0.45, -r * 0.35), col, w)
			ci.draw_line(c + Vector2(-r * 0.9, r * 0.35), c + Vector2(-r * 0.45, r * 0.35), col, w)
		"sensory", "eye":
			_ring(ci, c + Vector2(0, r * 0.55), r * 1.0, col, w, PI * 1.2, PI * 1.8)
			_ring(ci, c - Vector2(0, r * 0.55), r * 1.0, col, w, PI * 0.2, PI * 0.8)
			ci.draw_circle(c, r * 0.28, col)
		"defensive", "shield":
			var sp := PackedVector2Array([c + Vector2(-r * 0.7, -r * 0.7), c + Vector2(r * 0.7, -r * 0.7), c + Vector2(r * 0.7, r * 0.1), c + Vector2(0, r * 0.9), c + Vector2(-r * 0.7, r * 0.1)])
			ci.draw_colored_polygon(sp, dim)
			sp.append(sp[0])
			ci.draw_polyline(sp, col, w, true)
		"offensive", "spikes":
			_star(ci, c, r * 0.95, 4, 0.3, col)
		"storage":
			_ring(ci, c, r * 0.8, col, w)
			ci.draw_rect(Rect2(c + Vector2(-r * 0.5, 0), Vector2(r, r * 0.45)), col)
		"regenerative", "plus":
			ci.draw_rect(Rect2(c + Vector2(-r * 0.2, -r * 0.8), Vector2(r * 0.4, r * 1.6)), col)
			ci.draw_rect(Rect2(c + Vector2(-r * 0.8, -r * 0.2), Vector2(r * 1.6, r * 0.4)), col)
		"immune":
			_ring(ci, c, r * 0.5, col, w)
			for i in 4:
				ci.draw_line(_pt(c, r, PI / 4.0 + TAU * i / 4.0, 0.5), _pt(c, r, PI / 4.0 + TAU * i / 4.0, 0.95), col, w, true)
		"reproductive":
			_ring(ci, c + Vector2(-r * 0.3, 0), r * 0.5, col, w)
			_ring(ci, c + Vector2(r * 0.35, 0), r * 0.4, col, w)
		"helix":
			var a := PackedVector2Array()
			var b := PackedVector2Array()
			for i in 13:
				var t: float = i / 12.0
				a.append(c + Vector2(sin(t * TAU) * r * 0.45, (t - 0.5) * r * 1.8))
				b.append(c + Vector2(-sin(t * TAU) * r * 0.45, (t - 0.5) * r * 1.8))
			ci.draw_polyline(a, col, w, true)
			ci.draw_polyline(b, dim, w, true)
		"bolt":
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(r * 0.2, -r), c + Vector2(-r * 0.55, r * 0.15), c + Vector2(-r * 0.05, r * 0.15), c + Vector2(-r * 0.2, r), c + Vector2(r * 0.55, -r * 0.2), c + Vector2(r * 0.05, -r * 0.2)]), col)
		"heart":
			ci.draw_circle(c + Vector2(-r * 0.38, -r * 0.25), r * 0.45, col)
			ci.draw_circle(c + Vector2(r * 0.38, -r * 0.25), r * 0.45, col)
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(-r * 0.8, -r * 0.05), c + Vector2(r * 0.8, -r * 0.05), c + Vector2(0, r * 0.9)]), col)
		"blob":
			ci.draw_circle(c + Vector2(-r * 0.2, r * 0.1), r * 0.6, col)
			ci.draw_circle(c + Vector2(r * 0.4, -r * 0.3), r * 0.4, col)
		"toxin":
			for i in 3:
				ci.draw_circle(_pt(c, r, -PI / 2.0 + TAU * i / 3.0, 0.5), r * 0.36, col)
			ci.draw_circle(c, r * 0.2, Color(0, 0, 0, 0.6))
		"hide":
			_ring(ci, c, r * 0.8, col, w)
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(0, -r * 0.8), c + Vector2(0, r * 0.8), c + Vector2(-r * 0.6, r * 0.55), c + Vector2(-r * 0.8, 0), c + Vector2(-r * 0.6, -r * 0.55)]), col)
		"hook":
			_ring(ci, c + Vector2(0, r * 0.15), r * 0.55, col, w, 0.0, PI)
			ci.draw_line(c + Vector2(r * 0.55, r * 0.15), c + Vector2(r * 0.55, -r * 0.85), col, w)
			_ring(ci, c + Vector2(r * 0.55, -r * 0.7), r * 0.18, col, w)
		"spiral":
			var s := PackedVector2Array()
			for i in 26:
				s.append(_pt(c, r * i / 25.0, i * 0.5, 0.9))
			ci.draw_polyline(s, col, w, true)
		"dash":
			ci.draw_line(c + Vector2(-r * 0.9, 0), c + Vector2(r * 0.3, 0), col, w)
			_poly(ci, c + Vector2(r * 0.45, 0), r * 0.5, 3, col, 0.0)
		"chevrons":
			for k in 2:
				var ox: float = -r * 0.45 + k * r * 0.6
				ci.draw_polyline(PackedVector2Array([c + Vector2(ox - r * 0.3, -r * 0.6), c + Vector2(ox + r * 0.3, 0), c + Vector2(ox - r * 0.3, r * 0.6)]), col, w, true)
		"split":
			_ring(ci, c + Vector2(-r * 0.4, 0), r * 0.45, col, w)
			_ring(ci, c + Vector2(r * 0.45, 0), r * 0.3, col, w)
			ci.draw_line(c + Vector2(r * 0.02, -r * 0.8), c + Vector2(r * 0.02, r * 0.8), col, w * 0.7)
		"mutagen":
			_star(ci, c, r * 0.95, 6, 0.45, col)
		"burst_virus":
			_poly(ci, c, r * 0.55, 6, col)
			for i in 6:
				ci.draw_line(_pt(c, r, TAU * i / 6.0, 0.55), _pt(c, r, TAU * i / 6.0, 1.0), col, w, true)
		"sleep":
			_ring(ci, c, r * 0.8, col, w, 0.6, TAU - 0.6)
			ci.draw_circle(c, r * 0.18, col)
		"check":
			ci.draw_polyline(PackedVector2Array([c + Vector2(-r * 0.7, 0), c + Vector2(-r * 0.2, r * 0.55), c + Vector2(r * 0.75, -r * 0.6)]), col, w * 1.3, true)
		"warning":
			var tp := PackedVector2Array([c + Vector2(0, -r * 0.9), c + Vector2(r * 0.9, r * 0.75), c + Vector2(-r * 0.9, r * 0.75), c + Vector2(0, -r * 0.9)])
			ci.draw_polyline(tp, col, w, true)
			ci.draw_line(c + Vector2(0, -r * 0.3), c + Vector2(0, r * 0.25), col, w)
			ci.draw_circle(c + Vector2(0, r * 0.5), w * 0.6, col)
		"info":
			_ring(ci, c, r * 0.85, col, w)
			ci.draw_line(c + Vector2(0, -r * 0.1), c + Vector2(0, r * 0.45), col, w)
			ci.draw_circle(c + Vector2(0, -r * 0.4), w * 0.6, col)
		"skull":
			ci.draw_circle(c + Vector2(0, -r * 0.15), r * 0.7, col)
			ci.draw_rect(Rect2(c + Vector2(-r * 0.35, r * 0.3), Vector2(r * 0.7, r * 0.5)), col)
			ci.draw_circle(c + Vector2(-r * 0.28, -r * 0.15), r * 0.18, Color(0, 0, 0, 0.75))
			ci.draw_circle(c + Vector2(r * 0.28, -r * 0.15), r * 0.18, Color(0, 0, 0, 0.75))
		"trophy":
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(-r * 0.6, -r * 0.8), c + Vector2(r * 0.6, -r * 0.8), c + Vector2(r * 0.3, r * 0.15), c + Vector2(-r * 0.3, r * 0.15)]), col)
			ci.draw_rect(Rect2(c + Vector2(-r * 0.1, r * 0.1), Vector2(r * 0.2, r * 0.45)), col)
			ci.draw_rect(Rect2(c + Vector2(-r * 0.5, r * 0.55), Vector2(r, r * 0.25)), col)
		"person":
			ci.draw_circle(c + Vector2(0, -r * 0.4), r * 0.38, col)
			_ring(ci, c + Vector2(0, r * 0.9), r * 0.75, col, w * 1.6, PI * 1.15, PI * 1.85)
		"people":
			ci.draw_circle(c + Vector2(-r * 0.4, -r * 0.3), r * 0.3, col)
			ci.draw_circle(c + Vector2(r * 0.4, -r * 0.3), r * 0.3, col)
			_ring(ci, c + Vector2(-r * 0.4, r * 0.8), r * 0.55, col, w * 1.4, PI * 1.15, PI * 1.85)
			_ring(ci, c + Vector2(r * 0.4, r * 0.8), r * 0.55, col, w * 1.4, PI * 1.15, PI * 1.85)
		"settings":
			_ring(ci, c, r * 0.5, col, w * 1.4)
			for i in 8:
				ci.draw_line(_pt(c, r, TAU * i / 8.0, 0.6), _pt(c, r, TAU * i / 8.0, 0.95), col, w * 1.3)
		"pause":
			ci.draw_rect(Rect2(c + Vector2(-r * 0.55, -r * 0.7), Vector2(r * 0.38, r * 1.4)), col)
			ci.draw_rect(Rect2(c + Vector2(r * 0.17, -r * 0.7), Vector2(r * 0.38, r * 1.4)), col)
		"play":
			_poly(ci, c, r * 0.9, 3, col, 0.0)
		"back":
			ci.draw_polyline(PackedVector2Array([c + Vector2(r * 0.35, -r * 0.7), c + Vector2(-r * 0.4, 0), c + Vector2(r * 0.35, r * 0.7)]), col, w * 1.3, true)
		"lock":
			ci.draw_rect(Rect2(c + Vector2(-r * 0.6, -r * 0.1), Vector2(r * 1.2, r * 0.95)), col)
			_ring(ci, c + Vector2(0, -r * 0.15), r * 0.42, col, w, PI, TAU)
		"star":
			_star(ci, c, r * 0.95, 5, 0.45, col)
		"share":
			for p in [Vector2(-0.55, 0), Vector2(0.5, -0.6), Vector2(0.5, 0.6)]:
				ci.draw_circle(c + p * r, r * 0.24, col)
			ci.draw_line(c + Vector2(-0.55, 0) * r, c + Vector2(0.5, -0.6) * r, col, w * 0.8, true)
			ci.draw_line(c + Vector2(-0.55, 0) * r, c + Vector2(0.5, 0.6) * r, col, w * 0.8, true)
		"copy":
			ci.draw_rect(Rect2(c + Vector2(-r * 0.7, -r * 0.4), Vector2(r * 0.95, r * 1.2)), col, false, w)
			ci.draw_rect(Rect2(c + Vector2(-r * 0.25, -r * 0.8), Vector2(r * 0.95, r * 1.2)), col, false, w)
		"download", "upload":
			var dir: float = 1.0 if id == "download" else -1.0
			ci.draw_line(c + Vector2(0, -r * 0.7 * dir), c + Vector2(0, r * 0.3 * dir), col, w)
			ci.draw_polyline(PackedVector2Array([c + Vector2(-r * 0.4, -r * 0.1 * dir), c + Vector2(0, r * 0.35 * dir), c + Vector2(r * 0.4, -r * 0.1 * dir)]), col, w, true)
			ci.draw_line(c + Vector2(-r * 0.7, r * 0.75), c + Vector2(r * 0.7, r * 0.75), col, w)
		"globe":
			_ring(ci, c, r * 0.85, col, w)
			ci.draw_line(c + Vector2(-r * 0.85, 0), c + Vector2(r * 0.85, 0), col, w * 0.7)
			_ring(ci, c + Vector2(-r * 0.9, 0), r * 1.2, col, w * 0.7, -0.75, 0.75)
			_ring(ci, c + Vector2(r * 0.9, 0), r * 1.2, col, w * 0.7, PI - 0.75, PI + 0.75)
		"book":
			ci.draw_rect(Rect2(c + Vector2(-r * 0.75, -r * 0.7), Vector2(r * 1.5, r * 1.4)), col, false, w)
			ci.draw_line(c + Vector2(0, -r * 0.7), c + Vector2(0, r * 0.7), col, w)
		"calendar":
			ci.draw_rect(Rect2(c + Vector2(-r * 0.75, -r * 0.6), Vector2(r * 1.5, r * 1.35)), col, false, w)
			ci.draw_rect(Rect2(c + Vector2(-r * 0.75, -r * 0.6), Vector2(r * 1.5, r * 0.4)), col)
		"link":
			_ring(ci, c + Vector2(-r * 0.3, r * 0.2), r * 0.42, col, w)
			_ring(ci, c + Vector2(r * 0.3, -r * 0.2), r * 0.42, col, w)
		"save":
			ci.draw_rect(Rect2(c + Vector2(-r * 0.75, -r * 0.75), Vector2(r * 1.5, r * 1.5)), col, false, w)
			ci.draw_rect(Rect2(c + Vector2(-r * 0.4, r * 0.05), Vector2(r * 0.8, r * 0.7)), col)
		"trash":
			ci.draw_rect(Rect2(c + Vector2(-r * 0.5, -r * 0.4), Vector2(r, r * 1.25)), col, false, w)
			ci.draw_line(c + Vector2(-r * 0.75, -r * 0.55), c + Vector2(r * 0.75, -r * 0.55), col, w)
		"crown":
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(-r * 0.8, r * 0.55), c + Vector2(-r * 0.8, -r * 0.5), c + Vector2(-r * 0.35, 0), c + Vector2(0, -r * 0.7), c + Vector2(r * 0.35, 0), c + Vector2(r * 0.8, -r * 0.5), c + Vector2(r * 0.8, r * 0.55)]), col)
		"close":
			ci.draw_line(c + Vector2(-r * 0.6, -r * 0.6), c + Vector2(r * 0.6, r * 0.6), col, w * 1.2, true)
			ci.draw_line(c + Vector2(-r * 0.6, r * 0.6), c + Vector2(r * 0.6, -r * 0.6), col, w * 1.2, true)
		"fullscreen":
			for sx in [-1.0, 1.0]:
				for sy in [-1.0, 1.0]:
					ci.draw_polyline(PackedVector2Array([c + Vector2(sx * r * 0.8, sy * r * 0.3), c + Vector2(sx * r * 0.8, sy * r * 0.8), c + Vector2(sx * r * 0.3, sy * r * 0.8)]), col, w, true)
		"wifi":
			for k in 3:
				_ring(ci, c + Vector2(0, r * 0.6), r * (0.4 + k * 0.4), col, w, PI * 1.25, PI * 1.75)
			ci.draw_circle(c + Vector2(0, r * 0.6), w * 0.8, col)
		"sandbox":
			ci.draw_rect(Rect2(c + Vector2(-r * 0.8, -r * 0.2), Vector2(r * 1.6, r * 0.9)), col, false, w)
			ci.draw_circle(c + Vector2(0, -r * 0.45), r * 0.3, col)
		"sunlit":
			ci.draw_circle(c, r * 0.4, col)
			for i in 8:
				ci.draw_line(_pt(c, r, TAU * i / 8.0, 0.6), _pt(c, r, TAU * i / 8.0, 0.95), col, w * 0.8)
		"sediment":
			for k in 3:
				ci.draw_line(c + Vector2(-r * 0.8, -r * 0.5 + k * r * 0.5), c + Vector2(r * 0.8, -r * 0.5 + k * r * 0.5), col, w)
		"vents":
			ci.draw_colored_polygon(PackedVector2Array([c + Vector2(-r * 0.7, r * 0.8), c + Vector2(-r * 0.25, -r * 0.2), c + Vector2(r * 0.25, -r * 0.2), c + Vector2(r * 0.7, r * 0.8)]), col)
			ci.draw_circle(c + Vector2(0, -r * 0.6), r * 0.22, col)
		"depths":
			_ring(ci, c, r * 0.8, col, w, 0.3, PI - 0.3)
			ci.draw_circle(c + Vector2(0, -r * 0.3), r * 0.2, col)
		_:
			ci.draw_circle(c, r * 0.5, col)
