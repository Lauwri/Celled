class_name Sim
extends RefCounted
## The gameplay simulation. Pure data + fixed timestep; used unchanged by offline play, the
## authoritative server, AI-only headless simulations and tests. Has no scene-tree dependencies.

const SAVE_VERSION: int = 2
const _FWD: Array[int] = [1, 4095, 4096, 4097]   # grid key offsets: E, SW, S, SE

var seed: int = 0
var rng := RandomNumberGenerator.new()
var tick: int = 0
var time: float = 0.0
var dt: float = 1.0 / 30.0
var size: float = 4096.0
var mode: String = "solo"
var cfg: Dictionary = {}
var diff: Dictionary = {}
var difficulty: String = "normal"

var orgs: Dictionary = {}           # id -> Organism
var list: Array[Organism] = []
var next_id: int = 1
var food: FoodField
var map: WorldMap
var eco: Ecosystem
var viruses: Array = []             # {x, y, vx, vy, v, ttl, s}
var clouds: Array = []              # {x, y, r, ttl, dps, owner, team, lin}
var events: Array = []              # presentation / replay / achievement events, drained by the consumer
var viewers: Array[Vector2] = []    # positions that need full simulation detail
var grid: Dictionary = {}
var dirty: Dictionary = {}          # organisms whose cell graph changed this tick
var pending_bonds: Dictionary = {}  # "a:b" -> expiry time (consent handshake)
var deaths: Array = []              # ids removed this tick (for mode logic)
var perf_usec: int = 0
var perf: Dictionary = {"eco": 0, "think": 0, "orgs": 0, "collide": 0, "misc": 0}   # cumulative microseconds per phase
var _org_cell: float = 256.0
var _far2: float = 0.0
var _far_iv: int = 4


func setup(p_mode: String, p_seed: int, opts: Dictionary = {}) -> void:
	Content.ensure()
	mode = p_mode
	seed = p_seed
	rng.seed = p_seed
	var bal: Dictionary = Content.balance
	dt = 1.0 / float(bal["tick_rate"])
	cfg = bal["worlds"].get(p_mode, bal["worlds"]["solo"]).duplicate()
	for k in opts:
		cfg[k] = opts[k]
	size = float(cfg["size"])
	difficulty = String(cfg.get("difficulty", "normal"))
	diff = bal["difficulty"].get(difficulty, bal["difficulty"]["normal"])
	_org_cell = float(bal["org_cell"])
	_far2 = pow(float(bal["lod_far_distance"]), 2.0)
	_far_iv = int(bal["lod_far_interval"])
	food = FoodField.new()
	food.setup(size, int(float(bal["food_cap"]) * pow(size / 6400.0, 2.0)) + 200)
	map = WorldMap.new()
	map.setup(size, p_seed)
	eco = Ecosystem.new()
	eco.setup(self, bool(cfg.get("populate", true)))


func emit(kind: String, data: Dictionary = {}) -> void:
	if events.size() > 1500:
		events = events.slice(750)
	data["k"] = kind
	data["tick"] = tick
	events.append(data)


func drain_events() -> Array:
	var e: Array = events
	events = []
	return e


# ---------------------------------------------------------------- organisms

func add_organism(o: Organism) -> void:
	orgs[o.id] = o
	list.append(o)


func new_id() -> int:
	next_id += 1
	return next_id - 1


func spawn(genome: Genome, p: Vector2, species: String = "") -> Organism:
	var o: Organism = Organism.create(new_id(), genome, p)
	o.species = species
	o.rot = rng.randf() * TAU
	add_organism(o)
	return o


func spawn_player(slot: int, genome: Genome, p: Vector2, team: int = 0, pname: String = "") -> Organism:
	var o: Organism = spawn(genome, p)
	o.owner = slot
	o.team = team
	o.name = pname
	return o


func get_org(id: int) -> Organism:
	return orgs.get(id)


func player_org(slot: int) -> Organism:
	for o in list:
		if o.owner == slot and o.alive:
			return o
	return null


func hostile(a: Organism, b: Organism) -> bool:
	if a.id == b.id or a.lineage == b.lineage:
		return false
	if a.team != 0 and a.team == b.team:
		return false
	return not a.bonds.has(b.id)


func safe_spawn_point(min_dist: float, biome: String = "") -> Vector2:
	var best := Vector2(size * 0.5, size * 0.2)
	for _i in 24:
		var p := Vector2(rng.randf_range(120.0, size - 120.0), rng.randf_range(120.0, size - 120.0))
		if biome != "" and map.biome_at(p) != biome:
			continue
		best = p
		var ok: bool = true
		for o in query_orgs(p, min_dist):
			if o.stats["power"] > 3.0 or o.owner >= 0:
				ok = false
				break
		if ok:
			return p
	return best


# ---------------------------------------------------------------- spatial

func _rebuild_grid() -> void:
	for k in grid:
		grid[k].clear()
	for o in list:
		if not o.alive:
			continue
		var key: int = int(o.pos.x / _org_cell) + int(o.pos.y / _org_cell) * 4096
		var arr = grid.get(key)
		if arr == null:
			grid[key] = [o]
		else:
			arr.append(o)


func query_orgs(p: Vector2, r: float) -> Array[Organism]:
	var out: Array[Organism] = []
	var x0: int = int((p.x - r) / _org_cell)
	var x1: int = int((p.x + r) / _org_cell)
	var y0: int = int((p.y - r) / _org_cell)
	var y1: int = int((p.y + r) / _org_cell)
	var r2: float = r * r
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var arr = grid.get(x + y * 4096)
			if arr == null:
				continue
			for o in arr:
				if o.alive and o.pos.distance_squared_to(p) <= r2 + o.radius * o.radius:
					out.append(o)
	return out


