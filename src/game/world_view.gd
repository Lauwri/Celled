class_name WorldView
extends Node
## Draws a Session's world like a view through a microscope: a living background shader, food,
## environmental zones, soft merged cell membranes (blob pass + threshold shader), vector organelles,
## viruses, particles and a vision / darkness overlay. No external art: everything is procedural.
##
## Quality 0 needs only plain 2D drawing (no offscreen pass); it is the fallback for weak devices.

const BG_SHADER: String = """
shader_type canvas_item;
uniform sampler2D biome_tex : filter_linear, repeat_disable;
uniform vec2 cam;
uniform vec2 screen;
uniform float zoom = 1.0;
uniform float world = 4096.0;
uniform float t = 0.0;
uniform float detail = 1.0;
uniform vec4 collapse = vec4(0.0);
uniform vec3 c0; uniform vec3 d0;
uniform vec3 c1; uniform vec3 d1;
uniform vec3 c2; uniform vec3 d2;
uniform vec3 c3; uniform vec3 d3;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
float motes(vec2 p, float cell, float r, float seed) {
	vec2 g = floor(p / cell);
	vec2 f = fract(p / cell) - 0.5;
	vec2 o = vec2(hash(g + seed), hash(g + seed + 7.3)) - 0.5;
	float d = length(f - o * 0.7) * cell;
	return smoothstep(r, r * 0.25, d) * step(0.55, hash(g + seed + 3.1));
}
void fragment() {
	vec2 wp = cam + (UV - 0.5) * screen / zoom;
	vec2 uvw = wp / world;
	vec4 w = texture(biome_tex, clamp(uvw, 0.0, 1.0));
	float sum = max(w.r + w.g + w.b + w.a, 0.001);
	w /= sum;
	float n1 = noise(wp * 0.0032 + vec2(t * 0.02, -t * 0.013));
	float n2 = noise(wp * 0.011 - vec2(t * 0.03, t * 0.021));
	float shade = 0.35 + 0.65 * (n1 * 0.7 + n2 * 0.3);
	vec3 col = w.r * mix(d0, c0, shade) + w.g * mix(d1, c1, shade) + w.b * mix(d2, c2, shade) + w.a * mix(d3, c3, shade);
	if (detail > 0.5) {
		// sunlit caustics
		vec2 r1 = vec2(wp.x * 0.80 - wp.y * 0.60, wp.x * 0.60 + wp.y * 0.80);
		vec2 r2 = vec2(wp.x * 0.39 + wp.y * 0.92, -wp.x * 0.92 + wp.y * 0.39);
		float ca = noise(r1 * 0.010 + vec2(t * 0.08, t * 0.05)) * noise(r2 * 0.015 - vec2(t * 0.06, -t * 0.04));
		ca += 0.5 * noise(r2 * 0.034 + vec2(t * 0.11, 0.0)) * noise(r1 * 0.041 - vec2(0.0, t * 0.09));
		col += w.r * vec3(0.22, 0.42, 0.40) * smoothstep(0.25, 0.75, ca) * 0.42;
		// sediment grain
		col += w.g * vec3(0.10, 0.08, 0.04) * (noise(wp * 0.09) - 0.5);
		// vent heat shimmer
		float hs = noise(wp * 0.008 + vec2(0.0, -t * 0.25));
		col += w.b * vec3(0.5, 0.16, 0.04) * smoothstep(0.55, 0.95, hs) * (0.6 + 0.4 * sin(t * 1.3 + hs * 9.0));
		// abyssal bioluminescent specks
		col += w.a * vec3(0.35, 0.45, 1.0) * motes(wp + vec2(t * 3.0, t * 2.0), 190.0, 2.2, 11.0) * (0.5 + 0.5 * sin(t * 2.0 + wp.x * 0.01));
	}
	// drifting particles at two depths (parallax): marine snow
	vec2 pp = cam * 0.55 + (UV - 0.5) * screen / zoom;
	float m = motes(pp + vec2(t * 5.0, t * 9.0), 150.0, 2.6, 1.0) * 0.16;
	vec2 pp2 = cam * 0.25 + (UV - 0.5) * screen / zoom * 0.8;
	m += motes(pp2 + vec2(-t * 3.0, t * 5.0), 240.0, 5.0, 5.0) * 0.07 * detail;
	col += vec3(0.75, 0.9, 1.0) * m;
	// collapsing biomes turn hostile
	float cl = dot(w, collapse);
	col = mix(col, vec3(0.30, 0.03, 0.06) * (0.7 + 0.3 * sin(t * 3.0 + n1 * 6.0)), clamp(cl, 0.0, 1.0) * 0.62);
	// the edge of the slide
	vec2 e = min(uvw, 1.0 - uvw) * world;
	float inside = smoothstep(-40.0, 30.0, min(e.x, e.y));
	col *= mix(0.18, 1.0, inside);
	COLOR = vec4(col, 1.0);
}
"""

