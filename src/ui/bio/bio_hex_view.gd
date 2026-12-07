class_name BioHexView
extends Control
## Interactive view of an organism's hex lattice: cells (type colour, icon, health), blueprint
## cells that are currently lost (ghost outlines), free slots (dashed) and a selection. Auto-fits.

signal picked(h: Vector2i, kind: String)    # kind: "cell" | "slot" | "ghost" | "none"

var org: Organism
var has_selection: bool = false
var selection: Vector2i = Vector2i.ZERO
var spacing: float = 24.0

var _scale: float = 1.0
var _origin: Vector2 = Vector2.ZERO
var _slots: Array[Vector2i] = []
var _ghosts: Array[Vector2i] = []
var _t: float = 0.0


func _init() -> void:
	custom_minimum_size = Vector2(0, 280)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	clip_contents = true
	focus_mode = Control.FOCUS_ALL


func set_org(o: Organism) -> void:
	org = o
	queue_redraw()


func select(h: Vector2i) -> void:
	has_selection = true
	selection = h
	queue_redraw()


func clear_selection() -> void:
	has_selection = false
	queue_redraw()


## What lives at lattice position h: "cell", "ghost" (lost blueprint cell), "slot" (free) or "none".
func kind_at(h: Vector2i) -> String:
	if org == null:
		return "none"
	if org.cell_map.has(h):
		return "cell"
	if _ghosts.has(h):
		return "ghost"
	if org.free_slots().has(h):
		return "slot"
	return "none"


func _gather() -> void:
	_slots = org.free_slots()
	_ghosts = []
	for bc in org.genome.cells:
		var h := Vector2i(int(bc[0]), int(bc[1]))
		if not org.cell_map.has(h):
			_ghosts.append(h)
	var pts: Array[Vector2] = []
	for c in org.cells:
		pts.append(Hex.to_local(c.h, 1.0))
	for h in _slots:
		pts.append(Hex.to_local(h, 1.0))
	for h in _ghosts:
		pts.append(Hex.to_local(h, 1.0))
	if pts.is_empty():
		pts.append(Vector2.ZERO)
	var lo: Vector2 = pts[0]
	var hi: Vector2 = pts[0]
	for p in pts:
		lo = lo.min(p)
		hi = hi.max(p)
	var ext: Vector2 = (hi - lo) + Vector2(1.6, 1.6)
	var avail: Vector2 = size - Vector2(24, 24)
	_scale = clampf(minf(avail.x / ext.x, avail.y / ext.y), 14.0, 96.0)
	_origin = size * 0.5 - (lo + hi) * 0.5 * _scale


func _pos(h: Vector2i) -> Vector2:
	return _origin + Hex.to_local(h, 1.0) * _scale