func is_near_viewer(p: Vector2) -> bool:
	for v in viewers:
		if v.distance_squared_to(p) < _far2:
			return true
	return false


# ---------------------------------------------------------------- main step

func step() -> void:
	var t0: int = Time.get_ticks_usec()
	tick += 1
	time += dt
	deaths.clear()
	eco.step(dt)
	_rebuild_grid()
	var t1: int = Time.get_ticks_usec()
	var think_base: int = maxi(int(float(Content.balance["ai_think_ticks"]) * float(diff["think_mul"])), 2)
	var n: int = list.size()
	var has_viewers: bool = not viewers.is_empty()
	var think_usec: int = 0
	for i in n:
		var o: Organism = list[i]
		if not o.alive:
			continue
		var near: bool = o.owner >= 0 or o.is_boss or (has_viewers and is_near_viewer(o.pos))
		if o.brain != null and (tick + o.id * 3) % (think_base if near else think_base * 3) == 0:
			var tt: int = Time.get_ticks_usec()
			o.brain.think(self, o)
			think_usec += Time.get_ticks_usec() - tt
		if near:
			_step_org(o, dt, true)
		elif (tick + o.id) % _far_iv == 0:
			_step_org(o, dt * _far_iv, false)
	var t2: int = Time.get_ticks_usec()
	_collide()
	var t3: int = Time.get_ticks_usec()
	Infection.step_particles(self)
	_step_clouds()
	_resolve_dirty()
	_cleanup()
	var t4: int = Time.get_ticks_usec()
	perf_usec = t4 - t0
	perf["eco"] += t1 - t0
	perf["think"] += think_usec
	perf["orgs"] += t2 - t1 - think_usec
	perf["collide"] += t3 - t2
	perf["misc"] += t4 - t3


## Effective swimming speed right now. Pure: shared by the authoritative step and client prediction.
static func speed_of(o: Organism, env: Dictionary) -> float:
	var st: Dictionary = o.stats
	var eff: Dictionary = o.effects
	var bal: Dictionary = Content.balance
	var sp: float = st["speed"]
	if eff.has("stun"):
		return 0.0
	if eff.has("burst"):
		sp *= float(Content.abilities["burst"]["speed_mul"])
	if eff.has("camo"):
		sp *= float(Content.abilities["camouflage"]["speed_mul"])
	if eff.has("slow"):
		sp *= 0.55
	if o.starving:
		sp *= 0.65
	if float(env["temp"]) < float(bal["temp_ok_low"]) - float(st["cold_tol"]):
		sp *= 0.78
	if float(env["oxygen"]) < float(bal["oxygen_ok"]) and not o.flags.has("anaerobic"):
		sp *= 0.85
	return sp


## One step of free-swimming motion. Pure apart from `o`: shared with client prediction.
static func integrate_motion(o: Organism, mv: Vector2, sp: float, cur: Vector2, d: float, world: float) -> void:
	var st: Dictionary = o.stats
	if mv.length_squared() > 1.0:
		mv = mv.normalized()
	o.vel += (mv * sp - o.vel) * minf(1.0, float(st["accel_f"]) * d)
	o.pos += (o.vel + cur * (1.0 - float(st["current_grip"])) + o.push) * d
	o.push *= maxf(0.0, 1.0 - 3.5 * d)
	if mv.length_squared() > 0.01 and sp > 0.0:
		o.rot = rotate_toward(o.rot, mv.angle(), float(st["turn_f"]) * d)
	o.pos.x = clampf(o.pos.x, o.radius, world - o.radius)
	o.pos.y = clampf(o.pos.y, o.radius, world - o.radius)