const BLOB_SHADER: String = """
shader_type canvas_item;
uniform float threshold = 0.5;
uniform float t = 0.0;
uniform vec2 screen;
uniform float contrast = 0.0;
float hash(vec2 p) { return fract(sin(dot(p, vec2(41.3, 289.1))) * 43758.5453); }
void fragment() {
	vec4 s = texture(TEXTURE, UV);
	float a = s.a;
	vec3 base = s.rgb / max(a, 0.004);
	float edge = smoothstep(threshold - 0.035, threshold + 0.035, a);
	float rim = smoothstep(threshold - 0.02, threshold + 0.06, a) * (1.0 - smoothstep(threshold + 0.06, threshold + 0.2 + contrast * 0.1, a));
	float inner = smoothstep(threshold, 1.0, a);
	float grain = hash(floor(UV * screen / 2.0) + floor(t * 6.0)) - 0.5;
	vec3 cyt = base * mix(0.20, 0.42, inner) + vec3(0.02, 0.04, 0.05) + grain * 0.025;
	vec3 col = cyt + base * rim * (0.85 + contrast * 0.4);
	float halo = smoothstep(threshold - 0.32, threshold, a) * (1.0 - edge);
	vec3 outc = mix(base, col, edge);
	float oa = max(edge * 0.9, halo * 0.22);
	COLOR = vec4(outc, oa);
}
"""

const DARK_SHADER: String = """
shader_type canvas_item;
uniform vec2 center = vec2(0.5);
uniform float radius = 0.4;
uniform float dark = 0.0;
uniform float aspect = 1.0;
uniform float hurt = 0.0;
uniform float t = 0.0;
float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
void fragment() {
	vec2 d = (UV - center) * vec2(aspect, 1.0);
	float vis = smoothstep(radius, radius * 0.45, length(d));
	float a = dark * (1.0 - vis);
	vec2 v = (UV - 0.5) * 2.0;
	float vig = smoothstep(0.55, 1.5, length(v));
	a = max(a, vig * 0.6);
	float grain = (hash(UV * 913.0 + t) - 0.5) * 0.03;
	vec3 col = mix(vec3(0.0, 0.01, 0.02), vec3(0.6, 0.02, 0.05), hurt * vig);
	COLOR = vec4(col + grain, clamp(a + hurt * vig * 0.45, 0.0, 0.96));
}
"""

const TONE_COL: Dictionary = {"good": Color(0.45, 1.0, 0.6), "bad": Color(1.0, 0.35, 0.3), "neutral": Color(0.5, 0.8, 1.0)}


class Painter:
	extends Node2D
	var cb: Callable

	func _draw() -> void:
		if cb.is_valid():
			var t0: int = Time.get_ticks_usec()
			cb.call(self)
			WorldView.draw_usec += Time.get_ticks_usec() - t0


static var draw_usec: int = 0        # time spent in script-side drawing (profiling)

var session: Session
var cam: Vector2 = Vector2.ZERO
var zoom: float = 1.0
var quality: int = 1
var time: float = 0.0
var look: Dictionary = {}            # cosmetics of the local player
var light: float = 1.0               # light level at the focus (0..1)
var vision: float = 400.0            # sense range of the focus in world px
var hurt: float = 0.0
var shake: float = 0.0
var reduce_motion: bool = false
var shape_cues: bool = true
var high_contrast: bool = false
var visible_orgs: Array[Organism] = []
var screen: Vector2 = Vector2(720, 1280)

var _bg: ColorRect
var _bg_mat: ShaderMaterial
var _under: Painter
var _over: Painter
var _blob_vp: SubViewport
var _blob_node: Painter
var _blob_rect: TextureRect
var _blob_mat: ShaderMaterial
var _dark: ColorRect
var _dark_mat: ShaderMaterial
var _soft: GradientTexture2D
var _glow: GradientTexture2D
var _font: Font
var _fx: Array = []                  # particles: [x, y, vx, vy, life, max_life, size, color, kind, text]
var _biome_sim: Sim = null
var _xf: Transform2D = Transform2D.IDENTITY
var _shake_off: Vector2 = Vector2.ZERO
var _virus_col: Dictionary = {}
var _food_col: Array = []
var _zone_tone: Dictionary = {}