func _hex_pts(c: Vector2, r: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in 6:
		pts.append(c + Vector2.from_angle(-PI / 2.0 + TAU * i / 6.0) * r)
	return pts


func _process(delta: float) -> void:
	# health and slots change while the game runs
	_t += delta
	if _t > 0.25 and is_visible_in_tree():
		_t = 0.0
		queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.06, 0.09, 0.7))
	if org == null:
		return
	_gather()
	var r: float = _scale / Hex.SQRT3
	var rd: float = r * 0.93
	for h in _slots:
		var c: Vector2 = _pos(h)
		var sel: bool = has_selection and selection == h
		var pts: PackedVector2Array = _hex_pts(c, rd)
		if sel:
			draw_colored_polygon(pts, Color(UI.ACCENT.r, UI.ACCENT.g, UI.ACCENT.b, 0.28))
		for i in 6:
			draw_dashed_line(pts[i], pts[(i + 1) % 6], Color(UI.ACCENT.r, UI.ACCENT.g, UI.ACCENT.b, 0.95 if sel else 0.4), 3.0 if sel else 1.5, 6.0)
		if sel:
			Icons.draw(self, "plus", c, rd * 0.5, UI.ACCENT)
	var bp: Dictionary = org.genome.blueprint_map()
	for h in _ghosts:
		var c2: Vector2 = _pos(h)
		var t: String = String(bp.get(h, "structural"))
		var col: Color = OrganismDraw.type_color(t)
		var sel2: bool = has_selection and selection == h
		var pts2: PackedVector2Array = _hex_pts(c2, rd)
		if sel2:
			draw_colored_polygon(pts2, Color(col.r, col.g, col.b, 0.25))
		for i in 6:
			draw_dashed_line(pts2[i], pts2[(i + 1) % 6], Color(col.r, col.g, col.b, 0.9 if sel2 else 0.55), 3.0 if sel2 else 2.0, 3.0)
		Icons.draw(self, t, c2, rd * 0.45, Color(col.r, col.g, col.b, 0.5))
	for cell in org.cells:
		var c3: Vector2 = _pos(cell.h)
		var col3: Color = OrganismDraw.type_color(cell.type)
		var frac: float = clampf(cell.hp / maxf(cell.max_hp, 0.001), 0.0, 1.0)
		var shade: float = lerpf(0.45, 1.0, frac)
		var pts3: PackedVector2Array = _hex_pts(c3, rd)
		draw_colored_polygon(pts3, Color(col3.r * shade, col3.g * shade, col3.b * shade, 0.95))
		var sel3: bool = has_selection and selection == cell.h
		var outline: PackedVector2Array = pts3.duplicate()
		outline.append(pts3[0])
		draw_polyline(outline, Color.WHITE if sel3 else Color(0, 0, 0, 0.45), 4.0 if sel3 else 1.5, true)
		Icons.draw(self, cell.type, c3 + Vector2(0, -rd * 0.08), rd * 0.46, Color(0.03, 0.08, 0.1, 0.85))
		# health bar under the icon
		var bw: float = rd * 1.0
		var by: float = c3.y + rd * 0.52
		draw_rect(Rect2(c3.x - bw * 0.5, by, bw, maxf(rd * 0.12, 3.0)), Color(0, 0, 0, 0.55))
		var hc: Color = UI.GOOD if frac > 0.6 else (UI.ACCENT2 if frac > 0.3 else UI.DANGER)
		draw_rect(Rect2(c3.x - bw * 0.5, by, bw * frac, maxf(rd * 0.12, 3.0)), hc)
		if cell.infected():
			draw_arc(c3, rd * 0.8, 0.0, TAU, 20, Color("c77dff"), 2.0, true)


func _gui_input(event: InputEvent) -> void:
	var pos: Vector2 = Vector2.ZERO
	var hit: bool = false
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		pos = event.position
		hit = true
	elif event is InputEventScreenTouch and event.pressed:
		pos = event.position
		hit = true
	if not hit or org == null:
		return
	accept_event()
	var h: Vector2i = nearest(pos)
	if h.x > 900:
		picked.emit(Vector2i.ZERO, "none")
		return
	has_selection = true
	selection = h
	queue_redraw()
	picked.emit(h, kind_at(h))


## Lattice position of the cell / slot / ghost closest to a point in this control, within one hex.
func nearest(pos: Vector2) -> Vector2i:
	if org == null:
		return Vector2i(999, 999)
	_gather()
	var best: Vector2i = Vector2i(999, 999)
	var best_d: float = _scale * 0.62
	var cands: Array[Vector2i] = []
	for c in org.cells:
		cands.append(c.h)
	cands.append_array(_slots)
	cands.append_array(_ghosts)
	for h in cands:
		var d: float = _pos(h).distance_to(pos)
		if d < best_d:
			best_d = d
			best = h
	return best


## Screen-local centre of a lattice position (used by tests to simulate taps).
func center_of(h: Vector2i) -> Vector2:
	if org != null:
		_gather()
	return _pos(h)