func _step_org(o: Organism, d: float, near: bool) -> void:
	var st: Dictionary = o.stats
	var bal: Dictionary = Content.balance
	o.age += d
	if o.div_cd > 0.0:
		o.div_cd -= d
	if o.repro_cd > 0.0:
		o.repro_cd -= d
	if not o.cooldowns.is_empty():
		for k in o.cooldowns.keys():
			o.cooldowns[k] = float(o.cooldowns[k]) - d
			if float(o.cooldowns[k]) <= 0.0:
				o.cooldowns.erase(k)
	if not o.effects.is_empty():
		for k in o.effects.keys():
			o.effects[k] = float(o.effects[k]) - d
			if float(o.effects[k]) <= 0.0:
				o.effects.erase(k)
	# --- environment (sampled a few times per second)
	if o.env.is_empty() or (tick + o.id) % 6 == 0 or (not near and ((tick + o.id) / _far_iv) % 3 == 0):
		o.env = map.sample(o.pos, time, eco.zones)
		var bid: String = o.env["biome"]
		if not o.visited.has(bid):
			o.dna += Content.b("biome_discovery_dna") * (1.0 if o.visited.size() > 0 else 0.0)
			if o.owner >= 0:
				emit("biome", {"id": o.id, "biome": bid})
		o.biome = bid
	o.visited[o.biome] = float(o.visited.get(o.biome, 0.0)) + d
	var env: Dictionary = o.env
	var eff: Dictionary = o.effects
	# --- abilities
	if o.input_abilities != 0:
		for slot in o.abilities.size():
			if o.input_abilities & (1 << slot):
				Combat.use_ability(self, o, o.abilities[slot])
		o.input_abilities = 0
	# --- movement
	var mv: Vector2 = o.input_move
	if mv.length_squared() > 1.0:
		mv = mv.normalized()
	if eff.has("stun"):
		mv = Vector2.ZERO
	if eff.has("camo"):
		o.energy -= float(Content.abilities["camouflage"]["drain"]) * d
		if o.energy <= 0.5:
			eff.erase("camo")
	var sp: float = speed_of(o, env)
	var temp: float = env["temp"]
	var cold: bool = temp < float(bal["temp_ok_low"]) - float(st["cold_tol"])
	var low_oxy: bool = float(env["oxygen"]) < float(bal["oxygen_ok"]) and not o.flags.has("anaerobic")
	var prev_vel: Vector2 = o.vel
	if o.attach_to >= 0:
		var host: Organism = orgs.get(o.attach_to)
		if host == null or not host.alive:
			o.attach_to = -1
		else:
			o.pos = host.pos + o.attach_off.rotated(host.rot)
			o.vel = host.vel
			Combat.parasite_drain(self, o, host, d)
	else:
		integrate_motion(o, mv, sp, env["cur"], d, size)
		if mv.length_squared() > 0.01:
			o.energy -= float(st["move_cost_f"]) * mv.length_squared() * (2.2 if eff.has("burst") else 1.0) * d
	o.pos.x = clampf(o.pos.x, o.radius, size - o.radius)
	o.pos.y = clampf(o.pos.y, o.radius, size - o.radius)
	if eff.has("suction"):
		Combat.suction(self, o, d)
	# --- soft-body deformation (only where someone can see it)
	if near and o.cells.size() > 1:
		var acc: Vector2 = ((o.vel - prev_vel) / maxf(d, 0.001)).rotated(-o.rot)
		var inv_r: float = 1.0 / maxf(o.radius, 1.0)
		for c in o.cells:
			var lag: float = 0.012 * (0.3 + c.rest.length() * inv_r)
			c.off_v += (c.off * -60.0 - c.off_v * 9.0 - acc * lag * 60.0) * d
			c.off += c.off_v * d
			if c.off.length_squared() > 49.0:
				c.off = c.off.normalized() * 7.0
	o.update_world()
	# --- metabolism
	var e_in: float = float(st["photo"]) * float(env["light"]) + float(st["chemo"]) * float(env["chem"])
	var upkeep: float = float(st["upkeep"]) * (1.3 if cold else 1.0)
	o.energy += (e_in - upkeep) * d
	if e_in > 0.0:
		o.count("energy_made", e_in * d)
	if float(st["absorb"]) > 0.0:
		var got: float = eco.take_nutrient(o.pos, float(st["absorb"]) * float(env["nutrient"]) * sqrt(o.cells.size()) * d)
		o.biomass += got
	if low_oxy:
		o.energy -= float(bal["anoxia_energy_drain"]) * (1.0 - float(env["oxygen"]) / float(bal["oxygen_ok"])) * d
		o.count("anoxia_time", d)
	var ecap: float = st["energy_cap"]
	if o.energy > ecap:
		o.biomass += (o.energy - ecap) * float(bal["overflow_to_biomass"])
		o.energy = ecap
	o.starving = false
	if o.energy < 0.0:
		var ratio: float = bal["biomass_to_energy"]
		var burn: float = minf(o.biomass, -o.energy / ratio)
		o.biomass -= burn
		o.energy += burn * ratio
		if o.energy < -0.001:
			o.energy = 0.0
			o.starving = true
			o.count("starve_time", d)
			var victim: Cell = _outer_cell(o)
			if victim != null:
				Combat.damage(self, o, victim, float(bal["starve_dps"]) * (1.0 - 0.5 * float(st["starve_res"])) * maxf(1.0, o.cells.size() * 0.5) * d, "starve", null)
	o.biomass = clampf(o.biomass, 0.0, float(st["biomass_cap"]))
	# --- environmental hazards
	var stress: float = 0.0
	var hot: float = temp - float(bal["temp_ok_high"]) - float(st["heat_tol"])
	if hot > 0.0:
		stress = maxf(stress, minf(hot * 4.0, 1.0))
		o.count("heat_time", d)
		var hc: Cell = o.cells[rng.randi() % o.cells.size()]
		Combat.damage(self, o, hc, float(bal["temp_dps"]) * minf(hot * 4.0, 2.5) * d, "heat", null)
	var tox: float = float(env["toxic"])
	if tox > 0.0:
		o.count("toxin_time", d)
		if float(st["toxin_res"]) < 0.65:
			stress = maxf(stress, minf(tox, 1.0))
		var tc: Cell = o.cells[rng.randi() % o.cells.size()]
		Combat.damage(self, o, tc, float(bal["toxic_dps"]) * tox * d, "toxin", null)
	var col: float = float(env["collapse"])
	if col > 0.0:
		stress = maxf(stress, col)
		var cc: Cell = o.cells[rng.randi() % o.cells.size()]
		var res: float = (0.25 if o.flags.has("anaerobic") else 0.0) + 0.25 * float(st["toxin_res"])
		Combat.damage(self, o, cc, float(bal["collapse_dps"]) * col * (1.0 - res) * maxf(1.0, o.cells.size() * 0.25) * d, "env", null)
		o.energy = maxf(o.energy - 2.0 * col * d, 0.0)
	if low_oxy:
		stress = maxf(stress, 0.5)
	if cold:
		stress = maxf(stress, 0.3)
	o.stress = stress
	if eff.has("poison"):
		var pc: Cell = o.cells[rng.randi() % o.cells.size()]
		Combat.damage(self, o, pc, float(eff.get("poison_dps", 4.0)) * d, "toxin", orgs.get(int(eff.get("poison_src", -1))))
	# --- feeding
	_feed(o, near)
	# --- slow processes: regeneration, regrowth, infections, evolution milestones
	if (near and (tick + o.id) % 6 == 0) or (not near and ((tick + o.id) / _far_iv) % 2 == 0):
		var sd: float = d * 2.0 if not near else dt * 6.0
		_regen(o, sd)
		Infection.step_org(self, o, sd)
		if o.offers.is_empty() and o.dna >= Content.b("evo_base") and Evolution.update_offers(o, rng) and o.owner >= 0:
			emit("offer", {"id": o.id})