func _ready() -> void:
	_font = ThemeDB.fallback_font
	_soft = _radial([[0.0, 1.0], [0.2, 0.92], [0.4, 0.71], [0.6, 0.41], [0.8, 0.13], [1.0, 0.0]])
	_glow = _radial([[0.0, 0.9], [0.15, 0.5], [0.4, 0.2], [0.7, 0.06], [1.0, 0.0]])
	for vid in Content.virus_ids:
		_virus_col[vid] = Color(String(Content.viruses[vid].get("color", "#c77dff")))
	_food_col = [Color("e8f6c8"), Color("7fe36a"), Color("ff9fb8"), Color("b08a5a"), Color("ff6a5a"), Color("6ff0ff")]
	for eid in Content.events:
		_zone_tone[eid] = String(Content.events[eid].get("tone", "neutral"))
	# background
	var bl := CanvasLayer.new()
	bl.layer = -10
	add_child(bl)
	_bg = ColorRect.new()
	_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg_mat = ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = BG_SHADER
	_bg_mat.shader = sh
	_bg.material = _bg_mat
	bl.add_child(_bg)
	# zones, vents, food
	var ul := CanvasLayer.new()
	ul.layer = -6
	add_child(ul)
	_under = Painter.new()
	_under.cb = _draw_under
	ul.add_child(_under)
	# membranes
	_blob_vp = SubViewport.new()
	_blob_vp.transparent_bg = true
	_blob_vp.disable_3d = true
	_blob_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_blob_vp.size = Vector2i(360, 640)
	add_child(_blob_vp)
	_blob_node = Painter.new()
	_blob_node.cb = _draw_blobs
	_blob_vp.add_child(_blob_node)
	var ml := CanvasLayer.new()
	ml.layer = -4
	add_child(ml)
	_blob_rect = TextureRect.new()
	_blob_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_blob_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_blob_rect.stretch_mode = TextureRect.STRETCH_SCALE
	_blob_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_blob_rect.texture = _blob_vp.get_texture()
	_blob_mat = ShaderMaterial.new()
	var bs := Shader.new()
	bs.code = BLOB_SHADER
	_blob_mat.shader = bs
	_blob_rect.material = _blob_mat
	ml.add_child(_blob_rect)
	# organelles, viruses, particles, labels
	var ol := CanvasLayer.new()
	ol.layer = -2
	add_child(ol)
	_over = Painter.new()
	_over.cb = _draw_over
	ol.add_child(_over)
	# darkness / vignette
	var dl := CanvasLayer.new()
	dl.layer = -1
	add_child(dl)
	_dark = ColorRect.new()
	_dark.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dark_mat = ShaderMaterial.new()
	var ds := Shader.new()
	ds.code = DARK_SHADER
	_dark_mat.shader = ds
	_dark.material = _dark_mat
	dl.add_child(_dark)
	set_quality(quality)


func _radial(stops: Array) -> GradientTexture2D:
	var g := Gradient.new()
	var offs := PackedFloat32Array()
	var cols := PackedColorArray()
	for s in stops:
		offs.append(float(s[0]))
		cols.append(Color(1, 1, 1, float(s[1])))
	g.offsets = offs
	g.colors = cols
	var tx := GradientTexture2D.new()
	tx.gradient = g
	tx.fill = GradientTexture2D.FILL_RADIAL
	tx.fill_from = Vector2(0.5, 0.5)
	tx.fill_to = Vector2(1.0, 0.5)
	tx.width = 64
	tx.height = 64
	return tx


func set_quality(q: int) -> void:
	quality = clampi(q, 0, 2)
	if _blob_vp == null:
		return
	var on: bool = quality > 0
	_blob_rect.visible = on
	_blob_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
	_bg_mat.set_shader_parameter("detail", 1.0 if quality > 0 else 0.0)
	_resize()


func _resize() -> void:
	if _blob_vp == null:
		return
	screen = get_viewport().get_visible_rect().size
	var k: float = 0.5 if quality == 1 else 0.8
	_blob_vp.size = Vector2i(maxi(int(screen.x * k), 64), maxi(int(screen.y * k), 64))


