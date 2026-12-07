class_name OrganismDraw
extends RefCounted
## Vector drawing of organisms from primitives: organelles, appendages, damage and infection marks.
## Used by the world renderer (on top of the membrane pass), by its low-end fallback (which also
## draws the membrane here) and by every menu that shows an organism portrait.

static var _type_col: Dictionary = {}
static var _portraits: Dictionary = {}


static func type_color(type: String) -> Color:
	if _type_col.is_empty():
		for id in Content.cell_ids:
			_type_col[id] = Color(String(Content.cells[id].get("color", "#9fd8d0")))
	return _type_col.get(type, Color.WHITE)


## Base body colour of a lineage. `look` may carry palette cosmetics {hue_shift, saturation}.
static func body_color(hue: float, look: Dictionary = {}) -> Color:
	var h: float = fposmod(hue + float(look.get("hue_shift", 0.0)), 1.0)
	return Color.from_hsv(h, clampf(0.5 * float(look.get("saturation", 1.0)), 0.1, 0.9), 0.95)


static func _arc(ci: CanvasItem, c: Vector2, r: float, a0: float, a1: float, col: Color, w: float) -> void:
	ci.draw_arc(c, r, a0, a1, 10, col, w, true)


## Draws organism `o` at `pos` (canvas units) rotated by `rot`, scaled by `k`.
## opts: membrane (bool) draw the simple membrane; detail (0 none, 1 simple, 2 full);
##       look (cosmetic params); alpha (0..1); shape_cues (bool) stronger silhouettes.
static func draw(ci: CanvasItem, o: Organism, pos: Vector2, rot: float, k: float, t: float, opts: Dictionary = {}) -> void:
	var look: Dictionary = opts.get("look", {})
	var alpha: float = float(opts.get("alpha", 1.0))
	var detail: int = int(opts.get("detail", 2))
	var body: Color = body_color(o.genome.hue, look)
	var cr: float = cos(rot)
	var sr: float = sin(rot)
	var n: int = o.cells.size()
	var pts := PackedVector2Array()
	pts.resize(n)
	for i in n:
		var c: Cell = o.cells[i]
		var lx: float = (c.rest.x + c.off.x) * k
		var ly: float = (c.rest.y + c.off.y) * k
		pts[i] = Vector2(pos.x + lx * cr - ly * sr, pos.y + lx * sr + ly * cr)
	var speed: float = clampf(o.vel.length() / 120.0, 0.0, 1.0)
	# appendages first so the body overlaps their roots
	if detail >= 1:
		for i in n:
			var c: Cell = o.cells[i]
			var out: float = c.orient + rot
			if c.h == Vector2i.ZERO:
				out = rot + PI
			var col: Color = type_color(c.type)
			col.a = alpha
			var r: float = c.radius * k
			match c.type:
				"propulsion":
					var segs: int = 7 if detail >= 2 else 4
					var prev: Vector2 = pts[i] + Vector2.from_angle(out) * r * 0.7
					var side: Vector2 = Vector2.from_angle(out + PI * 0.5)
					var len: float = r * (2.2 + speed * 0.8)
					for s in range(1, segs + 1):
						var f: float = float(s) / segs
						var wob: float = sin(t * (7.0 + speed * 14.0) - f * 5.0 + c.id) * r * 0.42 * f
						var p: Vector2 = pts[i] + Vector2.from_angle(out) * (r * 0.7 + len * f) + side * wob
						ci.draw_line(prev, p, Color(col.r, col.g, col.b, alpha * (1.0 - f * 0.6)), maxf(r * 0.22 * (1.0 - f * 0.6), 1.0), true)
						prev = p
				"offensive":
					var tip: Vector2 = pts[i] + Vector2.from_angle(out) * r * 2.1
					var b1: Vector2 = pts[i] + Vector2.from_angle(out + 1.25) * r * 0.8
					var b2: Vector2 = pts[i] + Vector2.from_angle(out - 1.25) * r * 0.8
					ci.draw_colored_polygon(PackedVector2Array([tip, b1, b2]), Color(col.r, col.g, col.b, alpha * 0.95))
					if detail >= 2:
						ci.draw_line(pts[i] + Vector2.from_angle(out) * r * 0.5, tip, Color(1, 1, 1, alpha * 0.45), maxf(r * 0.1, 1.0), true)
				"sensory":
					var end: Vector2 = pts[i] + Vector2.from_angle(out + sin(t * 1.7 + c.id) * 0.25) * r * 1.9
					ci.draw_line(pts[i], end, Color(col.r, col.g, col.b, alpha * 0.8), maxf(r * 0.12, 1.0), true)
					ci.draw_circle(end, r * 0.2, Color(col.r, col.g, col.b, alpha))
				"defensive":
					_arc(ci, pts[i], r * 1.12, out - 1.0, out + 1.0, Color(col.r, col.g, col.b, alpha * 0.95), maxf(r * 0.34, 2.0))
	# simple membrane (fallback renderer, portraits)
	if bool(opts.get("membrane", false)):
		var rim := Color(body.r * 0.25, body.g * 0.35, body.b * 0.4, alpha * 0.95)
		var edge := Color(body.r, body.g, body.b, alpha * 0.9)
		var fill := Color(body.r * 0.32, body.g * 0.42, body.b * 0.46, alpha * 0.92)
		var th: float = maxf(2.2 * k * float(look.get("thickness", 1.0)), 1.5)
		for i in n:
			ci.draw_circle(pts[i], o.cells[i].radius * k * 1.16 + th * 1.6, rim)
		for i in n:
			ci.draw_circle(pts[i], o.cells[i].radius * k * 1.16 + th * 0.6, edge)
		for i in n:
			ci.draw_circle(pts[i], o.cells[i].radius * k * 1.16 - th * 0.4, fill)
	if detail <= 0:
		return
	# organelles
	for i in n:
		var c: Cell = o.cells[i]
		var p: Vector2 = pts[i]
		var r: float = c.radius * k
		var hpf: float = clampf(c.hp / maxf(c.max_hp, 0.01), 0.0, 1.0)
		var col: Color = type_color(c.type)
		var dim: float = 0.45 + 0.55 * hpf
		col = Color(col.r * dim, col.g * dim, col.b * dim, alpha)
		var soft := Color(col.r, col.g, col.b, alpha * 0.35)
		var out: float = c.orient + rot
		match c.type:
			"core":
				var pulse: float = 1.0 + sin(t * 2.4 + o.id) * 0.06
				ci.draw_circle(p, r * 0.62 * pulse, soft)
				_arc(ci, p, r * 0.62 * pulse, 0.0, TAU, col, maxf(r * 0.11, 1.0))
				ci.draw_circle(p + Vector2.from_angle(t * 0.6 + o.id) * r * 0.12, r * 0.26, col)
			"structural":
				if detail >= 2:
					for j in 3:
						var a: float = rot + TAU * j / 3.0
						ci.draw_line(p - Vector2.from_angle(a) * r * 0.6, p + Vector2.from_angle(a) * r * 0.6, soft, maxf(r * 0.1, 1.0), true)
				ci.draw_circle(p, r * 0.16, col)
			"digestive":
				ci.draw_circle(p, r * 0.56, soft)
				_arc(ci, p, r * 0.56, out + 0.55, out + TAU - 0.55, col, maxf(r * 0.13, 1.0))
				if detail >= 2:
					for j in 3:
						ci.draw_circle(p + Vector2.from_angle(t * 0.9 + j * 2.1 + c.id) * r * 0.24, r * 0.09, col)
			"photosynthetic":
				for j in 3:
					var a2: float = rot + TAU * j / 3.0 + sin(t * 0.5 + c.id) * 0.3
					var q: Vector2 = p + Vector2.from_angle(a2) * r * 0.36
					ci.draw_circle(q, r * 0.24, col)
					if detail >= 2:
						ci.draw_circle(q, r * 0.1, Color(1, 1, 0.8, alpha * 0.5))
			"propulsion":
				ci.draw_circle(p, r * 0.3, col)
				_arc(ci, p, r * 0.5, out - 0.9, out + 0.9, soft, maxf(r * 0.12, 1.0))
			"sensory":
				ci.draw_circle(p, r * 0.42, Color(1, 1, 1, alpha * 0.85))
				ci.draw_circle(p + Vector2.from_angle(out) * r * 0.12, r * 0.24, col)
				ci.draw_circle(p + Vector2.from_angle(out) * r * 0.16, r * 0.1, Color(0.05, 0.05, 0.1, alpha))
			"defensive":
				_arc(ci, p, r * 0.5, 0.0, TAU, col, maxf(r * 0.2, 1.5))
			"offensive":
				ci.draw_circle(p, r * 0.34, col)
				ci.draw_circle(p, r * 0.15, Color(0.2, 0.02, 0.05, alpha))
			"storage":
				ci.draw_circle(p, r * 0.66, soft)
				_arc(ci, p, r * 0.66, 0.0, TAU, Color(col.r, col.g, col.b, alpha * 0.7), maxf(r * 0.08, 1.0))
				ci.draw_circle(p + Vector2(-r * 0.22, -r * 0.22), r * 0.14, Color(1, 1, 1, alpha * 0.55))
			"regenerative":
				var w: float = maxf(r * 0.2, 1.5)
				ci.draw_line(p - Vector2(r * 0.42, 0).rotated(rot), p + Vector2(r * 0.42, 0).rotated(rot), col, w, true)
				ci.draw_line(p - Vector2(0, r * 0.42).rotated(rot), p + Vector2(0, r * 0.42).rotated(rot), col, w, true)
			"immune":
				for j in 5:
					ci.draw_circle(p + Vector2.from_angle(t * 0.8 + TAU * j / 5.0) * r * 0.42, r * 0.12, col)
				ci.draw_circle(p, r * 0.14, soft)
			"reproductive":
				ci.draw_circle(p + Vector2.from_angle(rot) * r * 0.24, r * 0.3, col)
				ci.draw_circle(p - Vector2.from_angle(rot) * r * 0.24, r * 0.3, Color(col.r, col.g, col.b, alpha * 0.7))
			_:
				ci.draw_circle(p, r * 0.3, col)
		# damage: cracks appear as the cell loses health
		if hpf < 0.66 and detail >= 2:
			var crack := Color(0.02, 0.0, 0.02, alpha * (0.85 - hpf))
			ci.draw_line(p + Vector2(-r * 0.5, -r * 0.3), p + Vector2(r * 0.1, r * 0.1), crack, maxf(r * 0.1, 1.0))
			if hpf < 0.33:
				ci.draw_line(p + Vector2(r * 0.1, r * 0.1), p + Vector2(r * 0.5, -r * 0.1), crack, maxf(r * 0.1, 1.0))
				ci.draw_line(p + Vector2(r * 0.1, r * 0.1), p + Vector2(-r * 0.05, r * 0.6), crack, maxf(r * 0.1, 1.0))
		# infection: incubating = faint specks, symptomatic = pulsing lesions (shape differs too)
		var lvl: int = c.infection_level()
		if lvl > 0:
			var vc := Color(0.84, 0.55, 1.0, alpha * (0.55 if lvl == 1 else 0.95))
			var cnt: int = 3 if lvl == 1 else 5
			for j in cnt:
				var a3: float = c.id * 1.7 + TAU * j / cnt + t * (0.4 if lvl == 1 else 1.3)
				var q2: Vector2 = p + Vector2.from_angle(a3) * r * 0.62
				if lvl == 1:
					ci.draw_circle(q2, r * 0.1, vc)
				else:
					var s: float = r * (0.16 + 0.05 * sin(t * 6.0 + j))
					ci.draw_colored_polygon(PackedVector2Array([q2 + Vector2(0, -s), q2 + Vector2(s, 0), q2 + Vector2(0, s), q2 + Vector2(-s, 0)]), vc)
		if c.flash > 0.0:
			ci.draw_circle(p, r * 1.05, Color(1, 1, 1, alpha * clampf(c.flash * 2.2, 0.0, 0.7)))


## Portrait of a genome fitted inside a circle of radius `fit`. Cached per genome code.
static func portrait_org(genome: Genome) -> Organism:
	var key: String = "%d|%s|%s|%.3f" % [genome.seed, str(genome.cells), str(genome.mutations), genome.hue]
	if _portraits.has(key):
		return _portraits[key]
	if _portraits.size() > 80:
		_portraits.clear()
	var o: Organism = Organism.create(0, genome.copy(), Vector2.ZERO)
	_portraits[key] = o
	return o


static func draw_genome(ci: CanvasItem, genome: Genome, center: Vector2, fit: float, t: float, look: Dictionary = {}) -> void:
	var o: Organism = portrait_org(genome)
	var k: float = minf(fit / maxf(o.radius + 18.0, 20.0), 2.4)
	draw(ci, o, center, -PI / 2.0, k, t, {"membrane": true, "detail": 2, "look": look})