func _outer_cell(o: Organism) -> Cell:
	var best: Cell = null
	var bd: float = -1.0
	for c in o.cells:
		if c.hp <= 0.0:
			continue
		var dd: float = c.rest.length_squared() - (100000.0 if c.type == "core" else 0.0)
		if best == null or dd > bd:
			bd = dd
			best = c
	return best


func _feed(o: Organism, near: bool) -> void:
	var st: Dictionary = o.stats
	var er: float = st["eat_range"]
	var reach: float = o.radius + er + 7.0
	var cand: Array = food.query(o.pos, reach)
	if cand.is_empty():
		return
	var reach2: float = reach * reach
	var precise: bool = o.cells.size() > 2
	var eaten: Array = []
	for i in cand:
		var fx: float = food.px[i]
		var fy: float = food.py[i]
		var dx: float = fx - o.pos.x
		var dy: float = fy - o.pos.y
		if dx * dx + dy * dy > reach2:
			continue
		if precise:
			var hit: bool = false
			for c in o.cells:
				var rr: float = c.radius + er + 7.0
				var cx: float = fx - c.wpos.x
				var cy: float = fy - c.wpos.y
				if cx * cx + cy * cy < rr * rr:
					hit = true
					break
			if not hit:
				continue
		eaten.append(i)
	for i in eaten:
		eat(o, i, near)


func eat(o: Organism, i: int, near: bool = true) -> void:
	var fd: Dictionary = Content.foods[food.type[i]]
	var st: Dictionary = o.stats
	var kind: String = fd["kind"]
	var eff: float = st["digest"]
	if kind == "debris":
		eff *= float(st["scavenge"])
	elif kind == "meat":
		eff *= minf(1.25, 0.8 + (float(st["scavenge"]) - 0.45) * 0.6)
	o.biomass = minf(o.biomass + float(fd["biomass"]) * eff, float(st["biomass_cap"]))
	o.energy = minf(o.energy + float(fd["energy"]) * eff, float(st["energy_cap"]))
	var gain: float = float(fd["dna"]) * float(st["dna_gain"])
	o.dna += gain
	o.score += float(fd["biomass"]) * 0.5 + gain
	o.count("eaten_" + kind)
	o.count("eaten")
	if kind == "debris" and o.species != "" and Content.species[o.species]["tags"].has("decomposer"):
		eco.add_nutrient(o.pos, 1.5)
	if near:
		emit("eat", {"id": o.id, "x": food.px[i], "y": food.py[i], "f": int(food.type[i])})
	food.remove(i)


func _regen(o: Organism, d: float) -> void:
	var st: Dictionary = o.stats
	var hp_sum: float = 0.0
	var hp_max: float = 0.0
	var infected: bool = false
	for c in o.cells:
		hp_sum += c.hp
		hp_max += c.max_hp
		if not c.inf.is_empty():
			infected = true
	o.hp_cache = hp_sum / maxf(hp_max, 1.0)
	if o.starving:
		return
	var rate: float = float(st["regen"]) * float(st["regen_scale"])
	if infected:
		rate *= 0.6
	var local: float = float(st["local_regen"]) / maxf(float(o.type_counts.get("regenerative", 0)), 1.0)
	var cost: float = Content.b("regen_biomass_cost")
	var healed: float = 0.0
	for c in o.cells:
		c.age += d
		if c.flash > 0.0:
			c.flash -= d
		if c.hp >= c.max_hp or c.hp <= 0.0:
			continue
		var r: float = rate
		if local > 0.0:
			for nb in Hex.DIRS:
				var ncell: Cell = o.cell_map.get(c.h + nb)
				if ncell != null and ncell.type == "regenerative":
					r += local
		var heal: float = minf(r * d, c.max_hp - c.hp)
		if o.biomass < heal * cost:
			break
		o.biomass -= heal * cost
		c.hp += heal
		healed += heal
	if healed > 0.0:
		o.count("healed", healed)
	# regrow lost blueprint cells once out of combat
	if o.missing.is_empty() or time - o.last_hit_t < 4.0:
		return
	var delay: float = Content.b("regrow_delay") / (1.0 + float(st["regrow_scale"]) + float(o.type_counts.get("regenerative", 0)) * 0.25)
	var bp: Dictionary = o.genome.blueprint_map()
	for hx in o.missing.keys():
		if not bp.has(hx) or o.cell_map.has(hx):
			o.missing.erase(hx)
			continue
		o.missing[hx] = float(o.missing[hx]) + d
		if float(o.missing[hx]) < delay:
			continue
		var adjacent: bool = false
		for nb in Hex.DIRS:
			if o.cell_map.has(hx + nb):
				adjacent = true
				break
		var price: float = float(Content.cells[bp[hx]]["cost"]) * Content.b("regrow_cost_frac")
		if adjacent and o.biomass >= price + 2.0 and o.cells.size() < Evolution.max_cells(o):
			o.biomass -= price
			var nc: Cell = o.add_cell(hx, bp[hx], false)
			if nc != null:
				nc.hp = nc.max_hp * 0.4
				o.update_world()
				emit("regrow", {"id": o.id, "x": nc.wpos.x, "y": nc.wpos.y})
			return


# ---------------------------------------------------------------- collisions