## Bakes the biome layout of the session's map into a small texture for the background shader.
func _bake_biomes() -> void:
	var sim: Sim = session.sim
	_biome_sim = sim
	var n: int = 64
	var img: Image = Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var w: Array[float] = sim.map.weights(Vector2((x + 0.5) / n * sim.size, (y + 0.5) / n * sim.size))
			img.set_pixel(x, y, Color(w[0], w[1], w[2], w[3]))
	_bg_mat.set_shader_parameter("biome_tex", ImageTexture.create_from_image(img))
	_bg_mat.set_shader_parameter("world", sim.size)
	var i: int = 0
	for bid in ["sunlit", "sediment", "vents", "depths"]:
		var bd: Dictionary = Content.biomes[bid]
		var c := Color(String(bd["color"]))
		var d := Color(String(bd["deep_color"]))
		_bg_mat.set_shader_parameter("c%d" % i, Vector3(c.r, c.g, c.b))
		_bg_mat.set_shader_parameter("d%d" % i, Vector3(d.r, d.g, d.b))
		i += 1


func world_to_screen(p: Vector2) -> Vector2:
	return _xf * p


func screen_to_world(p: Vector2) -> Vector2:
	return _xf.affine_inverse() * p


## Half-diagonal of the visible area in world pixels.
func view_radius() -> float:
	return screen.length() * 0.5 / maxf(zoom, 0.05)


func update_view(delta: float) -> void:
	if session == null or session.sim == null:
		return
	time += delta
	var vs: Vector2 = get_viewport().get_visible_rect().size
	if vs != screen:
		_resize()
	if _biome_sim != session.sim:
		_bake_biomes()
	var sim: Sim = session.sim
	if shake > 0.0 and not reduce_motion:
		_shake_off = Vector2(randf() - 0.5, randf() - 0.5) * shake * 14.0
		shake = maxf(shake - delta * 2.5, 0.0)
	else:
		_shake_off = Vector2.ZERO
		shake = 0.0
	hurt = maxf(hurt - delta * 1.6, 0.0)
	_xf = Transform2D(0.0, Vector2(zoom, zoom), 0.0, screen * 0.5 - (cam + _shake_off) * zoom)
	_under.transform = _xf
	_over.transform = _xf
	var k: float = float(_blob_vp.size.x) / maxf(screen.x, 1.0)
	_blob_node.transform = Transform2D(0.0, Vector2(zoom * k, zoom * k), 0.0, (screen * 0.5 - (cam + _shake_off) * zoom) * k)
	# visible organisms
	visible_orgs.clear()
	var vr: float = view_radius() + 120.0
	for o in sim.list:
		if o.alive and absf(o.pos.x - cam.x) < vr + o.radius and absf(o.pos.y - cam.y) < vr + o.radius:
			visible_orgs.append(o)
	# shader uniforms
	_bg_mat.set_shader_parameter("cam", cam + _shake_off)
	_bg_mat.set_shader_parameter("screen", screen)
	_bg_mat.set_shader_parameter("zoom", zoom)
	_bg_mat.set_shader_parameter("t", time if not reduce_motion else time * 0.25)
	var col: Dictionary = sim.map.collapsed
	_bg_mat.set_shader_parameter("collapse", Vector4(float(col.get("sunlit", 0.0)), float(col.get("sediment", 0.0)), float(col.get("vents", 0.0)), float(col.get("depths", 0.0))))
	_blob_mat.set_shader_parameter("t", time)
	_blob_mat.set_shader_parameter("screen", screen)
	_blob_mat.set_shader_parameter("contrast", 1.0 if high_contrast else 0.0)
	var f: Organism = session.focus()
	var c: Vector2 = Vector2(0.5, 0.5)
	if f != null:
		c = world_to_screen(session.view_pos(f)) / screen
	_dark_mat.set_shader_parameter("center", c)
	_dark_mat.set_shader_parameter("aspect", screen.x / maxf(screen.y, 1.0))
	_dark_mat.set_shader_parameter("radius", clampf((vision + 60.0) * zoom / screen.y, 0.12, 2.0))
	_dark_mat.set_shader_parameter("dark", clampf((0.62 - light) * 1.5, 0.0, 0.86) if f != null else 0.0)
	_dark_mat.set_shader_parameter("hurt", hurt)
	_dark_mat.set_shader_parameter("t", time)
	_step_fx(delta)
	_under.queue_redraw()
	_over.queue_redraw()
	if quality > 0:
		_blob_node.queue_redraw()


# ---------------------------------------------------------------- particles

func _cap() -> int:
	return 90 if quality == 0 or reduce_motion else (220 if quality == 1 else 380)


