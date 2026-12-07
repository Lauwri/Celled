class_name BossBrain
extends Brain
## Pattern-driven controller for boss organisms. Bosses are real organisms: every attack is an
## ability or biological interaction any organism could have, sequenced into recognisable behaviour.

var pattern: String = "devourer"
var params: Dictionary = {}
var phase: String = "roam"
var phase_t: float = 0.0
var cd_a: float = 5.0
var cd_b: float = 8.0
var charge_dir: Vector2 = Vector2.RIGHT
var split_level: float = 1.0


func setup_boss(sim: Sim, o: Organism, bd: Dictionary) -> void:
	setup(sim, o, {"traits": {"aggression": 1.0, "fear": 0.0, "curiosity": 0.3, "social": 0.0}, "diet": ["meat"], "tags": ["predator", "boss"], "plan": [], "wish": [], "max_cells": 0})
	pattern = bd["pattern"]
	params = bd.get("params", {})
	split_level = float(params.get("split_hp", 0.7))


func _pick_target(sim: Sim, o: Organism) -> Organism:
	var best: Organism = null
	var bs: float = -1.0
	for t in sim.query_orgs(o.pos, 1300.0):
		if t.id == o.id or not sim.hostile(o, t) or t.is_boss:
			continue
		if t.effects.has("camo") and o.pos.distance_to(t.pos) > 200.0:
			continue
		var s: float = (3.0 if t.owner >= 0 else 1.0) * (1.0 + float(t.stats["mass"]) * 0.05) / (200.0 + o.pos.distance_to(t.pos))
		if s > bs:
			bs = s
			best = t
	return best