func _collide() -> void:
	for key in grid:
		var arr: Array = grid[key]
		var n: int = arr.size()
		if n == 0:
			continue
		# pairs inside this grid cell
		if n > 1:
			for i in n:
				var a: Organism = arr[i]
				for j in range(i + 1, n):
					var b: Organism = arr[j]
					var rr: float = a.radius + b.radius
					if a.pos.distance_squared_to(b.pos) < rr * rr and a.alive and b.alive:
						Combat.interact(self, a, b, dt)
		# pairs with the four "forward" neighbour cells (each unordered cell pair is visited once)
		for off in _FWD:
			var other = grid.get(key + off)
			if other == null or other.is_empty():
				continue
			for a2 in arr:
				for b2 in other:
					var rr2: float = a2.radius + b2.radius
					if a2.pos.distance_squared_to(b2.pos) < rr2 * rr2 and a2.alive and b2.alive:
						Combat.interact(self, a2, b2, dt)
	# colony bonds behave like elastic tethers between organisms
	for o in list:
		if o.bonds.is_empty() or not o.alive:
			continue
		for bid in o.bonds.duplicate():
			var b: Organism = orgs.get(bid)
			if b == null or not b.alive:
				o.bonds.erase(bid)
				continue
			if b.id < o.id:
				continue
			Combat.bond_constraint(self, o, b, dt)


func _step_clouds() -> void:
	if clouds.is_empty():
		return
	var i: int = clouds.size() - 1
	while i >= 0:
		var c: Dictionary = clouds[i]
		c["ttl"] = float(c["ttl"]) - dt
		if float(c["ttl"]) <= 0.0:
			clouds.remove_at(i)
		elif tick % 3 == 0:
			var cp := Vector2(c["x"], c["y"])
			var src: Organism = orgs.get(int(c["owner"]))
			for o in query_orgs(cp, float(c["r"])):
				if o.id == int(c["owner"]) or o.lineage == int(c["lin"]) or (int(c["team"]) != 0 and o.team == int(c["team"])):
					continue
				for cell in o.cells:
					if cell.wpos.distance_squared_to(cp) < pow(float(c["r"]) + cell.radius, 2.0):
						Combat.damage(self, o, cell, float(c["dps"]) * dt * 3.0 / maxf(1.0, sqrt(o.cells.size())), "toxin", src)
				o.count("toxin_time", dt * 3.0)
		i -= 1


# ---------------------------------------------------------------- structure / death

func mark_dirty(o: Organism) -> void:
	dirty[o.id] = o


func _resolve_dirty() -> void:
	if dirty.is_empty():
		return
	var todo: Array = dirty.values()
	dirty = {}
	for o in todo:
		if o.alive:
			_resolve_structure(o)


func _resolve_structure(o: Organism) -> void:
	var removed: bool = false
	var i: int = o.cells.size() - 1
	while i >= 0:
		var c: Cell = o.cells[i]
		if c.hp <= 0.0:
			_cell_destroyed(o, c)
			removed = true
		i -= 1
	if not removed:
		return
	if o.cells.is_empty():
		kill(o)
		return
	if not o.has_vital():
		var promoted: bool = false
		if o.flags.has("distributed_vital"):
			var cand: Cell = null
			for c in o.cells:
				if cand == null or (c.type == "structural" and cand.type != "structural") or (c.type == cand.type and c.rest.length_squared() < cand.rest.length_squared()):
					cand = c
			if cand != null:
				_promote_core(o, cand)
				promoted = true
				emit("promote", {"id": o.id, "x": o.pos.x, "y": o.pos.y})
		if not promoted:
			kill(o)
			return
	var grps: Array = o.groups()
	if grps.size() > 1:
		var main: Array = grps[0]
		var main_score: int = -1
		for g in grps:
			var sc: int = g.size()
			for c in g:
				if c.type == "core":
					sc += 1000
			if g.has(o.cell_map.get(Vector2i.ZERO)):
				sc += 500
			if sc > main_score:
				main_score = sc
				main = g
		for g in grps:
			if g == main:
				continue
			_detach_group(o, g, true)
	o.recalc()
	o.update_world()


func _promote_core(o: Organism, c: Cell) -> void:
	var frac: float = c.hp / c.max_hp
	c.type = "core"
	var d: Dictionary = Content.cells["core"]
	c.radius = float(d["radius"])
	c.upkeep = float(d["upkeep"])
	c.mass = float(d["mass"])
	c.max_hp = float(d["hp"])
	c.hp = c.max_hp * frac
	for bc in o.genome.cells:
		if int(bc[0]) == c.h.x and int(bc[1]) == c.h.y:
			bc[2] = "core"
	o.log_event("promote", "core")


func _cell_destroyed(o: Organism, c: Cell) -> void:
	o.remove_cell(c)
	var in_bp: bool = false
	for bc in o.genome.cells:
		if int(bc[0]) == c.h.x and int(bc[1]) == c.h.y:
			in_bp = true
			break
	if in_bp:
		o.missing[c.h] = 0.0
	o.count("cells_lost")
	_drop_chunks(c.wpos, c.cost * Content.b("chunk_biomass_frac") + 1.5)
	Infection.on_cell_death(self, o, c)
	emit("cell_die", {"id": o.id, "x": c.wpos.x, "y": c.wpos.y, "t": c.type})


func _drop_chunks(p: Vector2, biomass_amount: float) -> void:
	var meat: int = Content.food_index["meat"]
	var n: int = clampi(int(round(biomass_amount / float(Content.foods[meat]["biomass"]))), 1, 4)
	for _i in n:
		food.spawn(meat, p + Vector2(rng.randf_range(-14, 14), rng.randf_range(-14, 14)), true)