func spark(p: Vector2, color: Color, count: int = 6, speed: float = 60.0, size: float = 2.5, life: float = 0.6) -> void:
	if reduce_motion:
		count = mini(count, 2)
	for i in count:
		if _fx.size() >= _cap():
			return
		var a: float = randf() * TAU
		var s: float = speed * (0.35 + randf() * 0.65)
		_fx.append([p.x, p.y, cos(a) * s, sin(a) * s, life * (0.6 + randf() * 0.4), life, size * (0.6 + randf() * 0.8), color, 0, ""])


func ring(p: Vector2, color: Color, radius: float = 40.0, life: float = 0.6) -> void:
	if _fx.size() < _cap() + 20:
		_fx.append([p.x, p.y, 0.0, 0.0, life, life, radius, color, 1, ""])


func text(p: Vector2, s: String, color: Color) -> void:
	if _fx.size() < _cap() + 20:
		_fx.append([p.x, p.y, 0.0, -26.0, 1.3, 1.3, 15.0, color, 2, s])


func clear_fx() -> void:
	_fx.clear()


func _step_fx(delta: float) -> void:
	var i: int = _fx.size() - 1
	while i >= 0:
		var p: Array = _fx[i]
		p[4] -= delta
		if p[4] <= 0.0:
			_fx[i] = _fx[_fx.size() - 1]
			_fx.pop_back()
		else:
			p[0] += p[2] * delta
			p[1] += p[3] * delta
			p[2] *= 1.0 - 2.2 * delta
			p[3] *= 1.0 - 2.2 * delta
		i -= 1


# ---------------------------------------------------------------- drawing