func think(sim: Sim, o: Organism) -> void:
	var interval: float = sim.dt * float(Content.balance["ai_think_ticks"]) * float(sim.diff["think_mul"])
	phase_t += interval
	cd_a -= interval
	cd_b -= interval
	# bosses forage as they roam; keep them from starving between encounters
	o.energy = maxf(o.energy, float(o.stats["energy_cap"]) * 0.5)
	o.biomass = maxf(o.biomass, float(o.stats["biomass_cap"]) * 0.3)
	var t: Organism = _pick_target(sim, o)
	var roam: float = float(params.get("roam_speed", 0.5))
	var mv := Vector2.ZERO
	if t == null:
		wander += sim.rng.randf_range(-0.3, 0.3)
		mv = Vector2.from_angle(wander) * roam
		phase = "roam"
	else:
		var to: Vector2 = t.pos - o.pos
		var dist: float = maxf(to.length() - o.radius - t.radius, 0.0)
		var dir: Vector2 = to.normalized()
		match pattern:
			"devourer":
				if phase == "telegraph":
					mv = Vector2.ZERO
					o.rot = rotate_toward(o.rot, charge_dir.angle(), 0.4)
					if phase_t >= float(params.get("telegraph", 1.2)):
						phase = "charge"
						phase_t = 0.0
						Combat.use_ability(sim, o, "burst")
						Combat.use_ability(sim, o, "suction")
				elif phase == "charge":
					mv = charge_dir
					if phase_t > 2.4:
						phase = "roam"
						cd_a = float(params.get("charge_cd", 9.0))
				else:
					mv = dir * roam
					if cd_a <= 0.0 and dist < 520.0:
						phase = "telegraph"
						phase_t = 0.0
						charge_dir = dir
						sim.emit("boss_telegraph", {"id": o.id, "x": o.pos.x, "y": o.pos.y, "dx": dir.x, "dy": dir.y, "kind": "charge", "t": float(params.get("telegraph", 1.2))})
			"colony":
				mv = dir * roam
				if o.hp_cache < split_level and cd_a <= 0.0 and o.cells.size() > 10:
					cd_a = float(params.get("split_cd", 14.0))
					split_level -= 0.18
					_split(sim, o, dir)
			"plague":
				mv = (dir * (1.0 if dist > 420.0 else -1.0) + dir.orthogonal() * 0.5).normalized() * roam
				if cd_a <= 0.0 and dist < 700.0:
					cd_a = float(params.get("spew_cd", 6.0))
					sim.emit("boss_telegraph", {"id": o.id, "x": o.pos.x, "y": o.pos.y, "dx": dir.x, "dy": dir.y, "kind": "spew", "t": 0.5})
					for i in int(params.get("spew_count", 6)):
						var a: float = dir.angle() + sim.rng.randf_range(-0.7, 0.7)
						var sp: Vector2 = o.pos + Vector2.from_angle(a) * (o.radius + 14.0)
						Infection.spawn_particle(sim, "lytic" if i % 3 != 2 else "dormant", sp)
						var v: Dictionary = sim.viruses[sim.viruses.size() - 1]
						v["vx"] = cos(a) * sim.rng.randf_range(50.0, 95.0)
						v["vy"] = sin(a) * sim.rng.randf_range(50.0, 95.0)
						v["ttl"] = 14.0
				if dist < 120.0:
					Combat.use_ability(sim, o, "toxin_cloud")
			"leviathan":
				if phase == "telegraph":
					mv = Vector2.ZERO
					if phase_t >= 1.0:
						phase = "charge"
						phase_t = 0.0
						Combat.use_ability(sim, o, "burst")
				elif phase == "charge":
					mv = charge_dir
					if phase_t > 1.8:
						phase = "roam"
						cd_a = float(params.get("ram_cd", 8.0))
				else:
					mv = dir * roam
					if cd_a <= 0.0 and dist < 480.0 and dist > 120.0:
						phase = "telegraph"
						phase_t = 0.0
						charge_dir = dir
						sim.emit("boss_telegraph", {"id": o.id, "x": o.pos.x, "y": o.pos.y, "dx": dir.x, "dy": dir.y, "kind": "charge", "t": 1.0})
				if cd_b <= 0.0 and dist < 130.0:
					cd_b = float(params.get("shock_cd", 11.0))
					sim.emit("boss_telegraph", {"id": o.id, "x": o.pos.x, "y": o.pos.y, "dx": 0.0, "dy": 0.0, "kind": "shock", "t": 0.3})
					Combat.use_ability(sim, o, "discharge")
			"queen":
				mv = (dir * (-1.0 if dist < 480.0 else 0.3) + dir.orthogonal() * 0.6).normalized() * roam
				if dist < 150.0:
					Combat.use_ability(sim, o, "jet")
				if cd_a <= 0.0 and dist < 900.0:
					cd_a = float(params.get("brood_cd", 7.0))
					var brood: int = 0
					for other in sim.list:
						if other.parent_id == o.id and other.alive:
							brood += 1
					if brood < int(params.get("brood_max", 8)) and int(o.type_counts.get("reproductive", 0)) > 0:
						var bp: Vector2 = o.pos + dir * (o.radius + 30.0)
						var child: Organism = sim.eco.make_species(sim, "clingworm", bp, 1.0, false)
						child.parent_id = o.id
						child.lineage = o.lineage
						child.name = "Brood"
						child.push = dir * 160.0
						sim.emit("reproduce", {"id": o.id, "child": child.id, "x": bp.x, "y": bp.y})
	# keep inside the world
	var margin: float = 220.0
	if o.pos.x < margin:
		mv.x += 1.0
	elif o.pos.x > sim.size - margin:
		mv.x -= 1.0
	if o.pos.y < margin:
		mv.y += 1.0
	elif o.pos.y > sim.size - margin:
		mv.y -= 1.0
	o.input_move = mv.limit_length(1.0)


## The Colony tears off a wedge of itself facing the target; the fragment fights independently.
func _split(sim: Sim, o: Organism, dir: Vector2) -> void:
	var local: Vector2 = dir.rotated(-o.rot)
	var scored: Array = []
	for c in o.cells:
		if c.h != Vector2i.ZERO:
			scored.append([c.rest.normalized().dot(local) * c.rest.length(), c])
	scored.sort_custom(func(a, b): return a[0] > b[0])
	var take: int = clampi(o.cells.size() / 4, 3, 9)
	var chosen: Dictionary = {}
	var grp: Array = []
	for item in scored:
		var c: Cell = item[1]
		var adjacent: bool = grp.is_empty()
		for d in Hex.DIRS:
			if chosen.has(c.h + d):
				adjacent = true
		if adjacent:
			chosen[c.h] = true
			grp.append(c)
			if grp.size() >= take:
				break
	if grp.size() < 2:
		return
	var frag: Organism = sim._detach_group(o, grp, false)
	# whatever lost its connection to the main body in the process also breaks away
	for g in o.groups():
		if not g.has(o.cell_map.get(Vector2i.ZERO)):
			sim._detach_group(o, g, false)
	o.recalc()
	o.update_world()
	if frag != null:
		frag.push = dir * 220.0
		sim.emit("boss_telegraph", {"id": o.id, "x": o.pos.x, "y": o.pos.y, "dx": dir.x, "dy": dir.y, "kind": "split", "t": 0.2})