## Splits a disconnected group away. It lives on as its own organism when biologically viable.
func _detach_group(o: Organism, g: Array, from_damage: bool) -> Organism:
	var has_core: bool = false
	for c in g:
		if c.type == "core":
			has_core = true
	var viable: bool = has_core or o.flags.has("detachable")
	for c in g:
		o.remove_cell(c)
		if from_damage:
			o.missing[c.h] = 0.0
	if not viable:
		for c in g:
			_drop_chunks(c.wpos, c.cost * Content.b("chunk_biomass_frac") + 1.0)
			Infection.on_cell_death(self, o, c)
			emit("cell_die", {"id": o.id, "x": c.wpos.x, "y": c.wpos.y, "t": c.type})
		return null
	var f := Organism.new()
	f.id = new_id()
	f.genome = o.genome.copy()
	f.genome.loadout = []
	f.species = o.species
	f.lineage = o.lineage
	f.parent_id = o.id
	f.generation = o.generation + 1
	f.team = o.team
	f.rot = o.rot
	f.vel = o.vel
	f.immune_memory = o.immune_memory.duplicate()
	var origin: Cell = g[0]
	for c in g:
		f.cells.append(c)
		if c.type == "core" and origin.type != "core":
			origin = c
	if not has_core:
		_promote_core(f, origin)
	f.recenter(origin)
	f.biomass = 1e9
	f.energy = 1e9
	f.recalc()
	var share: float = float(g.size()) / float(g.size() + o.cells.size())
	f.energy = minf(o.energy * share, float(f.stats["energy_cap"]))
	f.biomass = minf(o.biomass * share, float(f.stats["biomass_cap"]))
	o.energy *= 1.0 - share
	o.biomass *= 1.0 - share
	f.update_world()
	f.push = (f.pos - o.pos).normalized() * 60.0
	f.brain = Brain.for_fragment(self, f, o)
	if o.is_boss:
		f.name = o.name + " fragment"
	add_organism(f)
	emit("fragment", {"id": f.id, "from": o.id, "x": f.pos.x, "y": f.pos.y})
	return f


func kill(o: Organism) -> void:
	if not o.alive:
		return
	o.alive = false
	deaths.append(o.id)
	for c in o.cells:
		_drop_chunks(c.wpos, c.cost * Content.b("chunk_biomass_frac") + 1.0)
		Infection.on_cell_death(self, o, c)
	var debris: int = Content.food_index["debris"]
	for _i in clampi(int(o.biomass / 6.0), 0, 6):
		food.spawn(debris, o.pos + Vector2(rng.randf_range(-1, 1), rng.randf_range(-1, 1)) * o.radius, true)
	var gene: int = Content.food_index["gene"]
	var genes: int = clampi(int(o.dna * 0.3 / 6.0), 0, 4)
	if o.is_boss:
		genes += int(Content.bosses[o.boss_id].get("reward_genes", 8))
	for _i in genes:
		food.spawn(gene, o.pos + Vector2(rng.randf_range(-1, 1), rng.randf_range(-1, 1)) * (o.radius + 20.0), true)
	var killer: Organism = null
	if o.last_hit_by >= 0 and time - o.last_hit_t < 10.0:
		killer = orgs.get(o.last_hit_by)
	if killer != null and killer.alive:
		var reward: float = (Content.b("kill_dna") + Content.b("kill_dna_per_stage") * (o.stage - 1)) * float(killer.stats["dna_gain"])
		if o.is_boss:
			reward += float(Content.bosses[o.boss_id].get("reward_dna", 50))
		killer.dna += reward
		killer.score += 10.0 + 6.0 * o.cells.size() + (200.0 if o.is_boss else 0.0)
		killer.count("kills")
		if o.owner >= 0 or (o.brain != null and o.brain.is_bot):
			killer.count("rival_kills")
		if o.is_boss:
			killer.count("boss_kills")
		if float(o.stats["mass"]) > float(killer.stats["mass"]) * 1.8:
			killer.count("giant_kills")
	for bid in o.bonds:
		var b: Organism = orgs.get(bid)
		if b != null:
			b.bonds.erase(o.id)
	o.bonds = []
	emit("die", {"id": o.id, "x": o.pos.x, "y": o.pos.y, "by": killer.id if killer != null else -1, "owner": o.owner, "cause": o.last_hit_kind,
		"boss": o.boss_id, "cells": o.cells.size(), "name": o.name, "species": o.species,
		"big": killer != null and float(o.stats["mass"]) > float(killer.stats["mass"]) * 1.8})


func _cleanup() -> void:
	if deaths.is_empty():
		return
	var keep: Array[Organism] = []
	for o in list:
		if o.alive:
			keep.append(o)
		else:
			orgs.erase(o.id)
			o.brain = null
	list = keep


# ---------------------------------------------------------------- validated player requests

func set_input(id: int, mv: Vector2, ability_mask: int) -> void:
	var o: Organism = orgs.get(id)
	if o == null:
		return
	if not (is_finite(mv.x) and is_finite(mv.y)):
		mv = Vector2.ZERO
	o.input_move = mv.limit_length(1.0)
	o.input_abilities |= ability_mask & 7


func req_evolve(id: int, mid: String) -> String:
	var o: Organism = orgs.get(id)
	if o == null or not o.alive:
		return "no organism"
	var err: String = Evolution.choose(o, mid)
	if err == "":
		emit("mutate", {"id": id, "m": mid, "x": o.pos.x, "y": o.pos.y, "rarity": Content.mutations[mid]["rarity"]})
	return err


func req_divide(id: int, type: String, slot: Vector2i, auto: bool) -> String:
	var o: Organism = orgs.get(id)
	if o == null or not o.alive:
		return "no organism"
	var prev_stage: int = o.stage
	var err: String = Evolution.divide(o, type, slot, auto)
	if err == "":
		o.update_world()
		emit("divide", {"id": id, "t": type, "x": o.pos.x, "y": o.pos.y})
		if o.stage > prev_stage:
			emit("stage", {"id": id, "stage": o.stage, "x": o.pos.x, "y": o.pos.y})
	return err


