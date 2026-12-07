class_name OrganismPortrait
extends Control
## Draws one genome as a small living portrait (uses OrganismDraw, so it matches the game).

var genome: Genome = null:
	set(v):
		genome = v
		queue_redraw()
var look: Dictionary = {}:
	set(v):
		look = v
		queue_redraw()
var framed: bool = true
var _t: float = 0.0


func _init(p_genome: Genome = null, px: float = 140.0) -> void:
	genome = p_genome
	custom_minimum_size = Vector2(px, px)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## Colour parameters of the equipped membrane / palette / glow cosmetics merged into one `look`.
static func equipped_look() -> Dictionary:
	var look_d: Dictionary = {}
	for cat in ["membrane", "palette", "glow"]:
		look_d.merge(Profile.equipped_params(cat), true)
	return look_d


## Decodes a share code; null when invalid.
static func genome_from_code(code: String) -> Genome:
	if code == "":
		return null
	var r: Dictionary = Genome.decode(code)
	if not bool(r.get("ok", false)):
		return null
	return r["genome"]


func _process(delta: float) -> void:
	if genome == null or not is_visible_in_tree() or bool(Settings.value("reduce_motion")):
		return
	_t += delta
	queue_redraw()


func _draw() -> void:
	var c: Vector2 = size * 0.5
	if framed:
		draw_circle(c, minf(size.x, size.y) * 0.5 - 2.0, Color(0.02, 0.07, 0.1, 0.7))
		draw_arc(c, minf(size.x, size.y) * 0.5 - 2.0, 0.0, TAU, 40, UI.LINE, 2.0, true)
	if genome == null:
		Icons.draw(self, "core", c, minf(size.x, size.y) * 0.25, UI.DIM)
		return
	OrganismDraw.draw_genome(self, genome, c, minf(size.x, size.y) * 0.42, _t, look)
