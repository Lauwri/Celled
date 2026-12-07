class_name WorldMap
extends RefCounted
## Procedural biome layout and environmental sampling (temperature, light, oxygen, nutrients, currents).

var size: float = 4096.0
var seed: int = 0
var vents: Array[Vector2] = []
var phase: Array[float] = []
var collapsed: Dictionary = {}     # biome id -> collapse level 0..1 (deathmatch pressure)
var _b: Array = []                 # biome defs in fixed order: sunlit, sediment, vents, depths
var _lay: Dictionary = {}


func setup(p_size: float, p_seed: int) -> void:
	size = p_size
	seed = p_seed
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed * 7919 + 13
	phase = []
	for _i in 6:
		phase.append(rng.randf() * TAU)
	_b = [Content.biomes["sunlit"], Content.biomes["sediment"], Content.biomes["vents"], Content.biomes["depths"]]
	_lay = Content.biome_cfg["layout"]
	vents = []
	var vc: Dictionary = Content.biome_cfg["vents"]
	var tries: int = 0
	while vents.size() < int(vc["count"]) and tries < 400:
		tries += 1
		var p := Vector2(rng.randf_range(0.55, 0.95) * size, rng.randf_range(0.4, 0.66) * size)
		if biome_at(p) == "vents":
			vents.append(p)


## Blend weights for [sunlit, sediment, vents, depths] at a position.
func weights(p: Vector2) -> Array[float]:
	var u: float = p.x / size
	var v: float = p.y / size
	var warp: float = float(_lay["warp"])
	var d: float = v + warp * sin(u * 9.0 + phase[0]) + warp * 0.5 * sin(u * 23.0 + phase[1])
	var s: float = u + warp * sin(v * 11.0 + phase[2]) + warp * 0.5 * sin(v * 19.0 + phase[3])
	var bl: float = float(_lay["blend"])
	var w_sun: float = 1.0 - smoothstep(float(_lay["sunlit_depth"]) - bl, float(_lay["sunlit_depth"]) + bl, d)
	var w_deep: float = smoothstep(float(_lay["depths_depth"]) - bl, float(_lay["depths_depth"]) + bl, d)
	var mid: float = maxf(1.0 - w_sun - w_deep, 0.0)
	var right: float = smoothstep(0.5 - bl, 0.5 + bl, s)
	return [w_sun, mid * (1.0 - right), mid * right, w_deep]


func biome_at(p: Vector2) -> String:
	var w: Array[float] = weights(p)
	var best: int = 0
	for i in 4:
		if w[i] > w[best]:
			best = i
	return _b[best]["id"]


func biome_index(p: Vector2) -> int:
	var w: Array[float] = weights(p)
	var best: int = 0
	for i in 4:
		if w[i] > w[best]:
			best = i
	return best


func current_at(p: Vector2, t: float) -> Vector2:
	var a: float = sin(p.x * 0.0021 + phase[4] + t * 0.05) * 2.2 + cos(p.y * 0.0017 + phase[5] - t * 0.04) * 2.2
	return Vector2(cos(a), sin(a))


## Full environmental sample. `zones` are active event zones (see Ecosystem).
func sample(p: Vector2, t: float, zones: Array) -> Dictionary:
	var w: Array[float] = weights(p)
	var temp: float = 0.0
	var light: float = 0.0
	var oxy: float = 0.0
	var nut: float = 0.0
	var chem: float = 0.0
	var cur: float = 0.0
	var toxic: float = 0.0
	var best: int = 0
	for i in 4:
		var b: Dictionary = _b[i]
		var wi: float = w[i]
		temp += float(b["temperature"]) * wi
		light += float(b["light"]) * wi
		oxy += float(b["oxygen"]) * wi
		nut += float(b["nutrient"]) * wi
		chem += float(b["chem"]) * wi
		cur += float(b["current"]) * wi
		if wi > w[best]:
			best = i
	var bid: String = _b[best]["id"]
	var vr: float = float(Content.biome_cfg["vents"]["radius"])
	for vp in vents:
		var d2: float = vp.distance_squared_to(p)
		if d2 < vr * vr:
			var k: float = 1.0 - sqrt(d2) / vr
			temp += float(Content.biome_cfg["vents"]["heat"]) * k
			chem += 0.8 * k
	# static toxic pockets from biome definition (deterministic noise)
	var tb: float = float(_b[best]["toxic"])
	if tb > 0.0:
		var n: float = sin(p.x * 0.006 + phase[1]) * cos(p.y * 0.007 + phase[3])
		if n > 0.82:
			toxic = tb * 2.0
	var cur_vec: Vector2 = current_at(p, t) * cur
	var collapse: float = float(collapsed.get(bid, 0.0))
	var food_rate: float = 1.0
	var virus_rate: float = 1.0
	for z in zones:
		if not z["active"]:
			continue
		var zd2: float = Vector2(z["x"], z["y"]).distance_squared_to(p)
		var zr: float = z["r"]
		if zd2 > zr * zr:
			continue
		var fx: Dictionary = z["fx"]
		var fall: float = clampf((1.0 - sqrt(zd2) / zr) * 3.0, 0.0, 1.0)
		if fx.has("oxygen"):
			oxy += float(fx["oxygen"]) * fall
		if fx.has("temperature"):
			temp += float(fx["temperature"]) * fall
		if fx.has("toxic"):
			toxic += float(fx["toxic"]) * fall
		if fx.has("current"):
			cur_vec += Vector2(cos(float(z["a"])), sin(float(z["a"]))) * float(fx["current"]) * fall
		if fx.has("food_rate"):
			food_rate *= float(fx["food_rate"])
		if fx.has("virus_rate"):
			virus_rate *= float(fx["virus_rate"])
	if collapse > 0.0:
		oxy *= 1.0 - collapse
		food_rate *= 1.0 - collapse * 0.9
	return {"biome": bid, "bi": best, "temp": temp, "light": clampf(light, 0.0, 1.0), "oxygen": clampf(oxy, 0.0, 1.0), "nutrient": nut,
		"chem": chem, "cur": cur_vec, "toxic": toxic, "collapse": collapse, "food_rate": food_rate, "virus_rate": virus_rate}