func req_edit(id: int, op: String, slot: Vector2i, type: String) -> String:
	var o: Organism = orgs.get(id)
	if o == null or not o.alive:
		return "no organism"
	var err: String = "unknown edit"
	if op == "convert":
		err = Evolution.convert(o, slot, type)
	elif op == "prune":
		err = Evolution.prune(o, slot)
	if err == "":
		o.update_world()
	return err


func req_loadout(id: int, wanted: Array) -> String:
	var o: Organism = orgs.get(id)
	if o == null:
		return "no organism"
	return Evolution.set_loadout(o, wanted)


func reproduce_cost(o: Organism) -> float:
	var total: float = 0.0
	for bc in o.genome.cells:
		total += float(Content.cells[bc[2]]["cost"])
	var disc: float = 1.0 - 0.12 * minf(float(o.stats["fertility"]), 2.0)
	return maxf(Content.b("reproduce_min_biomass"), total * Content.b("reproduce_cost_frac")) * disc


func can_reproduce(o: Organism) -> String:
	if float(o.stats["fertility"]) <= 0.0 and o.cells.size() > 2:
		return "needs a reproductive cell"
	if o.repro_cd > 0.0:
		return "not ready"
	if o.biomass < reproduce_cost(o):
		return "not enough biomass"
	if list.size() >= int(Content.b("organism_cap")) + 40:
		return "ecosystem is full"
	return ""


## Buds a juvenile offspring carrying the parent's genome.
func req_reproduce(id: int) -> String:
	var o: Organism = orgs.get(id)
	if o == null or not o.alive:
		return "no organism"
	var err: String = can_reproduce(o)
	if err != "":
		return err
	o.biomass -= reproduce_cost(o)
	o.repro_cd = Content.b("reproduce_cooldown")
	var g: Genome = o.genome.copy()
	var child := Organism.new()
	child.id = new_id()
	child.genome = g
	child.species = o.species
	child.lineage = o.lineage
	child.parent_id = o.id
	child.generation = o.generation + 1
	child.team = o.team
	child.immune_memory = o.immune_memory.duplicate()
	child.pos = o.pos + Vector2.from_angle(o.rot + PI) * (o.radius + 26.0)
	child.rot = o.rot
	# juvenile body: the cells nearest the core; the rest regrow as it feeds
	var order: Array = g.cells.duplicate()
	order.sort_custom(func(a, b): return Hex.dist(Vector2i(a[0], a[1]), Vector2i.ZERO) < Hex.dist(Vector2i(b[0], b[1]), Vector2i.ZERO))
	var keep: int = maxi(1, int(ceil(order.size() * 0.4)))
	for bc in order:
		var hx := Vector2i(int(bc[0]), int(bc[1]))
		var connected: bool = child.cells.is_empty()
		for nb in Hex.DIRS:
			if child.cell_map.has(hx + nb):
				connected = true
		if child.cells.size() < keep and connected and (hx == Vector2i.ZERO or not child.cells.is_empty()):
			child._make_cell(hx, String(bc[2]))
		else:
			child.missing[hx] = 0.0
	if child.cells.is_empty() or not child.has_vital():
		child.cells.clear()
		child.cell_map.clear()
		child.missing.clear()
		child._make_cell(Vector2i.ZERO, "core")
		for bc in order:
			if Vector2i(int(bc[0]), int(bc[1])) != Vector2i.ZERO:
				child.missing[Vector2i(int(bc[0]), int(bc[1]))] = 0.0
	child.biomass = 1e9
	child.energy = 1e9
	child.recalc()
	for c in child.cells:
		c.hp = c.max_hp
	var gift: float = minf(float(child.stats["energy_cap"]) * 0.7, o.energy * 0.45)
	o.energy -= gift
	child.energy = gift
	child.biomass = 0.0
	child.update_world()
	child.brain = Brain.for_fragment(self, child, o)
	add_organism(child)
	o.count("offspring")
	o.log_event("offspring", str(child.id))
	emit("reproduce", {"id": o.id, "child": child.id, "x": child.pos.x, "y": child.pos.y})
	return ""


# --- co-operative biology: consent-based bonds, transfers ---------------------------------

func _bond_key(a: int, b: int) -> String:
	return "%d:%d" % [a, b]


## `from` asks `to` to form a colony bond. Completes only when the other side has asked too (explicit consent).
func req_bond(from_id: int, to_id: int) -> String:
	var a: Organism = orgs.get(from_id)
	var b: Organism = orgs.get(to_id)
	if a == null or b == null or not a.alive or not b.alive or a.id == b.id:
		return "no target"
	if hostile(a, b) and not (a.team != 0 and a.team == b.team):
		if not (a.flags.has("symbiotic") or b.flags.has("symbiotic")):
			return "target is not an ally"
	if a.bonds.has(b.id):
		return "already bonded"
	if a.pos.distance_to(b.pos) > a.radius + b.radius + 90.0:
		return "too far away"
	if a.bonds.size() >= 3 or b.bonds.size() >= 3:
		return "too many bonds"
	var other: String = _bond_key(to_id, from_id)
	var b_consents: bool = pending_bonds.has(other) and float(pending_bonds[other]) > time
	if b.owner < 0 and b.brain != null:
		b_consents = b.brain.accepts_bond(self, b, a)
	if b_consents:
		pending_bonds.erase(other)
		a.bonds.append(b.id)
		b.bonds.append(a.id)
		a.count("bonds")
		b.count("bonds")
		emit("bond", {"id": a.id, "other": b.id, "x": (a.pos.x + b.pos.x) * 0.5, "y": (a.pos.y + b.pos.y) * 0.5})
		return ""
	pending_bonds[_bond_key(from_id, to_id)] = time + 12.0
	emit("bond_request", {"id": from_id, "other": to_id})
	return "pending"