func _draw_under(ci: CanvasItem) -> void:
	var sim: Sim = session.sim
	var vr: float = view_radius() + 60.0
	# world border
	ci.draw_rect(Rect2(0, 0, sim.size, sim.size), Color(0.6, 0.95, 0.9, 0.16), false, 3.0)
	# hydrothermal vents
	for v in sim.map.vents:
		if absf(v.x - cam.x) < vr + 260.0 and absf(v.y - cam.y) < vr + 260.0:
			var pul: float = 0.8 + 0.2 * sin(time * 1.7 + v.x)
			ci.draw_texture_rect(_glow, Rect2(v - Vector2(230, 230) * pul, Vector2(460, 460) * pul), false, Color(1.0, 0.45, 0.15, 0.5))
			ci.draw_circle(v, 16.0, Color(0.12, 0.05, 0.04, 0.9))
			ci.draw_arc(v, 16.0, 0.0, TAU, 20, Color(1.0, 0.55, 0.25, 0.8), 3.0, true)
			if not reduce_motion:
				for b in 5:
					var ph: float = fposmod(time * 0.35 + b * 0.21 + v.y * 0.01, 1.0)
					ci.draw_circle(v + Vector2(sin(ph * 9.0 + b) * 14.0, -ph * 120.0), 2.0 + ph * 3.0, Color(1.0, 0.8, 0.6, 0.35 * (1.0 - ph)))
	# environmental zones
	for z in sim.eco.zones:
		var zp := Vector2(z["x"], z["y"])
		var zr: float = float(z["r"])
		if zp.distance_to(cam) > vr + zr:
			continue
		var tone: String = _zone_tone.get(z["id"], "neutral")
		var zc: Color = TONE_COL[tone]
		var active: bool = bool(z["active"])
		if active:
			ci.draw_texture_rect(_glow, Rect2(zp - Vector2(zr, zr) * 1.15, Vector2(zr, zr) * 2.3), false, Color(zc.r, zc.g, zc.b, 0.20))
			ci.draw_circle(zp, zr, Color(zc.r, zc.g, zc.b, 0.05))
		var segs: int = 28
		var spin: float = time * (0.12 if active else 0.5)
		var pulse: float = 1.0 if active else 0.92 + 0.08 * sin(time * 6.0)
		for s in segs:
			if s % 2 == 0 or not active:
				var a0: float = spin + TAU * s / segs
				ci.draw_arc(zp, zr * pulse, a0, a0 + TAU / segs * (0.6 if not active else 0.9), 6, Color(zc.r, zc.g, zc.b, 0.75 if not active else 0.5), 3.5 / maxf(zoom, 0.5), true)
		if shape_cues:
			# tone is also readable without colour: bad = spikes inward, good = dots, neutral = plain
			for s in 8:
				var a: float = spin * 0.5 + TAU * s / 8.0
				var rp: Vector2 = zp + Vector2.from_angle(a) * zr
				if tone == "bad":
					ci.draw_line(rp, zp + Vector2.from_angle(a) * (zr - 26.0), Color(zc.r, zc.g, zc.b, 0.7), 3.0)
				elif tone == "good":
					ci.draw_circle(zp + Vector2.from_angle(a) * (zr - 14.0), 5.0, Color(zc.r, zc.g, zc.b, 0.7))
	# toxin clouds
	for c in sim.clouds:
		var cp := Vector2(c["x"], c["y"])
		if cp.distance_to(cam) > vr + 200.0:
			continue
		var cr: float = float(c["r"])
		var fade: float = clampf(float(c["ttl"]) / 1.5, 0.0, 1.0)
		ci.draw_texture_rect(_glow, Rect2(cp - Vector2(cr, cr) * 1.5, Vector2(cr, cr) * 3.0), false, Color(0.55, 0.95, 0.25, 0.5 * fade))
		for b in 5:
			var a2: float = time * 0.6 + b * 1.26
			ci.draw_circle(cp + Vector2.from_angle(a2) * cr * 0.45, cr * 0.42, Color(0.5, 0.9, 0.2, 0.10 * fade))
	# food
	var food: FoodField = sim.food
	var fr: float = vr
	for i in food.query(cam, fr):
		var fx: float = food.px[i]
		var fy: float = food.py[i]
		if absf(fx - cam.x) > fr or absf(fy - cam.y) > fr:
			continue
		var ft: int = food.type[i]
		var bob: float = sin(time * 1.4 + i * 1.7) * 1.5
		var p := Vector2(fx + cos(time * 0.9 + i) * 1.2, fy + bob)
		var fc: Color = _food_col[ft] if ft < _food_col.size() else Color.WHITE
		match ft:
			0:  # nutrient speck
				ci.draw_circle(p, 2.6, Color(fc.r, fc.g, fc.b, 0.85))
			1:  # algae: cluster of green cells
				ci.draw_circle(p + Vector2(-2.6, 1.0), 3.6, Color(fc.r * 0.7, fc.g * 0.8, fc.b * 0.6, 0.9))
				ci.draw_circle(p + Vector2(2.4, 1.6), 3.2, Color(fc.r * 0.8, fc.g * 0.9, fc.b * 0.7, 0.9))
				ci.draw_circle(p + Vector2(0.2, -2.6), 3.4, fc)
			2:  # bacteria: rod
				var d: Vector2 = Vector2.from_angle(i * 0.9 + time * 0.5) * 4.0
				ci.draw_line(p - d, p + d, fc, 4.2, true)
				ci.draw_circle(p - d, 2.1, fc)
				ci.draw_circle(p + d, 2.1, fc)
			3:  # debris: shard
				var a3: float = i * 1.3
				ci.draw_colored_polygon(PackedVector2Array([p + Vector2.from_angle(a3) * 5.5, p + Vector2.from_angle(a3 + 2.2) * 4.0, p + Vector2.from_angle(a3 + 4.1) * 5.0]), Color(fc.r, fc.g, fc.b, 0.9))
			4:  # meat chunk
				ci.draw_circle(p, 6.0, Color(fc.r * 0.6, fc.g * 0.4, fc.b * 0.4, 0.95))
				ci.draw_circle(p + Vector2(-1.2, -1.2), 3.4, fc)
			_:  # gene fragment: glowing rotating diamond
				ci.draw_texture_rect(_glow, Rect2(p - Vector2(16, 16), Vector2(32, 32)), false, Color(fc.r, fc.g, fc.b, 0.75))
				var ga: float = time * 2.0 + i
				var s: float = 5.0
				ci.draw_colored_polygon(PackedVector2Array([p + Vector2.from_angle(ga) * s, p + Vector2.from_angle(ga + PI * 0.5) * s * 0.6, p + Vector2.from_angle(ga + PI) * s, p + Vector2.from_angle(ga + PI * 1.5) * s * 0.6]), Color.WHITE)


func _org_look(o: Organism) -> Dictionary:
	return look if session.my_slot >= 0 and o.owner == session.my_slot else {}