func req_unbond(id: int) -> String:
	var a: Organism = orgs.get(id)
	if a == null:
		return "no organism"
	for bid in a.bonds:
		var b: Organism = orgs.get(bid)
		if b != null:
			b.bonds.erase(a.id)
			var away: Vector2 = (b.pos - a.pos).normalized()
			b.push += away * 80.0
			a.push -= away * 80.0
	if not a.bonds.is_empty():
		emit("unbond", {"id": id, "x": a.pos.x, "y": a.pos.y})
	a.bonds = []
	return ""


## Explicit gift of energy or biomass to a nearby ally.
func req_transfer(from_id: int, to_id: int, kind: String, amount: float) -> String:
	var a: Organism = orgs.get(from_id)
	var b: Organism = orgs.get(to_id)
	if a == null or b == null or not a.alive or not b.alive or a.id == b.id:
		return "no target"
	if kind != "energy" and kind != "biomass":
		return "bad resource"
	if not is_finite(amount) or amount <= 0.0:
		return "bad amount"
	if a.pos.distance_to(b.pos) > a.radius + b.radius + 120.0 and not a.bonds.has(b.id):
		return "too far away"
	if hostile(a, b):
		return "target is not an ally"
	var eff: float = 0.75 + 0.25 * minf(float(a.stats["share"]) + float(b.stats["share"]), 1.0)
	if kind == "energy":
		var amt: float = minf(amount, a.energy - 5.0)
		if amt <= 0.0:
			return "not enough energy"
		amt = minf(amt, (float(b.stats["energy_cap"]) - b.energy) / eff)
		a.energy -= amt
		b.energy += amt * eff
		a.count("given", amt)
	else:
		var amt2: float = minf(amount, a.biomass)
		if amt2 <= 0.0:
			return "not enough biomass"
		amt2 = minf(amt2, (float(b.stats["biomass_cap"]) - b.biomass) / eff)
		a.biomass -= amt2
		b.biomass += amt2 * eff
		a.count("given", amt2)
	emit("transfer", {"id": from_id, "other": to_id, "res": kind, "x": a.pos.x, "y": a.pos.y, "x2": b.pos.x, "y2": b.pos.y})
	return ""


# ---------------------------------------------------------------- integrity + persistence

## Sanity scan used by tests and long-running simulations. Returns a list of problems.
func check_invariants() -> Array:
	var errs: Array = []
	for o in list:
		if not o.alive:
			continue
		if is_nan(o.pos.x) or is_nan(o.pos.y) or is_nan(o.energy) or is_nan(o.biomass) or is_nan(o.dna):
			errs.append("org %d has NaN state" % o.id)
		if o.energy < -0.01 or o.biomass < -0.01 or o.dna < -0.01:
			errs.append("org %d negative resources e=%f b=%f d=%f" % [o.id, o.energy, o.biomass, o.dna])
		if o.energy > float(o.stats["energy_cap"]) + 0.5 or o.biomass > float(o.stats["biomass_cap"]) + 0.5:
			errs.append("org %d over capacity" % o.id)
		if o.cells.is_empty() or not o.has_vital():
			errs.append("org %d alive without vital cells" % o.id)
		if o.cells.size() > int(Content.b("boss_max_cells")):
			errs.append("org %d exceeds cell limit" % o.id)
		if not o.is_boss and o.cells.size() > int(Content.b("hard_max_cells")):
			errs.append("org %d exceeds player cell limit" % o.id)
		var keys: Array = []
		for c in o.cells:
			keys.append(c.h)
			if c.hp > c.max_hp + 0.01 or is_nan(c.hp):
				errs.append("org %d cell hp invalid" % o.id)
		if not Hex.connected(keys):
			errs.append("org %d cell graph disconnected" % o.id)
		if o.pos.x < -1.0 or o.pos.y < -1.0 or o.pos.x > size + 1.0 or o.pos.y > size + 1.0:
			errs.append("org %d out of bounds" % o.id)
	if food.count > food.cap + 400:
		errs.append("food over cap")
	if list.size() > int(Content.b("organism_cap")) + 80:
		errs.append("organism count %d over cap" % list.size())
	return errs


func to_dict() -> Dictionary:
	var ol: Array = []
	for o in list:
		if o.alive:
			ol.append(o.to_dict())
	return {
		"v": SAVE_VERSION, "mode": mode, "seed": seed, "rng": str(rng.state), "tick": tick, "time": time, "cfg": cfg.duplicate(true),
		"next_id": next_id, "orgs": ol, "food": food.to_dict(), "viruses": viruses.duplicate(true), "clouds": clouds.duplicate(true),
		"eco": eco.to_dict(), "collapsed": map.collapsed.duplicate(),
	}


static func from_dict(d: Dictionary) -> Sim:
	var s := Sim.new()
	var opts: Dictionary = d.get("cfg", {}).duplicate(true)
	opts["populate"] = false
	s.setup(String(d.get("mode", "solo")), int(d.get("seed", 1)), opts)
	s.cfg["populate"] = true
	s.rng.state = int(String(d.get("rng", "1")))
	s.tick = int(d.get("tick", 0))
	s.time = float(d.get("time", 0.0))
	s.next_id = int(d.get("next_id", 1))
	s.food.load_dict(d.get("food", {}))
	s.viruses = d.get("viruses", []).duplicate(true)
	s.clouds = d.get("clouds", []).duplicate(true)
	s.map.collapsed = d.get("collapsed", {}).duplicate()
	s.eco.load_dict(d.get("eco", {}))
	for od in d.get("orgs", []):
		var o: Organism = Organism.from_dict(od)
		if o.cells.is_empty() or not o.has_vital():
			continue
		s.next_id = maxi(s.next_id, o.id + 1)
		if o.owner < 0:
			o.brain = Brain.restore(s, o)
		s.add_organism(o)
	return s