func _draw_blobs(ci: CanvasItem) -> void:
	for o in visible_orgs:
		var body: Color = OrganismDraw.body_color(o.genome.hue, _org_look(o))
		if o.effects.has("camo"):
			body = Color(body.r * 0.45, body.g * 0.55, body.b * 0.6)
		var p: Vector2 = session.view_pos(o)
		var rot: float = session.view_rot(o)
		var cr: float = cos(rot)
		var sr: float = sin(rot)
		for c in o.cells:
			var lx: float = c.rest.x + c.off.x
			var ly: float = c.rest.y + c.off.y
			var wob: float = 1.0 + sin(time * 2.1 + c.id * 1.3 + o.id) * 0.035
			var r: float = c.radius * 2.05 * wob
			ci.draw_texture_rect(_soft, Rect2(p.x + lx * cr - ly * sr - r, p.y + lx * sr + ly * cr - r, r * 2.0, r * 2.0), false, body)


func _draw_over(ci: CanvasItem) -> void:
	var sim: Sim = session.sim
	var me: Organism = session.focus()
	var detail: int = 2 if quality >= 1 and zoom > 0.75 else 1
	var names: Array = []
	for o in visible_orgs:
		var p: Vector2 = session.view_pos(o)
		var rot: float = session.view_rot(o)
		var alpha: float = 0.4 if o.effects.has("camo") else 1.0
		var lk: Dictionary = _org_look(o)
		# glow cosmetic / boss aura
		if o.is_boss:
			ci.draw_texture_rect(_glow, Rect2(p - Vector2(o.radius, o.radius) * 2.2, Vector2(o.radius, o.radius) * 4.4), false, Color(1.0, 0.25, 0.2, 0.22 + 0.08 * sin(time * 2.0)))
		elif lk.has("glow_color"):
			var gc := Color(String(lk["glow_color"]))
			var gs: float = float(lk.get("glow_strength", 0.3)) * (1.0 + 0.3 * sin(time * float(lk.get("glow_pulse", 0.0)) * 2.0))
			ci.draw_texture_rect(_glow, Rect2(p - Vector2(o.radius, o.radius) * 2.4, Vector2(o.radius, o.radius) * 4.8), false, Color(gc.r, gc.g, gc.b, gs * 0.6))
		OrganismDraw.draw(ci, o, p, rot, 1.0, time, {"membrane": quality == 0, "detail": detail, "look": lk, "alpha": alpha})
		# bonds and parasite tethers
		for bid in o.bonds:
			if int(bid) > o.id and sim.orgs.has(bid):
				var bo: Organism = sim.orgs[bid]
				ci.draw_line(p, session.view_pos(bo), Color(0.6, 1.0, 0.8, 0.5 + 0.2 * sin(time * 5.0)), 4.0, true)
		if o.attach_to >= 0 and sim.orgs.has(o.attach_to):
			ci.draw_line(p, session.view_pos(sim.orgs[o.attach_to]), Color(1.0, 0.5, 0.7, 0.6), 2.5, true)
		if o.effects.has("burst") and not reduce_motion:
			var back: Vector2 = -Vector2.from_angle(rot)
			for s in 3:
				var off: Vector2 = Vector2.from_angle(rot + PI * 0.5) * (s - 1) * o.radius * 0.5
				ci.draw_line(p + back * o.radius + off, p + back * (o.radius + 26.0 + 8.0 * sin(time * 30.0 + s)) + off, Color(1, 1, 1, 0.35), 2.0)
		if o.effects.has("grace"):
			ci.draw_arc(p, o.radius + 9.0 + (0.0 if reduce_motion else 2.0 * sin(time * 6.0)), 0.0, TAU, 40, Color(0.75, 0.95, 1.0, 0.55), 2.0, true)
		if o.effects.has("stun"):
			for s in 3:
				var sa: float = time * 5.0 + TAU * s / 3.0
				ci.draw_circle(p + Vector2(cos(sa) * o.radius, -o.radius - 8.0 + sin(sa) * 4.0), 3.0, Color(1.0, 0.95, 0.4))
		if o.owner >= 0 or o.is_boss or (o.brain is Brain and (o.brain as Brain).is_bot) or (session.kind != "local" and o.name != "" and o.species == ""):
			names.append(o)
		elif me != null and o != me and shape_cues and me.owner >= 0:
			# quick threat read for wild organisms: bigger predators get a small warning chevron
			if float(o.stats.get("power", 0.0)) > float(me.stats.get("power", 0.0)) * 1.25 and int(o.type_counts.get("offensive", 0)) > 0:
				var tp: Vector2 = p + Vector2(0, -o.radius - 14.0)
				ci.draw_colored_polygon(PackedVector2Array([tp + Vector2(-7, -8), tp + Vector2(7, -8), tp + Vector2(0, 4)]), Color(1.0, 0.4, 0.35, 0.85))
	# viruses
	var vr: float = view_radius() + 40.0
	for v in sim.viruses:
		var vp := Vector2(v["x"], v["y"])
		if absf(vp.x - cam.x) > vr or absf(vp.y - cam.y) > vr:
			continue
		var vc: Color = _virus_col.get(v["v"], Color(0.8, 0.5, 1.0))
		var va: float = time * 1.5 + vp.x * 0.05
		var pts := PackedVector2Array()
		for s in 7:
			pts.append(vp + Vector2.from_angle(va + TAU * s / 6.0) * 4.2)
		ci.draw_texture_rect(_glow, Rect2(vp - Vector2(11, 11), Vector2(22, 22)), false, Color(vc.r, vc.g, vc.b, 0.5))
		ci.draw_polyline(pts, vc, 1.6, true)
		for s in 6:
			var sd: Vector2 = Vector2.from_angle(va + TAU * s / 6.0)
			ci.draw_line(vp + sd * 4.2, vp + sd * 7.0, vc, 1.2)
	# particles
	for p2 in _fx:
		var f: float = clampf(float(p2[4]) / float(p2[5]), 0.0, 1.0)
		var pc: Color = p2[7]
		var pos := Vector2(p2[0], p2[1])
		match int(p2[8]):
			0:
				ci.draw_circle(pos, float(p2[6]) * (0.4 + f * 0.6), Color(pc.r, pc.g, pc.b, pc.a * f))
			1:
				ci.draw_arc(pos, float(p2[6]) * (1.0 - f * f), 0.0, TAU, 28, Color(pc.r, pc.g, pc.b, pc.a * f), 2.0 + 3.0 * f, true)
			2:
				var fs: int = int(float(p2[6]) / maxf(zoom, 0.6)) + 4
				var w: float = _font.get_string_size(String(p2[9]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
				ci.draw_string_outline(_font, pos - Vector2(w * 0.5, 0), String(p2[9]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 4, Color(0, 0, 0, 0.7 * f))
				ci.draw_string(_font, pos - Vector2(w * 0.5, 0), String(p2[9]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(pc.r, pc.g, pc.b, f))
	# names, relation markers, boss health
	var fsz: int = int(clampf(15.0 / maxf(zoom, 0.5), 12.0, 30.0))
	for o in names:
		var p3: Vector2 = session.view_pos(o) + Vector2(0, -o.radius - 16.0 / maxf(zoom, 0.6))
		var nm: String = o.name if o.name != "" else "?"
		var rel: Color = Color(0.92, 0.97, 0.96)
		var hostile: bool = me != null and o != me and sim.hostile(me, o)
		if o == me:
			rel = UI.ACCENT
		elif o.is_boss:
			rel = Color(1.0, 0.45, 0.4)
		elif hostile:
			rel = Color(1.0, 0.72, 0.66)
		elif me != null:
			rel = Color(0.6, 1.0, 0.7)
		var w2: float = _font.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fsz).x
		ci.draw_string_outline(_font, p3 - Vector2(w2 * 0.5, 0), nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fsz, 4, Color(0, 0, 0, 0.6))
		ci.draw_string(_font, p3 - Vector2(w2 * 0.5, 0), nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fsz, rel)
		if shape_cues and o != me and me != null:
			var mp: Vector2 = p3 - Vector2(w2 * 0.5 + fsz * 0.7, fsz * 0.35)
			var ms: float = fsz * 0.32
			if o.is_boss:
				ci.draw_colored_polygon(PackedVector2Array([mp + Vector2(0, -ms), mp + Vector2(ms, 0), mp + Vector2(0, ms), mp + Vector2(-ms, 0)]), rel)
			elif hostile:
				ci.draw_colored_polygon(PackedVector2Array([mp + Vector2(-ms, -ms), mp + Vector2(ms, -ms), mp + Vector2(0, ms)]), rel)
			else:
				ci.draw_arc(mp, ms, 0.0, TAU, 12, rel, 2.0, true)
		if o.is_boss:
			var bw: float = maxf(o.radius * 1.6, 80.0)
			var bp: Vector2 = p3 + Vector2(-bw * 0.5, 6.0)
			ci.draw_rect(Rect2(bp, Vector2(bw, 7.0)), Color(0, 0, 0, 0.6))
			ci.draw_rect(Rect2(bp, Vector2(bw * clampf(o.hp_cache, 0.0, 1.0), 7.0)), Color(1.0, 0.35, 0.3))
